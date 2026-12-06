import AppKit
import Observation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

/// Something you asked to send to the Trash, and what's using it.
struct BusyThing {
    var path: String
    var title: String
    var why: String
}

/// A scan waiting to run, and how it was asked for.
private struct ScanRequest {
    var hurry = false
    var readAll = false
}

/// The three questions the map can answer. The geometry stays put, so changing the question never loses your place.
enum Lens: String, CaseIterable, Identifiable {
    // What each is saved as, for the view you left. Not what it's called: renaming a tab mustn't forget which one you were in.
    case map = "Map"
    case changes = "Changes"
    case freeUp = "Free Up"
    case copies = "Copies"
    case backup = "Backup"
    var id: String { rawValue }

    /// Ways of looking at the disk, and the two things you can do: Free Up, which cleans, and Backup, which moves.
    static let views: [Lens] = [.map, .changes, .copies]
    static let actions: [Lens] = [.freeUp, .backup]
    var isAction: Bool { self == .freeUp || self == .backup }

    /// What the tab says.
    var title: String {
        switch self {
        case .map: UIText.Shared.map
        case .changes: UIText.Shared.changes
        case .freeUp: UIText.Shared.freeUp
        case .copies: UIText.Shared.copies
        case .backup: UIText.Shared.backup
        }
    }

    var help: String {
        switch self {
        case .map: UIText.Toolbar.mapHelp
        case .changes: UIText.Toolbar.changesHelp
        case .freeUp: UIText.Toolbar.freeUpHelp
        case .copies: UIText.Toolbar.copiesHelp
        case .backup: UIText.Toolbar.backupHelp
        }
    }
}

/// Where the ring sits in the map's part of the window, which is all of it but the inspector. The ring stays centred there.
struct RingGeometry: Equatable {
    var center: CGPoint
    var radius: CGFloat
    var mapWidth: CGFloat
    var windowHeight: CGFloat
    /// Where the ring's room starts, from the top of the map: under the toolbar, with a little air.
    var top: CGFloat = 0

    /// The ring in a map of this size, under a toolbar this tall: the window's own top inset, so with View › Hide Toolbar
    /// the ring moves up into the room the toolbar left.
    static func make(size: CGSize, toolbar: CGFloat) -> RingGeometry {
        let usable = max(size.width, 320)
        // Under the toolbar, and at the bottom the drive row and a little air above it.
        let top = toolbar + 8, bottom: CGFloat = 58
        let height = max(size.height - top - bottom, 240)
        let side = sideRoom(mapWidth: usable)
        let radius = max(min(height / 2 - 12, (usable - 2 * side) / 2), 120)
        return RingGeometry(
            center: CGPoint(x: usable / 2, y: top + height / 2), radius: radius, mapWidth: usable, windowHeight: size.height, top: top)
    }

    /// Room at each side of the ring for the names around it, as the map gets wider: 40 points up to 700, then up by half of
    /// each point to 100 at 820 (the names at the sides need more than 100), then more slowly to 168 at 1040 and after.
    /// It never grows faster than half the width does, so the ring never gets smaller as the window gets wider, and it
    /// changes size smoothly, with no jump as the inspector slides or its edge is dragged.
    static func sideRoom(mapWidth width: CGFloat) -> CGFloat {
        if width <= 700 { return 40 }
        if width <= 820 { return 40 + (width - 700) / 2 }
        if width <= 1040 { return 100 + (width - 820) * 68 / 220 }
        return 168
    }
}

struct HoverInfo: Equatable {
    var pieceIndex: Int
    var node: UInt32
    var title: String
    var bytes: UInt64
    var share: String
    var note: String
    /// What it is, if its files also have another path.
    var links: String?
    /// Whether the line under the size says when it was last used, once that's worked out.
    var tellsUse = false
    /// It's in the Trash, which is all the line says.
    var inTrash = false
    /// In Changes: the line says it got smaller.
    var shrank = false
    /// What it is, at a glance, above its name.
    var icon: CentreIcon?
    /// Its name, then shorter ways of writing it, longest first: the middle shows the longest that fits.
    var titles: [String] = []
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    // Disk
    var volumes: [VolumeFacts] = []
    var volume: VolumeFacts?
    private(set) var tree: DiskTree? {
        didSet {
            planner = nil
            // Any map that isn't a picture with ghosts is the real one: the one kept for when the ghosts go is out of date.
            if tree?.ghostBase ?? .max == .max { bareTree = nil }
        }
    }
    /// Goes up whenever the tree's numbers change, so views can follow along.
    var treeVersion = 0
    var isScanning = false
    /// You asked for this scan, so it isn't being quiet about it.
    var scanIsHurrying = false
    var scanFiles = 0
    var hasFullAccess = false
    /// Goes up each time the Full Disk Access guide should come forward.
    var accessGuideRequests = 0
    @ObservationIgnored var accessGuideShowing = false
    var accessCardDismissed = false

    // Where you are
    var focus: UInt32 = 0 {
        didSet {
            guard oldValue != focus else { return }
            pointedThing = nil
            showHover(atOnce: true)
            closeLook()
            refreshShownRows()
            refreshChangeRows()
            visitChanged()
            // A search lists what's in the folder in view, unless the ring went there to show a file it found.
            if isSearching, !showingFind {
                searchKeptTo = nil
                runSearch()
            }
        }
    }
    /// What the card Shift-Space opens is showing, when it's open.
    var look: Look? { didSet { if look?.node != oldValue?.node { lookMoved() } } }
    var lookCursor: Int?
    @ObservationIgnored var lookWatch: Any?
    @ObservationIgnored var backForwardWatch: Any?
    @ObservationIgnored var checkRun: Task<Void, Never>?
    @ObservationIgnored var lookContentFrame = CGRect.zero
    /// What the card has worked out about what it shows, beyond what the map knows. It arrives a moment after the card opens.
    var lookDetails = LookDetails()
    @ObservationIgnored var lookDetailsTask: Task<Void, Never>?
    /// How tall the card's own parts are, above and below a picture, so its window can give the picture its shape.
    var lookChrome: CGFloat = 0
    /// For a check: whether the card's film is playing.
    @ObservationIgnored var lookIsPlaying = false
    @ObservationIgnored var factsCache: [UInt32: String] = [:]
    @ObservationIgnored private var storyTask: Task<Void, Never>?
    /// The last link story worked out for a menu: a right-click asks for the same one twice.
    @ObservationIgnored var menuStory: (node: UInt32, version: Int, story: LinkStory)?
    /// The pictures the card shows for a folder, found once for that folder and that map: the card redraws on every arrow key.
    @ObservationIgnored var lookMediaKnown: (node: UInt32, version: Int, files: [UInt32])?
    @ObservationIgnored var factsVersion = -1
    /// Where you've been, for the back and forward arrows, and where in that you are now.
    var visited = [Visit()]
    var visitAt = 0
    @ObservationIgnored var visitPending = false
    /// Where you've been, so Back returns to the picture you came from.
    @ObservationIgnored var trail: [UInt32] = []
    /// How the ring is drawn: Map, Changes or Copies.
    var view: Lens = AppModel.savedView
    /// What you're doing: Free Up or Backup. It decides the panel, what Space selects and the button at the bottom.
    var mode: Lens = AppModel.savedMode
    var panelOpen = AppModel.savedPanelOpen { didSet { if oldValue != panelOpen { rememberWindow() } } }
    @ObservationIgnored var inspectorWidthTask: Task<Void, Never>?
    /// How the rings are sized, picked in View › Rings and kept for the next launch.
    /// How what's in a folder is ordered, on the ring and in its lists: View › Sort By, and the toolbar's button. Kept for
    /// next time, as the rings are.
    var sortBy = AppModel.savedSortBy {
        didSet {
            guard sortBy != oldValue else { return }
            if Self.remembersWindow { UserDefaults.standard.set(sortBy.rawValue, forKey: Self.sortKey) }
            relayout(.settle)
            // A search lists the first of what it found in this order.
            if isSearching { runSearch() }
        }
    }
    private static let sortKey = "sortBy"
    /// View › Compact Folders: a folder that is nearly all one subfolder is drawn as one piece with it. Off, every
    /// folder is a piece of its own. Kept for next time, as Sort By is.
    var compactFolders = AppModel.savedCompactFolders {
        didSet {
            guard compactFolders != oldValue else { return }
            if Self.remembersWindow { UserDefaults.standard.set(compactFolders, forKey: Self.compactKey) }
            relayout(.settle)
        }
    }
    private static let compactKey = "compactFolders"
    private static var savedCompactFolders: Bool { remembersWindow && UserDefaults.standard.bool(forKey: compactKey) }
    /// The chains last worked out, with the map they're of (kept in them) and how many times it had been edited by hand.
    @ObservationIgnored private var madeChains: (chains: FolderChains, edits: Int)?
    private static var savedSortBy: SortBy {
        remembersWindow ? UserDefaults.standard.string(forKey: sortKey).flatMap(SortBy.init) ?? .size : .size
    }
    var ringSizes = RingSizes.saved {
        didSet {
            guard ringSizes != oldValue else { return }
            ringSizes.save(changedFrom: oldValue)
            relayout(.settle)
        }
    }
    /// The map's colours, one of SunburstKit's palettes. A scripted copy starts from the default and keeps nothing.
    var palette = AppModel.savedPalette {
        didSet {
            guard palette != oldValue else { return }
            if Self.remembersWindow { UserDefaults.standard.set(palette.id, forKey: Self.paletteKey) }
            chart.redraw(.recolor)
        }
    }
    /// Whether the map glows.
    var showsGlow = AppModel.savedGlow {
        didSet {
            guard showsGlow != oldValue else { return }
            if Self.remembersWindow { UserDefaults.standard.set(showsGlow, forKey: Self.glowKey) }
            chart.showsGlow = showsGlow
        }
    }
    private static let paletteKey = "palette", glowKey = "glow"
    private static var savedPalette: SunburstPalette {
        let id = remembersWindow ? UserDefaults.standard.string(forKey: paletteKey) : nil
        return SunburstPalette.all.first { $0.id == id } ?? .spectrum
    }
    private static var savedGlow: Bool {
        remembersWindow ? UserDefaults.standard.object(forKey: glowKey) as? Bool ?? true : true
    }
    /// How many rings the picture has now, and how many it could fill. The menu offers no more than that.
    var ringsDrawn = RingSizes.saved.depth
    var ringReach = RingSizes.most
    var hover: HoverInfo?
    /// What the middle of the ring says about what's under the pointer. It follows `hover` at a pace someone can read
    /// (`showHover(atOnce:)`), and lets go a moment late: the pointer crossing an empty stretch of the ring, or off it for an
    /// instant, would otherwise have the middle go back to the disk's own number and be built again, many times a second.
    /// Going somewhere else in the tree lets go at once.
    var hoverShown: HoverInfo?
    @ObservationIgnored private var hoverLetGo: Task<Void, Never>?
    @ObservationIgnored private var hoverPending: Task<Void, Never>?
    @ObservationIgnored private var hoverShownAt = 0.0
    /// The ring: SunburstKit's chart, for as long as the window is open. It draws, follows the pointer, lights things, zooms
    /// and places the names; what Headroom does its own way it says in the chart's hooks.
    @ObservationIgnored private(set) lazy var chart: SunburstChart<MapTree> = makeChart()
    var selected: UInt32? { didSet { if oldValue != selected { refreshStory(); visitChanged() } } }
    var ring = RingGeometry(center: .zero, radius: 0, mapWidth: 0, windowHeight: 0)

    // Free Up
    /// Everything that could go, sorted by what it is. The panel and the ring are both drawn from this.
    var suggestions = Suggestions()
    /// The same, for the picture on screen.
    var boxes: [Box] = []
    /// Every suggestion in those boxes, and what can't be ticked.
    var shownRows: [WinRow] = []
    /// The rows on screen that offer to include another copy of their files, by id.
    var rowsOfferingOtherCopies: Set<String> = []
    var openBoxes: Set<String> = []
    /// The boxes that list all their things, past the first ten.
    var boxesListedInFull: Set<String> = []
    /// The planned things under Needs attention whose paths are shown.
    var openChecks: Set<String> = []
    /// The folds in the panels that are open, by name: Free Up's other actions and kept things, Backup's kept files.
    var openFolds: Set<String> = []
    /// How far each panel's list is scrolled, by panel. With what's open kept here too, and not in the views, switching
    /// mode, view or search and back finds each list as you left it.
    @ObservationIgnored var panelScroll: [String: CGFloat] = [:]
    /// What you're pointing at in the panel, so the ring and its middle can say so too.
    var pointing: Pointing?
    /// Which row in the panel lit the ring last. See `PanelLight`.
    @ObservationIgnored var panelLight = PanelLight()
    /// What's under the pointer on the ring, so the panel can say so too. A row asks `litBox` and `litRow` whether it's the
    /// one, so that the pointer moving makes again only the rows it changes.
    var hotBox: String? { didSet { litBox.light(hotBox) } }
    @ObservationIgnored let litBox = LitRow()
    /// The pointer is on Select recommended: the boxes it would tick light up.
    var recommendedHot = false
    private var hotRow: String? { didSet { litRow.light(hotRow) } }
    @ObservationIgnored let litRow = LitRow()
    var message: String?
    /// The link story behind whatever the panel is showing.
    var story: LinkStory?

