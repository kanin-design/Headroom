import Foundation

/// Turns the tree and what's known about it into suggestions about whole things: a series, an app, a project. Everything
/// here is instant and touches nothing but memory, so it can be tested with made-up trees and run as often as needed.
/// A suggestion states facts and leaves the decision to you: "no sign of use for 7 months", never "unused".
enum Advisors {
    /// Apps with no sign of use for this long are worth asking about.
    private static let appQuietDays = 183
    /// A project with no commits for this long is worth asking about.
    static let projectQuietDays = 183
    /// An episode has to be this much bigger than your usual to be called out, and this big at all.
    private static let bigEpisodeRatio = 2.0
    private static let bigEpisodeBytes: UInt64 = 2_000_000_000
    /// A torrent that finished less than this long ago may still be sharing.
    private static let seedingDays = 7

    /// Adds what can be worked out about whole things, and tidies what the folder rules said about parts of them.
    static func add(to rows: inout [WinRow], tree: DiskTree, rules: RuleBook, facts: Facts, now: Date = Date()) {
        guard tree.count > 1 else { return }
        // Each finder's things go in one box of Free Up, named here and nowhere else.
        func boxed(_ box: BoxKind, _ found: [WinRow]) -> [WinRow] {
            found.map { row in
                var row = row
                row.box = box
                for at in row.parts.indices { row.parts[at].box = box }
                return row
            }
        }
        var new: [WinRow] = []
        new += boxed(.apps, apps(tree: tree, facts: facts, now: now))
        new += boxed(.games, games(tree: tree, facts: facts, now: now))
        let modelRows = models(tree: tree, facts: facts)
        leaveOut(modelRows.flatMap(\.nodes), from: &rows, tree: tree)
        new += boxed(.models, modelRows)
        new += boxed(.developer, projects(tree: tree, facts: facts, now: now))
        new += boxed(.leftovers, frames(tree: tree, facts: facts))
        new += boxed(.removedApps, leftBehind(tree: tree, facts: facts))
        new += boxed(.screenshots, screenshots(tree: tree, facts: facts, now: now))
        new += handOffs(tree: tree)

        // What's said about a whole thing replaces what a rule said about it.
        let wholeThings = NodeSet(new.filter { $0.action != .uninstall }.flatMap(\.nodes), in: tree)
        rows.removeAll { row in
            row.isPlannable && !row.isQuick && row.tier >= .redownload && row.action != .emptyTrash && !row.nodes.isEmpty
                && row.nodes.allSatisfy { wholeThings.contains($0) }
        }
        rows += new
        if !tree.isPartial { markInUse(&rows, tree: tree, facts: facts) }
        group(.androidTools, in: &rows)
    }

    /// Versions of the same tools are one decision until you look inside.
    private static func group(_ family: RuleFamily, in rows: inout [WinRow]) {
        let parts = rows.filter { $0.family == family && $0.isPlannable }
        guard parts.count >= 2 else { return }
        let ids = Set(parts.map(\.id))
        rows.removeAll { ids.contains($0.id) }
        var group = grouped(
            parts, id: family.id, title: family.title, subtitle: family.subtitle(parts.count), detail: family.detail, tier: .redownload)
        group.parts = parts.sorted { $0.bytes > $1.bytes }
        group.inUse = parts.compactMap(\.inUse).first
        group.box = .developer
        rows.append(group)
    }

    /// One row for several things, which opens to them: it holds all of their files, and adds up what they give back.
    private static func grouped(
        _ parts: [WinRow], id: String, title: String, subtitle: String, detail: String, tier: Tier = .yourCall,
        action: WinAction = .trash
    ) -> WinRow {
        var group = WinRow(
            id: id, title: title, subtitle: subtitle, detail: detail, tier: tier, nodes: parts.flatMap(\.nodes),
            bytes: parts.reduce(0) { $0 &+ $1.bytes }, paperBytes: parts.reduce(0) { $0 &+ $1.paperBytes }, action: action, command: nil,
            bundleID: nil)
        group.parts = parts
        return group
    }

    /// The first few names, then how many more: "Arc, Figma and 3 more".
    private static func listed(_ first: [String], of count: Int) -> String {
        UIText.Catalog.Advisors.listed(first, more: max(count - first.count, 0))
    }

