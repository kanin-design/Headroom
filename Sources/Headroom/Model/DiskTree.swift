import Darwin
import Foundation

enum NodeFlag {
    static let directory: UInt16 = 1 << 0
    static let denied: UInt16 = 1 << 1  // the system refused to open it
    static let locked: UInt16 = 1 << 2  // skipped until Full Disk Access is granted
    static let anchor: UInt16 = 1 << 3  // its name is an absolute path, and its display name is stored apart
    static let synthetic: UInt16 = 1 << 4  // has no path on disk: a group, a sealed volume, free space
    static let ruleRoot: UInt16 = 1 << 5  // outermost node a rule applies to
    static let mount: UInt16 = 1 << 6  // mount point, not crossed
    static let alias: UInt16 = 1 << 7  // its bytes are counted at another path (hard link or clone)
    static let free: UInt16 = 1 << 8  // the free space piece
    static let hidden: UInt16 = 1 << 9  // space the scan can't account for
    static let projects: UInt16 = 1 << 10  // your own folders, not an app, a tool's install or ~/Library
    static let later: UInt16 = 1 << 11  // read after everything else: build folders and caches
    static let unread: UInt16 = 1 << 12  // waiting to be read
    static let incomplete: UInt16 = 1 << 13  // something inside it hasn't been read yet
    static let shyLinks: UInt16 = 1 << 14  // a link found here doesn't claim the file's bytes
    static let gone: UInt16 = 1 << 15  // moved to the Trash since this was read
}

/// One folder, or one file big enough to be worth naming. Small files are summed into their folder.
struct Node {
    var parent: UInt32 = 0
    var firstChild: UInt32 = 0  // 0 means none: the root is never anyone's child
    var nextSibling: UInt32 = 0
    var nameOffset: UInt32 = 0
    var nameLength: UInt16 = 0
    var rule: UInt16 = 0  // nearest rule at or above this node
    var ruleState: UInt8 = 0  // position in the path rule table
    var kind: UInt8 = 0  // files only
    var flags: UInt16 = 0
    var fileCount: UInt32 = 0  // files directly inside, big or small
    var modTime: UInt32 = 0  // newest file date directly inside, in seconds
    var bytes: UInt64 = 0  // small files directly inside, or the file itself
    var aliasBytes: UInt64 = 0  // links and clones here that are counted elsewhere

    @inline(__always) func has(_ flag: UInt16) -> Bool { flags & flag != 0 }
}

extension UInt32 {
    /// Seconds from 1970 as the map keeps them. Before 1970, past 2106, or not a number at all, they're held at the nearest
    /// end instead of stopping the app.
    init(seconds: Double) {
        self = seconds.isNaN || seconds <= 0 ? 0 : seconds >= Double(UInt32.max) ? .max : UInt32(seconds)
    }
}

/// A block of names. A scan and its pictures share one, and a picture can outlive the block's use by the scan.
private final class NameStore: @unchecked Sendable {
    let pointer: UnsafeMutablePointer<UInt8>
    private let capacity: Int

    init(capacity: Int) {
        self.capacity = capacity
        pointer = vmAlloc(UInt8.self, capacity)
    }

    deinit { vmFree(pointer, capacity) }
}

/// The scan's tables, kept flat and memory-mapped: they're touched only as far as they're used, their addresses
/// never move while workers write to them, and a parent's index is always lower than its children's.
final class DiskTree: @unchecked Sendable {
    static let capacity = 48_000_000
    static let namesCapacity = 3_000_000_000
    /// Fields per node in `stats`: bytes per Kind, then recency, all in units of 16 KiB. Recency is what changed in the last
    /// so many days: 1, 7, 30 and 14, then three months and a year, which say by what's left what's gone untouched. Last, how
    /// many symbolic links there are, which take no room but say where things point: Copies opens only folders that hold one.
    static let statStride = Kind.count + 8
    /// What one of those units is, in bytes, and back: rounded to the nearest, and held at the most a field can say.
    @inline(__always) static func bytes(units: UInt32) -> UInt64 { UInt64(units) << 14 }
    @inline(__always) static func units(bytes: UInt64) -> UInt32 { UInt32(truncatingIfNeeded: min((bytes &+ 8191) >> 14, UInt64(UInt32.max))) }
    static let statRecent1 = Kind.count, statRecent7 = Kind.count + 1, statRecent30 = Kind.count + 2, statRecent14 = Kind.count + 3
    static let statRecent91 = Kind.count + 4, statRecent365 = Kind.count + 5
    static let statSymlinks = Kind.count + 6
    /// Each recency field, and how many days back it reaches.
    static let recency: [(field: Int, days: UInt32)] = [
        (statRecent1, 1), (statRecent7, 7), (statRecent14, 14), (statRecent30, 30),
        (statRecent91, 91), (statRecent365, 365),
    ]