    // Copies
    /// What's on the disk more than once, for the tree on screen. Hard links, clones and aliases are known at once, and
    /// duplicates arrive as they're found.
    var copies: CopiesMap?
    /// The groups that touch the folder in view.
    var copyGroupsHere: [CopyGroup] = []
    /// The search for duplicates: how much it has read, and how many groups of same-size files are done.
    var copiesReading = false
    var copiesBytesRead: UInt64 = 0
    var copiesGroupsDone = 0
    var copiesGroupsTotal = 0
    /// How long the last search took, and how much of it was remembered from before.
    var copiesSeconds: Double?
    var copiesRemembered = 0
    /// The set being pointed at, in the inspector or on the ring, so its row lights: a row asks `litCopyGroup`.
    var hotCopyGroup: String? { didSet { litCopyGroup.light(hotCopyGroup) } }
    @ObservationIgnored let litCopyGroup = LitRow()
    /// The row being pointed at in the inspector: the names around the ring and the middle say where its copies are.
    var pointedCopyGroup: String?
    /// The one copy pointed at in an open row, or 0: leaving it for the row's head lights the whole row again.
    @ObservationIgnored var pointedCopy: UInt32 = 0
    /// Which of Copies' folded lists and sets are open.
    var copiesOpen: Set<String> = []
    /// Whether the ? at the top of Copies is showing what delete, hardlink and symlink do.
    var copiesHelpShown = false
    /// The copies you said stay, by path: a set keeps the copy you picked, whatever the rules would pick.
    var keptCopies: Set<String> = AppModel.loadKeptCopies()
    /// What the last search found, so the sets can be worked out again when something changes, with nothing read.
    @ObservationIgnored var copiesFound: [Duplicates.Found] = []
    /// The colour each set wears, so it keeps it while others come and go.
    @ObservationIgnored var copyColours: [UInt64: Int] = [:]
    @ObservationIgnored var copiesAliasesFound: [Aliases.Found] = []
    @ObservationIgnored var copiesStop: LockedFlag?
    @ObservationIgnored var copiesScanID: UUID?
    @ObservationIgnored let duplicateMemory = DuplicateMemory()

    // Planned actions
    var plan = PlanList()
    /// Goes up whenever the plan changes, so anything showing a tick redraws, even when what it asks is cached out of sight.
    var planVersion = 0
    /// What you'd really get back.
    var rowStates: [String: TickState] = [:]
    var checks: [String: ItemCheck] = [:]
    var isChecking = false
    var cleanProgress: CleanProgress?
    var afterClean: AfterClean? { didSet { planner = nil } }
    /// A clean is being put back where it came from.
    var isPuttingBack = false
    /// A few words beside the ring, for when a click can't do what you asked.
    var tip: String?
    var tipOffersUndo = false
    /// Send to Trash found something using this, and is asking whether it should go anyway.
    var busyToSend: BusyThing?
    /// The file the last click landed on, so that a second click can open that file and no other.
    @ObservationIgnored private var clickedFile: UInt32?
    var expandedRow: String? { didSet { if oldValue != expandedRow { openFolders = [] } } }
    /// The folders opened inside the opened row, by node. They close with it, and with a new tree, which numbers its
    /// folders afresh.
    var openFolders: Set<UInt32> = []
    var previewingAfter = false

    /// What the plan would give back, as last worked out. See `PlanNumbers`.
    var planNumbers = PlanNumbers()
    /// Where everything planned is on the map on screen. See `PlanPlaces`.
    @ObservationIgnored var planPlaces = PlanPlaces() { didSet { planner = nil } }
    /// Whether a node goes at the next clean, made once for the plan, the map and the Trash as they are, and asked many times.
    @ObservationIgnored var planner: RingLayout.Marker?
    /// You unticked these, so they don't tick themselves again.
    @ObservationIgnored var refusedRows: Set<String> = []
    /// Each thing's colour on the ring for the picture on screen, and the same by the map's numbering.
    @ObservationIgnored var rowColours: [String: Lab] = [:]
    @ObservationIgnored var mapColours: [SIMD3<Float>?] = []
    /// Which box in the panel a thing is in.
    @ObservationIgnored var boxOfRow: [String: String] = [:]
    @ObservationIgnored var checkTask: Task<Void, Never>?
    @ObservationIgnored var pointingTask: Task<Void, Never>?
    /// Which scan's node numbers the suggestions use.
    @ObservationIgnored var winsScanID: UUID?
    @ObservationIgnored var quitAfterClean = false
    /// The clean a quit was waiting for has stopped. The quit may still be waiting for a new version to go into place.
    @ObservationIgnored var cleanStoppedForQuit = false
    /// A scan held back while things leave the disk or come back to it: one a clean stopped, or one asked for meanwhile.
    @ObservationIgnored private var scanAfterClean: ScanRequest?

    @ObservationIgnored var rowOfNode: [UInt32: Int] = [:]
    @ObservationIgnored var checkGeneration = 0
    @ObservationIgnored var effectGeneration = 0
    @ObservationIgnored var tipTask: Task<Void, Never>?
    @ObservationIgnored var focusBeforeExpanding: UInt32?
    /// The folder the ring went to when a row was opened. While it's there, the list stays as it was: only the ring moved.
    @ObservationIgnored var expandedFocus: UInt32?
    @ObservationIgnored var cleanStop = LockedFlag()
    /// What has been taken out of the map since the last clean began, so Undo can put it back without reading the disk. Each
    /// says which scan's numbers it's in, not which tree: a tree kept here would stay in memory until the Trash is emptied.
    @ObservationIgnored var takenOut: [(node: UInt32, bytes: UInt64, scanID: UUID, heldBy: UInt32?, heldBytes: UInt64)] = []
    /// The copy of the map that things are being taken out of or put back into, until it's shown. See `draftTree`.
    @ObservationIgnored private var draft: DiskTree?
    /// Goes up each time the map on screen is about to be changed by hand. A map read from the disk before that is out of date.
    @ObservationIgnored private(set) var mapEdits = 0
    @ObservationIgnored var clearedItems: [PlanItem] = []
    @ObservationIgnored var rescanWhenBack = false
    @ObservationIgnored var facts: Facts = .none
    @ObservationIgnored var factsRunning = false
    @ObservationIgnored var factsWanted = false
    @ObservationIgnored var factsOfSavedMap = false
    @ObservationIgnored private let windowHidden = LockedFlag()
    @ObservationIgnored var isReadingOtherDisk = false
    @ObservationIgnored var lastPlanItems: [PlanItem] = []
    /// What the last move to a drive took, so Undo can select it for Backup again.
    @ObservationIgnored var lastBackupItems: [BackupItem] = []
    @ObservationIgnored var pendingCleaned: [CleanedThing] = []
    /// Why things didn't go in the last clean, by planned thing. It shows on the list until you say try again.
    @ObservationIgnored var cleanFailures: [String: CheckProblem] = [:]
    @ObservationIgnored var lastCleanFrame = Date.distantPast
    @ObservationIgnored var lastCleanSave = Date.distantPast
    var otherCopies: [String: OtherCopy] = [:]
    var cursorRow: String?

    // Changes
    var changeWindow: ChangeWindow = .days(7)
    var changeRows: [ChangeRow] = []
    var changeTotal: Int64 = 0
    var changeCaption = ""
    /// The same said short, for the middle of the ring: "since 17 Nov", "since the last scan", "in the last 7 days".
    var changeSince = ""
    /// What got smaller, when there's an earlier scan to compare with.
    var changeShrank: [ChangeRow] = []
    /// Whether Changes compares with an earlier scan, or goes by file dates.
    var changeUsesHistory = false
    var history: [HistoryPoint] = []

    // Search
    var searchText = ""
    /// Whether the search field in the toolbar has the keyboard, as ⌘F gives it. The small files' names are read in
    /// then, while the text is typed.
    var searchActive = false {
        didSet {
            guard searchActive, !oldValue, !catalogues.isEmpty else { return }
            let catalogues = catalogues
            Task.detached(priority: .userInitiated) { for catalogue in catalogues { catalogue.warm() } }
        }
    }
    var searchResults: [UInt32] = []
    /// The first of what the search found on the map, in the order chosen (`Search.first`): what the inspector lists.
    var searchListed: [UInt32] = []
    /// How much what the search found on the map takes, a folder and what's found inside it counted once.
    var searchBytes: UInt64 = 0
    /// The folder the search keeps to while you look at what it found: a click on a file found takes the ring to its
    /// folder, and the list stays as it was. Nil: the folder in view.
    @ObservationIgnored var searchKeptTo: UInt32?
    /// Set while the ring goes to a file the search found, so the search doesn't follow it there.
    @ObservationIgnored var showingFind = false
    /// The row of what was found that Return and the keys act on, lit in the list.
    var searchCursor: SearchRow?
    /// Where the pointer was when ↓ or ↑ last moved the lit row. Until it moves, the keys act on the lit row and not on the
    /// row that scrolled under it.
    @ObservationIgnored var cursorPointer: CGPoint?
    /// The card is open because ⌘ is held over the list, and closes when ⌘ is let go.
    @ObservationIgnored var peeking = false
    /// The row the last click chose, for a double-click on it.
    @ObservationIgnored var clickedFind: SearchRow?
    /// The row of what was found the pointer is on, if it's on one.
    @ObservationIgnored var pointerOnFind: SearchRow?
    /// Where the lit row is in the list (`FindsList`), as the list last laid it out: the card sits beside it.
    @ObservationIgnored var litFindFrame: (row: SearchRow, frame: CGRect)?
    /// The list of what was found, as AppKit has it, to turn a place in it into a place on the screen.
    @ObservationIgnored weak var findsView: NSView?
    @ObservationIgnored var searchKeyWatch: Any?
    /// Something is typed in the search field, so the inspector lists what it finds, wherever the keyboard is.
    var isSearching: Bool { !searchText.isEmpty }
    /// Whether small files, under 1 MiB and so not on the map, are written down as the disk is read, and searched
    /// (`SmallFiles`). On unless turned off in the Edit menu. A scripted copy starts with it on and keeps nothing.
    var searchesSmallFiles = AppModel.savedSearchesSmallFiles {
        didSet { if Self.remembersWindow { UserDefaults.standard.set(searchesSmallFiles, forKey: Self.smallFilesKey) } }
    }
    /// Why the small files aren't listed, if they aren't, and what the search found among them.
    var smallFilesGap: SmallFilesGap? = .notRead
    var smallFound: SmallFileResults?
    /// The catalogues of the map on screen and of the one about to replace it.
    @ObservationIgnored var catalogues: [SmallFileCatalogue] = []
    /// The search going on, to stop when there's a newer one.
    @ObservationIgnored private var searchStop: StopFlag?
    /// What the last search started was for, and what the one listed was for: typing on from it looks only among what
    /// it found.
    @ObservationIgnored private var searchStarted: SearchKey?
    @ObservationIgnored private var searchShown: SearchKey?
    /// Whether a search is still going, for a script to wait on.
    @ObservationIgnored private(set) var isSearchRunning = false
    /// How long the last search took, all of it and the small files' part, in milliseconds.
    @ObservationIgnored var searchMilliseconds = 0.0
    @ObservationIgnored var smallSearchMilliseconds = 0.0
    private static let smallFilesKey = "searchSmallFiles"
    private static var savedSearchesSmallFiles: Bool {
        remembersWindow ? UserDefaults.standard.object(forKey: smallFilesKey) as? Bool ?? true : true
    }

    // MARK: Backup

    /// What Backup has selected, where it goes, and what it remembers.
    var backup = BackupState() {
        didSet {
            let mac = Self.picksOpen(macPicksOpen, from: oldValue.items.count, to: backup.items.count)
            if mac != macPicksOpen { macPicksOpen = mac }
            let drive = Self.picksOpen(drivePicksOpen, from: oldValue.drivePicks?.count ?? 0, to: backup.drivePicks?.count ?? 0)
            if drive != drivePicksOpen { drivePicksOpen = drive }
        }
    }
    /// Whether the files selected on each half are listed with their folders open. See `picksOpen`.
    var macPicksOpen = true
    var drivePicksOpen = true

    /// Whether a list of selected files shows its folders open, as it goes from `was` files to `now`. It's decided as the
    /// list starts: open when it starts small, and kept as it grows, so the folders don't all close at once as the
    /// eleventh file is ticked.
    nonisolated static func picksOpen(_ open: Bool, from was: Int, to now: Int) -> Bool {
        (was == 0) != (now == 0) ? now <= 10 : open
    }
    /// The files moved to a drive, from Headroom's own record of each (`MovedStore`): with a note where it was, or without.
    var movedNotes: [MovedNote] = []
    /// Whether a move leaves a note where the file was. View › Leave Notes for Moved Files.
    var leavesNotes = true
    /// Where the notes of moved files are, as last looked: a moved file's note can be shown only when it has one.
    var noteFiles: Set<String> = []
    /// Whether turning notes off is being asked about, and how many notes it would take away. The number stays as it was
    /// while the question goes away.
    var asksRemoveNotes = false
    var notesAskedAbout = 0
    /// The last change to all the notes at once, taking them away or writing them again: the next waits for it.
    var notesTask: Task<Void, Never>?
    /// The drives connected now.
    var drives: [DriveInfo] = []
    /// A move, copy, bring back or check that's running, or the last one, until it's put away.
    var driveJob: DriveJob?
    /// Moved files drawn back where they were, in Backup.
    var showGhosts = true
    /// The drives whose backup folder has been read since they were plugged in.
    @ObservationIgnored var backupFoldersRead: Set<String> = []
    /// Only files at least this old, in Backup's list of big files: days, 0 for any age.
    var backupAge = 0
    /// The map without ghosts, while a picture with them, or both sides, is on screen.
    @ObservationIgnored var bareTree: DiskTree?
    /// Backup's folder on the Mac and the same folder on its drive, as two halves of the ring, while that's on screen.
    var pair: PairPicture?
    /// Files picked on the drive's half, to copy back, check or delete. Kept with Backup's list, between launches.
    var driveSelection: [DriveFile] {
        get { backup.drivePicks ?? [] }
        set {
            guard newValue != (backup.drivePicks ?? []) else { return }
            backup.drivePicks = newValue.isEmpty ? nil : newValue
            saveBackup()
        }
    }
    /// Whether Backup shows both sides when its drive is connected.
    var showDriveSide = true
    @ObservationIgnored private var pairTask: Task<Void, Never>?
    /// Both disks for the folder you're in, made ahead in Free Up or kept from when Backup was last on screen, so switching
    /// to Backup shows them at once. Only with the drive unplugged, when its half is what was read there last: one plugged
    /// in is read when Backup asks, not again and again as you go through folders in Free Up.
    @ObservationIgnored private var readyPair: ReadyPair?
    /// How many things the both-disks picture made ahead holds, if it's made: for a script to check.
    var readyPairCount: Int? { readyPair?.picture.tree.count }
    @ObservationIgnored private var readyPairTask: Task<Void, Never>?
    /// The picture of both disks on screen, and what it was made from.
    @ObservationIgnored private var pairShown: ReadyPair?
    /// Lets both disks made ahead go when macOS is short of memory: they're made again when Backup is chosen.
    @ObservationIgnored private var memoryWatch: DispatchSourceMemoryPressure?
    /// Once memory has been short, nothing more is made ahead or kept, until Headroom is opened again.
    @ObservationIgnored private var memoryWasShort = false
    /// Where you were on the real map before both sides were shown, to go back to.
    @ObservationIgnored var focusBeforePair: UInt32?
    @ObservationIgnored var backupCandidatesMemo: BackupCandidatesMemo?
    /// What each selected file's warning said, for the map it was worked out on: it reads every link on the disk.
    @ObservationIgnored var backupWarningMemo: (version: Int, said: [String: String?])?
    @ObservationIgnored var backupSummaryMemo: (key: Int, summary: BackupSummary)?