    /// The slider doesn't take what you've been using, even though it could come back.
    private static func markInUse(_ rows: inout [WinRow], tree: DiskTree, facts: Facts) {
        let home = NSHomeDirectory()
        var androidBusy = facts.androidRunning
        if !androidBusy, let avd = tree.find(visible: home + "/.android/avd") {
            androidBusy = tree.statRow(avd)[DiskTree.statRecent14] > 0
        }
        func mark(_ row: inout WinRow) {
            guard row.inUse == nil, row.tier >= .redownload, row.isPlannable, row.action != .emptyTrash else { return }
            // An app, a film or a series says what it knows in its own words. A recent download isn't a sign of use.
            if row.box == .apps || row.box == .media { return }
            if androidBusy, row.nodes.contains(where: { tree.path($0).map { $0.contains("/Android/") || $0.contains("/.android/") } ?? false }) {
                row.inUse =
                    facts.androidRunning ? UIText.Catalog.Advisors.androidToolsAreRunning : UIText.Catalog.Advisors.emulatorUsedInTheLast2Weeks
            } else if row.parts.isEmpty, row.nodes.contains(where: { tree.statRow($0)[DiskTree.statRecent14] > 0 }) {
                row.inUse = UIText.Catalog.Found.changedInTheLast2Weeks
            }
        }
        for at in rows.indices {
            mark(&rows[at])
            for part in rows[at].parts.indices { mark(&rows[at].parts[part]) }
        }
    }

    private static func also(on facts: Facts, name: String, size: UInt64) -> String? {
        guard let entries = facts.elsewhere[name.lowercased()] else { return nil }
        // Block sizes differ between disks, so the same file can read a little differently.
        return entries.first { abs(Double($0.size) - Double(size)) <= Double(size) * 0.02 }?.disk
    }

    // MARK: Media

    private struct Show {
        var key: String
        var name: String
        var counted: [(node: UInt32, season: Int, episode: Int, bytes: UInt64)] = []
        var folders: [UInt32: UInt64] = [:]
    }