    let nodes: UnsafeMutablePointer<Node>
    /// One row per node until `compactStats`, and only the different rows after it. Read it through `statRow`.
    private(set) var statTable: UnsafeMutablePointer<UInt32>
    /// Which row each node has, once there's a row for each different set of numbers.
    private var statIndex: UnsafeMutablePointer<UInt32>?
    private var statRowCapacity = 0
    private var statIndexCount = 0
    private var nextStatRow: UInt32 = 0
    /// In `statIndex`: this row is this node's alone, so it can be changed where it is.
    static let ownRow: UInt32 = 1 << 31
    let totals: UnsafeMutablePointer<UInt64>
    let totalFiles: UnsafeMutablePointer<UInt32>
    let dfsIn: UnsafeMutablePointer<UInt32>
    let dfsSize: UnsafeMutablePointer<UInt32>
    private var nameStore: NameStore
    private(set) var names: UnsafeMutablePointer<UInt8>
    /// Links and clones inside a folder that are counted somewhere else.
    let aliasTotals: UnsafeMutablePointer<UInt64>
    /// The newest date on anything inside, at any depth, in seconds: when it last changed.
    let newest: UnsafeMutablePointer<UInt32>

    /// Number of nodes in use. Written by the scanner.
    var count = 0
    /// A picture of a scan that's still running: some of the disk hasn't been read yet.
    var isPartial = false
    /// The same for every picture of one scan, whose node numbers all mean the same thing.
    var scanID = UUID()
    var displayNames: [UInt32: String] = [:]
    /// A node drawn in place of a folder of another tree, and the key the ring knows that folder by: what's in it takes the
    /// keys of what's in that folder, and with them each piece's grain (`RingLayout.seed`), so it looks the same in both.
    /// Backup's Mac half stands in for the map's folder this way. Going between the two pictures doesn't carry pieces over
    /// (`RingTransition.replace`): the old one goes, then the new one is drawn.
    var standIn: (node: UInt32, key: UInt64)?
    /// Files with more than one path, by key, once the scan has finished. See `Accounting`.
    var links: [LinkRecord] = [] { didSet { indexedLinks = nil } }
    private let indexLock = NSLock()
    private var indexedLinks: LinkIndex?
    var linkIndex: LinkIndex {
        indexLock.withLock {
            if let indexedLinks { return indexedLinks }
            let made = LinkIndex(tree: self)
            indexedLinks = made
            return made
        }
    }
    /// A calculation in progress owns its copy. Do not block the UI if a background reader is building it.
    func discardLinkIndex() {
        guard indexLock.try() else { return }
        indexedLinks = nil
        indexLock.unlock()
    }

    /// Hard-linked files with only one of their paths on the map. A refresh reads their folders again, as it does the
    /// folders in `links`, so it always knows where each one is counted.
    var singleLinks: [LinkRecord] = []

    var finishedAt = Date()
    var scanSeconds = 0.0
    /// Every folder and big file the scan found, as it left them. Only a whole map can be the start of a refresh, and taking
    /// something out of it by hand, after a clean, makes it a picture of what's expected rather than of what was read.
    var isWhole = false
    /// Whether the folders macOS guards were read.
    var readGuarded = false
    /// Where the disk's change journal was when this was read, so a refresh can ask what has changed since.
    var journal: ChangeJournal.Place?
    /// When every folder was last read from the disk, rather than copied over from the map before.
    var fullReadAt = Date.distantPast
    /// How many bytes of names are in use, once they're packed.
    private(set) var nameBytes = 0

    // Well-known nodes.
    /// Your home folder, on the startup disk. No other disk has one.
    var home: UInt32 = 0
    /// Whether this is a map of the startup disk.
    var isBoot: Bool { home != 0 }
    var free: UInt32 = 0
    var hidden: UInt32 = 0
    var volumeName = ""
    /// The disk's own ID, where it has one (`VolumeFacts.id`).
    var volumeID: String?
    var capacityBytes: UInt64 = 0
    var freeBytes: UInt64 = 0
    var rootPath = ""
    /// Files moved to a drive, drawn where they were from the notes they left: only in a picture made by `withGhosts`, where
    /// they're the nodes from `ghostBase` on. They have no name in the name table, and nothing on the disk at their path.
    var ghosts: [UInt32: MovedNote] = [:]
    var ghostBase = UInt32.max
    /// Backup's two sides: the top is two equal halves, the drive's then the Mac's, each drawn even when it's empty, with no
    /// band around the middle.
    var twoSides = false
    /// When set, what's in a folder is drawn in this order first, then biggest first, and a folder is cut into one stretch for
    /// each run of the same order, over what it's made of: Backup's places, on both sides.
    var order: [UInt32: UInt8] = [:]
    @inline(__always) func isGhost(_ id: UInt32) -> Bool { id >= ghostBase && ghosts[id] != nil }

    /// `statRows` for a copy of a tree whose rows are already packed, which needs no more room than they have.
    init(sharingNamesWith owner: DiskTree? = nil, statRows: Int = DiskTree.capacity + 1) {
        nodes = vmAlloc(Node.self, Self.capacity)
        // The extra row is for the root when every node has distinct, nonzero statistics.
        statRowCapacity = statRows
        statTable = vmAlloc(UInt32.self, statRows * Self.statStride)
        totals = vmAlloc(UInt64.self, Self.capacity)
        totalFiles = vmAlloc(UInt32.self, Self.capacity)
        dfsIn = vmAlloc(UInt32.self, Self.capacity)
        dfsSize = vmAlloc(UInt32.self, Self.capacity)
        nameStore = owner?.nameStore ?? NameStore(capacity: Self.namesCapacity)
        names = nameStore.pointer
        aliasTotals = vmAlloc(UInt64.self, Self.capacity)
        newest = vmAlloc(UInt32.self, Self.capacity)
    }