    @ObservationIgnored let engine: SunburstEngine = {
        // A scripted check takes pictures of the window wherever it is, so the ring keeps drawing, and it says when the
        // picture changes format.
        if ScriptRunner.path != nil {
            MapHostView.drawsWhenHidden = true
            RingDrawer.log = { print($0) }
        }
        return SunburstEngine(reducesMotion: { Motion.isReduced })
    }()
    @ObservationIgnored let rules = RuleBook(homePath: NSHomeDirectory())
    @ObservationIgnored private var activeScan: DiskScan?
    /// The startup disk's change journal, collected from where the map on screen was read, so that a refresh only reads
    /// what has changed since.
    @ObservationIgnored var journal: ChangeJournal.Watcher?
    @ObservationIgnored private var linksTask: Task<Void, Never>?
    /// The name under the pointer, off the ring: a row, a label, the path under the ring.
    @ObservationIgnored var pointedThing: NamedThing?
    @ObservationIgnored var reclaim: ReclaimMap?
    @ObservationIgnored private var changes: ChangeMap?
    /// Which scan's numbering the Changes map uses.
    @ObservationIgnored private var changesScanID: UUID?
    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private var didStart = false
    /// Trees on their way to the screen, so a scan starting now knows the ring won't be empty. At launch there can be two:
    /// the saved map, and the scan that refreshes it.
    @ObservationIgnored private(set) var mapsOnTheirWay = 0
    @ObservationIgnored private var zoomedAt = Date.distantPast
    @ObservationIgnored private var heldPicture: DiskTree?
    @ObservationIgnored private var insightsRunning = false
    @ObservationIgnored private var insightsAt = Date.distantPast
    /// The Map view's colours for the picture on screen, so the list on the right can match the ring.
    @ObservationIgnored private var ringColours: RingColours?
    @ObservationIgnored private let colourMemory = ColourMemory()
    @ObservationIgnored var cacheLoadMilliseconds = 0.0
    /// When the first scan was started, for a script to say how long after the app started that was: a script's own first
    /// look comes later, once the window has been laid out.
    @ObservationIgnored private(set) var firstScanBegan: Date?
    /// How the last scan went about it, for a scripted check.
    @ObservationIgnored var lastScanNote = ""
    @ObservationIgnored private var nameCache: [UInt32: String] = [:]
    @ObservationIgnored weak var mapView: MapHostView?

    // MARK: Starting

