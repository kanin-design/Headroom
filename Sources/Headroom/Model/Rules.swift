import Foundation

/// What removing something costs you. This is how Free Up sorts everything.
enum Tier: UInt8, Comparable {
    case none = 0
    case noLoss  // a restart, an update or emptying the Trash brings it back
    case rebuilds  // caches and build output: the tool makes it again when it needs to
    case redownload  // models, games, simulators: it comes back, but you wait for it
    case yourCall  // yours to judge: installers, backups, old big files
    case handsOff  // shown and explained, never offered for removal

    static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .none: ""
        case .noLoss: UIText.Catalog.Safety.noLoss
        case .rebuilds: UIText.Catalog.Safety.rebuildsItself
        case .redownload: UIText.Catalog.Safety.reDownloadable
        case .yourCall: UIText.Catalog.Safety.reviewFirst
        case .handsOff: UIText.Catalog.Safety.managedByMacOS
        }
    }

    var promise: String {
        switch self {
        case .none: ""
        case .noLoss: UIText.Catalog.Safety.nothingIsLost
        case .rebuilds: UIText.Catalog.Safety.madeAgainWhenNeeded
        case .redownload: UIText.Catalog.Safety.comesBackButYouWait
        case .yourCall: UIText.Catalog.Safety.onlyYouKnowIfThese
        case .handsOff: UIText.Catalog.Safety.macOSLooksAfterThis
        }
    }
}

/// The box something is listed under in Free Up: what a person would call that kind of thing. One list, so a new kind of
/// thing is a new rule or a new finder that names its box, and nothing else has to know.
enum BoxKind: String, CaseIterable {
    /// The Trash has nothing to open, so it's one row with a tick of its own.
    case trash
    case caches, junk, developer, models, games, apps, removedApps, backups, installers, screenshots, leftovers, largest
    case other
}

/// Rules whose things are versions of the same tools. Two or more of them in Free Up are one row until you look inside.
enum RuleFamily: Equatable {
    case androidTools

    var title: String { UIText.Catalog.Folders.androidTools }
    var detail: String { UIText.Catalog.Folders.androidSDKToolsAndEmulator }
    func subtitle(_ count: Int) -> String { UIText.Catalog.Folders.sdkVersions(count) }
    var id: String { "group:android" }
}

struct Rule {
    var title: String
    var detail: String
    var tier: Tier
    var kind: Kind? = nil
    /// A command that does this better than moving files to the Trash.
    var command: String? = nil
    /// Moving the folder would break something, so its own command is the only way.
    var commandOnly = false
    /// List every match as one row ("node_modules in 14 projects") instead of one row each.
    var groups = false
    /// The folder's own name is a bundle ID: the row is named after the app, and warns while it's running.
    var namedByBundleID = false
    /// A restart clears it. It's never moved to the Trash by hand.
    var restartClears = false
    /// macOS or a running system owns it, so it's never offered for the Trash.
    var notTrashable = false
    /// The app that owns this, when it isn't in the folder's own name. It's named if it's running.
    var appBundleID: String? = nil
    /// The folder's own name says what this is ("Stray"), and the rule's title says what kind of thing that is.
    var usesFolderName = false
    /// A file that must be inside for this to be what its name suggests. "venv" is also a folder inside Python itself.
    var marker: String? = nil
    /// What it's rebuilt from: any of these next to it, with `*` for any ending. Without one, nothing says what to put back.
    var recipe: [String]? = nil
    /// For a folder of many tools' caches: the ones known to come back with no help. Anything else may be more than a cache.
    var knownNames: Set<String>? = nil
    /// Never one suggestion as a whole, because it holds more than its name says: the things in it are suggested one by one.
    var thingByThing = false
    /// Can come back, but nothing proves it, so the slider leaves it to you.
    var askFirst = false
    /// Where it's listed in Free Up.
    var box: BoxKind = .other
    /// Versions of the same tools: see `RuleFamily`.
    var family: RuleFamily? = nil
}

/// A fixed set of names the scanner can ask about from any thread, with no String and no reference counting.
private struct NameTable {
    private static let slots = 128
    private let keys: UnsafeMutablePointer<UInt64>

    init(_ names: [String]) {
        keys = .allocate(capacity: Self.slots)
        keys.initialize(repeating: 0, count: Self.slots)
        for name in names {
            let h = RuleBook.hash(name)
            var slot = Int(truncatingIfNeeded: h >> 7) & (Self.slots - 1)
            while keys[slot] != 0 { slot = (slot + 1) & (Self.slots - 1) }
            keys[slot] = h
        }
    }