    deinit {
        vmFree(nodes, Self.capacity)
        vmFree(statTable, statRowCapacity * Self.statStride)
        if let statIndex { vmFree(statIndex, statIndexCount) }
        vmFree(totals, Self.capacity)
        vmFree(totalFiles, Self.capacity)
        vmFree(dfsIn, Self.capacity)
        vmFree(dfsSize, Self.capacity)
        vmFree(aliasTotals, Self.capacity)
        vmFree(newest, Self.capacity)
    }

    /// A copy of where a running scan has got to. The interface only ever reads copies like this one, so everything in it
    /// (hovering, zooming, the panels) works during a scan, while the workers keep writing to the original. `upTo` is how
    /// many nodes the scan has handed out, when it's still running.
    func picture(upTo handedOut: Int? = nil) -> DiskTree {
        let copy = DiskTree(sharingNamesWith: self)
        let n = handedOut ?? count
        memcpy(copy.nodes, nodes, n * MemoryLayout<Node>.stride)
        memcpy(copy.statTable, statTable, n * Self.statStride * MemoryLayout<UInt32>.stride)
        // Workers write while this copies. A worker links a folder to what's inside it only after all of that is written,
        // but the copy may have passed one of those nodes before it was, and would then hold a folder with no name, whose
        // path is some other folder's. So every node is read once more: by now, whatever a link in the copy points at was
        // written before that link was read. The links themselves stay as first read: a newer one could point at nodes
        // this copy read too early, or doesn't have.
        for i in 0..<n {
            let linked = copy.nodes[i].firstChild
            var node = nodes[i]
            // It was read while this was being copied: the copy has it without its contents, which are still to come.
            if node.firstChild != linked { node.flags |= NodeFlag.incomplete }
            // A folder finishing during the copy can point at children past the end of it.
            node.firstChild = linked < n ? linked : 0
            if node.nextSibling >= n { node.nextSibling = 0 }
            // Until a folder is read, its file count is really how many entries it has.
            if node.flags & NodeFlag.unread != 0 { node.fileCount = 0 }
            copy.nodes[i] = node
        }
        copy.count = n
        copy.isPartial = true
        copy.scanID = scanID
        copy.displayNames = displayNames
        copy.standIn = standIn
        copy.home = home
        copy.free = free
        copy.hidden = hidden
        copy.volumeName = volumeName
        copy.volumeID = volumeID
        copy.capacityBytes = capacityBytes
        copy.freeBytes = freeBytes
        copy.rootPath = rootPath
        return copy
    }

    /// A copy of a finished tree, to change while this one goes on being read as it is. Its folders keep their numbers, so
    /// a number means the same folder in both. The tree on screen is never changed where it is: whatever reads it, on any
    /// thread, reads something that stays put, and a change is made to a copy that takes its place in one step.
    func copy() -> DiskTree {
        let n = count
        let copy = DiskTree(sharingNamesWith: self, statRows: statRowCapacity)
        copyMappedPages(from: nodes, to: copy.nodes, count: n)
        if let statIndex {
            copyMappedPages(from: statTable, to: copy.statTable, count: Int(nextStatRow) * Self.statStride)
            let index = vmAlloc(UInt32.self, statIndexCount)
            copyMappedPages(from: statIndex, to: index, count: statIndexCount)
            copy.statIndex = index
            copy.statIndexCount = statIndexCount
            copy.nextStatRow = nextStatRow
        } else {
            copyMappedPages(from: statTable, to: copy.statTable, count: n * Self.statStride)
        }
        copyMappedPages(from: totals, to: copy.totals, count: n)
        copyMappedPages(from: totalFiles, to: copy.totalFiles, count: n)
        copyMappedPages(from: dfsIn, to: copy.dfsIn, count: n)
        copyMappedPages(from: dfsSize, to: copy.dfsSize, count: n)
        copyMappedPages(from: aliasTotals, to: copy.aliasTotals, count: n)
        copyMappedPages(from: newest, to: copy.newest, count: n)
        copy.nameBytes = nameBytes
        copy.count = n
        copy.isPartial = isPartial
        copy.scanID = scanID
        copy.displayNames = displayNames
        copy.standIn = standIn
        copy.links = links
        copy.singleLinks = singleLinks
        copy.finishedAt = finishedAt
        copy.scanSeconds = scanSeconds
        copy.isWhole = isWhole
        copy.readGuarded = readGuarded
        copy.journal = journal
        copy.fullReadAt = fullReadAt
        copy.home = home
        copy.free = free
        copy.hidden = hidden
        copy.volumeName = volumeName
        copy.volumeID = volumeID
        copy.capacityBytes = capacityBytes
        copy.freeBytes = freeBytes
        copy.rootPath = rootPath
        copy.ghosts = ghosts
        copy.ghostBase = ghostBase
        copy.twoSides = twoSides
        copy.order = order
        return copy
    }