    func start() {
        guard !didStart else { return }
        didStart = true
        watchBackAndForwardKeys()
        watchSearchKeys()
        loadPlan()
        loadBackup()
        // Asking for each folder is gone: it brought up a prompt per folder, and still left the rest needing Full Disk Access.
        UserDefaults.standard.removeObject(forKey: "askPerFolder")
        // Asked while the window was being made, like the saved map below.
        hasFullAccess = LaunchReads.takeFullDiskAccess().map { !Self.actsLocked && $0 } ?? Self.mayReadEverything()
        volumes = VolumeFacts.available()
        volume = volumes.first
        guard let volume else { return }
        if !hasFullAccess, volume.isBoot, Self.guideAtLaunch {
            // Once the window is up, so the guide opens over the map.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.accessGuideRequests += 1 }
        }
        history = History.points(for: volume)
        let launch = DispatchTime.now()
        var saved: DiskTree?
        // Without Full Disk Access nothing is read, the saved map included: whatever it names would be looked at.
        let readAhead = LaunchReads.takeSavedMap(for: volume, rules: rules)
        if hasFullAccess, !CommandLine.arguments.contains("--no-cache"), let cached = readAhead ?? TreeCache.load(for: volume, rules: rules) {
            loadCatalogue(for: cached)
            present(cached, transition: .appear)
            cacheLoadMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - launch.uptimeNanoseconds) / 1e6
            watchJournal(from: cached, on: volume)
            saved = cached
        }
        restoreWindow()
        scan(refreshing: saved, accessKnown: true)
        readOtherDisksQuietly()
    }

    /// For a saved map: what changed while the app was closed is in the journal, unless so much has happened that reading
    /// the disk is quicker than going through it.
    private func watchJournal(from map: DiskTree, on facts: VolumeFacts) {
        guard facts.isBoot, let place = map.journal, let behind = ChangeJournal.distance(from: place, for: facts.mountPath),
            behind < 3_000_000
        else { return }
        journal?.stop()
        journal = ChangeJournal.Watcher(from: place, roots: ChangeJournal.roots(of: map))
    }

    /// The map a quiet scan can refresh, reading only what has changed since: one the startup disk's scan left whole, read
    /// in full within the last day, by this build and the same way, and that the journal has been watched from.
    private func refreshable(_ map: DiskTree?, facts: VolumeFacts, scan: DiskScan) -> DiskTree? {
        guard facts.isBoot, !HiddenNames.isOn, let map, map.isWhole, !map.isPartial, let place = map.journal,
            map.rootPath == facts.mountPath, Date().timeIntervalSince(map.fullReadAt) < 86_400,
            map.readGuarded == scan.scanner.touchGuarded,
            let journal, journal.base == place, journal.roots == scan.watchRoots
        else { return nil }
        return map
    }

    /// Reads the disk. With no map on screen, you get a picture from the first frame that fills in as the scan goes, and it
    /// works like any other map. With a map on screen, the scan stays out of the way and the map glides to the new numbers
    /// at the end, and it only reads what has changed since that map, when it can. `hurry` is for when you asked: it runs at
    /// full power and reads everything, even if a quiet scan is already under way. `readAll` reads everything quietly.
    func scan(hurry: Bool = false, readAll: Bool = false, refreshing given: DiskTree? = nil, accessKnown: Bool = false) {
        if isScanning {
            if hurry {
                scanIsHurrying = true
                activeScan?.scanner.setHurry(true)
            }
            return
        }
        // Nothing replaces the map while things are leaving it, so the scan waits until they've gone.
        if isCleaning {
            scanOnceCleaned(hurry: hurry, readAll: readAll)
            return
        }
        guard let volume else { return }
        guard let facts = VolumeFacts.read(path: volume.mountPath) else { return }
        self.volume = facts
        // At launch it was asked a moment ago, and asking takes 5 ms.
        if !accessKnown { hasFullAccess = Self.mayReadEverything() }
        guard hasFullAccess else {
            showWithoutAccess(facts)
            // Asking to read the disk again, with nothing allowed to be read, brings up the way to allow it.
            if hurry { accessGuideRequests += 1 }
            return
        }
        let scan = DiskScan(facts: facts, rules: rules, fullAccess: hasFullAccess)
        activeScan = scan
        isScanning = true
        if firstScanBegan == nil { firstScanBegan = Date() }
        scanIsHurrying = hurry
        scanFiles = 0
        scanGeneration += 1
        heldPicture = nil
        let generation = scanGeneration
        let showPictures = (tree == nil || tree?.isPartial == true) && mapsOnTheirWay == 0
        let mode: ScanMode = hurry ? .full : (showPictures ? .firstLook : .quiet)
        // Free space, macOS and swap come straight from the disk, so the very first frame already has them.
        if showPictures { show(scan.picture()) }
        let map = hurry || readAll ? nil : refreshable(given ?? tree, facts: facts, scan: scan)
        // The small files are refreshed with the map, from the catalogue written for it. With none, everything is read,
        // so the new one is whole.
        let writesCatalogue = searchesSmallFiles
        let catalogueBase = map.flatMap { catalogue(for: $0) ?? SmallFileCatalogue.load(volume: facts.name, for: $0) }
        let base = writesCatalogue && catalogueBase == nil ? nil : map
        if base == nil, facts.isBoot {
            // Everything's read, and the journal is watched from here, for the refresh after.
            journal?.stop()
            journal = ChangeJournal.Watcher.starting(roots: scan.watchRoots)
            scan.place = journal?.base
        }
        let journal = base == nil ? nil : self.journal

        Thread.detachNewThread { [weak self] in
            Thread.current.qualityOfService = .userInitiated
            var note = "read everything"
            var refreshed = false
            if let base, let journal {
                // At launch, what happened while the app was closed comes first.
                let asked = Date()
                if let place = base.journal, journal.waitForHistory(timeout: 6), let taken = journal.take(from: place) {
                    if scan.refresh(from: base, changes: taken.changes, place: taken.next) {
                        refreshed = true
                        note = String(
                            format: "refreshed: %.2f s for the journal, %d folders changed, %d of the map's read again",
                            Date().timeIntervalSince(asked), taken.changes.folders.count, scan.foldersToRead)
                    } else {
                        scan.place = taken.next
                    }
                } else {
                    let fresh = ChangeJournal.Watcher.starting(roots: scan.watchRoots)
                    scan.place = fresh?.base
                    DispatchQueue.main.async {
                        guard let self, self.scanGeneration == generation else { fresh?.stop(); return }
                        self.journal?.stop()
                        self.journal = fresh
                    }
                }
            }
            let writer = writesCatalogue ? SmallFileWriter(volume: facts.name, refreshing: refreshed ? catalogueBase : nil) : nil
            scan.scanner.smallFiles = writer
            // A picture is a copy of the whole tree, so there's never a second one waiting behind one nobody has looked at yet.
            let pictureWaiting = LockedFlag()
            let windowHidden = self?.windowHidden
            scan.run(
                mode: mode,
                tick: {
                    let files = Int(scan.scanner.filesSoFar)
                    let picture = showPictures && !pictureWaiting.value && windowHidden?.value != true ? scan.picture() : nil
                    if picture != nil { pictureWaiting.value = true }
                    DispatchQueue.main.async {
                        if picture != nil { pictureWaiting.value = false }
                        guard let self, self.scanGeneration == generation else { return }
                        self.scanFiles = files
                        if let picture { self.show(picture) }
                    }
                })
            if scan.surprised {
                writer?.abandon()
                DispatchQueue.main.async {
                    guard let self, self.scanGeneration == generation else { return }
                    // Read again in full, and still at full power if you were waiting for it.
                    let hurried = self.scanIsHurrying
                    self.stopScan()
                    self.scan(hurry: hurried, readAll: true)
                }
                return
            }
            let tree = scan.tree
            // A scan that was stopped, or a disk that was unplugged halfway, has only part of the picture. Keeping it
            // would show the wrong map on the next launch and spoil the next comparison.
            let complete = !scan.scanner.wasCancelled && VolumeFacts.read(path: facts.mountPath) != nil
            let snapshot = complete ? History.record(tree: tree, facts: facts) : []
            let catalogue = complete ? writer?.finish(tree) : nil
            writer?.abandon()
            if complete {
                TreeCache.save(tree, for: facts, rules: scan.rules)
                DiskIndex.save(tree)
            }
            DispatchQueue.main.async {
                guard let self, self.scanGeneration == generation else { return }
                guard complete else {
                    self.stopScan()
                    self.volumesChanged()
                    return
                }
                self.isScanning = false
                self.scanIsHurrying = false
                self.heldPicture = nil
                self.lastScanNote = note
                self.scanFiles = Int(tree.totalFiles[0])
                self.activeScan = nil
                self.history = snapshot
                if let catalogue { self.keep(catalogue) }
                // The same disk read again: each piece glides to its new size, as after a clean.
                self.present(tree, transition: .settle)
            }
        }
    }

    /// Without Full Disk Access, Headroom reads nothing at all, so macOS never has a folder to ask you about. The ring shows
    /// what the disk itself reports: free space, macOS's own volumes, and the rest in one piece, waiting for access.
    private func showWithoutAccess(_ facts: VolumeFacts) {
        journal?.stop()
        journal = nil
        let waiting = DiskScan(facts: facts, rules: rules, fullAccess: false).picture()
        waiting.displayNames[waiting.hidden] = UIText.RingNames.waitingForAccess
        scanFiles = 0
        // A map read before access went is put away too, so nothing on it gets looked at.
        if tree?.isPartial == false { tree = nil }
        show(waiting)
    }

    /// One more step of the scan that's running. Whatever you're doing carries on, and the numbers only get fuller.
    private func show(_ picture: DiskTree) {
        if HiddenNames.isOn {
            HiddenNames.apply(to: picture)
            nameCache = [:]
        }
        guard let current = tree else {
            tree = picture
            nameCache = [:]
            treeVersion += 1
            resolvePlanSynchronously(in: picture)
            relayout(.appear)
            if isSearching { runSearch() }
            workOutInsights(from: picture)
            // A saved map is whole at once, so Copies, if that's the view you left, can look straight away.
            if view == .copies { refreshCopies() }
            return
        }
        guard current.isPartial else { return }
        // A zoom is under way. New numbers wait a moment, so they don't bend its path.
        let sinceZoom = Date().timeIntervalSince(zoomedAt)
        if sinceZoom < 0.5 {
            let alreadyWaiting = heldPicture != nil
            heldPicture = picture
            if !alreadyWaiting {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(0.5 - sinceZoom))
                    guard let self, let held = self.heldPicture else { return }
                    self.heldPicture = nil
                    self.show(held)
                }
            }
            return
        }
        let restarted = current.scanID != picture.scanID
        if restarted {
            // The scan started over, so its folders have new numbers, and nothing that holds the old ones can stay.
            focus = 0
            trail = []
            selected = nil
            forgetOpenedRow()
            resetVisits()
            nameCache = [:]
            suggestions = Suggestions()
            boxes = []
            winsScanID = nil
            rowOfNode = [:]
            shownRows = []
            otherCopies = [:]
            changes = nil
            changesScanID = nil
            reclaim = nil
            changeRows = []
            changeShrank = []
            stopCopies()
            copies = nil
            copyGroupsHere = []
        }
        tree = picture
        treeVersion += 1
        if !plan.isEmpty { resolvePlanSynchronously(in: picture) }
        refreshLive()
        if restarted, isSearching { runSearch() }
        workOutInsights(from: picture)
    }

    /// New numbers for the picture you're already looking at. Whatever is lit is looked up again, under the pointer or from
    /// a row in the panel, and says its new numbers.
    private func refreshLive() {
        // The same spring as the ring's, so names stay with their pieces.
        Motion.animate(.spring(response: 0.81, dampingFraction: 1)) { refreshRing(.live, repoint: true) }
    }

    /// Free Up and Changes during a scan: off the main thread and low priority, every couple of seconds.
    private func workOutInsights(from picture: DiskTree) {
        guard !insightsRunning, Date().timeIntervalSince(insightsAt) >= 2 else { return }
        insightsRunning = true
        let input = insightInputs
        Task.detached(priority: .utility) {
            let worked = Self.workOut(picture, from: input)
            await MainActor.run {
                self.insightsRunning = false
                self.insightsAt = Date()
                guard self.tree?.isPartial == true, self.tree?.scanID == picture.scanID else { return }
                self.adopt(worked)
                if self.isSearching { self.runSearch() }
                if self.view != .map { self.refreshLive() }
            }
        }
    }

    /// With the window out of sight, nothing is drawn, and a running scan makes no pictures for it.
    func windowCameOrWent(isVisible: Bool) {
        windowHidden.value = !isVisible
        if isVisible { activeScan?.tickSoon() }
    }

    /// While a scan is showing its progress, what you're looking at is read first.
    private func readFocusFirst() {
        guard let scan = activeScan, let tree, tree.isPartial, tree.scanID == scan.tree.scanID else { return }
        let folder: UInt32? = focus == 0 ? nil : focus
        DispatchQueue.global(qos: .userInitiated).async {
            scan.scanner.prioritize(folder)
            scan.tickSoon()
        }
    }

    /// Stops a running scan and starts again. One you were waiting for stays one you're waiting for.
    func restartScan(hurry: Bool = false) {
        let hurried = scanIsHurrying
        stopScan()
        scan(hurry: hurry || hurried)
    }

    /// Ends the scan that's running, if there is one. Nothing it still sends is shown, not even its last picture, and it's
    /// no longer one you're waiting for.
    func stopScan() {
        activeScan?.scanner.cancel()
        activeScan = nil
        isScanning = false
        scanIsHurrying = false
        heldPicture = nil
        scanGeneration &+= 1
    }

    /// A scan for when the things leaving the disk have gone. Asked for more than once, it does the most that was asked.
    func scanOnceCleaned(hurry: Bool = false, readAll: Bool = false) {
        let wanted = scanAfterClean ?? ScanRequest()
        scanAfterClean = ScanRequest(hurry: wanted.hurry || hurry, readAll: wanted.readAll || readAll)
    }

    /// They've gone, so the scan that was waiting runs now.
    func runScanAfterClean() {
        guard let wanted = scanAfterClean else { return }
        scanAfterClean = nil
        scan(hurry: wanted.hurry, readAll: wanted.readAll)
    }

    /// Shows a new tree. What the views ask of it is worked out first, so the tree and everything derived from it
    /// change in one step and nothing ever reads one tree with another tree's numbers.
    private func present(_ newTree: DiskTree, transition: RingTransition) {
        if HiddenNames.isOn { HiddenNames.apply(to: newTree) }
        let input = insightInputs
        let edits = mapEdits
        // In Backup with both disks on screen, the new map's pair is made along with it, so the ring changes once.
        let pairOrder = pairOrder(for: newTree)
        mapsOnTheirWay += 1
        Task.detached(priority: .userInitiated) {
            let worked = Self.workOut(newTree, from: input)
            let madePair = pairOrder.flatMap { Self.makePair($0, of: newTree) }
            await MainActor.run {
                self.mapsOnTheirWay -= 1
                // You may have picked another disk while this was being worked out.
                guard newTree.rootPath == self.volume?.mountPath else { return }
                // Things left this disk, or came back, after this map was read: it would show them where they no longer
                // are. The map on screen stays, and the disk is read again once they've gone.
                if Self.isOutOfDate(replacing: self.tree, with: newTree, cleaning: self.isCleaning, editsThen: edits, editsNow: self.mapEdits) {
                    self.scanOnceCleaned()
                    if !self.isCleaning { self.runScanAfterClean() }
                    return
                }
                // The end of a scan you've been watching: its folders are the same ones, so you simply stay where you are.
                let sameScan = self.tree?.scanID == newTree.scanID
                var newFocus: UInt32?
                // A search kept to a folder, while the ring shows a file it found, keeps to it on the new map, by its path.
                let keepsSearch = self.searchKeptTo != nil
                let keptSearchPath = self.searchKeptTo.flatMap { $0 == 0 ? nil : self.tree?.path($0) }
                if !sameScan {
                    self.pointedThing = nil
                    self.closeLook()
                    self.carryVisits(to: newTree)
                    // Keep your place, if the folder you were looking at still exists.
                    var keepPath: String?
                    // With both sides on screen, the place is the real map's folder they were drawn for.
                    let showingPair = self.pair != nil && self.pair?.tree === self.tree
                    let realFocus = showingPair ? (self.focusBeforePair ?? 0) : self.focus
                    if realFocus != 0, let tree = showingPair ? self.bareTree : self.tree { keepPath = tree.path(realFocus) }
                    newFocus = keepPath.flatMap { newTree.find(path: $0) } ?? 0
                    self.trail = []
                    self.selected = nil
                    self.forgetOpenedRow()
                }
                self.tree = newTree
                self.nameCache = [:]
                self.treeVersion += 1
                // Moved files, or both sides, are drawn again from the new map, once it's on screen: at once if its pair was made.
                self.pair = nil
                self.focusBeforePair = nil
                if let madePair, !sameScan { self.readyPair = madePair }
                if (self.showGhosts || self.showDriveSide) && (madePair == nil || sameScan) { DispatchQueue.main.async { self.applyGhosts() } }
                // Only now, so what moving there sets off reads the new tree with the new tree's numbers.
                self.showingFind = keepsSearch
                if let newFocus { self.focus = newFocus }
                self.showingFind = false
                if keepsSearch, !sameScan { self.searchKeptTo = keptSearchPath.map { newTree.find(path: $0) ?? 0 } ?? 0 }
                self.resolvePlanSynchronously(in: newTree)
                self.adopt(worked)
                // Copies looks again whenever there's a new map of the whole disk, remembering what hasn't changed.
                if self.view == .copies { self.refreshCopies() }
                // What was read for a saved map is read again once the scan after it has finished.
                var isFresh = true
                if case .appear = transition { isFresh = false }
                self.gatherFacts(for: newTree, afresh: isFresh)
                if sameScan {
                    self.refreshLive()
                    self.refreshStory()
                } else if madePair == nil || !self.applyGhosts(refreshed: true) {
                    self.relayout(transition)
                }
                // What a search found is numbered in the tree it was made from, and a scan you watched ends with folders
                // it hadn't read when you typed.
                if self.isSearching { self.runSearch() }
            }
        }
    }

    /// Whether a map that has just arrived was read before the one on screen, of the same disk, was changed by hand.
    nonisolated static func isOutOfDate(replacing shown: DiskTree?, with new: DiskTree, cleaning: Bool, editsThen: Int, editsNow: Int) -> Bool {
        guard let shown, !shown.isPartial, shown.rootPath == new.rootPath else { return false }
        return cleaning || editsThen != editsNow
    }

    /// What Free Up and Changes are worked out from, taken on the main thread for working them out off it.
    fileprivate struct InsightInputs {
        let rules: RuleBook
        let window: ChangeWindow
        let running: Set<String>
        let facts: Facts
        let kept: [PlanList.KeptThing]
    }

    /// Free Up's suggestions, which one each folder belongs to, and Changes, all for one tree, so they're adopted together.
    fileprivate struct WorkedOut {
        let suggestions: Suggestions
        let reclaim: ReclaimMap
        let change: ChangeMap
        let changeRows: [ChangeRow]
        let window: ChangeWindow
    }

    private var insightInputs: InsightInputs {
        InsightInputs(rules: rules, window: changeWindow, running: runningBundleIDs(), facts: facts, kept: plan.kept)
    }

    nonisolated private static func workOut(_ tree: DiskTree, from input: InsightInputs) -> WorkedOut {
        let (wins, map) = suggest(tree: tree, rules: input.rules, running: input.running, facts: input.facts, kept: input.kept)
        let change = changeMap(tree: tree, window: input.window, rules: input.rules, facts: input.facts)
        return WorkedOut(
            suggestions: wins, reclaim: map, change: change, changeRows: change.rows(tree: tree, rules: input.rules), window: input.window)
    }

    private func adopt(_ worked: WorkedOut) {
        reclaim = worked.reclaim
        suggestions = worked.suggestions
        winsScanID = tree?.scanID
        // Another window may have been picked while this was worked out, and then that one is worked out again.
        if worked.window == changeWindow {
            show(worked.change, worked.changeRows)
        } else if let tree {
            let current = Self.changeMap(tree: tree, window: changeWindow, rules: rules, facts: facts)
            show(current, current.rows(tree: tree, rules: rules))
        }
        refreshShownRows()
        refreshPlanNumbers()
    }

    /// What could go in this tree, and which suggestion each folder belongs to. One piece of work, so the two always match.
    nonisolated static func suggest(
        tree: DiskTree, rules: RuleBook, running: Set<String>, facts: Facts, kept: [PlanList.KeptThing]
    ) -> (Suggestions, ReclaimMap) {
        let wins = Wins.build(tree: tree, rules: rules, running: running, facts: facts)
        let built = Sections.build(from: wins, tree: tree, facts: facts)
        return (built, reclaimMap(tree: tree, built, kept: kept))
    }

    nonisolated static func reclaimMap(tree: DiskTree, _ suggestions: Suggestions, kept: [PlanList.KeptThing]) -> ReclaimMap {
        let ids = Set(kept.map(\.id))
        return ReclaimMap(tree: tree, rows: suggestions.rows.filter { !ids.contains($0.id) })
    }

    private func runningBundleIDs() -> Set<String> {
        var running = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { running.insert(id) }
            if let name = app.localizedName { running.insert(Wins.runningKey(name: name)) }
        }
        return running
    }

    /// A new tree numbers its folders afresh, so the row that was open, and the folders remembered for it, mean nothing in it.
    private func forgetOpenedRow() {
        expandedRow = nil
        expandedFocus = nil
        focusBeforeExpanding = nil
    }

    func switchVolume(_ facts: VolumeFacts) {
        guard facts.mountPath != volume?.mountPath else { return }
        stopScan()
        volume = facts
        tree = nil
        // The plan's node numbers belong to the disk that was on screen, and so does everything worked out from them.
        planPlaces = PlanPlaces()
        planNumbers.after = nil
        rowOfNode = [:]
        winsScanID = nil
        otherCopies = [:]
        takenOut = []
        forgetOpenedRow()
        focus = 0
        trail = []
        selected = nil
        resetVisits()
        suggestions = Suggestions()
        boxes = []
        shownRows = []
        changeRows = []
        changeShrank = []
        changes = nil
        changesScanID = nil
        reclaim = nil
        searchResults = []
        searchShown = nil
        // Nothing of the last disk's is drawn, pointed at or lit: its node numbers mean other things.
        chart.show(.empty)
        history = History.points(for: facts)
        let cached = hasFullAccess ? TreeCache.load(for: facts, rules: rules) : nil
        catalogues = []
        if let cached {
            loadCatalogue(for: cached)
            present(cached, transition: .appear)
        }
        scan(refreshing: cached)
    }

    /// A disk was plugged in or removed. If it was the one on screen, go back to the startup disk.
    func volumesChanged() {
        volumes = VolumeFacts.available()
        refreshDrives()
        // Backup's drive plugged in or out: its half is read again, or drawn from what was read there last.
        if showDriveSide, mode == .backup, let pair, pair.online != (backup.destination.flatMap { connected($0.drive) } != nil) { applyGhosts() }
        readOtherDisksQuietly()
        guard let volume, !volumes.contains(where: { $0.mountPath == volume.mountPath }), let boot = volumes.first else { return }
        switchVolume(boot)
    }

    /// The app came to the front again. If a while has passed, or the Trash may have been emptied, refresh quietly.
    func didBecomeActive() {
        guard didStart, let tree else { return }
        // Coming back from System Settings with Full Disk Access switched on: read the rest straight away.
        let access = Self.mayReadEverything()
        if access != hasFullAccess {
            hasFullAccess = access
            restartScan(hurry: true)
            return
        }
        guard !isScanning else { return }
        let age = Date().timeIntervalSince(tree.finishedAt)
        if age > 900 || rescanWhenBack {
            rescanWhenBack = false
            scan()
        }
        if mode == .freeUp, !plan.isEmpty { runChecks(fresh: true) }
    }

    // MARK: Insights, worked out off the main thread

    /// Numbers changed within the same tree, after moving something to the Trash.
    func rebuildInsights() {
        guard let tree else { return }
        let version = treeVersion
        let input = insightInputs
        Task.detached(priority: .userInitiated) {
            let worked = Self.workOut(tree, from: input)
            await MainActor.run {
                guard self.treeVersion == version, self.tree === tree else { return }
                self.adopt(worked)
                // What went to the Trash isn't a copy any more.
                if self.copies != nil { self.rebuildCopies() }
                if self.view != .map { self.relayout(.recolor) }
            }
        }
    }

    func setChangeWindow(_ window: ChangeWindow) {
        changeWindow = window
        guard let tree else { return }
        let change = Self.changeMap(tree: tree, window: window, rules: rules, facts: facts)
        show(change, change.rows(tree: tree, rules: rules))
        if view == .changes { relayout(.recolor) }
    }

    /// The map for a Changes window. Looking back at what's gone untouched also needs to know what to leave out, and what
    /// you're known to have used lately.
    nonisolated static func changeMap(tree: DiskTree, window: ChangeWindow, rules: RuleBook, facts: Facts) -> ChangeMap {
        guard case .untouched(let days) = window else { return ChangeMap(tree: tree, window: window) }
        return ChangeMap(tree: tree, window: window, rules: rules, used: ChangeMap.usedRecently(facts, in: tree, days: days))
    }

    private func show(_ change: ChangeMap, _ rows: [ChangeRow]) {
        changes = change
        changesScanID = tree?.scanID
        // A comparison counts down from free space, and what's untouched is the whole of it. Otherwise it's what the whole
        // disk's list adds up to.
        changeTotal = change.usesHistory || change.isUntouched ? change.total : rows.reduce(0) { $0 + $1.delta }
        changeCaption = change.caption
        changeSince = change.shortCaption
        changeUsesHistory = change.usesHistory
        refreshChangeRows(wholeDisk: rows)
    }

    /// What grew, shrank or went untouched in the folder you're in, as on the ring. The whole disk's list comes with its map.
    /// A folder's is worked out here, and quickly, because only what changed by 100 MB or more is looked into.
    private func refreshChangeRows(wholeDisk: [ChangeRow]? = nil) {
        // A map made for an earlier scan numbers things differently, so its rows wait for the map of this one.
        guard let tree, let changes, changesScanID == tree.scanID else { return }
        changeRows = focus == 0 ? (wholeDisk ?? changes.rows(tree: tree, rules: rules)) : changes.rows(tree: tree, rules: rules, under: focus)
        changeShrank = changes.usesHistory ? changes.rows(tree: tree, rules: rules, shrinking: true, under: focus) : []
    }

    // MARK: Drawing

    func relayout(_ transition: RingTransition) {
        // What's under the pointer says something different in another view: it's said again with the new picture.
        refreshRing(transition, repoint: true)
        if view == .copies { refreshCopyGroups() }
        refreshStory()
    }

    /// The ring drawn again for what's on screen now: the disk, or what it will be while ⌥ is held, in this view's colours,
    /// with the mode's selection striped. It moves from the last picture as `transition` says, or as `move` says when the
    /// folder in the middle changed. With `repoint`, what's pointed at is said again: it means something else now.
    func refreshRing(_ transition: RingTransition, move: SunburstMove? = nil, repoint: Bool = false) {
        guard let tree else { return }
        let chains = shownChains()
        // A folder collapsed into another has no piece of its own: you're in the one it's drawn as.
        if let chains, chains.drawn(focus) != focus { focus = chains.drawn(focus) }
        let after = previewingAfter ? planNumbers.after : nil
        // Whatever the view, the ring stripes what the mode has selected.
        let planned = mode == .backup ? backupPlanned() : plannedTest()
        chart.change(transition) {
            chart.tree = MapTree(tree, after: after, chains: chains)
            // On both disks, Backed Up colours by where things are, so a folder's stretches show their place's colour.
            chart.parts = tree.parts(ringSizes, byPlace: showsPair && view == .copies, by: sortBy)
            chart.isMarked = after == nil ? planned : nil
            chart.calmsTinyPieces = view == .map || showsPair
            if repoint { chart.refreshPointer() }
            if let move {
                chart.setFocus(focus, move)
            } else if chart.focus != focus {
                chart.setFocus(focus, .plain(transition))
            }
        }
        // The picture on screen, rather than the one while ⌥ is held, sets what the Rings menu offers.
        if after == nil {
            let layout = engine.layout
            if ringsDrawn != layout.rings { ringsDrawn = layout.rings }
            if ringReach != layout.reach { ringReach = layout.reach }
        }
        // Both disks for where you are, ready for when Backup is chosen.
        if mode == .freeUp { prepareBothDisks() }
    }

    /// Which view's names go around the ring: both of Backup's sides, and its Copies, are named as the map is.
    var labelLens: Lens { showsPair || (view == .copies && mode == .backup) ? .map : view }

    /// The ring for the disks this window shows, with what Headroom does its own way. It asks the model what it needs when it
    /// needs it, so nothing here is set again as the view or the mode changes.
    private func makeChart() -> SunburstChart<MapTree> {
        let chart = SunburstChart(
            tree: MapTree.empty, name: { [weak self] in self?.ringName($0) ?? "" }, sizeText: formatBytes,
            engine: engine, appears: false)
        chart.colours = { [weak self] tree, _ in self?.colorer(tree.disk) ?? { _ in .zero } }
        chart.showsGlow = showsGlow
        chart.namer = HeadroomNames(model: self)
        chart.lighting = { [weak self] node in self?.lighting(pointingAt: node) }
        chart.onPoint = { [weak self] pointed in self?.pointed(at: pointed) }
        chart.onClick = { [weak self] click in self?.handle(click) ?? false }
        chart.onBack = { [weak self] in
            self?.goUp()
            return true
        }
        chart.onKey = { [weak self] event in self?.mapKey(event) ?? false }
        chart.menu = { [weak self] node in
            guard let self, let thing = self.thing(onRing: node) else { return nil }
            return self.menu(for: thing)
        }
        // ⌘-click copies the name of what's under it, and that's all it does.
        chart.onCommandClick = { [weak self] node in
            if let self, let thing = self.thing(onRing: node) { self.copyName(of: thing) }
        }
        // The map reaches under the toolbar, so along the top and on empty background it moves the window. It has the
        // keyboard from the start, so Esc and Space simply work.
        chart.movesWindow = true
        chart.takesKeyboardFocus = true
        // To VoiceOver the map is a group of what's in the folder you're in, biggest first, each with its size and its share
        // of the folder. Pressing one does what a click does: a folder opens, a file is selected.
        chart.accessibilityKind = UIText.VoiceOver.diskMap
        chart.accessibilityTitle = { [weak self] in
            guard let self else { return UIText.VoiceOver.diskMapUntitled }
            return UIText.VoiceOver.mapTitle(self.focus == 0 ? self.volume?.shownName : self.ringName(self.focus))
        }
        chart.describe = { [weak self] piece, share in
            (self?.displayName(piece: piece) ?? "", UIText.VoiceOver.piece(formatBytes(piece.size), Int((share * 100).rounded())))
        }
        chart.labelInsets = Self.labelInsets(ring)
        chart.calm = calmForView
        chart.glow = glowForView
        chart.place(center: ring.center, radius: ring.radius, size: CGSize(width: ring.mapWidth, height: ring.windowHeight))
        return chart
    }

    /// Whether both sides of Backup are what's on screen.
    var showsPair: Bool { pair != nil && pair?.tree === tree }

    private func colorer(_ tree: DiskTree) -> RingLayout.Colorer {
        // Both disks: in Backed Up, where each thing is; in Map, the map's own colours on both halves.
        if let pair, pair.tree === tree { return view == .copies ? { pair.colour($0) } : mirroredColorer(pair) }
        // Backed Up with no drive to compare with is the map.
        switch view == .copies && mode == .backup ? Lens.map : view {
        case .map, .freeUp, .backup:
            let colours = RingColours(tree: tree, focus: focus, memory: colourMemory, palette: palette)
            ringColours = colours
            return { colours.lab($0).linearP3 }
        case .changes:
            guard let changes else { return Lenses.kindColorer(tree: tree) }
            return Lenses.changeColorer(tree: tree, changes: changes)
        case .copies:
            guard let copies, copies.scanID == tree.scanID else { let quiet = Palette.quiet.linearP3; return { _ in quiet } }
            return Lenses.copiesColorer(map: copies, tree: tree)
        }
    }

    /// Each thing on both halves in the colour its copy in the map has, so the Mac's half looks as the map does and the same
    /// thing on the drive looks the same. What the Mac doesn't have takes its folder's colour.
    private func mirroredColorer(_ pair: PairPicture) -> RingLayout.Colorer {
        guard let real = bareTree, Int(pair.realFolder) < real.count else { return { pair.colour($0) } }
        let colours = RingColours(tree: real, focus: pair.realFolder, memory: colourMemory, palette: palette)
        let nodes = pair.tree.nodes
        return { node in
            if node == pair.macSide || node == pair.driveSide || node == 0 { return pair.colour(node) }
            var at = node
            var colour = SIMD3<Float>(0.24, 0.25, 0.29)
            while at != 0, at != pair.macSide, at != pair.driveSide {
                if let r = pair.realOf[at] { colour = colours.lab(r).linearP3; break }
                if let other = pair.counterpart(at), let r = pair.realOf[other] { colour = colours.lab(r).linearP3; break }
                at = nodes[Int(at)].parent
            }
            return pair.dimmed(colour, node)
        }
    }

    /// A row's dot in the panel: the same colour as its piece on the ring.
    func mapColor(_ node: UInt32) -> Lab? { ringColours?.lab(node) }

    func setRing(_ geometry: RingGeometry) {
        guard geometry != ring else { return }
        ring = geometry
        let insets = Self.labelInsets(geometry)
        if chart.labelInsets != insets { chart.labelInsets = insets }
        chart.place(center: geometry.center, radius: geometry.radius, size: CGSize(width: geometry.mapWidth, height: geometry.windowHeight))
    }

    /// Where names around the ring may go: below the toolbar, and above the drive row at the bottom, kept clear.
    private static func labelInsets(_ ring: RingGeometry) -> EdgeInsets {
        EdgeInsets(top: ring.top + 18, leading: 0, bottom: 26 + DriveRow.height + 14, trailing: 0)
    }

    /// Works out the link story for what the panel is showing. It takes a moment, so it never holds up the zoom.
    private func refreshStory() {
        guard let tree, !tree.links.isEmpty else { story = nil; return }
        let node = selected ?? focus
        guard node != 0, !tree.nodes[Int(node)].has(NodeFlag.synthetic) else { story = nil; return }
        // Only the last one asked for is wanted: moving through folders quickly doesn't leave a pass over every link on the
        // disk running for each one passed.
        storyTask?.cancel()
        storyTask = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { Accounting.story(node, in: tree) }.value
            guard let self, !Task.isCancelled, (self.selected ?? self.focus) == node else { return }
            self.story = found
        }
    }

    // MARK: Names

    /// A piece's name, as you'd say it: the app's name for a cache.
    func displayName(_ node: UInt32) -> String {
        if let cached = nameCache[node] { return cached }
        guard let tree else { return "" }
        let n = tree.nodes[Int(node)]
        var name = tree.name(node)
        if n.has(NodeFlag.ruleRoot), rules.rule(n.rule).namedByBundleID {
            name = UIText.RingNames.appCache(Wins.appName(forFolder: name))
        }
        nameCache[node] = name
        return name
    }

    func displayName(piece p: Piece) -> String {
        guard tree != nil else { return "" }
        return p.isSmaller ? UIText.Middle.smallerItems : ringName(p.node)
    }

    /// A folder's name on the ring. Collapsed with the folders it's nearly all of, it's named with the last of them too:
    /// "storyboard › boards", or "LLM › … › 78" with folders in between.
    func ringName(_ node: UInt32) -> String {
        guard let links = shownChains()?.chain(node)?.links, let last = links.last else { return displayName(node) }
        return UIText.Middle.chain(displayName(node), displayName(last), between: links.count - 1)
    }

    /// The folders the ring draws collapsed, with View › Compact Folders on: on the map, once it's whole. Worked out
    /// once for each version of the map.
    func shownChains() -> FolderChains? {
        guard compactFolders, let tree, !tree.isPartial, !showsPair else { return nil }
        // Kept for the map itself, which is never changed where it is (`draftTree`): coming back from Backup shows the same
        // map again, and the chains made from it still hold.
        if let made = madeChains, made.chains.tree === tree, made.edits == mapEdits { return made.chains }
        let chains = FolderChains(tree)
        madeChains = (chains, mapEdits)
        return chains
    }

    /// The folder the ring draws for this one: the first of the chain it's collapsed into, or itself.
    func drawnFolder(_ node: UInt32) -> UInt32 { shownChains()?.drawn(node) ?? node }

    // MARK: Pointer

    /// What the ring lit as pointed at changed: under the pointer, from a name or a row, or the card's. The middle of the
    /// ring, the list and the inspector say what it is.
    private func pointed(at pointed: SunburstPointed?) {
        linksTask?.cancel()
        let layout = engine.layout
        guard let pointed, let tree, pointed.piece < layout.pieces.count else {
            if view == .copies { hotCopyGroup = nil }
            hover = nil
            hotBox = nil
            hotRow = nil
            hoverLetGo?.cancel()
            hoverLetGo = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(80))
                guard let self, !Task.isCancelled else { return }
                self.showHover(atOnce: true)
            }
            return
        }
        let index = pointed.piece
        let p = layout.pieces[index]
        // The list says so too: one set of data, shown two ways.
        if mode == .freeUp, let at = reclaim?.rowIndex(of: p.node), let id = reclaim?.rowIDs[at] {
            hotRow = id
            hotBox = boxOfRow[id]
        } else {
            hotRow = nil
            hotBox = nil
        }
        // In Copies, the set under the pointer: its row in the inspector lights up too.
        if view == .copies { hotCopyGroup = copySet(at: p)?.id }
        var info = describe(p, index: index, tree: tree)
        hover = info
        showHover()
        // Whether its files also have another path, and when it was last used, are worked out off the main thread once
        // the pointer has rested there a moment, and the line shows them when they're ready. Pointing at something else
        // stops it, so a pointer on its way across the ring asks for nothing.
        let wantsLinks =
            !info.inTrash && !p.isSmaller && !p.role.isSpace && !tree.links.isEmpty && tree.nodes[Int(p.node)].flags & NodeFlag.synthetic == 0
        if hasFullAccess, wantsLinks || info.tellsUse {
            let node = p.node, bytes = p.size, tellsUse = info.tellsUse
            linksTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
                let work = Task.detached(priority: .userInitiated) {
                    LastUse.find(node, bytes: bytes, links: wantsLinks, use: tellsUse, in: tree)
                }
                let found = await withTaskCancellationHandler {
                    await work.value
                } onCancel: {
                    work.cancel()
                }
                guard let self, found.links != nil || found.use != nil, !Task.isCancelled, self.hover?.pieceIndex == index else { return }
                info.links = found.links
                if let use = found.use { info.note = use }
                self.hover = info
                self.showHover()
            }
        }
    }

    /// The middle says what's under the pointer. A pointer on its way across the ring is on something new far more often
    /// than anyone can read, and every change of the text costs the window a pass of layout and drawing (about 3 ms,
    /// measured), which is what made the ring's light stutter behind the pointer. So the text changes at most twenty times a
    /// second: at once when it hasn't just changed, and otherwise as soon as it may, to whatever is under the pointer by
    /// then. The ring's own light never waits.
    private func showHover(atOnce: Bool = false) {
        hoverLetGo?.cancel()
        hoverLetGo = nil
        guard hoverShown != hover else { return }
        let wait = hoverShownAt + 0.05 - CACurrentMediaTime()
        if atOnce || wait <= 0 {
            hoverPending?.cancel()
            hoverPending = nil
            hoverShown = hover
            hoverShownAt = CACurrentMediaTime()
        } else if hoverPending == nil {
            hoverPending = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard let self, !Task.isCancelled else { return }
                self.hoverPending = nil
                // Off the ring by now: letting go has its own, later moment.
                if self.hover != nil { self.showHover(atOnce: true) }
            }
        }
    }

    /// How a thing under the pointer lights the ring, beyond itself and what's inside it: nothing elsewhere. On both disks,
    /// in Map, what in it is backed up takes the colour Backed Up gives it; Backed Up, and Copies, colour what they're about
    /// already.
    private func lighting(pointingAt node: UInt32) -> SunburstLighting? {
        guard view == .map, let tree, let pair, pair.tree === tree else { return nil }
        let backedUp = pair.backedUp
        return SunburstLighting(tint: PairPlace.both.colour, tints: { backedUp.contains($0) })
    }

    /// A click on the ring or a name, as Headroom means it. The middle goes back out, or with the card open, shows the folder
    /// you're in; a click away from the ring lets go of what's selected, or closes the card.
    private func handle(_ click: SunburstClick) -> Bool {
        switch click.target {
        case .centre:
            if look != nil { showInLook(focus, steppingIn: false) } else { goUp() }
        case .nothing:
            if look != nil { closeLook() } else { selected = nil }
        case .piece(let p):
            self.click(piece: p.piece, count: click.count)
        case .label(let p):
            openLabel(piece: p.piece, count: click.count)
        }
        return true
    }

    /// The map's keys. In Free Up the keyboard steps through the list: nothing here does anything until you clean.
    private func mapKey(_ event: NSEvent) -> Bool {
        if mode == .freeUp, handlePlanKey(event) { return true }
        // Escape and Delete are the chart's: they go back, through `onBack`.
        switch event.keyCode {
        case 49:  // space selects; with shift, the card
            if event.modifierFlags.contains(.shift) { toggleLook() } else { spaceSelect() }
        default: return false
        }
        return true
    }

    private func describe(_ p: Piece, index: Int, tree: DiskTree) -> HoverInfo {
        var info = describeLines(p, index: index, tree: tree)
        info.icon = p.isSmaller ? .symbol("ellipsis") : centreIcon(p.node)
        info.titles = chart.nameForms(ofPiece: index, full: info.title)
        return info
    }

    private func describeLines(_ p: Piece, index: Int, tree: DiskTree) -> HoverInfo {
        // Both sides: where it is. Which half it's in says which side you're pointing at.
        if let pair, pair.tree === tree, !p.isSmaller, var place = pair.places[p.node] {
            // A folder cut into stretches: this stretch's place is that of what it's over.
            let pieces = engine.layout.pieces
            if p.isStretch, index + 1 < pieces.count, pieces[index + 1].parent == Int32(index), let first = pair.places[pieces[index + 1].node] {
                place = first
            }
            return HoverInfo(
                pieceIndex: index, node: p.node, title: displayName(piece: p), bytes: p.size, share: "",
                note: place.title(drive: pair.driveName))
        }
        // A moved file, drawn from its note: where it is now.
        if !p.isSmaller, let ghost = tree.ghosts[p.node], tree.isGhost(p.node) {
            let connected = drive(of: ghost) != nil
            return HoverInfo(
                pieceIndex: index, node: p.node, title: ghost.name, bytes: ghost.size,
                share: UIText.Middle.onDriveNow(ghost.driveName, connected: connected),
                note: UIText.Middle.movedAgo(LastUse.ago(ghost.moved, now: Date())))
        }
        // In Copies the line under the size says what it is there: an extra copy, the copy that stays, how much is extra.
        if view == .copies, mode == .freeUp, !p.isSmaller, let copies, copies.scanID == tree.scanID,
            let text = copies.note(for: p.node, total: p.size, in: tree)
        {
            return HoverInfo(pieceIndex: index, node: p.node, title: displayName(piece: p), bytes: p.size, share: "", note: text)
        }
        let n = tree.nodes[Int(p.node)]
        let base = tree.totals[Int(focus)]
        let percent = base > 0 ? Double(p.size) / Double(base) * 100 : 0
        let percentText = percent >= 10 ? String(format: "%.0f%%", percent) : String(format: "%.1f%%", percent)
        var share = focus == 0 ? UIText.Middle.shareOfDisk(percentText) : UIText.Middle.shareOf(percentText, ringName(focus))
        if tree.isPartial, !p.isSmaller {
            if p.node == tree.hidden { share = UIText.Middle.notScannedYet } else if tree.isStillGrowing(p.node) { share = UIText.Middle.soFar }
        }
        var note = ""
        var tellsUse = false
        var shrank = false
        let ownShape = p.node == tree.free || p.node == tree.hidden
        if view == .changes, let changes, changes.isUntouched {
            // All of it, or how much of it. A piece that's been touched says when, as it would on the map.
            let untouched = changes.value(of: p.node)
            if untouched > 0 {
                // The window is in the panel, so a part only needs saying how much: the whole line has to fit in the middle.
                note =
                    Double(untouched) >= Double(p.size) * 0.999
                    ? UIText.Middle.untouchedFor(changeWindow.span) : UIText.Middle.untouchedSize(formatBytes(UInt64(untouched)))
            } else if !ownShape, !p.isSmaller, p.role != .unreadable, !(tree.isPartial && tree.isStillGrowing(p.node)) {
                share = ""
                tellsUse = !(n.has(NodeFlag.synthetic) || (n.rule != 0 && rules.rule(n.rule).tier == .handsOff))
            }
        } else if view == .changes, let changes {
            let delta = changes.value(of: p.node)
            if delta > 0 {
                note = UIText.Middle.grewBy(formatBytes(UInt64(delta)), changes.shortCaption)
            } else if delta < 0 {
                note = UIText.Middle.shrankBy(formatBytes(UInt64(-delta)), changes.shortCaption)
                shrank = true
            }
        } else if !ownShape, !p.isSmaller, p.role != .unreadable, !(tree.isPartial && tree.isStillGrowing(p.node)) {
            // The ring already shows its share. Once the pointer rests, the line says when it was last used, except on
            // macOS's own parts, which have nothing to add.
            share = ""
            if let path = tree.path(p.node), LastUse.isInTrash(PathMath.visible(path), home: NSHomeDirectory()) {
                return HoverInfo(
                    pieceIndex: index, node: p.node, title: displayName(piece: p), bytes: p.size,
                    share: "", note: LastUse.trashLine, inTrash: true)
            }
            let leftAlone = n.has(NodeFlag.synthetic) || (n.rule != 0 && rules.rule(n.rule).tier == .handsOff)
            tellsUse = !leftAlone
        }
        return HoverInfo(
            pieceIndex: index, node: p.node, title: displayName(piece: p), bytes: p.size,
            share: share, note: note, tellsUse: tellsUse, shrank: shrank)
    }

    /// Lights up one thing from the panel or a label, as if the pointer were on it.
    func highlight(node: UInt32?) {
        chart.point(at: node)
    }

    /// Lights up many things at once: every node_modules on the disk. Whatever is too small to draw lights what holds it.
    func highlight(nodes: [UInt32]) {
        chart.highlight(nodes, gathered: .held)
    }

    /// Works out what this click means for a double-click. The first click on a folder has already gone in, so what's under the
    /// pointer at the second isn't what you meant: `ignore`. The second click on the same file opens it, as in the Finder.
    private func noteClick(on p: Piece, in tree: DiskTree, count: Int) -> (ignore: Bool, opensFile: Bool) {
        if count >= 2, Date().timeIntervalSince(zoomedAt) < NSEvent.doubleClickInterval { return (true, false) }
        let n = tree.nodes[Int(p.node)]
        let isFile = !p.isSmaller && !n.has(NodeFlag.free) && (!n.has(NodeFlag.directory) || n.firstChild == 0) && tree.path(p.node) != nil
        let opens = count == 2 && isFile && clickedFile == p.node
        clickedFile = isFile ? p.node : nil
        return (false, opens)
    }

    /// A click on the ring opens what's there, whatever the mode: a folder zooms in, a file is shown in the inspector and a
    /// double-click opens it. Selecting for Free Up or Backup is Space, the list's ticks or the card, never a click, so
    /// the ring can always be browsed.
    func click(piece index: Int, count: Int = 1) {
        guard let tree, index < engine.layout.pieces.count else { return }
        let p = engine.layout.pieces[index]
        let n = tree.nodes[Int(p.node)]
        let meaning = noteClick(on: p, in: tree, count: count)
        guard !meaning.ignore else { return }
        // With the card open, a click shows that piece in the card, and a double-click goes there.
        if look != nil {
            guard !p.isSmaller, tree.path(p.node) != nil else {
                closeLook()
                return
            }
            if count < 2 {
                showInLook(p.node, steppingIn: false)
                return
            }
            closeLook()
            if n.has(NodeFlag.directory), n.firstChild != 0 {
                zoom(into: p.node, from: p)
            } else {
                selected = p.node
                showPanel(true)
                if meaning.opensFile { open(NamedThing(p.node)) }
            }
            return
        }
        open(piece: index)
        // A moved file is only a note here now: there's nothing to open.
        if meaning.opensFile, !tree.isGhost(p.node) { open(NamedThing(p.node)) }
    }

    /// A name around the ring opens what it names, in every view. Selecting is for the ring itself, so that reading a name
    /// can't select anything for the Trash.
    private func openLabel(piece index: Int, count: Int = 1) {
        guard let tree, index < engine.layout.pieces.count else { return }
        let p = engine.layout.pieces[index]
        let meaning = noteClick(on: p, in: tree, count: count)
        guard !meaning.ignore else { return }
        closeLook()
        chart.point(at: nil)
        open(piece: index)
        if meaning.opensFile { open(NamedThing(p.node)) }
    }

    private func open(piece index: Int) {
        guard let tree, index < engine.layout.pieces.count else { return }
        let p = engine.layout.pieces[index]
        let n = tree.nodes[Int(p.node)]
        // Free space opens nothing, and doesn't change the mode.
        if n.has(NodeFlag.free) { return }
        if p.isSmaller {
            if p.node != focus { zoom(into: p.node) }
            return
        }
        if !n.has(NodeFlag.directory) || n.firstChild == 0 {
            selected = p.node
            showPanel(true)
            return
        }
        if let pair, pair.tree === tree, focus == 0 {
            // A half is that side alone: the Mac's map, or the drive's backup folder. The middle goes back to both.
            if p.node == pair.macSide || p.node == pair.driveSide {
                if tree.totals[Int(p.node)] == 0 {
                    showTip(p.node == pair.driveSide ? UIText.Messages.nothingHereOn(pair.driveName) : UIText.Messages.nothingHereOnThisMac)
                } else {
                    zoom(into: p.node, from: p)
                }
                return
            }
            // A folder opens as both disks again: that folder on the Mac beside its backup. A folder only on the drive opens on
            // its half.
            if let mine = pair.isOnDrive(p.node) ? pair.counterpart(p.node) : p.node, let real = pair.realOf[mine] {
                showBothDisks(of: real)
                return
            }
        }
        zoom(into: p.node, from: p)
    }

    /// Both disks again, for this folder in the map.
    func showBothDisks(of real: UInt32) {
        guard let pair, pair.tree === tree, real != focusBeforePair else { return }
        focusBeforePair = real
        applyGhosts()
    }

    func zoom(into node: UInt32, from piece: Piece? = nil) {
        // A folder collapsed into another opens as the piece it's drawn in.
        let node = drawnFolder(node)
        guard node != focus else { return }
        let source = piece ?? engine.layout.piece(of: node).map { engine.layout.pieces[$0] }
        trail.append(focus)
        focus = node
        selected = nil
        zoomedAt = Date()
        refreshRing(.settle, move: .into(source))
        if view == .copies { refreshCopyGroups() }
        refreshStory()
        readFocusFirst()
    }

    func goUp() {
        if selected != nil {
            selected = nil
            return
        }
        // At the top of both disks, up is the folder the Mac's half is in, as both disks again.
        if let pair, pair.tree === tree, focus == 0, let real = bareTree, let here = focusBeforePair, here != 0 {
            showBothDisks(of: real.nodes[Int(here)].parent)
            return
        }
        guard let tree, focus != 0 else { return }
        if let back = trail.popLast() {
            go(to: back, keepingTrail: true)
            return
        }
        go(to: tree.nodes[Int(focus)].parent, keepingTrail: true)
    }

    /// The folder this one is in, as the Finder's Enclosing Folder goes, however you got here. Esc instead goes back out the
    /// way you came in. Like Esc, it lets go of what's selected first.
    func goToEnclosingFolder() {
        if selected != nil {
            selected = nil
            return
        }
        guard let tree, focus != 0 else { return }
        let up = drawnFolder(tree.nodes[Int(focus)].parent)
        if trail.last == up { trail.removeLast() }
        go(to: up, keepingTrail: true)
    }

    func go(to node: UInt32, keepingTrail: Bool = false) {
        let node = drawnFolder(node)
        guard node != focus else { return }
        if !keepingTrail { trail = [] }
        let old = focus
        focus = node
        selected = nil
        zoomedAt = Date()
        // The piece that holds where you were tells the zoom which way to go.
        refreshRing(.settle, move: .outFrom(old))
        if view == .copies { refreshCopyGroups() }
        refreshStory()
        readFocusFirst()
    }

    /// A view or a mode, whichever it is.
    func setLens(_ new: Lens) {
        if new.isAction { setMode(new) } else { setView(new) }
    }

    /// How the ring is drawn. The panel, and what's selected, stay as they are.
    func setView(_ new: Lens) {
        guard !new.isAction, new != view else { return }
        closeLook()
        view = new
        rememberWindow()
        hotCopyGroup = nil
        chart.calm = calmForView
        chart.glow = glowForView
        // Moved files and both sides are drawn on the Map only. A new picture drawn for them already has this view's colours.
        let redrawn = (showGhosts || showDriveSide || bareTree != nil) && applyGhosts()
        if !redrawn { relayout(.recolor) }
        if new == .copies { refreshCopies() }
        // Changes and Copies want the whole picture, so now you're waiting on the scan.
        if tree?.isPartial == true, !scanIsHurrying { activeScan?.scanner.setHurry(new != .map) }
    }

    /// How far the ring steps back in each view. Backed Up, Copies' place in Backup, is as bright as the map.
    private var calmForView: Float { view == .map || (view == .copies && mode == .backup) ? 1 : (view == .copies ? 0.55 : 0) }

    /// How much the ring glows: less in Changes, where colour says what changed.
    private var glowForView: Float { view == .changes ? 0.35 : 1 }

    /// What you're doing. Each mode keeps its own selection.
    func setMode(_ new: Lens) {
        guard new.isAction, new != mode else { return }
        closeLook()
        mode = new
        rememberWindow()
        selected = nil
        showPanel(true)
        pointing = nil
        pointedThing = nil
        hotBox = nil
        hotRow = nil
        if new == .freeUp, !plan.isEmpty { runChecks() }
        chart.calm = calmForView
        if new == .freeUp, view == .copies { refreshCopies() }
        if new == .backup { refreshDrives() }
        // A new picture drawn for both disks, or for the map back in their place, already stripes this mode's selection.
        let redrawn = (showGhosts || showDriveSide || bareTree != nil) && applyGhosts()
        if !redrawn { relayout(.recolor) }
    }

    // MARK: Taking things out of the picture

    /// The map on screen is never changed where it is: hovering, the suggestions, the checks and Copies read it on other
    /// threads, and a scan may be refreshing from it. A change is made to a copy, which `showDraft` then puts in its place.
    /// The copy has the same folder numbers, so everything that holds one carries on. Nil while a scan is still filling
    /// the map in, when nothing may be taken out of it.
    private func draftTree() -> DiskTree? {
        guard let tree, !tree.isPartial else { return nil }
        if let draft, draft.scanID == tree.scanID { return draft }
        mapEdits += 1
        draft = tree.copy()
        return draft
    }

    /// Puts the changed copy on screen. False when there was nothing to show.
    @discardableResult func showDraft() -> Bool {
        guard let changed = draft else { return false }
        draft = nil
        // Another map took its place meanwhile.
        guard changed.scanID == tree?.scanID else { return false }
        tree = changed
        treeVersion += 1
        return true
    }

    /// Whether the map on screen is the one this was started on, with or without things taken out since.
    func isOnScreen(_ other: DiskTree?) -> Bool { other != nil && tree?.scanID == other?.scanID }

    /// Takes something out of the picture, and into the Trash piece, in the copy that `showDraft` shows. If you were looking
    /// inside it, you step back to the folder that held it. What another copy still holds stays on the disk, and shows up there.
    func takeOut(_ node: UInt32, trueBytes: UInt64? = nil) -> UInt64 {
        // Already in the Trash: taking it out again would count it twice, and putting it back twice would loop.
        guard let tree = draftTree(), !tree.nodes[Int(node)].has(NodeFlag.gone) else { return 0 }
        let bytes = tree.totals[Int(node)]
        let real = min(trueBytes ?? bytes, bytes)
        var stay = focus
        if stay != 0, tree.isInside(stay, node) {
            stay = tree.nodes[Int(node)].parent
            trail = []
        }
        if let chosen = selected, tree.isInside(chosen, node) { selected = nil }
        var stillHeld: UInt32?
        if real &+ 1_000_000 < bytes { stillHeld = Accounting.otherCopies(of: [node], in: tree).folders.first }
        tree.remove(node)
        if let trash = trashNode(in: tree) { tree.add(real, to: trash) }
        let heldBy = stillHeld ?? tree.hidden
        tree.add(bytes &- real, to: heldBy)
        takenOut.append((node, real, tree.scanID, heldBy, bytes &- real))
        // Nothing left to show here.
        while stay != 0, tree.totals[Int(stay)] == 0 { stay = tree.nodes[Int(stay)].parent }
        if stay != focus { focus = stay }
        return real
    }

    /// Puts back everything `takeOut` took, newest first, in the copy that `showDraft` shows. False when the map on screen
    /// isn't the one they were taken from, and the disk has to be read again instead.
    func putBackWhatWasTakenOut() -> Bool {
        guard let tree, !takenOut.isEmpty, takenOut.allSatisfy({ $0.scanID == tree.scanID }), let draft = draftTree() else { return false }
        let trash = trashNode(in: draft)
        for entry in takenOut.reversed() {
            if let trash { draft.subtract(entry.bytes, from: trash) }
            if let held = entry.heldBy { draft.subtract(entry.heldBytes, from: held) }
            draft.restore(entry.node)
        }
        takenOut = []
        return true
    }

    /// The Trash has that much less in it, and the disk that much more free, in the copy that `showDraft` shows.
    func moveFromTrashToFree(_ bytes: UInt64) {
        guard bytes > 0, let draft = draftTree() else { return }
        if let trash = trashNode(in: draft) { draft.subtract(bytes, from: trash) }
        draft.add(bytes, to: draft.free)
    }

    func trashNode(in tree: DiskTree) -> UInt32? {
        // By the name on disk: the one shown may be made up.
        if tree.home != 0 { return tree.child(of: tree.home, named: ".Trash") }
        // On any other disk it's a folder at the top of the disk.
        for top in tree.children(0) where tree.nodes[Int(top)].has(NodeFlag.anchor) {
            if let trashes = tree.child(of: top, named: ".Trashes") { return trashes }
        }
        return nil
    }

    func openTrash() {
        NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"))
    }

    func openApp(bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func openSoftwareUpdate() { openSystemSettings("com.apple.Software-Update-Settings.extension") }

    func openFullDiskAccess() { openSystemSettings("com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") }

    func openAutomationSettings() { openSystemSettings("com.apple.preference.security?Privacy_Automation") }

    private func openSystemSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }

    static let accessGuideDeclinedKey = "accessGuideDeclined"

    /// Without Full Disk Access, the guide to it opens at launch, unless you said not now to it in this version.
    private static var guideAtLaunch: Bool {
        showsGuide(
            declined: UserDefaults.standard.string(forKey: accessGuideDeclinedKey), version: Updater.currentNumber,
            scripted: ScriptRunner.path != nil, locked: actsLocked)
    }

    /// A scripted check only shows it when it acts as if access were off.
    nonisolated static func showsGuide(declined: String?, version: String, scripted: Bool, locked: Bool) -> Bool {
        (!scripted || locked) && declined != version
    }

    /// A scripted check with --locked acts as if Full Disk Access were off, to see what that looks like.
    private static let actsLocked = ScriptRunner.path != nil && CommandLine.arguments.contains("--locked")

    /// Whether every folder may be read. Without Full Disk Access, the ones macOS guards are left alone, so no prompt ever
    /// comes up: Full Disk Access is the one thing Headroom asks for.
    private static func mayReadEverything() -> Bool { !actsLocked && DiskScan.hasFullDiskAccess() }

    // MARK: Search

    /// What a search was for, on which map as it was then.
    private struct SearchKey: Equatable {
        let query: SearchQuery
        let tree: ObjectIdentifier
        let version: Int
        let count: Int
        let folder: UInt32

        /// Whether what this found is all there is to look among for the next: the same map, unchanged, the same folder,
        /// and a search that narrows this one (`SearchQuery.narrows`).
        func narrows(_ next: SearchKey) -> Bool {
            tree == next.tree && version == next.version && count == next.count && folder == next.folder && next.query.narrows(from: query)
        }
    }

    /// The folder a search looks in: the one it keeps to while the ring shows a file it found, or the one in view.
    var searchScope: UInt32 {
        let scope = searchKeptTo ?? focus
        return Int(scope) < (tree?.count ?? 0) ? scope : 0
    }

    /// The map and the small files, at once and off the main thread, shown together when both are done. A search still
    /// going when there's a newer one is dropped, and until the newer one is done the last one's finds stay shown.
    /// `typed` when only the text may have changed: the same text again is left alone, and a search that narrows the last
    /// looks only among what it found. Anything else that changes what's found searches it all again. What's listed is the
    /// first in the order chosen, worked out here too: 100,000 finds by name take tens of milliseconds to put in order.
    func runSearch(typed: Bool = false) {
        guard let tree else { return }
        let text = searchText.trimmingCharacters(in: .whitespaces)
        let query = SearchQuery(text)
        // Only what's in the folder the search keeps to, which is the one in view unless a file it found is.
        let folder = searchScope
        let key = SearchKey(query: query, tree: ObjectIdentifier(tree), version: treeVersion, count: tree.count, folder: folder)
        if typed, key == searchStarted { return }
        searchStop?.set()
        guard text.count >= 2, !query.isEmpty else {
            searchStarted = nil
            searchShown = nil
            isSearchRunning = false
            searchResults = []
            searchListed = []
            searchBytes = 0
            searchCursor = nil
            smallFound = nil
            chart.clearHighlight()
            return
        }
        searchStarted = key
        let earlier = typed && searchShown?.narrows(key) == true ? searchResults : nil
        let small = smallFilesPlan(on: tree)
        let earlierSmall = smallFound
        let order = sortBy
        let stop = StopFlag()
        searchStop = stop
        isSearchRunning = true
        Task.detached(priority: .userInitiated) {
            let began = DispatchTime.now()
            async let onMap =
                earlier.map { Search.narrow($0, to: query, in: tree) } ?? Search.run(query, in: tree, within: folder, stop: stop)
            let smallFiles: SmallFileResults?
            if case .search(let catalogue, let map, let place) = small {
                let found = catalogue.search(query, in: map, within: place, after: earlierSmall, dates: order == .date, stop: stop)
                guard let found else { return }
                smallFiles = found
            } else {
                smallFiles = nil
            }
            let smallDone = DispatchTime.now()
            let found = await onMap
            let listed = Search.first(Search.listed, of: found, by: order, in: tree)
            let bytes = Search.bytes(of: found, in: tree)
            let done = DispatchTime.now()
            await MainActor.run {
                guard !stop.isSet else { return }
                self.isSearchRunning = false
                // Another map took its place meanwhile: that one is searched.
                guard self.tree === tree else {
                    if self.isSearching { self.runSearch() }
                    return
                }
                self.searchMilliseconds = Double(done.uptimeNanoseconds - began.uptimeNanoseconds) / 1e6
                self.smallSearchMilliseconds = Double(smallDone.uptimeNanoseconds - began.uptimeNanoseconds) / 1e6
                self.searchShown = key
                self.searchResults = found
                self.searchListed = listed
                self.searchBytes = bytes
                self.highlight(nodes: Array(found.prefix(400)))
                self.show(smallFiles, for: small)
                self.placeCursor(fresh: typed)
            }
        }
    }

    /// The folder a search is narrowed to, by name: the one in view. On both disks, at their top, the folder they're of.
    /// Nil for the whole disk.
    var searchFolderName: String? {
        let scope = searchScope
        if let pair, pair.tree === tree, scope == 0 || scope == pair.macSide {
            return pair.realFolder == 0 ? nil : bareTree.map { $0.name(pair.realFolder) } ?? (pair.macPath as NSString).lastPathComponent
        }
        return scope == 0 ? nil : displayName(scope)
    }

    // MARK: Small files

    /// How a search finds small files: not at all, not here and why, or in this catalogue, of this map, in this folder.
    private enum SmallFilesPlan: Sendable {
        case off
        case gap(SmallFilesGap)
        case search(SmallFileCatalogue, DiskTree, UInt32)
    }

    private func smallFilesPlan(on tree: DiskTree) -> SmallFilesPlan {
        guard searchesSmallFiles else { return .off }
        guard let (map, folder) = smallFilesPlace(on: tree) else { return .gap(.onDrive) }
        guard let catalogue = catalogue(for: map) else { return .gap(.notRead) }
        return .search(catalogue, map, folder)
    }

    /// What a search found among the small files, or why it found nothing. Each is set only when it changes, as setting
    /// it at all redraws the inspector.
    private func show(_ found: SmallFileResults?, for plan: SmallFilesPlan) {
        switch plan {
        case .off: break
        case .gap(let gap): if smallFilesGap != gap { smallFilesGap = gap }
        case .search: if smallFilesGap != nil { smallFilesGap = nil }
        }
        if found != nil || smallFound != nil { smallFound = found.map(placedOnScreen) }
    }

    /// The map the small files were catalogued with, under the picture on screen, and the folder in view on it. Moved files
    /// drawn back in are added after the map's own nodes, so the numbers are the same. Both disks number the Mac's half anew,
    /// and the drive's half has no catalogue: nil there.
    private func smallFilesPlace(on tree: DiskTree) -> (DiskTree, UInt32)? {
        let folder = Int(searchScope) < tree.count ? searchScope : 0
        guard let map = bareTree, catalogue(for: tree) == nil else { return (tree, folder) }
        if let pair, pair.tree === tree {
            if folder != 0 && pair.isOnDrive(folder) { return nil }
            return (map, folder == 0 || folder == pair.macSide ? pair.realFolder : pair.realOf[folder] ?? pair.realFolder)
        }
        return tree.ghostBase == UInt32(map.count) && Int(folder) < map.count ? (map, folder) : (tree, folder)
    }

    /// With both disks drawn, each file's folder on the Mac's half, by its path, or the nearest folder drawn.
    private func placedOnScreen(_ found: SmallFileResults) -> SmallFileResults {
        guard let pair, pair.tree === tree else { return found }
        var placed = found
        for i in placed.top.indices {
            var path = placed.top[i].folderPath
            var node: UInt32?
            while node == nil, path.count > 1 {
                node = pair.macNode(for: path)
                path = (path as NSString).deletingLastPathComponent
            }
            placed.top[i].onScreen = node ?? pair.macSide
        }
        return placed
    }

    /// Edit › Search Small Files. Turned on, the disk is read again from the start, quietly, because the names are
    /// written down as it's read. Turned off, the catalogues go.
    func setSearchesSmallFiles(_ on: Bool) {
        guard on != searchesSmallFiles else { return }
        searchesSmallFiles = on
        searchStop?.set()
        if on {
            if isScanning { restartScan() } else { scan(readAll: true) }
        } else {
            catalogues = []
            smallFound = nil
            SmallFiles.removeAll()
        }
        if isSearching { runSearch() }
    }

    func catalogue(for tree: DiskTree) -> SmallFileCatalogue? { catalogues.first { $0.matches(tree) } }

    private func loadCatalogue(for tree: DiskTree) {
        guard searchesSmallFiles, let catalogue = SmallFileCatalogue.load(volume: tree.volumeName, for: tree) else { return }
        keep(catalogue)
    }

    /// A new map's catalogue, kept with the one for the map on screen until the new map replaces it.
    private func keep(_ catalogue: SmallFileCatalogue) {
        // Turned off while the scan was writing it.
        guard searchesSmallFiles else {
            SmallFiles.removeAll()
            return
        }
        catalogues = catalogues.filter { old in tree.map(old.matches) ?? false } + [catalogue]
    }
}

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// For progress that's reported far more often than anyone can see: says yes at most once in each interval, from any thread.
final class Pace: @unchecked Sendable {
    private let lock = NSLock()
    private let interval: TimeInterval
    private var last = 0.0