    @inline(__always) func contains(_ p: UnsafePointer<UInt8>, _ n: Int) -> Bool {
        let h = RuleBook.hash(p, n)
        var slot = Int(truncatingIfNeeded: h >> 7) & (Self.slots - 1)
        while keys[slot] != 0 {
            if keys[slot] == h { return true }
            slot = (slot + 1) & (Self.slots - 1)
        }
        return false
    }
}

/// Everything Headroom knows about particular folders, and the tables the scanner uses to look that up quickly.
final class RuleBook: @unchecked Sendable {
    static let swap = Rule(
        title: UIText.RingNames.memorySwap, detail: UIText.Catalog.Folders.memorySwapDetail,
        tier: .noLoss, kind: .system, restartClears: true, notTrashable: true)
    static let updates = Rule(
        title: UIText.RingNames.startupAndUpdates,
        detail: UIText.Catalog.Folders.startupAndUpdatesDetail,
        tier: .noLoss, kind: .system, notTrashable: true)
    static let macOS = Rule(
        title: UIText.RingNames.macOS, detail: UIText.Catalog.Folders.macOSDetail,
        tier: .handsOff, kind: .system, notTrashable: true)
    static let recovery = Rule(
        title: UIText.RingNames.recovery, detail: UIText.Catalog.Folders.recoveryDetail,
        tier: .handsOff, kind: .system, notTrashable: true)
    private static let hiddenData = Rule(
        title: UIText.RingNames.hidden, detail: UIText.Catalog.Folders.hiddenDetail,
        tier: .handsOff, kind: .system, notTrashable: true)

    private(set) var rules: [Rule] = [Rule(title: "", detail: "", tier: .none)]
    /// Rule IDs up to this one only set a colour.
    private(set) var neutralLimit: UInt16 = 0
    private var forcedKinds: UnsafeMutablePointer<UInt8>
    private var ruleIDs: [String: UInt16] = [:]

    // Path rules: a small table of (state, folder name hash) → next state, plus a wildcard per state.
    private var transitionKeys: UnsafeMutablePointer<UInt64>
    private var transitionValues: UnsafeMutablePointer<UInt8>
    private var wildcard: UnsafeMutablePointer<UInt8>
    private var stateRule: UnsafeMutablePointer<UInt16>
    private static let transitionSlots = 4096
    private static let maxStates = 256
    /// Room for this many rules. A test checks they fit.
    static let ruleSlots = 512

    // Rules that apply anywhere a folder has this name.
    private var nameKeys: UnsafeMutablePointer<UInt64>
    private var nameRules: UnsafeMutablePointer<UInt16>
    private static let nameSlots = 512

    private var stateCount = 1

    /// Folder extensions that make a folder one thing to the Finder. What's inside isn't yours to pick apart. The one list
    /// of them: the scan asks it of a name's bytes, everything else of a name.
    private static let packageEndings = [
        "app", "appex", "bundle", "framework", "kext", "xcframework", "plugin", "pkg",
        "photoslibrary", "aplibrary", "fcpbundle", "imovielibrary", "tvlibrary", "musiclibrary",
        "logicx", "band", "xcarchive", "sparsebundle", "backupbundle", "dtbase2", "lrlibrary", "rtfd",
        "vmwarevm", "pvm", "utm",
    ]
    private static let packageSet = Set(packageEndings)
    private let packages = NameTable(RuleBook.packageEndings)

    /// Whether a folder with this name is a package.
    static func isPackage(name: String) -> Bool { packageSet.contains((name as NSString).pathExtension.lowercased()) }
    // Folders that are nearly all tiny files: about half the reading on a typical disk, for under a tenth of the bytes.
    private let slowFolders = NameTable([
        "node_modules", ".venv", "venv", "__pycache__", "site-packages", ".git", "Pods", ".build",
        "DerivedData", ".gradle", ".cargo", ".npm", ".pnpm", "Caches", ".cache",
    ])

    private(set) var swapRule: UInt16 = 0
    private(set) var updatesRule: UInt16 = 0
    private(set) var macOSRule: UInt16 = 0
    private(set) var recoveryRule: UInt16 = 0
    private(set) var hiddenRule: UInt16 = 0