    static func media(tree: DiskTree, facts: Facts, now: Date) -> [WinRow] {
        let nodes = tree.nodes
        var shows: [String: Show] = [:]
        var films: [UInt32] = []
        for i in 1..<tree.count {
            let n = nodes[i]
            guard n.kind == Kind.video.rawValue, !n.has(NodeFlag.directory), !n.has(NodeFlag.synthetic), !n.has(NodeFlag.alias),
                !n.has(NodeFlag.gone), n.bytes >= 100_000_000,
                n.rule == 0, nodes[Int(n.parent)].has(NodeFlag.projects)
            else { continue }
            let id = UInt32(i)
            let name = tree.name(id)
            guard let episode = Titles.parseEpisode(name) else {
                if n.bytes >= 700_000_000 { films.append(id) }
                continue
            }
            // Season folders sit inside the show's folder. Otherwise the folder it's in holds it.
            var folder = n.parent
            if Titles.isSeasonFolder(tree.name(folder)) { folder = nodes[Int(folder)].parent }
            let parentName = tree.name(folder)
            let fromFolder = Titles.key(parentName) == Titles.key(episode.show) && !episode.show.isEmpty
            let shown = fromFolder ? parentName : (episode.show.isEmpty ? Titles.cleanName(parentName) : episode.show)
            // The folder's whole name, year and all: two shows can share everything else.
            let key = fromFolder ? Titles.folderKey(parentName) : Titles.key(shown)
            guard !key.isEmpty else { continue }
            var show = shows[key] ?? Show(key: key, name: shown)
            show.counted.append((id, episode.season, episode.episode, n.bytes))
            show.folders[folder, default: 0] &+= n.bytes
            shows[key] = show
        }
        guard !shows.isEmpty || !films.isEmpty else { return [] }

        // Only video files can be in here, which makes this quick even with hundreds of thousands of links.
        let videoLinks = tree.links.filter { $0.kind == Kind.video.rawValue }
        // "Big" means big for you: compared with what an episode usually is in your own library.
        let perEpisode = shows.values.map { Double($0.counted.reduce(UInt64(0)) { $0 &+ $1.bytes }) / Double($0.counted.count) }.sorted()
        let median = perEpisode.isEmpty ? 0 : perEpisode[perEpisode.count / 2]

        var out: [WinRow] = []
        for show in shows.values {
            var tops: [UInt32] = []
            for (folder, bytes) in show.folders {
                // The whole folder only if that's what this really is: named for it, and holding little else, counting links.
                let name = tree.name(folder)
                let isTheShow = Titles.key(name).hasPrefix(Titles.key(show.name)) || Titles.key(show.name).hasPrefix(Titles.key(name))
                let holds = tree.totals[Int(folder)] &+ tree.aliasTotals[Int(folder)]
                if isTheShow, !Titles.isGeneralFolder(name), Double(bytes) >= Double(holds) * 0.9, tree.nodes[Int(folder)].parent != 0,
                    tree.path(folder).map(Safety.canTrash) == true
                {
                    tops.append(folder)
                } else {
                    tops += show.counted.filter { tree.isInside($0.node, folder) }.map(\.node)
                }
            }
            let nodesOfRow = NodeSet(tops, in: tree).tops
            let total = show.counted.reduce(UInt64(0)) { $0 &+ $1.bytes }
            let each = Double(total) / Double(show.counted.count)
            let paper = nodesOfRow.reduce(UInt64(0)) { $0 &+ tree.totals[Int($1)] }

            var bits: [String] = []
            let count = show.counted.count
            let bigger = shows.count >= 3 && median > 0 && each / median >= bigEpisodeRatio && each >= Double(bigEpisodeBytes)
            bits.append(
                UIText.Catalog.Advisors.episodes(count, each: formatBytes(UInt64(each)), times: bigger ? Titles.timesText(each / median) : nil))
            let paths = show.counted.compactMap { tree.path($0.node).map(PathMath.visible) }
            if let opened = paths.compactMap({ facts.lastOpened[$0] }).max() {
                bits.append(UIText.Catalog.Advisors.opened(Titles.dayText(opened, now: now)))
            }
            let plex = paths.compactMap { facts.plexFiles[$0] }
            if !plex.isEmpty {
                let watched = plex.filter { $0.views > 0 }.count
                if watched == 0 {
                    bits.append(UIText.Catalog.Advisors.notWatchedInPlex)
                } else if watched == plex.count {
                    bits.append(UIText.Catalog.Advisors.allWatchedInPlex(watched))
                } else {
                    bits.append(UIText.Catalog.Advisors.watchedOfInPlex(watched, plex.count))
                }
            }
            let names = show.counted.map { (tree.name($0.node), $0.bytes) }
            let elsewhere = names.compactMap { also(on: facts, name: $0.0, size: $0.1) }
            if elsewhere.count == names.count, let disk = elsewhere.first {
                bits.insert(UIText.Catalog.Advisors.sameNameAndSizeAll(count, disk), at: 0)
            } else if elsewhere.count >= 2, let disk = elsewhere.first {
                bits.append(UIText.Catalog.Advisors.sameNameAndSizeSome(elsewhere.count, count, disk))
            }

            var row = WinRow(
                id: "series:" + show.key, title: show.name, subtitle: sentence(bits),
                detail: UIText.Catalog.Advisors.seriesDetail, tier: .yourCall, nodes: nodesOfRow, bytes: paper, paperBytes: paper,
                action: .trash, command: nil, bundleID: nil)
            row.previewPath = paths.first
            addOtherCopies(to: &row, title: show.name, links: videoLinks, tree: tree, facts: facts, now: now)
            out.append(row)
        }

        // The same film in two qualities is one decision: which to keep.
        var filmsByFolder: [UInt32: [UInt32]] = [:]
        for film in films { filmsByFolder[nodes[Int(film)].parent, default: []].append(film) }
        var versioned = Set<UInt32>()
        for (folder, versions) in filmsByFolder where versions.count >= 2 && tree.nodes[Int(folder)].parent != 0 {
            let name = tree.name(folder)
            guard !Titles.isGeneralFolder(name) else { continue }
            let key = Titles.key(name)
            let same = versions.filter { Titles.key((tree.name($0) as NSString).deletingPathExtension).hasPrefix(key) }
            guard same.count >= 2 else { continue }
            versioned.formUnion(same)
            let parts = same.sorted { nodes[Int($0)].bytes > nodes[Int($1)].bytes }.map { version -> WinRow in
                let file = tree.name(version)
                let bytes = nodes[Int(version)].bytes
                return WinRow(
                    id: "film:" + (tree.path(version) ?? file), title: (file as NSString).deletingPathExtension,
                    subtitle: UIText.Catalog.Advisors.oneOfVersions(same.count),
                    detail: UIText.Catalog.Advisors.versionDetail, tier: .yourCall, nodes: [version], bytes: bytes,
                    paperBytes: bytes,
                    action: .trash, command: nil, bundleID: nil)
            }
            out.append(
                grouped(
                    parts, id: "versions:" + (tree.path(folder) ?? name), title: UIText.Catalog.Advisors.versions(name, same.count),
                    subtitle: parts.map { formatBytes($0.bytes) }.joined(separator: " · "),
                    detail: UIText.Catalog.Advisors.versionsDetail))
        }

        for film in films where !versioned.contains(film) {
            let parent = nodes[Int(film)].parent
            let bytes = nodes[Int(film)].bytes
            let fileName = tree.name(film)
            // Its folder only if the folder is that film: named for it, and holding little else, counting links.
            let parentKey = Titles.key(tree.name(parent)), fileKey = Titles.key((fileName as NSString).deletingPathExtension)
            let isTheFilm = !parentKey.isEmpty && (parentKey.hasPrefix(fileKey) || fileKey.hasPrefix(parentKey))
            let holds = tree.totals[Int(parent)] &+ tree.aliasTotals[Int(parent)]
            let wholeFolder =
                isTheFilm && !Titles.isGeneralFolder(tree.name(parent)) && Double(bytes) >= Double(holds) * 0.9
                && tree.path(parent).map(Safety.canTrash) == true
            let node = wholeFolder ? parent : film
            let title = wholeFolder ? tree.name(parent) : (fileName as NSString).deletingPathExtension
            guard let path = tree.path(film).map(PathMath.visible) else { continue }
            let isLibrary =
                facts.plexFiles[path] != nil
                || path.split(separator: "/").contains { ["Movies", "Films", "Media", "TV", "Downloads", "Torrents"].contains(String($0)) }
            guard isLibrary else { continue }
            var bits: [String] = []
            if let disk = also(on: facts, name: fileName, size: bytes) { bits.append(UIText.Catalog.Advisors.sameNameAndSizeOn(disk)) }
            if let opened = facts.lastOpened[path] { bits.append(UIText.Catalog.Advisors.opened(Titles.dayText(opened, now: now))) }
            if let plex = facts.plexFiles[path] {
                bits.append(plex.views > 0 ? UIText.Catalog.Advisors.watchedInPlex : UIText.Catalog.Advisors.notWatchedInPlex)
            }
            if bits.isEmpty { bits.append(UIText.Catalog.Advisors.inFolder(DiskTree.friendly((path as NSString).deletingLastPathComponent))) }
            var row = WinRow(
                id: "film:" + (tree.path(node) ?? title), title: title, subtitle: sentence(bits),
                detail: UIText.Catalog.Advisors.filmDetail, tier: .yourCall, nodes: [node], bytes: tree.totals[Int(node)],
                paperBytes: tree.totals[Int(node)], action: .trash, command: nil, bundleID: nil)
            row.previewPath = path
            addOtherCopies(to: &row, title: title, links: videoLinks, tree: tree, facts: facts, now: now)
            out.append(row)
        }
        return out
    }