    init(every interval: TimeInterval = 0.1) { self.interval = interval }

    func isDue() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        guard now - last >= interval else { return false }
        last = now
        return true
    }
}

final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
}

final class MenuTarget: NSObject {
    static let shared = MenuTarget()
    @objc func run(_ sender: NSMenuItem) { (sender.representedObject as? MenuAction)?.run() }
}

// MARK: Ghosts

extension AppModel {
    /// The real map, without ghosts: what everything that counts, selects or changes anything goes by.
    var workTree: DiskTree? { bareTree ?? tree }

    /// Draws moved files where they were, in Backup, when Show Moved Files is on, or takes them away again. The picture
    /// with them is for looking at: a clean, a move, a scan or another view puts the real map back first.
    /// Says whether it drew a new picture. `refreshed`: the map was just read again, so both disks of the same folder glide.
    @discardableResult func applyGhosts(refreshed: Bool = false) -> Bool {
        guard let real = workTree else { return false }
        // Both disks are Backup's own picture, in Map and Backed Up.
        let inBackup = mode == .backup && (view == .map || view == .copies) && !isCleaning && !real.isPartial
        if inBackup, showDriveSide, let destination = backup.destination {
            // Unplugged, the drive's half is what was read there last.
            let drive = connected(destination.drive)
            return showPair(
                of: real, on: drive.map { BackupDestination(drive: $0, folder: destination.folder) } ?? destination, online: drive != nil,
                refreshed: refreshed)
        }
        pairTask?.cancel()
        let wasPair = pair != nil
        if wasPair { keepPairShown() }
        pair = nil
        // Whatever was on screen, the real map or a picture made from it, what follows reads the one that's there now.
        var changed = false
        if wasPair, tree !== real {
            tree = real
            // What was noted in the picture of both sides is numbered for it, not for the map.
            selected = nil
            trail = []
            if let back = focusBeforePair, Int(back) < real.count { focus = back }
            focusBeforePair = nil
            changed = true
        }
        let wanted = showGhosts && inBackup
        if wanted, let picture = real.withGhosts(movedNotes) {
            tree = picture
            bareTree = real
            changed = true
        } else if tree !== real {
            tree = real
            changed = true
        }
        guard changed else { return false }
        nameCache = [:]
        treeVersion += 1
        if let tree { resolvePlanSynchronously(in: tree) }
        // The map in place of both disks is another picture. Moved files shown or hidden on the same map only change it.
        relayout(wasPair ? .replace : .recolor)
        // What a search found is numbered for the picture it was made in.
        if isSearching { runSearch() }
        return true
    }