    /// This map with the files moved to a drive drawn back where they were, at their size, each from its note. A note in a
    /// folder the map doesn't have is left out. Nil when there's nothing to draw. The disk itself isn't changed, so a picture
    /// like this is for looking at only: nothing is planned, cleaned or moved from it.
    func withGhosts(_ notes: [MovedNote]) -> DiskTree? {
        var placed: [(folder: UInt32, note: MovedNote)] = []
        for note in notes {
            let folder = (note.notePath as NSString).deletingLastPathComponent
            guard let at = find(path: folder) ?? find(visible: folder), !nodes[Int(at)].has(NodeFlag.gone), nodes[Int(at)].has(NodeFlag.directory)
            else { continue }
            placed.append((at, note))
        }
        guard !placed.isEmpty, count + placed.count < Self.capacity else { return nil }
        let picture = copy()
        let first = picture.count
        if let index = picture.statIndex {
            // Each ghost reads the all-zero row: it has no files of its own on the disk.
            let grown = vmAlloc(UInt32.self, first + placed.count)
            grown.update(from: index, count: picture.statIndexCount)
            vmFree(index, picture.statIndexCount)
            picture.statIndex = grown
            picture.statIndexCount = first + placed.count
        }
        picture.ghostBase = UInt32(first)
        for (folder, note) in placed {
            let id = UInt32(picture.count)
            var node = Node()
            node.parent = folder
            node.bytes = note.size
            // An array's buffer has an address even when it's empty.
            // swift-format-ignore: NeverForceUnwrap
            node.kind = Array(note.name.utf8).withUnsafeBufferPointer { ExtensionTable.shared.kind(name: $0.baseAddress!, length: $0.count) }
            node.modTime = UInt32(clamping: Int(note.moved.timeIntervalSince1970))
            node.nextSibling = picture.nodes[Int(folder)].firstChild
            picture.nodes[Int(folder)].firstChild = id
            picture.nodes[Int(id)] = node
            picture.count += 1
            picture.totals[Int(id)] = note.size
            picture.totalFiles[Int(id)] = 0
            picture.aliasTotals[Int(id)] = 0
            picture.newest[Int(id)] = node.modTime
            picture.ghosts[id] = note
            var at = folder
            while true {
                picture.totals[Int(at)] &+= note.size
                if at == 0 { break }
                at = picture.nodes[Int(at)].parent
            }
        }
        picture.sortChildren()
        picture.numberSubtrees()
        return picture
    }

    /// Whether this size may still grow, because something inside hasn't been read yet.
    @inline(__always) func isStillGrowing(_ id: UInt32) -> Bool {
        nodes[Int(id)].flags & (NodeFlag.unread | NodeFlag.incomplete) != 0
    }

    /// A size as it should read on screen. The dots mean there's more to come.
    /// A folder's size on this disk: moved files drawn in it don't count.
    func sizeText(_ id: UInt32) -> String {
        formatBytes(bytesHere(id)) + (isStillGrowing(id) ? "…" : "")
    }

    /// What a node takes on this disk: its total, less the moved files drawn inside it. A moved file is its own size.
    func bytesHere(_ id: UInt32) -> UInt64 {
        guard ghostBase != .max, !isGhost(id) else { return totals[Int(id)] }
        let moved = movedBytes(inside: id)
        return totals[Int(id)] &- min(moved, totals[Int(id)])
    }

    /// The moved files drawn inside a node, in bytes.
    func movedBytes(inside id: UInt32) -> UInt64 {
        guard ghostBase != .max else { return 0 }
        var moved: UInt64 = 0
        for ghost in ghosts.keys where isGhost(ghost) && isInside(ghost, id) { moved &+= nodes[Int(ghost)].bytes }
        return moved
    }

    /// Takes a removed folder or file out of the sums, so the ring can update at once without a new scan.
    func remove(_ id: UInt32) {
        // Taken out twice, its bytes would be counted out twice.
        guard !nodes[Int(id)].has(NodeFlag.gone) else { return }
        isWhole = false
        let bytes = totals[Int(id)], files = totalFiles[Int(id)], aliases = aliasTotals[Int(id)]
        let parent = nodes[Int(id)].parent
        markSubtree(id, gone: true)
        var c = nodes[Int(parent)].firstChild
        if c == id {
            nodes[Int(parent)].firstChild = nodes[Int(id)].nextSibling
        } else {
            while c != 0 {
                let next = nodes[Int(c)].nextSibling
                if next == id { nodes[Int(c)].nextSibling = nodes[Int(id)].nextSibling; break }
                c = next
            }
        }
        let gone = statRow(id)
        var i = parent
        while true {
            totals[Int(i)] = totals[Int(i)] &- min(totals[Int(i)], bytes)
            totalFiles[Int(i)] = totalFiles[Int(i)] &- min(totalFiles[Int(i)], files)
            aliasTotals[Int(i)] = aliasTotals[Int(i)] &- min(aliasTotals[Int(i)], aliases)
            let s = changeableStatRow(i)
            for f in 0..<Self.statStride { s[f] = s[f] &- min(s[f], gone[f]) }
            if i == 0 { break }
            i = nodes[Int(i)].parent
        }
    }

    /// Adds bytes to a node, and to everything above it.
    func add(_ bytes: UInt64, to id: UInt32) {
        isWhole = false
        nodes[Int(id)].bytes &+= bytes
        var i = id
        while true {
            totals[Int(i)] &+= bytes
            if i == 0 { break }
            i = nodes[Int(i)].parent
        }
    }

