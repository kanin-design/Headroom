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

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    @ObservationIgnored let scanState = ScanSession()
    @ObservationIgnored let mapWork = MapWork()
    @ObservationIgnored let pairWork = PairWork()
    @ObservationIgnored var memoryWatch: DispatchSourceMemoryPressure?
    /// Avoid reading ahead again for the rest of a session that encountered memory pressure.
    @ObservationIgnored var memoryWasShort = false
    var firstScanBegan: Date? { scanState.firstScanBegan }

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
    /// All tree changes pass this boundary. Node numbers only identify files within their own map. `real` is the map a
    /// picture of both disks was made from: it's still there behind the picture, and so is what was worked out from it.
    func installTree(_ next: DiskTree?, madeFrom real: DiskTree? = nil) {
        if let previous = tree, previous !== next {
            mapWork.storyTask?.cancel()
            mapWork.linksTask?.cancel()
            if previous.scanID != next?.scanID {
                resetSearch()
                draft = nil
                mapWork.clickedFile = nil
                let map = real ?? next
                if copiesScanID != map?.scanID { clearCopies() }
                if mapWork.madeChains?.chains.tree.scanID != map?.scanID { mapWork.madeChains = nil }
            }
        }
        tree = next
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
            dropCursor()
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
    @ObservationIgnored var factsCache: [UInt32: (words: String, at: TimeInterval)] = [:]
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
    /// How what's in a folder is ordered, on the ring and in its lists: View › Sort By, and the toolbar's button. Kept for
    /// next time, as the rings are.
    var sortBy = AppModel.preferences.sortBy() {
        didSet {
            guard sortBy != oldValue else { return }
            Self.preferences.save(sortBy: sortBy)
            relayout(.settle)
            // A search lists the first of what it found in this order.
            if isSearching { runSearch() }
        }
    }
    /// View › Compact Folders: a folder that is nearly all one subfolder is drawn as one piece with it. Off, every
    /// folder is a piece of its own. Kept for next time, as Sort By is.
    var compactFolders = AppModel.preferences.compactFolders() {
        didSet {
            guard compactFolders != oldValue else { return }
            Self.preferences.save(compactFolders: compactFolders)
            relayout(.settle)
        }
    }
    /// How the rings are sized, picked in View › Rings and kept for the next launch.
    var ringSizes = RingSizes.saved {
        didSet {
            guard ringSizes != oldValue else { return }
            ringSizes.save(changedFrom: oldValue)
            relayout(.settle)
        }
    }
    /// The map's colours, one of SunburstKit's palettes. A scripted copy starts from the default and keeps nothing.
    var palette = AppModel.preferences.palette() {
        didSet {
            guard palette != oldValue else { return }
            Self.preferences.save(palette: palette)
            chart.redraw(.recolor)
        }
    }
    /// Whether the map glows.
    var showsGlow = AppModel.preferences.showsGlow() {
        didSet {
            guard showsGlow != oldValue else { return }
            Self.preferences.save(showsGlow: showsGlow)
            chart.showsGlow = showsGlow
        }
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
    /// Which rows of each long list were in sight (`LongRows`), so a list you come back to is made with those at once.
    @ObservationIgnored var rowsInSight: [String: Range<Int>] = [:]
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
    @ObservationIgnored var copiesRevision = 0
    @ObservationIgnored var duplicateMemory = DuplicateMemory()

    // Planned actions
    var plan = PlanList()
    /// Goes up whenever the plan changes, so anything showing a tick redraws, even when what it asks is cached out of sight.
    var planVersion = 0
    /// How much of each row in Free Up is selected.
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
    @ObservationIgnored let windowHidden = LockedFlag()
    @ObservationIgnored var lastPlanItems: [PlanItem] = []
    /// What the last move to a drive took, so Undo can select it for Backup again.
    @ObservationIgnored var lastBackupItems: [BackupItem] = []
    @ObservationIgnored var pendingCleaned: [CleanedThing] = []
    /// Why things didn't go in the last clean, by planned thing. It shows on the list until you say try again.
    @ObservationIgnored var cleanFailures: [String: CheckProblem] = [:]
    @ObservationIgnored var lastCleanFrame = Date.distantPast
    @ObservationIgnored var lastCleanSave = Date.distantPast
    var otherCopies: [String: OtherCopy] = [:]
    /// The row in the inspector's list the keyboard is on, by its `ListStop`. The panel scrolls to it; a row asks
    /// `listCursor` whether it's the one.
    var cursorRow: String? { didSet { listCursor.light(cursorRow) } }
    @ObservationIgnored let listCursor = LitRow()
    /// Where the pointer lay when the cursor last moved.
    @ObservationIgnored var cursorMouse = CGPoint.zero

    /// What Select recommended left out because something was using it. Offered again once you've been away, or the
    /// suggestions are worked out anew.
    var recommendedInUse: Set<String> = []

    // Changes
    var changeWindow: ChangeWindow = .days(7)
    var changeRows: [ChangeRow] = []
    var changeTotal: Int64 = 0
    var changeCaption = ""
    /// The same said short, for the middle of the ring: "since 17 Nov", "since the last scan", "in the last 7 days".
    var changeSince = ""
    /// What got smaller, when there's an earlier scan to compare with.
    var changeShrank: [ChangeRow] = []
    /// Which of the two lists shows all it has: "grew" (or what's new, or untouched), "shrank".
    var changesListedInFull: Set<String> = []
    /// Whether Changes compares with an earlier scan, or goes by file dates.
    var changeUsesHistory = false
    var history: [HistoryPoint] = []

    // Search
    var searchText = ""
    /// Whether the search field in the toolbar has the keyboard, as ⌘F gives it. The small files' names are read in
    /// then, while the text is typed.
    var searchActive = false {
        didSet {
            guard searchActive, !oldValue, !memoryWasShort, !catalogues.isEmpty else { return }
            let catalogues = catalogues
            Task.detached(priority: .userInitiated) { for catalogue in catalogues { catalogue.warm() } }
        }
    }
    var searchPage = SearchPage()
    var searchResults: [UInt32] { searchPage.results }
    /// The first of what the search found on the map, in the order chosen (`Search.first`): what the inspector lists.
    var searchListed: [UInt32] { searchPage.listed }
    /// How much what the search found on the map takes, a folder and what's found inside it counted once.
    var searchBytes: UInt64 { searchPage.bytes }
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
    var searchesSmallFiles = AppModel.preferences.searchesSmallFiles() {
        didSet { Self.preferences.save(searchesSmallFiles: searchesSmallFiles) }
    }
    /// Why the small files aren't listed, if they aren't, and what the search found among them.
    var smallFilesGap: SmallFilesGap? { searchPage.gap }
    var smallFound: SmallFileResults? { searchPage.small }
    var listedSmallFiles: [SmallFile] { searchPage.sortedSmall }
    var searchRows: [SearchRow] { searchPage.rows }
    /// The catalogues of the map on screen and of the one about to replace it.
    @ObservationIgnored var catalogues: [SmallFileCatalogue] = []
    @ObservationIgnored var searchWork = SearchWork()
    var isSearchRunning: Bool { searchWork.stop != nil }
    /// How long the last search took, all of it and the small files' part, in milliseconds.
    @ObservationIgnored var searchMilliseconds = 0.0
    @ObservationIgnored var smallSearchMilliseconds = 0.0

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
    /// How many times the drives have been read, so an answer that comes late doesn't replace a newer one.
    @ObservationIgnored var driveReads = 0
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
    /// How many things the both-disks picture made ahead holds, if it's made: for a script to check.
    var readyPairCount: Int? { pairWork.readyPair?.picture.tree.count }
    /// Where you were on the real map before both sides were shown, to go back to.
    @ObservationIgnored var focusBeforePair: UInt32?
    @ObservationIgnored var backupCandidatesMemo: BackupCandidatesMemo?
    /// What each selected file's warning said, for the map it was worked out on.
    @ObservationIgnored var backupWarningMemo: (version: Int, said: [String: String?])?
    @ObservationIgnored var backupSummaryMemo: (version: Int, items: [BackupItem], summary: BackupSummary)?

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
    /// The startup disk's change journal, collected from where the map on screen was read, so that a refresh only reads
    /// what has changed since.
    @ObservationIgnored var journal: ChangeJournal.Watcher?
    /// The name under the pointer, off the ring: a row, a label, the path under the ring.
    @ObservationIgnored var pointedThing: NamedThing?
    @ObservationIgnored var reclaim: ReclaimMap?
    @ObservationIgnored var changes: ChangeMap?
    /// Which scan's numbering the Changes map uses.
    @ObservationIgnored var changesScanID: UUID?
    /// Whether a complete map is already on its way to the screen, for launch and scripts.
    var mapsOnTheirWay: Int { scanState.delivery.isPending ? 1 : 0 }
    @ObservationIgnored var cacheLoadMilliseconds = 0.0
    /// How the last scan went about it, for a scripted check.
    @ObservationIgnored var lastScanNote = ""
    @ObservationIgnored weak var mapView: MapHostView?

    // MARK: Taking things out of the picture

    /// The map on screen is never changed where it is: hovering, the suggestions, the checks and Copies read it on other
    /// threads, and a scan may be refreshing from it. A change is made to a copy, which `showDraft` then puts in its place.
    /// The copy has the same folder numbers, so everything that holds one carries on. Nil while a scan is still filling
    /// the map in, when nothing may be taken out of it.
    func draftTree() -> DiskTree? {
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
        installTree(changed)
        treeVersion += 1
        return true
    }
}