    /// The folder you're in and the same folder on Backup's drive, as two halves. The drive is read in the background; the
    /// picture goes on screen when it's ready, if it's still wanted. One made ahead goes on screen at once.
    /// Says whether both disks are on screen now, a new picture: false when they already were, or are still being made.
    @discardableResult private func showPair(of real: DiskTree, on destination: BackupDestination, online: Bool, refreshed: Bool = false) -> Bool {
        guard let place = pairPlace(of: real, on: destination) else { return false }
        if let pair, pair.macPath == place.macPath, pair.drivePath == place.drivePath, pair.online == online, tree === pair.tree { return false }
        pairTask?.cancel()
        let notes = movedNotes, ghosts = showGhosts
        if let ready = readyPair, ready.fits(real: real, place: place, online: online, ghosts: ghosts, notes: notes) {
            readyPairTask?.cancel()
            installPair(ready, refreshed: refreshed)
            if ScriptRunner.path != nil { print("both disks on screen at once") }
            return true
        }
        let name = destination.drive.name, listing = destination.drive.id, mount = destination.drive.mountPath
        let stop = LockedFlag()
        let asked = CACurrentMediaTime()
        pairTask = Task { [weak self] in
            await withTaskCancellationHandler {
                let built = await Task.detached(priority: .userInitiated) {
                    let began = CACurrentMediaTime()
                    let made = PairPicture.build(
                        real: real, macFolder: place.folder, macPath: place.macPath, drivePath: place.drivePath, driveName: name,
                        notes: notes, ghosts: ghosts, online: online, listingID: listing, mount: mount, stop: stop)
                    if ScriptRunner.path != nil { print(String(format: "both disks built in %.0f ms", (CACurrentMediaTime() - began) * 1000)) }
                    return made
                }.value
                guard let self, let built, !Task.isCancelled, self.workTree === real, self.mode == .backup, self.view == .map || self.view == .copies,
                    self.showDriveSide, !self.isCleaning
                else { return }
                self.installPair(ReadyPair(real: real, place: place, online: online, ghosts: ghosts, notes: notes.map(\.notePath), picture: built))
                // For a check: how long both disks took to be on screen after they were asked for.
                if ScriptRunner.path != nil { print(String(format: "both disks on screen after %.0f ms", (CACurrentMediaTime() - asked) * 1000)) }
            } onCancel: {
                stop.value = true
            }
        }
        return false
    }