    /// Whatever walks the whole table has to know this is no longer on the disk.
    private func markSubtree(_ id: UInt32, gone: Bool) {
        if gone { nodes[Int(id)].flags |= NodeFlag.gone } else { nodes[Int(id)].flags &= ~NodeFlag.gone }
        var c = nodes[Int(id)].firstChild
        while c != 0 {
            markSubtree(c, gone: gone)
            c = nodes[Int(c)].nextSibling
        }
    }

    /// Takes bytes out of a node's own, and out of everything above it.
    func subtract(_ bytes: UInt64, from id: UInt32) {
        isWhole = false
        let amount = min(bytes, nodes[Int(id)].bytes)
        nodes[Int(id)].bytes &-= amount
        var i = id
        while true {
            totals[Int(i)] &-= min(totals[Int(i)], amount)
            if i == 0 { break }
            i = nodes[Int(i)].parent
        }
    }

    /// Puts back something taken out with `remove`: it never stopped knowing what it held.
    func restore(_ id: UInt32) {
        // Put back twice, it would be linked in after itself, and every walk of that folder would go round for ever.
        guard nodes[Int(id)].has(NodeFlag.gone) else { return }
        isWhole = false
        markSubtree(id, gone: false)
        let parent = nodes[Int(id)].parent
        let bytes = totals[Int(id)], files = totalFiles[Int(id)], aliases = aliasTotals[Int(id)]
        var before: UInt32 = 0
        var c = nodes[Int(parent)].firstChild
        while c != 0, totals[Int(c)] >= bytes {
            before = c
            c = nodes[Int(c)].nextSibling
        }
        nodes[Int(id)].nextSibling = c
        if before == 0 { nodes[Int(parent)].firstChild = id } else { nodes[Int(before)].nextSibling = id }
        let back = statRow(id)
        var i = parent
        while true {
            totals[Int(i)] &+= bytes
            totalFiles[Int(i)] &+= files
            aliasTotals[Int(i)] &+= aliases
            let s = changeableStatRow(i)
            for f in 0..<Self.statStride { s[f] &+= back[f] }
            if i == 0 { break }
            i = nodes[Int(i)].parent
        }
    }

    /// The folders the scan started from, by their paths. They're always among the first nodes.
    var anchors: [(path: String, id: UInt32)] {
        (0..<min(count, 64)).compactMap { i in nodes[i].has(NodeFlag.anchor) ? (rawName(UInt32(i)), UInt32(i)) : nil }
    }

    /// Finds a node by its absolute path, by walking down from the scan roots.
    func find(path: String) -> UInt32? {
        var best: UInt32?
        var bestLength = 0
        for i in 0..<min(count, 64) where nodes[i].has(NodeFlag.anchor) {
            let raw = String(decoding: UnsafeBufferPointer(start: names + Int(nodes[i].nameOffset), count: Int(nodes[i].nameLength)), as: UTF8.self)
            if (path == raw || path.hasPrefix(raw + "/")) && raw.count > bestLength {
                best = UInt32(i)
                bestLength = raw.count
            }
        }
        guard var at = best else { return nil }
        for part in path.dropFirst(bestLength).split(separator: "/") {
            guard let found = child(of: at, named: String(part)) else { return nil }
            at = found
        }
        return at
    }

    /// The folder or file directly inside a folder with this name on disk, whatever name is being shown for it.
    func child(of parent: UInt32, named name: String) -> UInt32? {
        var name = name
        // The same bytes, nearly always, and comparing those makes no String for each thing in the folder.
        let exact: UInt32? = name.withUTF8 { wanted in
            var c = nodes[Int(parent)].firstChild
            while c != 0 {
                let n = nodes[Int(c)]
                if Int(n.nameLength) == wanted.count, memcmp(names + Int(n.nameOffset), wanted.baseAddress, wanted.count) == 0 { return c }
                c = n.nextSibling
            }
            return nil
        }
        if exact != nil || name.utf8.allSatisfy({ $0 < 0x80 }) { return exact }
        // An accented name can be written two ways that are the same name, and a path from another app may use the other.
        var c = nodes[Int(parent)].firstChild
        while c != 0 {
            if rawName(c) == name { return c }
            c = nodes[Int(c)].nextSibling
        }
        return nil
    }

    /// Finds a node by its path as you'd write it, whichever way this map keeps it: the startup disk's folders are under
    /// the data volume, and another disk's are where they say.
    func find(visible path: String) -> UInt32? {
        find(path: PathMath.dataVolume + path) ?? find(path: path)
    }

    // MARK: Reading

    func name(_ id: UInt32) -> String {
        if let display = displayNames[id] { return display }
        return rawName(id)
    }

    /// The name on disk, even when another one is being shown.
    func rawName(_ id: UInt32) -> String {
        if id >= ghostBase, let ghost = ghosts[id] { return ghost.name }
        let n = nodes[Int(id)]
        return String(decoding: UnsafeBufferPointer(start: names + Int(n.nameOffset), count: Int(n.nameLength)), as: UTF8.self)
    }