    init(homePath: String) {
        transitionKeys = .allocate(capacity: Self.transitionSlots)
        transitionValues = .allocate(capacity: Self.transitionSlots)
        wildcard = .allocate(capacity: Self.maxStates)
        stateRule = .allocate(capacity: Self.maxStates)
        nameKeys = .allocate(capacity: Self.nameSlots)
        nameRules = .allocate(capacity: Self.nameSlots)
        forcedKinds = .allocate(capacity: Self.ruleSlots)
        forcedKinds.initialize(repeating: 255, count: Self.ruleSlots)
        transitionKeys.initialize(repeating: 0, count: Self.transitionSlots)
        transitionValues.initialize(repeating: 0, count: Self.transitionSlots)
        wildcard.initialize(repeating: 0, count: Self.maxStates)
        stateRule.initialize(repeating: 0, count: Self.maxStates)
        nameKeys.initialize(repeating: 0, count: Self.nameSlots)
        nameRules.initialize(repeating: 0, count: Self.nameSlots)

        for (pattern, rule) in Self.neutralRules { insert(pattern.split(separator: "/").map(String.init), rule: add(rule)) }
        neutralLimit = UInt16(rules.count - 1)

        swapRule = add(Self.swap)
        updatesRule = add(Self.updates)
        macOSRule = add(Self.macOS)
        recoveryRule = add(Self.recovery)
        hiddenRule = add(Self.hiddenData)

        let home = homePath.split(separator: "/").map(String.init)
        for (pattern, rule) in Self.pathRules {
            var parts = pattern.split(separator: "/").map(String.init)
            if parts.first == "~" { parts.replaceSubrange(0...0, with: home) }
            insert(parts, rule: add(rule))
        }
        for (name, rule) in Self.nameRuleList {
            insertName(name, rule: add(rule))
        }
        fingerprint = Self.fingerprint(of: rules, states: stateCount, neutral: neutralLimit)
    }

    /// What the numbers in a saved map mean: these rules in this order, the path table they fill, and how a node is laid
    /// out. A map saved under another fingerprint isn't shown, because its numbers would name the wrong rules, or ones past
    /// the last.
    private(set) var fingerprint: UInt64 = 0