    private static func sentence(_ bits: [String]) -> String {
        bits.joined(separator: UIText.Shared.factsSeparator)
    }

    /// The same files in another folder: a torrent's, usually. They only free space once both are gone, so the row says
    /// what it would really give back, and the other copy gets its own tick.
    static func addOtherCopies(to row: inout WinRow, title: String, links: [LinkRecord], tree: DiskTree, facts: Facts, now: Date) {
        guard !links.isEmpty else { return }
        let found = Accounting.otherCopies(of: row.nodes, in: tree, links: links)
        guard !found.folders.isEmpty, found.bytes >= 50_000_000 else { return }
        row.bytes = row.paperBytes &- min(row.paperBytes, found.bytes)
        row.otherCopies = found.folders
        let paths = found.folders.compactMap { tree.path($0) }
        row.otherCopiesPath = paths.first.map(PathMath.visible)
        let torrents = paths.compactMap { facts.torrent(holding: PathMath.visible($0)) }
        if !torrents.isEmpty {
            row.otherCopiesIsTorrent = true
            row.otherCopiesTitle = UIText.Catalog.Advisors.includeTorrentCopies(found.folders.count)
            var note = UIText.Catalog.Advisors.freesStopsSeeding(formatBytes(row.paperBytes), many: found.folders.count > 1)
            // The newest one is the one that may still be sharing.
            if let finished = torrents.compactMap(\.finished).max() {
                let days = Int(now.timeIntervalSince(finished) / 86_400)
                if days < seedingDays {
                    let when = UIText.Catalog.Advisors.daysAgo(days)
                    note =
                        UIText.Catalog.Advisors.freesNewestTorrent(formatBytes(row.paperBytes), many: found.folders.count > 1, when: when)
                    row.otherCopiesCaution = UIText.Catalog.Advisors.torrentFinished(many: found.folders.count > 1, when: when)
                }
            }
            row.otherCopiesNote = note
        } else {
            row.otherCopiesTitle = UIText.Catalog.Advisors.includeCopyIn(tree.name(tree.nodes[Int(found.folders[0])].parent))
            row.otherCopiesNote = UIText.Catalog.Advisors.frees(formatBytes(row.paperBytes))
        }
    }