    /// Absolute path on disk, or nil for a piece that has none.
    func path(_ id: UInt32) -> String? {
        var parts: [String] = []
        var i = id
        while true {
            let n = nodes[Int(i)]
            if n.has(NodeFlag.synthetic) { return nil }
            let raw =
                i >= ghostBase && ghosts[i] != nil
                ? rawName(i) : String(decoding: UnsafeBufferPointer(start: names + Int(n.nameOffset), count: Int(n.nameLength)), as: UTF8.self)
            parts.append(raw)
            if n.has(NodeFlag.anchor) { break }
            i = n.parent
        }
        return parts.reversed().joined(separator: "/")
    }

    /// The path as you'd say it: `~/Downloads`, `/Library`.
    func friendlyPath(_ id: UInt32) -> String {
        guard let path = path(id) else { return name(id) }
        return Self.friendly(path)
    }

    static func friendly(_ path: String) -> String {
        var p = HiddenNames.isOn ? HiddenNames.madeUp(path: path) : path
        if let demo = Demo.home, p == demo || p.hasPrefix(demo + "/") { return "~" + p.dropFirst(demo.count) }
        let home = NSHomeDirectory()
        let dataHome = PathMath.dataVolume + home
        if PathMath.isInside(p, dataHome) {
            p = "~" + p.dropFirst(dataHome.count)
        } else if PathMath.isInside(p, home) {
            p = "~" + p.dropFirst(home.count)
        } else {
            p = PathMath.visible(p)
        }
        return p
    }

    func children(_ id: UInt32) -> [UInt32] {
        var out: [UInt32] = []
        var c = nodes[Int(id)].firstChild
        while c != 0 {
            out.append(c)
            c = nodes[Int(c)].nextSibling
        }
        return out
    }

    /// Walk only the selected branch in display order. This costs one link per descendant, no full-disk
    /// table and no recursion even in a deeply nested folder.
    func descendants(of folder: UInt32, stop: StopFlag? = nil) -> [UInt32] {
        guard Int(folder) < count else { return [] }
        var list: [UInt32] = []
        list.reserveCapacity(Int(dfsSize[Int(folder)]))
        var at = nodes[Int(folder)].firstChild
        while at != 0 {
            if list.count & 4095 == 0, stop?.isSet == true { return [] }
            list.append(at)
            let child = nodes[Int(at)].firstChild
            if child != 0 {
                at = child
                continue
            }
            while at != folder, nodes[Int(at)].nextSibling == 0 { at = nodes[Int(at)].parent }
            if at == folder { break }
            at = nodes[Int(at)].nextSibling
        }
        return list
    }

    /// Whether a file or folder sits inside something macOS shows as one thing: an app, a library, a project bundle.
    /// `isPackage` says it of one folder: by the rule book, for the scan's own speed, or by name.
    func isInsidePackage(_ node: UInt32, isPackage: (UInt32) -> Bool = { _ in false }, byName: Bool = false) -> Bool {
        var a = nodes[Int(node)].parent
        while a != 0 {
            let n = nodes[Int(a)]
            if n.has(NodeFlag.anchor) || n.has(NodeFlag.synthetic) { return false }
            if byName ? RuleBook.isPackage(name: rawName(a)) : isPackage(a) { return true }
            a = n.parent
        }
        return false
    }

    @inline(__always) func isInside(_ id: UInt32, _ ancestor: UInt32) -> Bool {
        dfsIn[Int(id)] &- dfsIn[Int(ancestor)] < dfsSize[Int(ancestor)]
    }

    func kindBytes(_ id: UInt32) -> [UInt64] {
        let s = statRow(id)
        return (0..<Kind.count).map { Self.bytes(units: s[$0]) }
    }

    func dominantKind(_ id: UInt32) -> Kind {
        let n = nodes[Int(id)]
        if !n.has(NodeFlag.directory) && !n.has(NodeFlag.synthetic) { return Kind(rawValue: n.kind) ?? .other }
        let s = statRow(id)
        var best = 0
        var bestValue: UInt32 = 0
        for k in 0..<Kind.count where s[k] > bestValue { best = k; bestValue = s[k] }
        return bestValue == 0 ? (Kind(rawValue: n.kind) ?? .other) : (Kind(rawValue: UInt8(best)) ?? .other)
    }

    func ancestors(of id: UInt32) -> [UInt32] {
        var out: [UInt32] = []
        var i = id
        while i != 0 { out.append(i); i = nodes[Int(i)].parent }
        out.append(0)
        return out.reversed()
    }

    // MARK: Summing up

    /// Sums every node into its parent. Fast enough to run many times during a scan, because parents come first.
    func sumTotals() {
        let n = count
        guard n > 0 else { return }
        for i in 0..<n { totals[i] = nodes[i].bytes }
        var i = n - 1
        while i > 0 {
            totals[Int(nodes[i].parent)] &+= totals[i]
            i -= 1
        }
    }

    /// Runs once after the scan: totals, kinds, recency, sorted children and subtree ranges. `totalsReady` when they've just
    /// been added up, so they aren't added up twice.
    func finish(totalsReady: Bool = false) {
        let n = count
        guard n > 0 else { return }
        accumulate(totalsReady: totalsReady, restoring: false)
        sortChildren()
        _ = assignSubtreePositions(validating: false)
    }