    /// Which folder both disks are shown at, and where that is on each side: the folder you're in, or the top of the disk.
    private func pairPlace(of real: DiskTree, on destination: BackupDestination) -> PairPlaceOnDisks? {
        Self.pairPlace(of: real, at: focusBeforePair ?? focus, on: destination)
    }

    /// The same for a folder of that map, `realFocus`.
    private nonisolated static func pairPlace(of real: DiskTree, at realFocus: UInt32, on destination: BackupDestination) -> PairPlaceOnDisks? {
        var folder = realFocus
        // A group of macOS's own parts isn't a folder on the disk: its top stands for it.
        if folder != 0, real.nodes[Int(folder)].has(NodeFlag.synthetic), !real.nodes[Int(folder)].has(NodeFlag.anchor) { folder = 0 }
        // At the top, the whole disk beside the whole of this Mac's backup folder.
        guard let raw = folder == 0 ? (real.rootPath.isEmpty ? "/" : real.rootPath) : real.path(folder) else { return nil }
        let visible = PathMath.visible(raw)
        var drivePath = BackupPaths.onDrive(visible, under: destination.root)
        while drivePath.count > 1, drivePath.hasSuffix("/") { drivePath.removeLast() }
        return PairPlaceOnDisks(folder: folder, macPath: raw, drivePath: drivePath)
    }