    // MARK: Apps

    static func apps(tree: DiskTree, facts: Facts, now: Date) -> [WinRow] {
        var parts = facts.apps.compactMap { appRow($0, tree: tree, now: now) }
        guard !parts.isEmpty else { return [] }
        parts.sort { $0.bytes > $1.bytes }
        if parts.count == 1 { return parts }
        return [
            grouped(
                parts, id: "group:quiet-apps", title: UIText.Catalog.Advisors.appsNoSignOfUse(parts.count),
                subtitle: listed(parts.prefix(4).map(\.title), of: parts.count),
                detail: UIText.Catalog.Advisors.appsNoSignOfUseDetail, action: .uninstall)
        ]
    }

    static func appRow(_ app: AppFact, tree: DiskTree, now: Date) -> WinRow? {
        guard !app.isRunning, let newest = app.newestSign, app.signCount > 0 else { return nil }
        let day: TimeInterval = 86_400
        guard now.timeIntervalSince(newest) >= TimeInterval(appQuietDays) * day else { return nil }
        guard let appNode = tree.find(visible: app.path) else { return nil }
        var nodes = [appNode]
        var extras: [String] = []
        for path in app.settings {
            if let node = tree.find(visible: path), tree.nodes[Int(node)].has(NodeFlag.synthetic) == false {
                nodes.append(node)
            } else {
                extras.append(path)
            }
        }
        var dataNodes: [UInt32] = []
        for path in app.data {
            if let node = tree.find(visible: path) { dataNodes.append(node) }
        }
        let bytes = nodes.reduce(UInt64(0)) { $0 &+ tree.totals[Int($1)] }
        var bits = [UIText.Catalog.Advisors.noSignOfUseFor(Titles.monthsText(since: newest, now: now))]
        if app.fromAppStore { bits.append(UIText.Catalog.Advisors.reDownloadableFromTheAppStore) }
        if let note = app.makerNote { bits.append(note) }
        var row = WinRow(
            id: "app:" + app.bundleID, title: app.name, subtitle: sentence(bits),
            detail: UIText.Catalog.Advisors.appDetail,
            tier: .yourCall, nodes: nodes, bytes: bytes, paperBytes: bytes, action: .uninstall, command: nil, bundleID: app.bundleID)
        row.appPath = app.path
        row.extraPaths = extras
        let dataBytes = dataNodes.reduce(UInt64(0)) { $0 &+ tree.totals[Int($1)] }
        if dataBytes >= 1_000_000 {
            row.alsoNodes = dataNodes
            row.alsoTitle = UIText.Catalog.Advisors.includeItsData(formatBytes(dataBytes))
            row.alsoNote = UIText.Catalog.Advisors.mayHoldYourOwnWork
        }
        return row
    }

    // MARK: Games