    /// Both new and restored maps need the same sums. Fold the number of descendants into the same
    /// two passes over the nodes. Restored statistics are already packed and include their children.
    @inline(__always)
    private func accumulate(totalsReady: Bool, restoring: Bool) {
        let n = count
        let stride = Self.statStride
        for i in 0..<n {
            if !totalsReady { totals[i] = nodes[i].bytes }
            dfsSize[i] = 1
            totalFiles[i] = nodes[i].fileCount
            aliasTotals[i] = nodes[i].has(NodeFlag.directory) ? nodes[i].aliasBytes : 0
            newest[i] = nodes[i].modTime
        }
        var i = n - 1
        while i > 0 {
            let p = Int(nodes[i].parent)
            if !totalsReady { totals[p] &+= totals[i] }
            dfsSize[p] &+= dfsSize[i]
            totalFiles[p] &+= totalFiles[i]
            aliasTotals[p] &+= aliasTotals[i]
            if newest[i] > newest[p] { newest[p] = newest[i] }
            if !restoring {
                if nodes[i].flags & (NodeFlag.unread | NodeFlag.incomplete) != 0 { nodes[p].flags |= NodeFlag.incomplete }
                let from = statTable + i * stride, to = statTable + p * stride
                for f in 0..<stride { to[f] &+= from[f] }
            }
            i -= 1
        }
    }

    // MARK: What a finished tree can do without

    @inline(__always) func statRow(_ id: Int) -> UnsafePointer<UInt32> {
        if let statIndex { return UnsafePointer(statTable + Int(statIndex[id] & ~Self.ownRow) * Self.statStride) }
        return UnsafePointer(statTable + id * Self.statStride)
    }

    @inline(__always) func statRow(_ id: UInt32) -> UnsafePointer<UInt32> { statRow(Int(id)) }

    /// A node's row, to write to. A row other nodes share gets a copy first.
    func changeableStatRow(_ id: UInt32) -> UnsafeMutablePointer<UInt32> {
        guard let statIndex else { return statTable + Int(id) * Self.statStride }
        let at = statIndex[Int(id)]
        if at & Self.ownRow != 0 { return statTable + Int(at & ~Self.ownRow) * Self.statStride }
        let row = nextStatRow
        nextStatRow += 1
        let target = statTable + Int(row) * Self.statStride
        target.update(from: statTable + Int(at) * Self.statStride, count: Self.statStride)
        statIndex[Int(id)] = row | Self.ownRow
        return target
    }

    /// Most folders have one of a few sets of numbers, and over half have none at all, so a finished tree keeps each
    /// different set once. Pictures of a running scan keep a row each, because the numbers still change.
    func compactStats() {
        guard statIndex == nil, count > 0 else { return }
        let packed = StatPacking.pack(statTable, nodes: count, width: Self.statStride)
        // A later edit can give every node a private row. Reserve room without touching those pages.
        let capacity = Int(packed.rowCount) + count
        let rows = vmAlloc(UInt32.self, capacity * Self.statStride)
        copyMappedPages(from: statTable, to: rows, count: Int(packed.rowCount) * Self.statStride)
        vmFree(statTable, statRowCapacity * Self.statStride)
        statTable = rows
        statIndex = packed.index
        statRowCapacity = capacity
        statIndexCount = count
        nextStatRow = packed.rowCount
    }

    /// The same few names turn up everywhere, so a finished tree keeps each one once. Pictures still on screen keep the block
    /// they were made with, which goes when they do.
    func compactNames() {
        let n = count
        var total = 0
        for i in 0..<n { total += Int(nodes[i].nameLength) }
        guard total > 0 else { return }
        let packed = NameStore(capacity: total)
        var slots = 1024
        while slots < 2 * n { slots <<= 1 }
        let seen = vmAlloc(UInt32.self, slots)
        defer { vmFree(seen, slots) }
        var used: UInt32 = 0
        for i in 0..<n {
            let length = Int(nodes[i].nameLength)
            guard length > 0 else { continue }
            let name = names + Int(nodes[i].nameOffset)
            let hash = RuleBook.hash(UnsafePointer(name), length)
            var at = Int(truncatingIfNeeded: hash ^ hash >> 32) & (slots - 1)
            var found: UInt32?
            while seen[at] != 0 {
                let other = nodes[Int(seen[at]) - 1]
                if Int(other.nameLength) == length, memcmp(packed.pointer + Int(other.nameOffset), name, length) == 0 {
                    found = other.nameOffset
                    break
                }
                at = (at + 1) & (slots - 1)
            }
            if let found {
                nodes[i].nameOffset = found
            } else {
                (packed.pointer + Int(used)).update(from: name, count: length)
                nodes[i].nameOffset = used
                used += UInt32(length)
                seen[at] = UInt32(i) + 1
            }
        }
        nameStore = packed
        names = packed.pointer
        nameBytes = Int(used)
    }

    // MARK: Saving and reading back

    /// For saving a finished tree: its different rows of numbers, and which one each node has.
    var packedStats: (rows: UnsafePointer<UInt32>, rowCount: Int, index: UnsafePointer<UInt32>)? {
        guard let statIndex else { return nil }
        return (UnsafePointer(statTable), Int(nextStatRow), UnsafePointer(statIndex))
    }