    /// What it takes to make both disks for a new map off the main thread: the folder they're shown at, by its path, and the
    /// drive's half as it is now.
    struct PairOrder: Sendable {
        let keepPath: String?
        let destination: BackupDestination
        let online: Bool
        let ghosts: Bool
        let notes: [MovedNote]
    }

    /// The order for a new map's pair while both disks are on screen; nil when they aren't.
    private func pairOrder(for newTree: DiskTree) -> PairOrder? {
        guard mode == .backup, view == .map || view == .copies, showDriveSide, !isCleaning, let pair, pair.tree === tree,
            let bare = bareTree, bare.rootPath == newTree.rootPath, let destination = backup.destination
        else { return nil }
        let drive = connected(destination.drive)
        let realFocus = focusBeforePair ?? 0
        return PairOrder(
            keepPath: realFocus == 0 ? nil : bare.path(realFocus),
            destination: drive.map { BackupDestination(drive: $0, folder: destination.folder) } ?? destination, online: drive != nil,
            ghosts: showGhosts, notes: movedNotes)
    }

    /// Both disks for a new map, as `showPair` makes them, at the same folder if it's still there.
    nonisolated static func makePair(_ order: PairOrder, of real: DiskTree) -> ReadyPair? {
        let focus = order.keepPath.flatMap { real.find(path: $0) } ?? 0
        guard let place = pairPlace(of: real, at: focus, on: order.destination) else { return nil }
        let drive = order.destination.drive
        guard
            let built = PairPicture.build(
                real: real, macFolder: place.folder, macPath: place.macPath, drivePath: place.drivePath, driveName: drive.name,
                notes: order.notes, ghosts: order.ghosts, online: order.online, listingID: drive.id, mount: drive.mountPath,
                stop: LockedFlag())
        else { return nil }
        return ReadyPair(real: real, place: place, online: order.online, ghosts: order.ghosts, notes: order.notes.map(\.notePath), picture: built)
    }

    /// Both disks on screen, in place of the map. `refreshed`: made from the map just read again.
    private func installPair(_ ready: ReadyPair, refreshed: Bool = false) {
        let built = ready.picture
        // Both disks of the same folder, read again, glide to the new numbers. Any other pair is another picture.
        // By path: a folder's number in the map changes from one scan to the next.
        let glides =
            refreshed
            && pairShown.map {
                $0.place.macPath == ready.place.macPath && $0.place.drivePath == ready.place.drivePath && $0.online == ready.online
            } == true
        if focusBeforePair == nil { focusBeforePair = focus }
        // What's picked on the drive stays picked: in this folder as it is now, or dropped if it's gone; elsewhere as it was.
        driveSelection = driveSelection.compactMap { file in
            guard file.path.hasPrefix(built.drivePath + "/") else { return file }
            return built.driveNode(path: file.path).flatMap { built.driveFile($0) }
        }
        tree = built.tree
        bareTree = ready.real
        pair = built
        pairShown = ready
        focus = 0
        selected = nil
        trail = []
        nameCache = [:]
        treeVersion += 1
        resolvePlanSynchronously(in: built.tree)
        // Another picture: both disks in place of the map, or of another folder's pair.
        relayout(glides ? .settle : .replace)
        // Both disks of the folder you clicked: a search lists what's in it.
        if isSearching { runSearch() }
    }

    /// Both disks made a moment after the map or the folder you're in stops changing in Free Up, in the background, so
    /// they're ready when Backup is chosen.
    private func prepareBothDisks() {
        guard mode == .freeUp, view == .map || view == .copies, showDriveSide, !isCleaning, let real = workTree, !real.isPartial,
            let destination = backup.destination, connected(destination.drive) == nil, !memoryWasShort
        else { return }
        if memoryWatch == nil {
            let watch = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
            watch.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.letGoOfReadyPair() } }
            watch.resume()
            memoryWatch = watch
        }
        if let ready = readyPair, ready.real !== real { readyPair = nil }
        guard let place = pairPlace(of: real, on: destination) else { return }
        let notes = movedNotes, ghosts = showGhosts
        if readyPair?.fits(real: real, place: place, online: false, ghosts: ghosts, notes: notes) == true { return }
        readyPairTask?.cancel()
        let name = destination.drive.name, listing = destination.drive.id, mount = destination.drive.mountPath
        let stop = LockedFlag()
        readyPairTask = Task { [weak self] in
            await withTaskCancellationHandler {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                let built = await Task.detached(priority: .utility) {
                    PairPicture.build(
                        real: real, macFolder: place.folder, macPath: place.macPath, drivePath: place.drivePath, driveName: name,
                        notes: notes, ghosts: ghosts, online: false, listingID: listing, mount: mount, stop: stop)
                }.value
                guard let self, let built, !Task.isCancelled, self.workTree === real else { return }
                self.readyPair = ReadyPair(real: real, place: place, online: false, ghosts: ghosts, notes: notes.map(\.notePath), picture: built)
            } onCancel: {
                stop.value = true
            }
        }
    }

    /// Both disks made ahead, let go: memory is short.
    func letGoOfReadyPair() {
        memoryWasShort = true
        readyPairTask?.cancel()
        readyPair = nil
    }

    /// Backup's picture going off screen is kept, made from what was read on the drive last, for when Backup comes back.
    private func keepPairShown() {
        if let shown = pairShown, !shown.online, !memoryWasShort { readyPair = shown }
        pairShown = nil
    }

    /// The real map back on screen, before anything that changes it.
    func dropGhosts() {
        pairTask?.cancel()
        if pair != nil { keepPairShown() }
        pair = nil
        guard let real = bareTree else { return }
        let wasPair = focusBeforePair != nil
        tree = real
        if wasPair {
            selected = nil
            trail = []
        }
        if let back = focusBeforePair, Int(back) < real.count { focus = back }
        focusBeforePair = nil
        nameCache = [:]
        treeVersion += 1
        if let tree { resolvePlanSynchronously(in: tree) }
        if isSearching { runSearch() }
    }
}