    static func games(tree: DiskTree, facts: Facts, now: Date) -> [WinRow] {
        var out: [WinRow] = []
        for game in facts.games {
            guard let node = tree.find(visible: game.folder) else { continue }
            var bits: [String] = []
            if let played = game.lastPlayed { bits.append(UIText.Catalog.Advisors.lastPlayed(Titles.dayText(played, now: now))) }
            bits.append(UIText.Catalog.Advisors.reDownloadableFromSteam)
            let bytes = tree.totals[Int(node)]
            var row = WinRow(
                id: "steam:" + game.appID, title: game.name, subtitle: sentence(bits),
                detail: UIText.Catalog.Advisors.gameDetail, tier: .redownload,
                nodes: [node], bytes: bytes, paperBytes: bytes,
                action: .trash, command: nil, bundleID: "com.valvesoftware.steam")
            row.extraPaths = [game.manifest]
            // Saves may only be on this Mac, so a game only goes on a tick of your own.
            row.askFirst = true
            if let played = game.lastPlayed, now.timeIntervalSince(played) < 14 * 86_400 { row.inUse = UIText.Catalog.Advisors.playedInTheLast2Weeks }
            out.append(row)
        }
        return out
    }

    // MARK: AI models

    /// Each model in a Hugging Face cache is a decision of its own. A cache's folders are named `models--org--name`.
    static func models(tree: DiskTree, facts: Facts) -> [WinRow] {
        var parts: [WinRow] = []
        for model in facts.models {
            guard Safety.canTrash(model.folder), !model.name.isEmpty else { continue }
            var nodes: [UInt32] = []
            var extras: [String] = []
            if let folder = tree.find(path: model.folder) { nodes.append(folder) } else { extras.append(model.folder) }
            for blob in model.blobs {
                if let node = tree.find(visible: blob) { nodes.append(node) } else { extras.append(blob) }
            }
            let onTheMap = nodes.reduce(UInt64(0)) { $0 &+ tree.totals[Int($1)] }
            let bytes = max(onTheMap, model.blobBytes)
            guard bytes >= 50_000_000, !nodes.isEmpty else { continue }
            var bits = [UIText.Catalog.Advisors.reDownloadableFromHuggingFace]
            if let changed = model.changed { bits.append(UIText.Catalog.Advisors.downloaded(Titles.dayText(changed))) }
            var row = WinRow(
                id: "model:" + model.name, title: model.name, subtitle: sentence(bits), detail: UIText.Catalog.Advisors.aiModelDetail,
                tier: .redownload, nodes: nodes, bytes: bytes, paperBytes: bytes, action: .trash, command: nil, bundleID: nil)
            row.extraPaths = extras
            row.arrived = model.changed
            parts.append(row)
        }
        guard !parts.isEmpty else { return [] }
        parts.sort { $0.bytes > $1.bytes }
        if parts.count == 1 { return parts }
        return [
            grouped(
                parts, id: "group:models", title: UIText.Catalog.Advisors.aiModels(parts.count),
                subtitle: listed(parts.prefix(3).map { $0.title.split(separator: "/").last.map(String.init) ?? $0.title }, of: parts.count),
                detail: UIText.Catalog.Advisors.aiModelsDetail, tier: .redownload)
        ]
    }

    /// A rule's one row for a whole folder gives way to the rows for the things in it that are listed one by one, such as a
    /// cache's models: it keeps the rest of what the folder holds, and goes when that's next to nothing. Small files directly
    /// in a folder that has to be opened up for this aren't on the map, and stay.
    static func leaveOut(_ listed: [UInt32], from rows: inout [WinRow], tree: DiskTree, least: UInt64 = 50_000_000) {
        guard !listed.isEmpty else { return }
        let set = NodeSet(listed, in: tree)
        rows = rows.compactMap { row in
            guard row.isPlannable, row.tier == .redownload, row.nodes.count == 1, row.parts.isEmpty, set.hasAny(inside: row.nodes[0]) else {
                return row
            }
            var rest: [UInt32] = []
            func gather(_ node: UInt32) {
                if set.contains(node) { return }
                guard set.hasAny(inside: node) else {
                    if tree.totals[Int(node)] > 0 { rest.append(node) }
                    return
                }
                tree.children(node).forEach(gather)
            }
            tree.children(row.nodes[0]).forEach(gather)
            let bytes = rest.reduce(UInt64(0)) { $0 &+ tree.totals[Int($1)] }
            guard bytes >= least else { return nil }
            var row = row
            row.nodes = rest
            row.bytes = bytes
            row.paperBytes = bytes
            return row
        }
    }