    /// For reading one back: room for its rows and its index, to be filled in, as `compactStats` would have left them.
    func roomForPackedStats(rowCount: Int, nodes n: Int) -> (rows: UnsafeMutablePointer<UInt32>, index: UnsafeMutablePointer<UInt32>) {
        vmFree(statTable, statRowCapacity * Self.statStride)
        let capacity = 2 * n + rowCount + 1
        statTable = vmAlloc(UInt32.self, capacity * Self.statStride)
        let index = vmAlloc(UInt32.self, n)
        statIndex = index
        statRowCapacity = capacity
        statIndexCount = n
        nextStatRow = UInt32(rowCount)
        return (statTable, index)
    }

    /// The names of a tree read back, already packed.
    func readNames(_ bytes: Int) -> UnsafeMutablePointer<UInt8> {
        nameBytes = bytes
        return names
    }

    /// After reading a whole map back: the sums that weren't saved, because they're quicker to add up again than to read.
    func restoreSums() -> Bool {
        guard count > 0 else { return false }
        accumulate(totalsReady: false, restoring: true)
        return assignSubtreePositions(validating: true)
    }

    private func sortChildren() {
        let n = count
        var scratch: [UInt32] = []
        scratch.reserveCapacity(4096)
        for i in 0..<n {
            var c = nodes[i].firstChild
            if c == 0 || nodes[Int(c)].nextSibling == 0 { continue }
            scratch.removeAll(keepingCapacity: true)
            while c != 0 { scratch.append(c); c = nodes[Int(c)].nextSibling }
            let t = totals
            scratch.sort { t[Int($0)] > t[Int($1)] }
            nodes[i].firstChild = scratch[0]
            for k in 0..<(scratch.count - 1) { nodes[Int(scratch[k])].nextSibling = scratch[k + 1] }
            nodes[Int(scratch[scratch.count - 1])].nextSibling = 0
        }
    }

    func numberSubtrees() {
        let n = count
        for i in 0..<n { dfsSize[i] = 1 }
        var i = n - 1
        while i > 0 {
            dfsSize[Int(nodes[i].parent)] &+= dfsSize[i]
            i -= 1
        }
        _ = assignSubtreePositions(validating: false)
    }

    /// Parents precede children. On a freshly allocated, zero-filled tree from the cache, an assigned
    /// position also marks a visited node. Check for cycles and missing children without a second walk.
    @inline(__always)
    private func assignSubtreePositions(validating: Bool) -> Bool {
        indexedLinks = nil
        dfsIn[0] = 0
        var visited = 1
        for p in 0..<count {
            var next = dfsIn[p] &+ 1
            var c = nodes[p].firstChild
            while c != 0 {
                if validating {
                    // The file reader has already checked every child and sibling index against count.
                    guard Int(c) > p, Int(nodes[Int(c)].parent) == p, dfsIn[Int(c)] == 0 else { return false }
                    visited += 1
                }
                dfsIn[Int(c)] = next
                next &+= dfsSize[Int(c)]
                c = nodes[Int(c)].nextSibling
            }
        }
        return !validating || visited == count
    }
}

/// A set of folders, asked "is this inside one of them?" many times over. A group row can hold thousands of folders and
/// the disk hundreds of thousands of links, so this is a binary search over subtree positions, not a list to walk.
struct NodeSet {
    let tree: DiskTree
    private(set) var tops: [UInt32] = []

    init(_ ids: [UInt32], in tree: DiskTree) {
        self.tree = tree
        for id in ids.sorted(by: { tree.dfsIn[Int($0)] < tree.dfsIn[Int($1)] }) {
            if let last = tops.last, tree.isInside(id, last) { continue }
            tops.append(id)
        }
    }

    @inline(__always) func contains(_ node: UInt32) -> Bool { top(containing: node) != nil }

    /// Which of the set's folders holds this node, or is it.
    @inline(__always) func top(containing node: UInt32) -> UInt32? {
        let position = tree.dfsIn[Int(node)]
        var low = 0, high = tops.count
        while low < high {
            let mid = (low + high) / 2
            if tree.dfsIn[Int(tops[mid])] <= position { low = mid + 1 } else { high = mid }
        }
        return low > 0 && tree.isInside(node, tops[low - 1]) ? tops[low - 1] : nil
    }
}

extension NodeSet {
    /// Whether any folder in the set sits inside this node.
    func hasAny(inside node: UInt32) -> Bool {
        let start = tree.dfsIn[Int(node)], size = tree.dfsSize[Int(node)]
        var low = 0, high = tops.count
        while low < high {
            let middle = (low + high) / 2
            if tree.dfsIn[Int(tops[middle])] <= start { low = middle + 1 } else { high = middle }
        }
        guard low < tops.count else { return false }
        return tree.dfsIn[Int(tops[low])] &- start < size
    }
}

/// One path of a file that has several, or one of a set of APFS clones.
struct LinkRecord {
    var key: UInt64
    var bytes: UInt64
    var dir: UInt32
    var file: UInt32  // its own node if it was big enough to get one, otherwise 0
    var when: UInt32
    var kind: UInt8
    var counted: Bool
    /// A hard link's number of paths, everywhere, as the disk said when this one was read.
    var paths: UInt16 = 0

    /// A clone's key is its clone ID with the top bit set. Any other key is a hard link's file ID.
    var isClone: Bool { key >> 63 != 0 }
}