    private static func fingerprint(of rules: [Rule], states: Int, neutral: UInt16) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        func mix(_ text: String) {
            for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3 }
            hash = (hash ^ 0xFF) &* 0x0000_0100_0000_01B3
        }
        for rule in rules { mix(rule.title); mix(rule.detail); mix("\(rule.tier) \(rule.kind?.rawValue ?? 255)") }
        mix("\(states) \(neutral) \(Kind.count) \(MemoryLayout<Node>.stride) \(DiskTree.statStride)")
        return hash
    }

    deinit {
        transitionKeys.deallocate(); transitionValues.deallocate(); wildcard.deallocate(); stateRule.deallocate()
        nameKeys.deallocate(); nameRules.deallocate(); forcedKinds.deallocate()
    }

    /// The kind every file under this rule counts as, read without touching any reference counts.
    @inline(__always) func forcedKind(_ id: UInt16) -> UInt8? {
        guard Int(id) < Self.ruleSlots else { return nil }
        let k = forcedKinds[Int(id)]
        return k == 255 ? nil : k
    }

    /// A number past the last rule, which only a damaged saved map could hold, counts as no rule.
    func rule(_ id: UInt16) -> Rule { Int(id) < rules.count ? rules[Int(id)] : rules[0] }

    /// The first rule with this title.
    func ruleID(titled title: String) -> UInt16? {
        rules.firstIndex { $0.title == title }.map(UInt16.init)
    }

    /// The rule that applies anywhere a folder has this name.
    func ruleID(forName name: String) -> UInt16 {
        let bytes = Array(name.utf8)
        // An array's buffer has an address even when it's empty.
        // swift-format-ignore: NeverForceUnwrap
        return bytes.withUnsafeBufferPointer { ruleForName($0.baseAddress!, $0.count) }
    }

    private func add(_ rule: Rule) -> UInt16 {
        // The same words can name two rules: Xcode's own build folder, and one in a project, which is grouped with the others.
        let key = rule.title + "\u{1}" + rule.detail + "\u{1}\(rule.groups)\u{1}\(rule.box.rawValue)"
        if let id = ruleIDs[key] { return id }
        rules.append(rule)
        let id = UInt16(rules.count - 1)
        ruleIDs[key] = id
        if let kind = rule.kind, Int(id) < Self.ruleSlots { forcedKinds[Int(id)] = kind.rawValue }
        return id
    }

    private func insert(_ parts: [String], rule: UInt16) {
        var state = 0
        for part in parts {
            if part == "*" {
                if wildcard[state] == 0 { wildcard[state] = newState() }
                state = Int(wildcard[state])
            } else {
                let key = Self.key(state: state, hash: Self.hash(part))
                var slot = Int(truncatingIfNeeded: key &* 0x9E37_79B9_7F4A_7C15 >> 40) & (Self.transitionSlots - 1)
                var found = false
                while transitionKeys[slot] != 0 {
                    if transitionKeys[slot] == key { state = Int(transitionValues[slot]); found = true; break }
                    slot = (slot + 1) & (Self.transitionSlots - 1)
                }
                if !found {
                    let next = newState()
                    transitionKeys[slot] = key
                    transitionValues[slot] = next
                    state = Int(next)
                }
            }
        }
        stateRule[state] = rule
    }

    private func newState() -> UInt8 {
        precondition(stateCount < Self.maxStates - 1)
        stateCount += 1
        return UInt8(stateCount - 1)
    }

    private func insertName(_ name: String, rule: UInt16) {
        let h = Self.hash(name)
        var slot = Int(truncatingIfNeeded: h >> 7) & (Self.nameSlots - 1)
        while nameKeys[slot] != 0 { slot = (slot + 1) & (Self.nameSlots - 1) }
        nameKeys[slot] = h
        nameRules[slot] = rule
    }

    private static func key(state: Int, hash: UInt64) -> UInt64 { (hash << 8 | UInt64(state)) | 1 << 63 }

    static func hash(_ s: String) -> UInt64 {
        let bytes = Array(s.utf8)
        // swift-format-ignore: NeverForceUnwrap
        return bytes.withUnsafeBufferPointer { $0.isEmpty ? 1 : hash($0.baseAddress!, $0.count) }
    }

    @inline(__always) static func hash(_ p: UnsafePointer<UInt8>, _ n: Int) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for i in 0..<n { h = (h ^ UInt64(p[i])) &* 0x0000_0100_0000_01B3 }
        return h | 1
    }

    /// `hash` of a path, worked out a name at a time: the folder's part once, then each thing in it from there, with no
    /// path written out. `PathHash("a/b").adding("c").key` is `hash("a/b/c")`, and `PathHash("").adding("c").key` is
    /// `hash("c")`. An accented letter counts the same whether a disk keeps it as one character or as a letter and its
    /// accent: APFS gives back what it was given, exFAT and Mac OS Extended take letters apart.
    struct PathHash {
        private var h: UInt64 = 0xCBF2_9CE4_8422_2325
        private var isEmpty = true

        init(_ path: String) { add(path) }

        private mutating func add(_ text: String) {
            guard !text.utf8.isEmpty else { return }
            var next = h, isPlain = true
            for byte in text.utf8 {
                isPlain = isPlain && byte < 0x80
                next = (next ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
            }
            if !isPlain {
                next = h
                for byte in text.precomposedStringWithCanonicalMapping.utf8 { next = (next ^ UInt64(byte)) &* 0x0000_0100_0000_01B3 }
            }
            h = next
            isEmpty = false
        }

        /// With one more name after a slash, or the name alone when there's no path yet.
        func adding(_ name: String) -> PathHash {
            var next = self
            if !isEmpty { next.h = (next.h ^ 0x2F) &* 0x0000_0100_0000_01B3 }
            next.add(name)
            return next
        }

        var key: UInt64 { isEmpty ? 1 : h | 1 }
    }

    /// Follows the path table one folder down. Returns the next state and the rule found there, if any.
    /// State 0 is both the top and "no match", so only a step that says it's from the very top of the scan may leave it.
    @inline(__always) func step(state: UInt8, name: UnsafePointer<UInt8>, length: Int, fromRoot: Bool = false) -> (state: UInt8, rule: UInt16) {
        if state == 0 && !fromRoot { return (0, 0) }
        let key = Self.key(state: Int(state), hash: Self.hash(name, length))
        var slot = Int(truncatingIfNeeded: key &* 0x9E37_79B9_7F4A_7C15 >> 40) & (Self.transitionSlots - 1)
        while transitionKeys[slot] != 0 {
            if transitionKeys[slot] == key {
                let next = transitionValues[slot]
                return (next, stateRule[Int(next)])
            }
            slot = (slot + 1) & (Self.transitionSlots - 1)
        }
        let wild = wildcard[Int(state)]
        return wild == 0 ? (0, 0) : (wild, stateRule[Int(wild)])
    }

    func stepFromRoot(_ name: String) -> (state: UInt8, rule: UInt16) {
        let bytes = Array(name.utf8)
        // An array's buffer has an address even when it's empty.
        // swift-format-ignore: NeverForceUnwrap
        return bytes.withUnsafeBufferPointer { step(state: 0, name: $0.baseAddress!, length: $0.count, fromRoot: true) }
    }

    @inline(__always) func ruleForName(_ p: UnsafePointer<UInt8>, _ n: Int) -> UInt16 {
        if n < 3 || n > 24 { return 0 }
        let h = Self.hash(p, n)
        var slot = Int(truncatingIfNeeded: h >> 7) & (Self.nameSlots - 1)
        while nameKeys[slot] != 0 {
            if nameKeys[slot] == h { return nameRules[slot] }
            slot = (slot + 1) & (Self.nameSlots - 1)
        }
        return 0
    }

    /// Whether this folder name makes it a package, such as an app or a Photos library.
    @inline(__always) func isPackage(_ name: UnsafePointer<UInt8>, _ length: Int) -> Bool {
        var i = length - 1
        let stop = max(0, length - 16)
        while i > stop {
            if name[i] == 0x2E { return packages.contains(name + i + 1, length - i - 1) }
            i -= 1
        }
        return false
    }

    @inline(__always) func isSlowFolder(_ name: UnsafePointer<UInt8>, _ length: Int) -> Bool {
        length <= 16 && slowFolders.contains(name, length)
    }

    // MARK: What Headroom knows

    private static func cache(_ title: String, _ detail: String, command: String? = nil) -> Rule {
        Rule(title: title, detail: detail, tier: .rebuilds, kind: .cache, command: command, box: .developer)
    }
    private static func build(_ title: String, _ detail: String, command: String? = nil) -> Rule {
        Rule(title: title, detail: detail, tier: .rebuilds, kind: .cache, command: command, groups: true, box: .developer)
    }
    private static func only(_ rule: Rule) -> Rule {
        var copy = rule
        copy.commandOnly = true
        return copy
    }
    private static func marked(_ rule: Rule, _ marker: String) -> Rule {
        var copy = rule
        copy.marker = marker
        return copy
    }
    /// A model cache also holds your login, so it's only ever suggested model by model.
    private static var huggingFace: Rule {
        var rule = model(UIText.Catalog.Folders.huggingFaceModels, UIText.Catalog.Folders.huggingFaceModelsDetail)
        rule.thingByThing = true
        return rule
    }
    private static func rebuilt(from recipe: [String], _ rule: Rule) -> Rule {
        var copy = rule
        copy.recipe = recipe
        return copy
    }
    private static let pythonRecipes = [
        "requirements*", "pyproject.toml", "setup.py", "setup.cfg", "Pipfile", "uv.lock", "poetry.lock", "environment.yml", "environment.yaml",
    ]
    /// In `~/.cache`, these are known to come back by themselves, with nothing lost.
    private static let knownToolCaches: Set<String> = [
        "pip", "pipx", "pypoetry", "pre-commit", "ruff", "mypy", "black", "pylint", "bazel", "ccache", "sccache", "clang", "clangd", "go-build",
        "golangci-lint", "yarn", "pnpm", "npm", "node-gyp", "electron", "electron-builder", "puppeteer", "playwright", "ms-playwright", "selenium",
        "matplotlib", "fontconfig", "thumbnails", "mesa_shader_cache", "Homebrew", "gstreamer-1.0", "typescript", "starship", "gh", "yt-dlp",
        "cycles",
    ]
    private static func model(_ title: String, _ detail: String) -> Rule {
        Rule(title: title, detail: detail, tier: .redownload, kind: .model, box: .models)
    }
    private static func owned(_ rule: Rule, _ bundleID: String) -> Rule {
        var copy = rule
        copy.appBundleID = bundleID
        // An app's own cache, not a developer tool's.
        copy.box = .caches
        return copy
    }
    private static func named(_ rule: Rule) -> Rule {
        var copy = rule
        copy.usesFolderName = true
        return copy
    }

    /// Whole areas with one colour. They say nothing about removing anything.
    private static let neutralRules: [(String, Rule)] = [
        ("Applications", Rule(title: UIText.RingNames.apps, detail: UIText.Catalog.Folders.appsDetail, tier: .none, kind: .app)),
        (
            "Library",
            Rule(title: UIText.Catalog.Folders.systemLibrary, detail: UIText.Catalog.Folders.systemLibraryDetail, tier: .none, kind: .system)
        ),
        ("System", Rule(title: UIText.Catalog.Folders.system, detail: UIText.Catalog.Folders.systemDetail, tier: .none, kind: .system)),
        ("private", Rule(title: UIText.Catalog.Folders.systemData, detail: UIText.Catalog.Folders.systemDataDetail, tier: .none, kind: .system)),
        ("usr", Rule(title: UIText.Catalog.Folders.systemTools, detail: UIText.Catalog.Folders.systemToolsDetail, tier: .none, kind: .code)),
        ("opt", Rule(title: UIText.Catalog.Folders.installedTools, detail: UIText.Catalog.Folders.installedToolsDetail, tier: .none, kind: .code)),
    ]

    /// `~` is your home folder, and `*` is any one folder. The most specific match wins, because it's reached later.
    private static let pathRules: [(String, Rule)] = [
        (
            "~/.Trash",
            Rule(title: UIText.Catalog.Folders.trash, detail: UIText.Catalog.Folders.trashDetail, tier: .noLoss, notTrashable: true, box: .trash)
        ),

        (
            "private/tmp",
            Rule(
                title: UIText.Catalog.Folders.temporaryFiles, detail: UIText.Catalog.Folders.temporaryFilesDetail, tier: .noLoss, kind: .cache,
                restartClears: true, notTrashable: true)
        ),
        (
            "private/var/folders/*/*/X/com.google.Chrome.code_sign_clone",
            Rule(
                title: UIText.Catalog.Folders.chromeSigningCopies,
                detail: UIText.Catalog.Folders.chromeSigningCopiesDetail, tier: .noLoss,
                kind: .cache, restartClears: true, notTrashable: true)
        ),
        (
            "System/Library/AssetsV2",
            Rule(
                title: UIText.Catalog.Folders.systemDownloads,
                detail: UIText.Catalog.Folders.systemDownloadsDetail, tier: .handsOff,
                kind: .system, notTrashable: true)
        ),
        (
            "Library/Caches/*",
            Rule(
                title: UIText.Catalog.Folders.systemCache, detail: UIText.Catalog.Folders.systemCacheDetail, tier: .rebuilds, kind: .cache,
                box: .caches)
        ),

        (
            "~/Library/Caches/*",
            Rule(
                title: UIText.Catalog.Folders.appCache, detail: UIText.Catalog.Folders.appCacheDetail, tier: .rebuilds,
                kind: .cache, namedByBundleID: true, box: .caches)
        ),
        (
            "~/Library/Logs",
            Rule(title: UIText.Catalog.Folders.logs, detail: UIText.Catalog.Folders.logsDetail, tier: .rebuilds, kind: .cache, box: .junk)
        ),
        (
            "~/Library/Caches/Homebrew",
            cache(UIText.Catalog.Folders.homebrewDownloads, UIText.Catalog.Folders.homebrewDownloadsDetail, command: "brew cleanup -s")
        ),
        ("~/Library/Caches/pip", cache(UIText.Catalog.Folders.pipDownloads, UIText.Catalog.Folders.pipDownloadsDetail, command: "pip cache purge")),
        (
            "~/Library/Caches/Google",
            Rule(
                title: UIText.Catalog.Folders.chromeCache, detail: UIText.Catalog.Folders.chromeCacheDetail,
                tier: .rebuilds, kind: .cache, appBundleID: "com.google.Chrome", box: .caches)
        ),
        (
            "~/Library/Caches/ms-playwright",
            cache(
                UIText.Catalog.Folders.playwrightBrowsers, UIText.Catalog.Folders.playwrightBrowsersDetail, command: "npx playwright uninstall --all")
        ),
        (
            "~/.cache/*",
            {
                var rule = named(cache(UIText.Catalog.Folders.toolCache, UIText.Catalog.Folders.toolCacheDetail));
                rule.knownNames = knownToolCaches; return rule
            }()
        ),
        ("~/.cache/uv", only(cache(UIText.Catalog.Folders.uvCache, UIText.Catalog.Folders.uvCacheDetail, command: "uv cache prune"))),
        ("~/.cache/huggingface", huggingFace),
        ("~/.npm/_cacache", cache(UIText.Catalog.Folders.npmCache, UIText.Catalog.Folders.npmCacheDetail, command: "npm cache clean --force")),
        ("~/.npm/_npx", cache(UIText.Catalog.Folders.npxCache, UIText.Catalog.Folders.npxCacheDetail)),
        ("~/.gradle/caches", cache(UIText.Catalog.Folders.gradleCache, UIText.Catalog.Folders.gradleCacheDetail)),
        ("~/.gradle/wrapper/dists", cache(UIText.Catalog.Folders.gradleVersions, UIText.Catalog.Folders.gradleVersionsDetail)),
        ("~/.cargo/registry", cache(UIText.Catalog.Folders.cargoPackages, UIText.Catalog.Folders.cargoPackagesDetail)),
        ("~/go/pkg/mod", only(cache(UIText.Catalog.Folders.goModules, UIText.Catalog.Folders.goModulesDetail, command: "go clean -modcache"))),
        ("~/Library/pnpm/store", only(cache(UIText.Catalog.Folders.pnpmStore, UIText.Catalog.Folders.pnpmStoreDetail, command: "pnpm store prune"))),
        ("~/.pnpm-store", only(cache(UIText.Catalog.Folders.pnpmStore, UIText.Catalog.Folders.pnpmStoreDetail, command: "pnpm store prune"))),
        ("~/.bun/install/cache", cache(UIText.Catalog.Folders.bunCache, UIText.Catalog.Folders.bunCacheDetail, command: "bun pm cache rm")),
        ("~/Library/Developer/Xcode/DerivedData", cache(UIText.Catalog.Folders.xcodeBuildOutput, UIText.Catalog.Folders.xcodeBuildOutputDetail)),
        ("~/Library/Developer/CoreSimulator/Caches", cache(UIText.Catalog.Folders.simulatorCaches, UIText.Catalog.Folders.simulatorCachesDetail)),
        (
            "~/Library/Application Support/Claude/Cache",
            owned(cache(UIText.Catalog.Folders.claudeAppCache, UIText.Catalog.Folders.claudeAppCacheDetail), "com.anthropic.claudefordesktop")
        ),
        (
            "~/Library/Application Support/Claude/Code Cache",
            owned(cache(UIText.Catalog.Folders.claudeAppCodeCache, UIText.Catalog.Folders.claudeAppCodeCacheDetail), "com.anthropic.claudefordesktop")
        ),
        (
            "~/Library/Application Support/Code/Cache",
            owned(cache(UIText.Catalog.Folders.vsCodeCache, UIText.Catalog.Folders.vsCodeCacheDetail), "com.microsoft.VSCode")
        ),
        (
            "~/Library/Application Support/Code/CachedData",
            owned(cache(UIText.Catalog.Folders.vsCodeCompiledCache, UIText.Catalog.Folders.vsCodeCompiledCacheDetail), "com.microsoft.VSCode")
        ),

        (
            "~/Library/Developer/Xcode/iOS DeviceSupport",
            Rule(
                title: UIText.Catalog.Folders.iPhoneDebugSymbols,
                detail: UIText.Catalog.Folders.iPhoneDebugSymbolsDetail, tier: .redownload,
                kind: .cache, box: .developer)
        ),
        (
            "~/Library/Developer/CoreSimulator/Devices",
            Rule(
                title: UIText.Catalog.Folders.simulatorDevices, detail: UIText.Catalog.Folders.simulatorDevicesDetail, tier: .redownload,
                kind: .app, command: "xcrun simctl delete unavailable", commandOnly: true, box: .developer)
        ),
        (
            "~/Library/Application Support/Steam/steamapps/common/*",
            named(
                Rule(
                    title: UIText.Catalog.Folders.steamGame, detail: UIText.Catalog.Folders.steamGameDetail,
                    tier: .redownload, kind: .app, box: .games))
        ),
        ("~/.ollama/models", model(UIText.Catalog.Folders.ollamaModels, UIText.Catalog.Folders.ollamaModelsDetail)),
        ("~/.lmstudio/models", model(UIText.Catalog.Folders.lmStudioModels, UIText.Catalog.Folders.lmStudioModelsDetail)),
        (
            "~/LLM/*",
            {
                var rule = named(model(UIText.Catalog.Folders.localAIModels, UIText.Catalog.Folders.localAIModelsDetail));
                rule.askFirst = true; return rule
            }()
        ),
        ("~/LLM/huggingface", huggingFace),
        (
            "~/Library/Android/sdk/system-images",
            Rule(
                title: UIText.Catalog.Folders.androidSystemImages, detail: UIText.Catalog.Folders.androidSystemImagesDetail, tier: .redownload,
                kind: .app, box: .developer, family: .androidTools)
        ),
        (
            "~/Library/Android/sdk/ndk/*",
            named(
                Rule(
                    title: UIText.Catalog.Folders.androidNDK, detail: UIText.Catalog.Folders.androidNDKDetail,
                    tier: .redownload, kind: .app, box: .developer, family: .androidTools))
        ),
        (
            "~/.rustup/toolchains",
            Rule(
                title: UIText.Catalog.Folders.rustToolchains, detail: UIText.Catalog.Folders.rustToolchainsDetail, tier: .redownload, kind: .app,
                box: .developer)
        ),
        (
            "~/Library/Application Support/com.apple.wallpaper",
            Rule(
                title: UIText.Catalog.Folders.aerialWallpapers, detail: UIText.Catalog.Folders.aerialWallpapersDetail, tier: .redownload,
                kind: .video, notTrashable: true)
        ),

        (
            "~/.android/avd/*",
            named(
                Rule(
                    title: UIText.Catalog.Folders.androidEmulator, detail: UIText.Catalog.Folders.androidEmulatorDetail, tier: .yourCall,
                    kind: .app, box: .developer))
        ),
        (
            "~/Library/Developer/Xcode/Archives",
            Rule(
                title: UIText.Catalog.Folders.xcodeArchives, detail: UIText.Catalog.Folders.xcodeArchivesDetail, tier: .yourCall, kind: .app,
                box: .developer)
        ),
        (
            "~/Library/Application Support/MobileSync/Backup",
            Rule(
                title: UIText.Catalog.Folders.iPhoneBackups, detail: UIText.Catalog.Folders.iPhoneBackupsDetail,
                tier: .yourCall, kind: .archive, box: .backups)
        ),
        (
            "~/Library/Containers/com.docker.docker",
            Rule(
                title: UIText.Catalog.Folders.docker, detail: UIText.Catalog.Folders.dockerDetail,
                tier: .yourCall, kind: .app, command: "docker system prune", commandOnly: true, notTrashable: true, box: .developer)
        ),
    ]

    private static let nameRuleList: [(String, Rule)] = [
        (
            "node_modules",
            rebuilt(from: ["package.json"], build(UIText.Catalog.Folders.nodeModules, UIText.Catalog.Folders.nodeModulesDetail))
        ),
        (
            ".venv",
            rebuilt(
                from: pythonRecipes,
                marked(build(UIText.Catalog.Folders.pythonEnvironments, UIText.Catalog.Folders.pythonEnvironmentsDetail), "pyvenv.cfg"))
        ),
        (
            "venv",
            rebuilt(
                from: pythonRecipes,
                marked(build(UIText.Catalog.Folders.pythonEnvironments, UIText.Catalog.Folders.pythonEnvironmentsDetail), "pyvenv.cfg"))
        ),
        ("__pycache__", build(UIText.Catalog.Folders.pythonBytecode, UIText.Catalog.Folders.pythonBytecodeDetail)),
        (".pytest_cache", build(UIText.Catalog.Folders.pythonToolCaches, UIText.Catalog.Folders.pythonToolCachesDetail)),
        (".mypy_cache", build(UIText.Catalog.Folders.pythonToolCaches, UIText.Catalog.Folders.pythonToolCachesDetail)),
        (".ruff_cache", build(UIText.Catalog.Folders.pythonToolCaches, UIText.Catalog.Folders.pythonToolCachesDetail)),
        (".build", rebuilt(from: ["Package.swift"], build(UIText.Catalog.Folders.swiftBuildOutput, UIText.Catalog.Folders.swiftBuildOutputDetail))),
        ("DerivedData", build(UIText.Catalog.Folders.xcodeBuildOutput, UIText.Catalog.Folders.xcodeBuildOutputDetail)),
        (".gradle", build(UIText.Catalog.Folders.gradleProjectCaches, UIText.Catalog.Folders.gradleProjectCachesDetail)),
        (
            "Pods",
            rebuilt(
                from: ["Podfile"],
                marked(build(UIText.Catalog.Folders.cocoaPodsPackages, UIText.Catalog.Folders.cocoaPodsPackagesDetail), "Manifest.lock"))
        ),
        (".next", rebuilt(from: ["package.json"], build(UIText.Catalog.Folders.webBuildOutput, UIText.Catalog.Folders.webBuildOutputDetail))),
        (".nuxt", rebuilt(from: ["package.json"], build(UIText.Catalog.Folders.webBuildOutput, UIText.Catalog.Folders.webBuildOutputDetail))),
        (".turbo", rebuilt(from: ["package.json"], build(UIText.Catalog.Folders.webBuildOutput, UIText.Catalog.Folders.webBuildOutputDetail))),
        (".parcel-cache", rebuilt(from: ["package.json"], build(UIText.Catalog.Folders.webBuildOutput, UIText.Catalog.Folders.webBuildOutputDetail))),
        (
            ".dart_tool",
            rebuilt(from: ["pubspec.yaml"], build(UIText.Catalog.Folders.flutterBuildOutput, UIText.Catalog.Folders.flutterBuildOutputDetail))
        ),
        (".terraform", build(UIText.Catalog.Folders.terraformPlugins, UIText.Catalog.Folders.terraformPluginsDetail)),
        (
            ".tox",
            rebuilt(
                from: ["tox.ini", "pyproject.toml", "setup.cfg"],
                build(UIText.Catalog.Folders.pythonTestEnvironments, UIText.Catalog.Folders.pythonTestEnvironmentsDetail))
        ),
        ("huggingface", huggingFace),
    ]

    /// Folders macOS guards. Touching one without permission brings up a prompt, so these wait for Full Disk Access.
    static let guardedInHome: Set<String> = ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", ".Trash"]
    static let guardedInLibrary: Set<String> = [
        "Containers", "Group Containers", "Mail", "Messages", "Safari", "Calendars", "Reminders",
        "Mobile Documents", "CloudStorage", "HomeKit", "IdentityServices", "Metadata", "Cookies",
        "Autosave Information", "Biome", "Suggestions", "Accounts", "PersonalizationPortrait",
        "DuetExpertCenter", "Shortcuts", "Weather", "Sharing", "Daemon Containers",
    ]
}