    // MARK: Projects

    static func projects(tree: DiskTree, facts: Facts, now: Date) -> [WinRow] {
        var parts: [WinRow] = []
        for repo in facts.repos.values {
            // Never the only copy of your own work.
            guard repo.isClean, repo.allPushed, let remote = repo.remote, let last = repo.lastCommit,
                now.timeIntervalSince(last) >= TimeInterval(projectQuietDays) * 86_400, let node = tree.find(path: repo.path),
                Safety.canTrash(repo.path)
            else { continue }
            // Worked on lately, even without a commit.
            if tree.statRow(node)[DiskTree.statRecent30] > 0 { continue }
            let bytes = tree.totals[Int(node)]
            let row = WinRow(
                id: "repo:" + repo.path, title: tree.name(node),
                subtitle: UIText.Catalog.Advisors.lastCommitPushed(Titles.monthsText(since: last, now: now), shortRemote(remote)),
                detail: UIText.Catalog.Advisors.projectDetail, tier: .yourCall,
                nodes: [node], bytes: bytes, paperBytes: bytes,
                action: .trash, command: nil, bundleID: nil)
            parts.append(row)
        }
        guard !parts.isEmpty else { return [] }
        parts.sort { $0.bytes > $1.bytes }
        if parts.count == 1 { return parts }
        return [
            grouped(
                parts, id: "group:quiet-projects", title: UIText.Catalog.Advisors.pushedProjects(parts.count),
                subtitle: UIText.Catalog.Advisors.idleAndPushed,
                detail: UIText.Catalog.Advisors.pushedProjectsDetail)
        ]
    }

    private static func shortRemote(_ remote: String) -> String {
        var text = remote
        for prefix in ["https://", "http://", "git@", "ssh://git@"] where text.hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)) }
        text = text.replacingOccurrences(of: ":", with: "/")
        if text.hasSuffix(".git") { text = String(text.dropLast(4)) }
        return text
    }

    // MARK: Frames

    static func frames(tree: DiskTree, facts: Facts) -> [WinRow] {
        var parts: [WinRow] = []
        for folder in facts.frames.values {
            guard let node = tree.find(path: folder.path), Safety.canTrash(folder.path) else { continue }
            let bytes = tree.totals[Int(node)]
            let parent = tree.name(tree.nodes[Int(node)].parent)
            let text = UIText.Catalog.Advisors.numberedFrames(folder.frames.formatted(), nextTo: folder.video)
            let above = tree.name(tree.nodes[Int(tree.nodes[Int(node)].parent)].parent)
            parts.append(
                WinRow(
                    id: "frames:" + folder.path, title: UIText.Catalog.Advisors.framesPath(above, parent, tree.name(node)), subtitle: text,
                    detail: UIText.Catalog.Advisors.framesDetail, tier: .yourCall, nodes: [node], bytes: bytes,
                    paperBytes: bytes,
                    action: .trash, command: nil, bundleID: nil))
        }
        guard !parts.isEmpty else { return [] }
        parts.sort { $0.bytes > $1.bytes }
        if parts.count == 1 { return parts }
        return [
            grouped(
                parts, id: "group:frames", title: UIText.Catalog.Advisors.foldersOfFrames(parts.count),
                subtitle: listed(parts.prefix(3).map(\.title), of: parts.count),
                detail: UIText.Catalog.Advisors.framesDetail)
        ]
    }

    // MARK: Screenshots

    /// Screenshots and screen recordings, a row for each folder they're in, newest first. Most are too small to be on the map,
    /// so they go by path.
    static func screenshots(tree: DiskTree, facts: Facts, now: Date) -> [WinRow] {
        guard tree.isBoot else { return [] }
        var byFolder: [String: [Facts.Screenshot]] = [:]
        for shot in facts.screenshots.sorted(by: { $0.changed > $1.changed }) where Safety.canTrash(shot.path) {
            byFolder[(shot.path as NSString).deletingLastPathComponent, default: []].append(shot)
        }
        return byFolder.map { folder, shots in
            var nodes: [UInt32] = [], small: [String] = []
            // The folder is found once. Most of what's in it is too small to be on the map.
            let onMap = tree.find(visible: folder)
            for shot in shots {
                if let onMap, let node = tree.child(of: onMap, named: (shot.path as NSString).lastPathComponent) {
                    nodes.append(node)
                } else {
                    small.append(shot.path)
                }
            }
            let bytes = shots.reduce(UInt64(0)) { $0 &+ $1.bytes }
            var row = WinRow(
                id: "screenshots:" + folder, title: DiskTree.friendly(folder),
                subtitle: UIText.Catalog.Advisors.files(shots.count),
                detail: UIText.Catalog.Advisors.screenshotsDetail, tier: .yourCall, nodes: nodes, bytes: bytes, paperBytes: bytes,
                action: .trash, command: nil, bundleID: nil)
            row.extraPaths = small
            row.previewPath = folder
            return row
        }.sorted { $0.bytes > $1.bytes }
    }

    // MARK: For another app to manage

    /// Some things only their own app can look after. Removing files from inside them would break them, so these get an
    /// explanation and a way there, and never a tick.
    private static func handOffs(tree: DiskTree) -> [WinRow] {
        guard tree.isBoot else { return [] }
        struct HandOff { var path: String; var id: String; var title: String; var app: String; var detail: String }
        let list = [
            HandOff(
                path: "Pictures/Photos Library.photoslibrary", id: "com.apple.Photos", title: UIText.Catalog.Advisors.photosLibrary,
                app: UIText.Catalog.Advisors.photos,
                detail: UIText.Catalog.Advisors.photosDetail),
            HandOff(
                path: "Library/Messages", id: "com.apple.MobileSMS", title: UIText.Catalog.Advisors.messages, app: UIText.Catalog.Advisors.messages,
                detail: UIText.Catalog.Advisors.messagesDetail),
            HandOff(
                path: "Library/Mail", id: "com.apple.mail", title: UIText.Catalog.Advisors.mail, app: UIText.Catalog.Advisors.mail,
                detail: UIText.Catalog.Advisors.mailDetail),
            HandOff(
                path: "Music/Music", id: "com.apple.Music", title: UIText.Catalog.Advisors.musicLibrary, app: UIText.Catalog.Advisors.music,
                detail: UIText.Catalog.Advisors.musicDetail),
        ]
        var out: [WinRow] = []
        for thing in list {
            guard let node = tree.find(visible: NSHomeDirectory() + "/" + thing.path), tree.totals[Int(node)] >= 1_000_000_000 else { continue }
            var row = WinRow(
                id: "handoff:" + thing.id, title: thing.title, subtitle: UIText.Catalog.Advisors.managedBy(thing.app), detail: thing.detail,
                tier: .handsOff,
                nodes: [node],
                bytes: tree.totals[Int(node)], paperBytes: tree.totals[Int(node)], action: .openApp, command: nil, bundleID: thing.id)
            row.openAppName = thing.app
            out.append(row)
        }
        return out
    }

    // MARK: Left behind

    static func leftBehind(tree: DiskTree, facts: Facts) -> [WinRow] {
        var parts: [WinRow] = []
        for thing in facts.leftBehind {
            guard let node = tree.find(visible: thing.path), tree.totals[Int(node)] >= 50_000_000, Safety.canTrash(thing.path) else { continue }
            let bytes = tree.totals[Int(node)]
            parts.append(
                WinRow(
                    id: "left:" + thing.path, title: Wins.appName(forFolder: thing.bundleID),
                    subtitle: UIText.Catalog.Advisors.idAndPlace(thing.bundleID, thing.place),
                    detail: UIText.Catalog.Advisors.appDataDetail, tier: .yourCall,
                    nodes: [node], bytes: bytes, paperBytes: bytes,
                    action: .trash, command: nil, bundleID: nil))
        }
        guard !parts.isEmpty else { return [] }
        parts.sort { $0.bytes > $1.bytes }
        if parts.count == 1 { return parts }
        return [
            grouped(
                parts, id: "group:left-behind", title: UIText.Catalog.Advisors.leftoverAppData,
                subtitle: listed(parts.prefix(3).map(\.title), of: parts.count),
                detail: UIText.Catalog.Advisors.leftoverAppDataDetail)
        ]
    }
}
