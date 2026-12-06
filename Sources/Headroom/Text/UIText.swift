/// Every piece of text Headroom shows, in one place, so wording is changed here and nowhere else.
///
/// Grouped by where it shows, in the order you meet it: words used in several places for the same thing (`Shared`), the
/// menu bar (with what Copy List copies), the right-click menu, the toolbar, the middle of the ring, the names on the ring,
/// the path bar, the drive row, the inspector (Free Up and its checks, Backup, Changes, Copies, Search), the bar under Free
/// Up's list, the card, the small windows, messages and tips, Free Up's catalog, kinds of file (for agents), and what only
/// VoiceOver reads. Within a group, in the order it appears on screen. The ring's own words are in SunburstKit's
/// `SunburstText`.
///
/// One entry is one thing. The same word for two unrelated things is two entries. A text with something filled in is a
/// function that returns the whole sentence; its comment shows what a call gives. A few are drawn in two parts because only
/// one part shortens or is greyer ("of 5 GB" under a size, " · 2 GB" after a name); their comments say so.
enum UIText {

    // MARK: - Shared

    /// Words that mean the same thing wherever they show: change one and every place changes with it.
    enum Shared {
        /// The Map view's name. The toolbar's View switch, and View › Map.
        static let map = "Map"
        /// The Changes view's name. The toolbar's View switch, and View › Changes.
        static let changes = "Changes"
        /// The Copies view's name in Free Up. The toolbar's View switch, View › Copies, and the first line of what Copy List
        /// copies there.
        static let copies = "Copies"
        /// The Copies view's name in Backup, where it shows what's backed up. The toolbar's View switch, and View › Backed Up.
        static let backedUp = "Backed Up"
        /// The Free Up mode's name. The toolbar's Mode switch, View › Free Up, and the first line of what Copy List copies.
        static let freeUp = "Free Up"
        /// The Backup mode's name. The toolbar's Mode switch, and View › Backup.
        static let backup = "Backup"

        /// Going back to the folder you were in before. The toolbar's back button (title and tooltip), Go › Back, and the
        /// card's back button.
        static let back = "Back"
        /// Going forward again after Back. The toolbar's forward button (title and tooltip), and Go › Forward.
        static let forward = "Forward"

        /// Opening the file or folder in its app. File › Open, and the right-click menus on the ring and in lists (Small Files).
        static let open = "Open"
        /// Showing the file or folder in a Finder window. File › Show in Finder, the card, the right-click menus, and the
        /// button in an opened Free Up row.
        static let showInFinder = "Show in Finder"
        /// The card for what's selected. File › Quick Look, and the right-click menus.
        static let quickLook = "Quick Look"
        /// Copying the name of what's selected. Edit › Copy Name, and the right-click menus.
        static let copyName = "Copy Name"
        /// Copying the full path of what's selected. Edit › Copy Path, and the right-click menus (Small Files too).
        static let copyPath = "Copy Path"
        /// The menu of ways to delete what's selected: File › Delete, and the button under the Map's panel title.
        static let delete = "Delete"
        /// Sends it to the Trash: the Delete menu (File › Delete, and right-click › Delete), and File › Move to Trash with
        /// nothing selected.
        static let moveToTrash = "Move to Trash"
        /// Sends it to another disk instead of the Trash when you clean: a Free Up row's button and right-click menu, and
        /// right-click on the ring. moveTo("Spare") → "Move to Spare"
        static func moveTo(_ disk: String) -> String { "Move to \(disk)" }
        /// Undoing the last clean or move. Edit › Undo, the message after a clean, and the bar at the bottom.
        static let undo = "Undo"
        /// Reading the whole disk again at full speed. File › Scan Again, and the toolbar's button (title and tooltip).
        static let scanAgain = "Scan Again"

        /// How a folder's contents are ordered, on the ring and in its lists. View › Sort By, and the toolbar's menu.
        static let sortBy = "Sort By"
        /// Sort By's choice: by name. View › Sort By › Name, and the toolbar's Sort By picker.
        static let sortByName = "Name"
        /// Sort By's choice: newest first. View › Sort By › Date Modified, and the toolbar's Sort By picker.
        static let sortByDate = "Date Modified"
        /// Sort By's choice: biggest first. View › Sort By › Size, and the toolbar's Sort By picker.
        static let sortBySize = "Size"

        /// The app's name: the main window's title (in the Window menu and Mission Control), and the About window's heading
        /// and what VoiceOver calls its icon.
        static let appName = "Headroom"
        /// The About window: Headroom › About Headroom, and the window's title.
        static let aboutHeadroom = "About Headroom"
        /// Looks for a new version now: Headroom › Check for Updates…, and the About window's button.
        static let checkForUpdates = "Check for Updates…"

        /// The Mac's half of both disks in Backup: its name on the ring and in the path bar, and on the room bar of the drive
        /// half's card.
        static let thisMac = "This Mac"
        /// The same inside a sentence: "Frees 2 GB on this Mac", on the cards for what's selected in Free Up and Backup.
        static let thisMacInText = "this Mac"
        /// The disk shown, before its name is known: the disk selector's title, the room bar on Free Up's card, and the name
        /// Copy Name copies for the whole disk.
        static let disk = "Disk"
        /// Backup's location while its drive is unplugged: under its name in the drive row, and at the end of the room bar on
        /// Backup's card.
        static let notConnected = "Not connected"
        /// The tooltip on a name you can click to copy: the path bar's last step, and the inspector's title.
        static let clickToCopyName = "Click to copy the name"

        /// Clears what's selected in the mode you're in: the bar under Free Up's list, and Backup's.
        static let deselectAll = "Deselect all"
        /// The bar under Free Up's list, and Backup's, with nothing selected.
        static let nothingSelected = "Nothing selected"
        /// What the checks are holding back: the bar under Free Up's list, and the heading of that part of the list.
        static let needsAttention = "Needs attention"
        /// The bar under Free Up's list, and Backup's Large Files, Copies and Small Files, until the scan has finished.
        static let waitingForScan = "Waiting for the scan"
        /// Stops what's running: a clean, in the bar under Free Up's list, and a move or copy, in Backup's.
        static let stop = "Stop"
        /// Headroom can't read the whole disk yet: the card over the map, and Free Up's and Copies' panels.
        static let needsFullDiskAccess = "Needs Full Disk Access"

        // Sizes and counts, as the lists and the ring write them

        /// What cleaning or moving something gives back. frees("3.20 GB") → "Frees 3.20 GB"
        static func frees(_ size: String) -> String { "Frees \(size)" }
        /// The same, and where. frees("3.20 GB", on: "this Mac") → "Frees 3.20 GB on this Mac"
        static func frees(_ size: String, on place: String) -> String { "Frees \(size) on \(place)" }
        /// When it gives back nothing. Also the warning on a file in Backup's list whose other copy stays on this Mac.
        static let freesNothing = "Frees nothing"
        /// The same, and where. freesNothing(on: "this Mac") → "Frees nothing on this Mac"
        static func freesNothing(on place: String) -> String { "Frees nothing on \(place)" }
        /// A count in thousands. countThousands(12) → "12K"
        static func countThousands(_ count: Int) -> String { "\(count)K" }
        /// A count in millions. countMillions("1.2") → "1.2M"
        static func countMillions(_ count: String) -> String { "\(count)M" }
        /// Stands for folders left out of a path that's too long: the path bar's folded steps, and short paths in the lists
        /// ("~/…/renders").
        static let leftOutFolders = "…"
        /// Between facts on one line: the card's facts, a move's progress and how it ended. "1920 × 1080 · 24 fps"
        static let factsSeparator = " · "
        /// How long ago, under a minute. (Longer is the system's own wording: "3 days ago".)
        static let justNow = "just now"
        /// Which copy stays: pointing at an extra copy in Copies, and under a Free Up row made by Delete in Copies.
        /// duplicateOf("~/Movies/film.mov") → "Duplicate of ~/Movies/film.mov"
        static func duplicateOf(_ path: String) -> String { "Duplicate of \(path)" }
    }

    // MARK: - Menu bar

    /// The menu bar's own items, menu by menu. Items that are also elsewhere are in `Shared`.
    enum Menu {
        // Headroom menu

        /// Opens the Agents window. Headroom › Agents…
        static let agents = "Agents…"

        // File menu

        /// Adds what's selected to Free Up's list, or takes it off. File › Delete › Select or Deselect in Free Up.
        static let selectOrDeselect = "Select or Deselect in Free Up"
        /// File › Move to Trash, naming what's selected. moveToTrashNamed("Old Projects") → "Move “Old Projects” to Trash"
        static func moveToTrashNamed(_ name: String) -> String { "Move “\(name)” to Trash" }

        // Edit menu

        /// Edit › Redo.
        static let redo = "Redo"
        /// Edit › Cut, for text fields.
        static let cut = "Cut"
        /// Copies the list shown in the inspector as text. Edit › Copy List.
        static let copyList = "Copy List"
        /// Edit › Paste, for text fields.
        static let paste = "Paste"
        /// Edit › Select All, for text fields.
        static let selectAll = "Select All"
        /// Puts the cursor in the search field. Edit › Find.
        static let find = "Find"

        // View menu

        /// A folder that is nearly all one subfolder drawn as one piece with it, on or off. View › Compact Folders.
        static let compactFolders = "Compact Folders"
        /// The submenu for how wide the rings are. View › Rings.
        static let rings = "Rings"
        /// Rings of the same width. View › Rings › Standard Widths.
        static let standardWidths = "Standard Widths"
        /// Rings narrowing outward. View › Rings › Tapered Widths.
        static let taperedWidths = "Tapered Widths"
        /// Ring widths set by what's in them. View › Rings › Adaptive Widths.
        static let adaptiveWidths = "Adaptive Widths"
        /// The submenu of colour palettes for the map. View › Palette.
        static let palette = "Palette"
        /// Turns the ring's glow on or off. View › Glow.
        static let glow = "Glow"
        /// Lets search find files too small to be on the map. View › Search Small Files.
        static let searchSmallFiles = "Search Small Files"
        /// Search Small Files' tooltip.
        static let searchSmallFilesHelp = "Also find files under 1 MiB, which aren't on the map"
        /// Shows files Backup moved to another drive where they were. View › Show Moved Files.
        static let showMovedFiles = "Show Moved Files"
        /// Whether a move leaves a note where the file was. View › Leave Notes for Moved Files.
        static let leaveNotes = "Leave Notes for Moved Files"

        // Go menu

        /// Goes to the folder the one in the middle is in. Go › Enclosing Folder.
        static let enclosingFolder = "Enclosing Folder"
        /// Goes back to the top of the disk. Go › Back to the Whole Disk.
        static let backToWholeDisk = "Back to the Whole Disk"

        // Help menu

        /// Opens Headroom's help page. Help › Headroom Help.
        static let headroomHelp = "Headroom Help"

        /// What Edit › Copy List puts on the clipboard: a title line, then the inspector's list, one row a line.
        enum CopyList {
            /// The title while searching. searchTitle("raw", found: "12", in: nil) → "\"raw\": 12 found";
            /// searchTitle("raw", found: "12", in: "Documents") → "\"raw\": 12 found in Documents"
            static func searchTitle(_ text: String, found: String, in folder: String?) -> String {
                folder.map { "\"\(text)\": \(found) found in \($0)" } ?? "\"\(text)\": \(found) found"
            }
            /// The title in Backup. backupTitle(to: "Spare › Headroom") → "Backup to Spare › Headroom"; with no location → "Backup"
            static func backupTitle(to destination: String?) -> String { destination.map { "Backup to \($0)" } ?? "Backup" }
            /// A moved file's line in Backup's list. movedLine("~/Movies/film.mov", "Spare") → "Moved: ~/Movies/film.mov → Spare"
            static func movedLine(_ path: String, _ drive: String) -> String { "Moved: \(path) → \(drive)" }
            /// The title in Copies, inside a folder. copiesIn("Documents") → "Copies in Documents"
            static func copiesIn(_ folder: String) -> String { "Copies in \(folder)" }
            /// What a set of duplicates gives back, at the end of its line. back("2 GB") → "2 GB back"
            static func back(_ size: String) -> String { "\(size) back" }
        }
    }

    // MARK: - Right-click menu

    /// The menu on a right-click on the ring, a name or a list row. Items that are also in the menu bar are in `Shared`.
    enum ContextMenu {
        /// Copy Path, for several things at once.
        static let copyPaths = "Copy Paths"
        /// Opens a Terminal window in the folder.
        static let openInTerminal = "Open in Terminal"
        /// Searches for everything with the same name.
        static let findOthersWithThisName = "Find Others With This Name"
        /// Goes to a place that shares its space: a hard link or clone elsewhere. goTo("~/Movies") → "Go to ~/Movies"
        static func goTo(_ place: String) -> String { "Go to \(place)" }
        /// Delete's submenu, in place of its items, for a protected folder.
        static let protectedFolder = "Protected folder: open it to choose items"
        /// The same for a protected file.
        static let protected = "Protected"
        /// Delete's submenu, under Move to Trash: what it really gives back. freesOnceEmptied("2 GB") →
        /// "Frees 2 GB once the Trash is emptied"
        static func freesOnceEmptied(_ size: String) -> String { "Frees \(size) once the Trash is emptied" }
        /// The same when other copies keep some of it. freesSharedWith("200 MB", "~/Movies") →
        /// "Frees 200 MB: hardlinked or cloned with ~/Movies"
        static func freesSharedWith(_ size: String, _ place: String) -> String { "Frees \(size): hardlinked or cloned with \(place)" }
        /// Delete's submenu: adds it to the list of the mode you're in (Free Up's or Backup's).
        static let select = "Select"
        /// The same once it's on the list.
        static let deselect = "Deselect"
    }

    // MARK: - Toolbar

    /// The window's toolbar, left to right. Back, Forward, the views' and modes' names, Scan Again and Sort By are in
    /// `Shared`.
    enum Toolbar {
        /// What VoiceOver calls the switch of views (Map, Changes, Copies).
        static let viewSwitch = "View"
        /// What VoiceOver calls the switch of modes (Free Up, Backup).
        static let modeSwitch = "Mode"
        /// The tooltip on Backed Up, the Copies view's name in Backup.
        static let backedUpHelp = "Backed up or not"
        /// The tooltip on the Sort By menu.
        static let sortByHelp = "Sort by name, date modified or size"
        /// The tooltip on Scan Again.
        static let scanAgainHelp = "Rescan everything at full speed"
        /// The button that closes the inspector, and its tooltip, while it's open.
        static let hideInspector = "Hide Inspector"
        /// The button that opens the inspector, and its tooltip, while it's closed.
        static let showInspector = "Show Inspector"
        /// The search field's placeholder.
        static let search = "Search"
        /// The tooltip on Map in the View switch.
        static let mapHelp = "Disk usage by kind"
        /// The tooltip on Changes.
        static let changesHelp = "Recent changes and untouched files"
        /// The tooltip on Copies.
        static let copiesHelp = "Duplicates, hardlinks, clones and symlinks"
        /// The tooltip on Free Up in the Mode switch.
        static let freeUpHelp = "Free up space, safest first"
        /// The tooltip on Backup.
        static let backupHelp = "Move big files to another drive"
    }

    // MARK: - Middle of the ring

    /// The lines under the big number in the middle of the ring, view by view. The number itself is a size.
    enum Middle {
        // The whole disk, at rest

        /// Under the free space, at the top of the disk. freeOfDisk("494 GB") → "free of 494 GB"
        static func freeOfDisk(_ capacity: String) -> String { "free of \(capacity)" }
        /// How full the disk is, beside it. diskFull("62") → "62% full"
        static func diskFull(_ percent: String) -> String { "\(percent)% full" }
        /// How free space changed since a day ago, after an arrow up or down. The Map at the top of the disk.
        /// freeChangeSinceYesterday("5.2 GB") → "5.2 GB since yesterday"
        static func freeChangeSinceYesterday(_ size: String) -> String { "\(size) since yesterday" }
        /// The same, over days. freeChangeInDays("5.2 GB", 3) → "5.2 GB in 3 days"
        static func freeChangeInDays(_ size: String, _ days: Int) -> String { "\(size) in \(days) days" }
        /// The same, over weeks. freeChangeInWeeks("5.2 GB", 2) → "5.2 GB in 2 weeks"
        static func freeChangeInWeeks(_ size: String, _ weeks: Int) -> String { "\(size) in \(weeks) weeks" }

        // Free Up, with something selected

        /// Under the free space it will be once what's selected is cleaned.
        static let freeAfterCleaning = "free after cleaning"
        /// How much cleaning adds, beside it. cleaningAdds("12.3 GB") → "+12.3 GB"
        static func cleaningAdds(_ size: String) -> String { "+\(size)" }
        /// Pointing at a box or thing in Free Up's list. pointingInFreeUp("Caches", "4.49 GB") → "Caches: 4.49 GB"
        static func pointingInFreeUp(_ title: String, _ size: String) -> String { "\(title): \(size)" }

        // Backup, both disks

        /// What's selected for Backup, under its size. backupSelected(3) → "3 selected"
        static func backupSelected(_ count: Int) -> String { "\(count) selected" }
        /// Where the size above is: on the Mac. Under the number with nothing selected, and which side of both disks the
        /// folder in the middle is on.
        static let onThisMac = "on this Mac"
        /// The Mac's side of both disks, under the selection. macSideSize("459 GB") → "459 GB on this Mac"
        static func macSideSize(_ size: String) -> String { "\(size) on this Mac" }
        /// The drive's side, under the selection. driveSideSize("82.5 MB", "Spare") → "82.5 MB on Spare"
        static func driveSideSize(_ size: String, _ drive: String) -> String { "\(size) on \(drive)" }
        /// Which side of both disks the folder in the middle is on: the drive. onDrive("Spare") → "on Spare"
        static func onDrive(_ drive: String) -> String { "on \(drive)" }

        // Copies

        /// Under the total in duplicates.
        static let inDuplicates = "in duplicates"
        /// The same while Copies is still looking.
        static let inDuplicatesSoFar = "in duplicates so far"
        /// Pointing at a set with copies outside the folder in the middle. copiesOutside(3) → "+3 outside this folder"
        static func copiesOutside(_ count: Int) -> String { "+\(count) outside this folder" }
        /// Pointing at a set of duplicates: what removing the extra copies frees.
        static let reclaimable = "reclaimable"
        /// Pointing at hardlinks, clones or symlinks: they take no extra space.
        static let noExtraSpace = "no extra space"

        // Changes

        /// The big number, against an earlier scan, when free space grew. freeSpaceUp("2.1 GB") → "+2.1 GB"
        static func freeSpaceUp(_ size: String) -> String { "+\(size)" }
        /// The same when it shrank. freeSpaceDown("2.1 GB") → "−2.1 GB"
        static func freeSpaceDown(_ size: String) -> String { "−\(size)" }
        /// The window "Last scan", going by file dates. Also what a folder's change is compared with, pointing at it.
        static let sinceLastScan = "since the last scan"
        /// A window of days, going by file dates: under the number, and after a change pointed at. inTheLast("7 days") →
        /// "in the last 7 days"
        static func inTheLast(_ window: String) -> String { "in the last \(window)" }
        /// Under the number in Changes, against an earlier scan. freeSpace("since 17 Nov") → "free space since 17 Nov"
        static func freeSpace(_ since: String) -> String { "free space \(since)" }
        /// Under the number in Changes, by file dates. modified("in the last 7 days") → "modified in the last 7 days"
        static func modified(_ when: String) -> String { "modified \(when)" }
        /// An earlier scan's day, said after "since": the day before today. (Today is a time, other days a date: "17 Nov".)
        static let yesterday = "yesterday"
        /// Against an earlier scan. since("17 Nov") → "since 17 Nov"
        static func since(_ day: String) -> String { "since \(day)" }
        /// Under the number for what's gone untouched, and after a change pointed at. untouched("for 6 months") →
        /// "untouched for 6 months"
        static func untouched(_ span: String) -> String { "untouched \(span)" }
        /// The second line in Changes by file dates.
        static let byDateModified = "by date modified"

        // Inside a folder

        /// Under the size of a folder a scan hasn't finished reading, and pointing at a piece it's still reading.
        static let soFar = "so far"
        /// What Backup moved from this folder to its drive. moved("2.1 GB") → "+ 2.1 GB moved"
        static func moved(_ size: String) -> String { "+ \(size) moved" }

        // Pointing at a piece: its name, its size, and a line or two under them

        /// The name of the piece of small items grouped together.
        static let smallerItems = "Smaller items"
        /// A folder drawn as one piece with the folders it's nearly all of, with Compact Folders on: the first and the
        /// last, and an ellipsis for any in between. chain("storyboard", "boards", between: 0) → "storyboard › boards";
        /// chain("LLM", "78", between: 3) → "LLM › … › 78"
        static func chain(_ first: String, _ last: String, between: Int) -> String {
            between > 0 ? "\(first) › … › \(last)" : "\(first) › \(last)"
        }
        /// A share of the whole disk: the folder in the middle's, and a piece's pointed at the top of the disk.
        /// shareOfDisk("12%") → "12% of the disk"
        static func shareOfDisk(_ percent: String) -> String { "\(percent) of the disk" }
        /// Its share of the folder in the middle. shareOf("12%", "Documents") → "12% of Documents"
        static func shareOf(_ percent: String, _ folder: String) -> String { "\(percent) of \(folder)" }
        /// Instead of its share, for the part of the disk the scan hasn't read.
        static let notScannedYet = "not scanned yet"
        /// A moved file's place now. onDrive("Spare", connected: true) → "On Spare"; connected: false → "On Spare, not connected"
        static func onDriveNow(_ drive: String, connected: Bool) -> String { connected ? "On \(drive)" : "On \(drive), not connected" }
        /// A moved file's line under that. movedAgo("3 days ago") → "Moved 3 days ago"
        static func movedAgo(_ ago: String) -> String { "Moved \(ago)" }
        /// In Changes, untouched: all of it. untouchedFor("for 6 months") → "Untouched for 6 months"
        static func untouchedFor(_ span: String) -> String { "Untouched \(span)" }
        /// The same: some of it. untouchedSize("2 GB") → "2 GB untouched"
        static func untouchedSize(_ size: String) -> String { "\(size) untouched" }
        /// In Changes: how much it grew. grewBy("2.1 GB", "in the last 7 days") → "+2.1 GB in the last 7 days"
        static func grewBy(_ size: String, _ when: String) -> String { "+\(size) \(when)" }
        /// The same: how much it shrank. shrankBy("2.1 GB", "since 17 Nov") → "−2.1 GB since 17 Nov"
        static func shrankBy(_ size: String, _ when: String) -> String { "−\(size) \(when)" }
        /// Pointing at Select recommended in Free Up's list.
        static let recommended = "Recommended"

        // Pointing in Copies

        /// The copy that stays. keepDuplicates(1) → "Keep · 1 duplicate"; keepDuplicates(3) → "Keep · 3 duplicates"
        static func keepDuplicates(_ count: Int) -> String { count == 1 ? "Keep · 1 duplicate" : "Keep · \(count) duplicates" }
        /// A file that's a hard link or a clone.
        static let hardlinkedOrCloned = "Hardlinked or cloned"
        /// A folder: what its duplicates come to. sizeInDuplicates("2 GB") → "2 GB in duplicates"
        static func sizeInDuplicates(_ size: String) -> String { "\(size) in duplicates" }
        /// A folder: what its hard links and clones come to. sizeHardlinkedOrCloned("2 GB") → "2 GB hardlinked or cloned"
        static func sizeHardlinkedOrCloned(_ size: String) -> String { "\(size) hardlinked or cloned" }

        // Pointing, anywhere: what it shares its space with, when it wouldn't all come back if it went

        /// A file that's a clone. cloneOf("~/Movies/film.mov") → "Clone of ~/Movies/film.mov"
        static func cloneOf(_ place: String) -> String { "Clone of \(place)" }
        /// A folder of clones. clonesOf("~/Movies") → "Clones of ~/Movies"
        static func clonesOf(_ place: String) -> String { "Clones of \(place)" }
        /// A file that's a hard link. hardlinkTo("~/Movies/film.mov") → "Hardlink to ~/Movies/film.mov"
        static func hardlinkTo(_ place: String) -> String { "Hardlink to \(place)" }
        /// A folder of hard links. hardlinksTo("~/Movies") → "Hardlinks to ~/Movies"
        static func hardlinksTo(_ place: String) -> String { "Hardlinks to \(place)" }
        /// Part of a file is a clone. sizeInCloneOf("2 GB", "~/Movies/film.mov") → "2 GB in clone of ~/Movies/film.mov"
        static func sizeInCloneOf(_ size: String, _ place: String) -> String { "\(size) in clone of \(place)" }
        /// Part of a folder is clones. sizeInClonesOf("2 GB", "~/Movies") → "2 GB in clones of ~/Movies"
        static func sizeInClonesOf(_ size: String, _ place: String) -> String { "\(size) in clones of \(place)" }
        /// Part of a file is a hard link. sizeInHardlinkTo("2 GB", "~/Movies/film.mov") → "2 GB in hardlink to ~/Movies/film.mov"
        static func sizeInHardlinkTo(_ size: String, _ place: String) -> String { "\(size) in hardlink to \(place)" }
        /// Part of a folder is hard links. sizeInHardlinksTo("2 GB", "~/Movies") → "2 GB in hardlinks to ~/Movies"
        static func sizeInHardlinksTo(_ size: String, _ place: String) -> String { "\(size) in hardlinks to \(place)" }

        // Pointing, once the pointer rests: when it was last used

        /// A file changed. changed("3 days ago") → "Changed 3 days ago"
        static func changed(_ ago: String) -> String { "Changed \(ago)" }
        /// An app or document opened, by Spotlight. opened("3 days ago") → "Opened 3 days ago"
        static func opened(_ ago: String) -> String { "Opened \(ago)" }
        /// A folder with a Git repository. lastCommit("3 days ago") → "Last commit 3 days ago"
        static func lastCommit(_ ago: String) -> String { "Last commit \(ago)" }
        /// A game. played("3 days ago") → "Played 3 days ago"
        static func played(_ ago: String) -> String { "Played \(ago)" }
        /// A game never played.
        static let notPlayedYet = "Not played yet"
        /// A film or episode, with when. watchedAgo("3 days ago") → "Watched 3 days ago"
        static func watchedAgo(_ ago: String) -> String { "Watched \(ago)" }
        /// A film or episode, when it's not known.
        static let watched = "Watched"
        /// A film or episode never watched.
        static let notWatchedYet = "Not watched yet"
        /// Something in the Trash.
        static let inTheTrash = "In the Trash"
    }

    // MARK: - Names on the ring

    /// Names around and inside the ring that aren't a file's or folder's own name.
    enum RingNames {
        /// The free space's piece of the ring, on a disk and on both disks in Backup.
        static let free = "Free"
        /// The piece for what Headroom can't read, on a disk and on both disks in Backup; also its row's title.
        static let hidden = "Hidden"
        /// The hidden piece's name while a scan is still reading.
        static let notScannedYet = "Not scanned yet"
        /// The home folder's piece on the startup disk.
        static let yourFiles = "Your files"
        /// The Applications folder's piece, and its rule's title.
        static let apps = "Apps"
        /// The piece for what macOS itself takes, with the parts below inside it. (Also checked by name when the disk is read.)
        static let system = "System"
        /// Inside System: the system volume.
        static let macOS = "macOS"
        /// Inside System: the Preboot and Update volumes.
        static let startupAndUpdates = "Startup and updates"
        /// Inside System: the VM volume.
        static let memorySwap = "Memory swap"
        /// Inside System: the Recovery volume.
        static let recovery = "Recovery"
        /// A drive's own files, on a drive that isn't the startup disk.
        static let files = "Files"
        /// A cache folder named for its app: on the ring, and its row in Free Up. appCache("Spotify") → "Spotify cache"
        static func appCache(_ app: String) -> String { "\(app) cache" }
        /// Both disks in Backup, at the middle of the ring and in the path bar. bothDisks("Spare") → "This Mac and Spare"
        static func bothDisks(_ drive: String) -> String { "This Mac and \(drive)" }
        /// In Changes, a folder whose name says little ("final", "8.14"), with the folder it's in. inParent("Renders", "final") →
        /// "Renders › final"
        static func inParent(_ parent: String, _ name: String) -> String { "\(parent) › \(name)" }
        /// The Trash's name at the side of the ring in Free Up.
        static let inTheTrash = "In the Trash"
        /// The piece of the disk Headroom can't read yet, until it's given access.
        static let waitingForAccess = "Waiting for access"
        /// Beside a folder's name in Changes: how much it grew. grew("2.1 GB") → "+2.1 GB"
        static func grew(_ size: String) -> String { "+\(size)" }

        // Pointing at a set in Copies, beside each copy's name

        /// The duplicate that stays.
        static let keep = "keep"
        /// A hardlink to the same file.
        static let hardlink = "hardlink"
        /// A clone sharing the same blocks.
        static let clone = "clone"
        /// The file a symlink points to.
        static let target = "target"
        /// A symlink to the file.
        static let symlink = "symlink"
    }

    // MARK: - Path bar

    /// The path at the bottom of the map: the folders the one in the middle is in.
    enum PathBar {
        /// The tooltip on a step other than the last, which copies its name with ⌘-click.
        static let commandClickToCopyName = "⌘-click to copy the name"
    }

    // MARK: - Drive row

    /// The two selectors at the bottom of the map: the disk shown, on the left, and Backup's location, on the right.
    enum Drives {
        // The disk selector

        /// Under the disk's name while it's read.
        static let scanning = "Scanning…"
        /// The same, once files are counted. scanning(files: "1,204,331") → "Scanning… 1,204,331 files"
        static func scanning(files count: String) -> String { "Scanning… \(count) files" }
        /// Under the disk's name. diskFreeOf("35.4 GB", "494 GB") → "35.4 GB free of 494 GB"
        static func diskFreeOf(_ free: String, _ capacity: String) -> String { "\(free) free of \(capacity)" }
        /// Under the disk's name, with its file system. diskFree("35.4 GB", "APFS") → "35.4 GB free · APFS"
        static func diskFree(_ free: String, _ fileSystem: String) -> String { "\(free) free · \(fileSystem)" }
        /// The same where the file system isn't known. diskFree("35.4 GB") → "35.4 GB free"
        static func diskFree(_ free: String) -> String { "\(free) free" }
        /// A disk in the selector's menu. menuDisk("35.4 GB", "494 GB", "APFS") → "35.4 GB free of 494 GB · APFS"
        static func menuDisk(_ free: String, _ capacity: String, _ fileSystem: String) -> String { "\(free) free of \(capacity) · \(fileSystem)" }
        /// An unplugged disk in the menu. menuDiskNotConnected("APFS") → "Not connected · APFS"
        static func menuDiskNotConnected(_ fileSystem: String) -> String { "Not connected · \(fileSystem)" }
        /// The selector's tooltip.
        static let chooseDiskHelp = "Choose the disk to show"
        /// What VoiceOver calls the selector.
        static let diskShownLabel = "Disk shown"

        // Backup's location selector

        /// The selector's title before a location is chosen.
        static let chooseLocation = "Choose a location"
        /// Under that title, and what VoiceOver calls the selector.
        static let backupLocation = "Backup location"
        /// The selector's tooltip.
        static let chooseLocationHelp = "Choose where Backup puts files"
        /// The menu's last item, for a folder anywhere.
        static let chooseFolder = "Choose Folder…"
        /// A drive in the menu that can't be chosen, with why. cantChoose("Disk shown", "APFS") → "Disk shown · APFS"
        static func cantChoose(_ why: String, _ fileSystem: String) -> String { "\(why) · \(fileSystem)" }
        /// A drive in the menu that can't hold files over 4 GB (FAT32).
        /// noFilesOver4GB("12 GB free of 64 GB · MS-DOS") → "12 GB free of 64 GB · MS-DOS · No files over 4 GB"
        static func noFilesOver4GB(_ detail: String) -> String { "\(detail) · No files over 4 GB" }
        /// File systems, under a disk's or drive's name and in their menus.
        static let apfs = "APFS"
        /// The same.
        static let exFAT = "exFAT"
        /// The same.
        static let macOSExtended = "Mac OS Extended"
        /// The same.
        static let msDOSFAT32 = "MS-DOS (FAT32)"
        /// The same.
        static let ntfs = "NTFS"
        /// The same, for a network share.
        static let smb = "SMB"
        /// The same.
        static let afp = "AFP"
        /// The same.
        static let nfs = "NFS"
        /// A file system macOS doesn't name.
        static let unknown = "Unknown"
        /// Why a drive in the location menu can't be chosen: it's the disk shown. (Also checked by name when choosing a folder.)
        static let diskShown = "Disk shown"
        /// The same: it can't be written to.
        static let readOnly = "Read-only"
        /// The Choose Folder… panel's button.
        static let choosePanelButton = "Choose"
        /// The Choose Folder… panel's message. choosePanelMessage("Headroom") →
        /// "Choose where Backup puts files. They go in Headroom, at their full path."
        static func choosePanelMessage(_ folder: String) -> String { "Choose where Backup puts files. They go in \(folder), at their full path." }
    }

    // MARK: - Inspector

    /// The inspector on the right: what its panels share, then Free Up's panel, Backup's, and the panels that come with a
    /// view (Changes, Copies) or a search.
    enum Inspector {
        // Parts every panel shares

        /// The chip on a card or row when an agent selected some of it. agentChip(3, "Claude Code") → "3 by Claude Code"
        static func agentChip(_ count: Int, _ agent: String) -> String { "\(count) by \(agent)" }
        /// Asks for a list of suggestions again, at the end of a Kept list.
        static let suggestAgain = "Suggest again"
        /// The tooltip on a list row's arrow that closes its files.
        static let hideFiles = "Hide files"
        /// The tooltip on a list row's arrow that opens its files.
        static let showFiles = "Show files"
        /// The tooltip on the panel's title, under it, when it's a path. ("Click to copy the name" is in `Shared`.)
        static let clickToCopyPath = "Click to copy the path"
        /// The line under a list cut short: how many more there are. more(12) → "12 more". Under a kept list, a check's paths,
        /// and a Free Up row's other places.
        static func more(_ count: Int) -> String { "\(count.formatted()) more" }
        /// The same, where the list is biggest first. moreSmaller(12) → "12 more, smaller". Under Backup's Large Files, a Free Up
        /// row's files, and the Copies list.
        static func moreSmaller(_ count: Int) -> String { "\(count.formatted()) more, smaller" }
        /// The same, with what they come to. moreWithSize(12, "3.4 GB") → "12 more, 3.4 GB". The button that lists the rest
        /// of a Free Up box, and the line under Backup's Moved list.
        static func moreWithSize(_ count: Int, _ size: String) -> String { "\(count.formatted()) more, \(size)" }
        /// The title of the card for what's selected, in Free Up and in Backup. selectedTitle("12.4 GB") → "12.4 GB selected"
        static func selectedTitle(_ size: String) -> String { "\(size) selected" }
        /// At the end of the room bar on the card for what's selected: the disk's free space once it's done, in Free Up and
        /// on both halves of Backup. freeAfter("48.2 GB") → "48.2 GB free after"
        static func freeAfter(_ size: String) -> String { "\(size) free after" }
        /// In the ring of the card for a clean, a move or a copy while it runs: how far it is. progressPercent(42) → "42%"
        static func progressPercent(_ percent: Int) -> String { "\(percent)%" }
        /// The label before the picker of how long files have gone unchanged: in Changes, over the panel, and in Backup's
        /// Large Files, where the same picker shows when Changes isn't on.
        static let untouched = "Untouched"
        /// What VoiceOver calls that picker.
        static let untouchedFor = "Untouched for"
        /// The Delete button under the Map's panel title, once what's shown is selected in Free Up. (Before: `Shared.delete`.)
        static let deleteSelected = "Selected"

        /// Free Up's panel: its boxes of suggestions, their rows, the card over them, and what needs a look.
        enum FreeUp {
            // The card over the list

            /// The tooltip on the card's ring: how many things are selected. selectedCount(3) → "3 items"
            static func selectedCount(_ count: Int) -> String { count == 1 ? "1 item" : "\(count.formatted()) items" }
            /// The note on the card when some of what's selected has other copies that keep its space taken.
            static let otherCopiesRemain = "Other copies remain"
            /// The button on that note, and on a box with other copies: selects them too.
            static let includeOtherCopies = "Include other copies"
            /// That button's tooltip.
            static let includeOtherCopiesHelp = "Also select the hardlinks and clones elsewhere, so the space is freed. Torrents stop seeding."
            /// The card's title while it cleans (a move to a drive running meanwhile shows its own name).
            static let cleaning = "Cleaning"
            /// Under the cleaning card's ring: how many are done. cleaningProgress(3, of: 10) → "3 of 10"
            static func cleaningProgress(_ done: Int, of total: Int) -> String { "\(done) of \(total)" }
            /// The same, with what it's on, when the card's title doesn't say it.
            /// cleaningProgress(3, of: 10, "Xcode caches") → "3 of 10 · Xcode caches"
            static func cleaningProgress(_ done: Int, of total: Int, _ item: String) -> String { "\(done) of \(total) · \(item)" }
            /// Under the cleaning card's ring before anything goes: the checks.
            static let checking = "Checking…"
            /// The same as the first thing goes.
            static let starting = "Starting…"
            /// The same while a file is copied to another disk. copying("film.mov") → "Copying film.mov…"
            static func copying(_ name: String) -> String { "Copying \(name)…" }
            /// The card's title after a clean, before the Trash is emptied. inTheTrash("9.6 GB") → "9.6 GB in the Trash"
            static func inTheTrash(_ size: String) -> String { "\(size) in the Trash" }
            /// The note under that title.
            static let notFreedUntilEmptied = "Not freed until the Trash is emptied"
            /// The note instead, when the Trash already held files. includesOldTrash("1.2 GB") →
            /// "Includes 1.2 GB that was already in the Trash"
            static func includesOldTrash(_ size: String) -> String { "Includes \(size) that was already in the Trash" }
            /// The link on those notes, and on the note after emptying.
            static let openTrash = "Open Trash"
            /// A line on the card when some things didn't go. couldntBeMoved(2) → "2 couldn't be moved"
            static func couldntBeMoved(_ count: Int) -> String { "\(count) couldn't be moved" }
            /// A line on the card when the checks held some back. skipped(2) → "2 skipped"
            static func skipped(_ count: Int) -> String { "\(count) skipped" }
            /// The card's title while the Trash is emptied.
            static let emptyingTheTrash = "Emptying the Trash"
            /// Under that title. toFree("9.6 GB") → "9.6 GB to free"
            static func toFree(_ size: String) -> String { "\(size) to free" }
            /// The card's title once the Trash is emptied. freed("9.6 GB") → "Freed 9.6 GB"
            static func freed(_ size: String) -> String { "Freed \(size)" }
            /// The note when the Trash couldn't delete some files. leftInTheTrash(1) → "1 left in the Trash. Only Finder can delete
            /// it." leftInTheTrash(3) → "3 left in the Trash. Only Finder can delete them."
            static func leftInTheTrash(_ count: Int) -> String {
                count == 1 ? "1 left in the Trash. Only Finder can delete it." : "\(count) left in the Trash. Only Finder can delete them."
            }
            /// The line when less came back than went. stillHeld("2.1 GB") →
            /// "2.1 GB still held by a snapshot or another link. Snapshots expire on their own."
            static func stillHeld(_ size: String) -> String { "\(size) still held by a snapshot or another link. Snapshots expire on their own." }

            // What needs a look (the heading is `Shared.needsAttention`)

            /// A check's button for an app that has the files open. quit("Xcode") → "Quit Xcode"
            static func quit(_ app: String) -> String { "Quit \(app)" }
            /// A check's button for something in use, or changed since it was selected.
            static let cleanAnyway = "Clean anyway"
            /// A check's button when another copy keeps the space taken.
            static let includeOtherCopy = "Include other copy"
            /// A check's button after something couldn't go.
            static let tryAgain = "Try again"
            /// A check's button when macOS needs Headroom allowed to control an app.
            static let openSettings = "Open Settings"
            /// Under a check's paths: what was left out. excluded(["a.txt", "b.txt"]) → "Excluded: a.txt, b.txt"
            static func excluded(_ names: [String]) -> String { "Excluded: \(names.joined(separator: ", "))" }

            /// What a check found, under the thing in Needs attention, and why it couldn't go after a clean.
            enum Checks {
                /// It's gone.
                static let notFound = "Not found."
                /// Some of it is gone. someNotFound(3) → "3 not found."
                static func someNotFound(_ count: Int) -> String { "\(count) not found." }
                /// macOS protects it.
                static let protectedByMacOS = "Protected by macOS."
                /// Its app is open. isOpen("Xcode") → "Xcode is open."
                static func isOpen(_ app: String) -> String { "\(app) is open." }
                /// An app is running from it. runningFromHere("Xcode", others: 0) → "Xcode is running from here.";
                /// others: 2 → "Xcode and 2 more are running from here."
                static func runningFromHere(_ app: String, others: Int) -> String {
                    others == 0 ? "\(app) is running from here." : "\(app) and \(others) more are running from here."
                }
                /// An app has a file open in it. fileOpenHere("Xcode", others: 0) → "Xcode has a file open here.";
                /// others: 2 → "Xcode and 2 more have files open here."
                static func fileOpenHere(_ app: String, others: Int) -> String {
                    others == 0 ? "\(app) has a file open here." : "\(app) and \(others) more have files open here."
                }
                /// Some of it is in use. inUseBySkipped(3, "Xcode") → "3 in use by Xcode, skipped for now."
                static func inUseBySkipped(_ count: Int, _ app: String) -> String { "\(count) in use by \(app), skipped for now." }
                /// It changed after you selected it. changedAfterSelected("3 hours ago") → "Changed 3 hours ago, after it was selected."
                static func changedAfterSelected(_ ago: String) -> String { "Changed \(ago), after it was selected." }
                /// Another copy keeps its space taken. freesNothing(with: "~/Movies") → "Frees nothing: hardlinked or cloned with ~/Movies."
                static func freesNothing(with other: String) -> String { "Frees nothing: hardlinked or cloned with \(other)." }
                /// Part of it is hardlinked out of sight. linkedOutOfSight("2 GB") →
                /// "2 GB is hardlinked where Headroom can't read, so less may be freed."
                static func linkedOutOfSight(_ size: String) -> String { "\(size) is hardlinked where Headroom can't read, so less may be freed." }
                /// A move's disk is unplugged. notConnected("Spare") → "Spare isn't connected."
                static func notConnected(_ disk: String) -> String { "\(disk) isn't connected." }
                /// Another disk has its name. differentDisk("Spare") → "A different disk named Spare is connected. Nothing on it will be touched."
                static func differentDisk(_ disk: String) -> String { "A different disk named \(disk) is connected. Nothing on it will be touched." }
                /// A move's folder already has it.
                static let alreadyInThatFolder = "Already in that folder."
                /// A move's disk has no room. needsRoom("12 GB", free: "3 GB") → "Needs 12 GB. That disk has 3 GB free."
                static func needsRoom(_ needed: String, free: String) -> String { "Needs \(needed). That disk has \(free) free." }
                /// A move's disk can't take it. cantHold("Spare") → "Spare can't hold files over 4 GB."
                static func cantHold(_ disk: String) -> String { "\(disk) can't hold files over 4 GB." }
                /// It holds too many files to check.
                static let tooManyFilesToCheck = "Too many files to check for changes."
                /// macOS asks for your password to remove it.
                static let requiresYourPassword = "Requires your password."

                // Why it couldn't go

                /// macOS won't let Headroom use the Finder.
                static let notAllowedToControlFinder = "Headroom isn't allowed to control the Finder."
                /// The move was cancelled.
                static let cancelled = "Cancelled."
                /// The Finder said why. finderCouldntMove("It's locked.") → "The Finder couldn't move this: It's locked."
                static func finderCouldntMove(_ why: String) -> String { "The Finder couldn't move this: \(why)" }
                /// The Trash already has one by that name.
                static let nameTaken = "An item with that name already exists there."
                /// A move's copy didn't match.
                static let copyDidntMatch = "The copy didn't match the original, so the original was kept."
                /// A duplicate ticked in Copies: the copy you keep isn't there any more.
                static let keptCopyGone = "The copy you keep is gone."
                /// The copy you keep is selected for removal as well.
                static let keptCopySelected = "The copy you keep is selected too."
                /// Read against the copy you keep before going, and they differ.
                static let notSameAsKept = "No longer the same as the copy you keep."
                /// A move's file is there already.
                static let alreadyThere = "Already there."
                /// The clean stopped first.
                static let stoppedBeforeThisItem = "Stopped before this item."
                /// It went to the Trash but Headroom lost track of it.
                static let notOnRecord = "It's in the Trash, but not on record, so Undo can't put it back."
                /// A link couldn't be made; the copy stays.
                static let linkNotMade = "The link couldn't be made, so the copy was kept."
                /// A link couldn't be made; the copy went to the Trash.
                static let linkNotMadeCopyInTrash = "The link couldn't be made. The copy is in the Trash."
                /// It can't go to another disk. cantCopyToOtherDisk("film.mov") → "film.mov can't be copied to another disk."
                static func cantCopyToOtherDisk(_ name: String) -> String { "\(name) can't be copied to another disk." }
            }

            // The boxes and their rows

            /// The link over a box's rows that selects all of them.
            static let selectAllInBox = "Select all"
            /// The same link once they're all selected.
            static let deselectAllInBox = "Deselect all"
            /// That link's tooltip, when it leaves some rows out.
            static let skipsHelp = "Skips items in use or set up by hand"
            /// What a box's selection gives back, of what it would. In amber when other copies keep space taken, on a box and on a
            /// row. sizeOf("2.1 GB", "5 GB") → "2.1 GB of 5 GB"
            static func sizeOf(_ part: String, _ whole: String) -> String { "\(part) of \(whole)" }
            /// What a row frees when it's under a megabyte. (Sizes are otherwise written by the size format.)
            static let zeroBytes = "0 B"
            /// Under a row's size, when it frees less than it takes up: the size above, then this. ofRowSize("5 GB") → "of 5 GB"
            static func ofRowSize(_ whole: String) -> String { "of \(whole)" }
            /// Under a box, while pointing at one of its rows: the row's name, then this, greyer. sizeAfterName("2.1 GB") → " · 2.1 GB"
            static func sizeAfterName(_ size: String) -> String { " · \(size)" }
            /// A row's button: don't suggest it again. Also in its right-click menu, and on a check.
            static let keep = "Keep"
            /// That button's tooltip.
            static let keepHelp = "Don't suggest this again"
            /// A row's button, for something set to move to a drive: back to the Trash.
            static let trashInstead = "Trash instead"
            /// The same in the Move menu, for a disk that isn't plugged in. moveToNotConnected("Spare") → "Move to Spare (not connected)"
            static func moveToNotConnected(_ disk: String) -> String { "Move to \(disk) (not connected)" }
            /// A row's menu button when there are several disks to move to.
            static let move = "Move"
            /// Move to's tooltip. copyVerifyThenTrash("Spare") → "Copy to Spare, verify, then move the original to the Trash"
            static func copyVerifyThenTrash(_ disk: String) -> String { "Copy to \(disk), verify, then move the original to the Trash" }
            /// Move to's tooltip while the disk is unplugged. connectBeforeCleaning("Spare") → "Connect Spare before cleaning"
            static func connectBeforeCleaning(_ disk: String) -> String { "Connect \(disk) before cleaning" }
            /// Under a row set to move: where to. movesTo("Archive/Films") → "Moves to Archive/Films"
            static func movesTo(_ place: String) -> String { "Moves to \(place)" }
            /// Under a row with other copies that may be torrents.
            static let maySeed = "May still be seeding"
            /// The button on a row that macOS's Software Update cleans.
            static let openSoftwareUpdate = "Open Software Update"
            /// The button on a row that its own app cleans. openApp("Xcode") → "Open Xcode"
            static func openApp(_ app: String) -> String { "Open \(app)" }
            /// Before the command chip on a row that a command can also clean.
            static let orRun = "Or run:"
            /// The command chip's tooltip.
            static let copyCommand = "Copy command"
            /// A box of what an agent selected. selectedBy("Claude Code") → "Selected by Claude Code"
            static func selectedBy(_ agent: String) -> String { "Selected by \(agent)" }
            /// A box of what you selected yourself, from the map.
            static let selectedManually = "Selected manually"
            /// Under those boxes' titles: how many. boxCount(3, notOnMap: 0) → "3 items"; boxCount(3, notOnMap: 2) →
            /// "3 items, 2 not on the map" (what an agent found that the map has no piece for)
            static func boxCount(_ count: Int, notOnMap: Int) -> String {
                let items = count == 1 ? "1 item" : "\(count.formatted()) items"
                return notOnMap == 0 ? items : "\(items), \(notOnMap.formatted()) not on the map"
            }
            /// An opened row's detail in an agent's box. selectedByAgent("Claude Code") → "Selected by Claude Code."
            static func selectedByAgent(_ agent: String) -> String { "Selected by \(agent)." }
            /// An opened row's detail in your own box.
            static let selectedByYou = "Selected by you."
            /// A row added for the other copy that keeps a thing's space taken. otherCopyOf("Films") → "Other copy of Films"
            static func otherCopyOf(_ title: String) -> String { "Other copy of \(title)" }
            /// A row added for an app's data, next to the app. dataOf("Final Cut Pro") → "Final Cut Pro data"
            static func dataOf(_ title: String) -> String { "\(title) data" }
            /// The same, made by Hardlink. hardlinkTo("~/Movies/film.mov") → "Hardlink to ~/Movies/film.mov"
            static func hardlinkTo(_ path: String) -> String { "Hardlink to \(path)" }
            /// The same, made by Symlink. symlinkTo("~/Movies/film.mov") → "Symlink to ~/Movies/film.mov"
            static func symlinkTo(_ path: String) -> String { "Symlink to \(path)" }
            /// What VoiceOver can do on a row, and the tooltip on the arrow on a row or folder that closes what's in it.
            static let hideContents = "Hide contents"
            /// The same, to open it.
            static let showContents = "Show contents"

            // Under the boxes

            /// The heading of what can't be selected: things to do in other apps.
            static let otherActions = "Other actions"
            /// That heading's tooltip.
            static let doneOutsideHeadroom = "Done outside Headroom"
            /// That heading's count. otherActionsCount(3) → "3 items"
            static func otherActionsCount(_ count: Int) -> String { count == 1 ? "1 item" : "\(count.formatted()) items" }
            /// The heading of what you chose to keep.
            static let kept = "Kept"
            /// The card that selects what's safe to clean, at the top of the list.
            static let selectRecommended = "Select recommended"
            /// That card's tooltip.
            static let recommendedHelp = "Caches not in use, and junk"
            /// The list with nothing to suggest, on the whole disk.
            static let noSuggestions = "No suggestions"
            /// The same, inside a folder.
            static let noSuggestionsHere = "No suggestions here"
            /// Under those.
            static let pointAndPressSpace = "To select an item, point to it on the map and press Space."
        }

        /// Backup's panel: what's selected on each half, what can be done, the big files to pick from, and what was moved.
        enum Backup {
            // Over the list

            /// The panel's first line until a location is chosen at the bottom right.
            static let noDriveChosen = "No drive chosen"
            /// The note when the drive's file system can't take big files. noFilesOver4GB("Spare") → "No files over 4 GB on Spare"
            static func noFilesOver4GB(_ drive: String) -> String { "No files over 4 GB on \(drive)" }
            /// Over the colours of both halves while the drive is unplugged: when it was read. lastRead("3 hours ago") →
            /// "Last read 3 hours ago"
            static func lastRead(_ ago: String) -> String { "Last read \(ago)" }
            /// The same before it was ever read.
            static let notReadYet = "Not read yet"
            /// The link by "only on this Mac" that selects those files. Also the tooltip on a big file's tick.
            static let select = "Select"
            /// That link's tooltip.
            static let selectOnlyOnThisMacHelp = "Select every file only on this Mac"
            /// Both disks' colours, in the legend and pointing at a piece: on both.
            static let onBoth = "On both"
            /// The same: only on this Mac.
            static let onlyOnThisMac = "Only on this Mac"
            /// The same: only on the drive. onlyOn("Spare") → "Only on Spare"
            static func onlyOn(_ drive: String) -> String { "Only on \(drive)" }
            /// The same: moved to the drive, with a note left here. movedTo("Spare") → "Moved to Spare"
            static func movedTo(_ drive: String) -> String { "Moved to \(drive)" }
            /// The same: on both, but not the same file.
            static let differentOnEach = "Different on each"
            /// The same: its note is here, but the drive doesn't have it. missingFrom("Spare") → "Missing from Spare"
            static func missingFrom(_ drive: String) -> String { "Missing from \(drive)" }
            /// The same: too small, or kept out, for Backup.
            static let notForBackup = "Not for Backup"
            /// How many files and how much: by each colour, a folder of picks, and the Moved heading.
            /// filesAndSize(12, "30 GB") → "12 · 30 GB"
            static func filesAndSize(_ count: Int, _ size: String) -> String { "\(count.formatted()) · \(size)" }

            // The cards for what's selected

            /// The tooltip on the ring of the card for each half: how many files. selectedCount(3) → "3 files"
            static func selectedCount(_ count: Int) -> String { count == 1 ? "1 file" : "\(count.formatted()) files" }
            /// The drive half's card title. selectedOn("12 GB", "Spare") → "12 GB selected on Spare"
            static func selectedOn(_ size: String, _ drive: String) -> String { "\(size) selected on \(drive)" }
            /// Where files go, on the room bar. place("Spare", "Headroom") → "Spare › Headroom"
            static func place(_ drive: String, _ folder: String) -> String { "\(drive) › \(folder)" }
            /// The note when selected files have another copy on this Mac. filesFreeNothing(1) → "1 frees nothing: its other copy
            /// stays"; filesFreeNothing(3) → "3 free nothing: their other copies stay"
            static func filesFreeNothing(_ count: Int) -> String {
                count == 1 ? "1 frees nothing: its other copy stays" : "\(count) free nothing: their other copies stay"
            }
            /// The button on that note, and in a folder's right-click menu, and the tooltip on a pick's tick: takes it off the list.
            static let deselect = "Deselect"
            /// The drive half's card: none of it is only on the drive.
            static let allOnThisMacToo = "All on this Mac too"
            /// The same: all of it is only on the drive.
            static let noneOnThisMac = "None on this Mac"
            /// The same: some of it is. notOnThisMac(3) → "3 not on this Mac"
            static func notOnThisMac(_ count: Int) -> String { "\(count) not on this Mac" }

            // What can be done

            /// The heading of the actions besides the big button.
            static let actions = "Actions"
            /// The action and the big button that move what's selected. moveTo("Spare") → "Move to Spare"; with no location → "Move to Drive"
            static func moveTo(_ drive: String?) -> String { drive.map { "Move to \($0)" } ?? "Move to Drive" }
            /// The action that copies it and leaves it on the Mac. copyTo("Spare") → "Copy to Spare"; with no location → "Copy to Drive"
            static func copyTo(_ drive: String?) -> String { drive.map { "Copy to \($0)" } ?? "Copy to Drive" }
            /// The action for files picked on the drive's half: copies them back.
            static let copyToMac = "Copy to Mac"
            /// An action's line when it's for some of what's selected. actionFiles(3, "2 GB") → "3 files · 2 GB"
            static func actionFiles(_ count: Int, _ size: String) -> String {
                count == 1 ? "1 file · \(size)" : "\(count.formatted()) files · \(size)"
            }
            /// The action, and a moved file's menu item, that deletes it from the drive after asking. deleteFrom("Spare") → "Delete from Spare…"
            static func deleteFrom(_ drive: String) -> String { "Delete from \(drive)…" }
            /// The question before that delete, for one file. deleteOne("film.mov", from: "Spare") → "Delete “film.mov” from Spare?";
            /// with the drive's name unknown → "Delete “film.mov” from the drive?"
            static func deleteOne(_ name: String, from drive: String?) -> String {
                drive.map { "Delete “\(name)” from \($0)?" } ?? "Delete “\(name)” from the drive?"
            }
            /// The same for several. deleteMany(3, from: "Spare") → "Delete 3 files from Spare?"; with no name → "… from the drive?"
            static func deleteMany(_ count: Int, from drive: String?) -> String {
                drive.map { "Delete \(count) files from \($0)?" } ?? "Delete \(count) files from the drive?"
            }
            /// Its message, for the last copy of a moved file. onlyCopy("4 GB") → "It's the only copy. 4 GB goes to the drive's Trash."
            static func onlyCopy(_ size: String) -> String { "It's the only copy. \(size) goes to the drive's Trash." }
            /// Its message, when none of the files are on this Mac. notOnThisMac(trashOf: "Spare") → "Not on this Mac. Goes to
            /// Spare's Trash."; with no name → "… Goes to the drive's Trash."
            static func notOnThisMac(trashOf drive: String?) -> String {
                drive.map { "Not on this Mac. Goes to \($0)'s Trash." } ?? "Not on this Mac. Goes to the drive's Trash."
            }
            /// Its message, when some aren't. someNotOnThisMac(2, trashOf: "Spare") → "2 aren't on this Mac. All go to Spare's Trash."
            static func someNotOnThisMac(_ count: Int, trashOf drive: String?) -> String {
                drive.map { "\(count) aren't on this Mac. All go to \($0)'s Trash." } ?? "\(count) aren't on this Mac. All go to the drive's Trash."
            }
            /// The question's button that deletes.
            static let delete = "Delete"
            /// The question's button that doesn't.
            static let cancel = "Cancel"
            /// The big button, in place of its title, with no location chosen.
            static let chooseADrive = "Choose a drive"
            /// The same when the location is on the disk shown.
            static let chooseAnotherDrive = "Choose another drive"
            /// The same when the drive is unplugged. connect("Spare") → "Connect Spare"
            static func connect(_ drive: String) -> String { "Connect \(drive)" }
            /// The same when every file is too big for its file system. cantHoldOver4GB("Spare") → "Spare can't hold files over 4 GB"
            static func cantHoldOver4GB(_ drive: String) -> String { "\(drive) can't hold files over 4 GB" }
            /// The same when there's no room. needsRoom("12 GB", "3 GB", "Spare") → "Needs 12 GB · 3 GB free on Spare"
            static func needsRoom(_ needed: String, _ free: String, _ drive: String) -> String { "Needs \(needed) · \(free) free on \(drive)" }
            /// The warning on a selected file the drive can't hold. tooBigFor("MS-DOS (FAT32)") → "Too big for MS-DOS (FAT32)"
            static func tooBigFor(_ fileSystem: String) -> String { "Too big for \(fileSystem)" }
            /// The tooltip on a selected file that frees nothing. freesNothingWith("~/Movies") →
            /// "Frees nothing: hardlinked or cloned with ~/Movies"; with no place → "Frees nothing: hardlinked or cloned"
            static func freesNothingWith(_ place: String?) -> String {
                place.map { "Frees nothing: hardlinked or cloned with \($0)" } ?? "Frees nothing: hardlinked or cloned"
            }
            /// The bar's line when some selected files can't go. cantMove(2, to: "Spare") → "2 can't move to Spare"; with no name →
            /// "2 can't move to this drive"
            static func cantMove(_ count: Int, to drive: String?) -> String {
                drive.map { "\(count) can't move to \($0)" } ?? "\(count) can't move to this drive"
            }

            // A move or copy while it runs, and after

            /// The card's title while it moves. movingTo("Spare") → "Moving to Spare"
            static func movingTo(_ drive: String) -> String { "Moving to \(drive)" }
            /// The same while it copies. copyingTo("Spare") → "Copying to Spare"
            static func copyingTo(_ drive: String) -> String { "Copying to \(drive)" }
            /// The same while it copies back to the Mac. copyingFrom("Spare") → "Copying from Spare"
            static func copyingFrom(_ drive: String) -> String { "Copying from \(drive)" }
            /// The same while it moves files back. movingBackFrom("Spare") → "Moving back from Spare"
            static func movingBackFrom(_ drive: String) -> String { "Moving back from \(drive)" }
            /// The same while it deletes from the drive. deletingFrom("Spare") → "Deleting from Spare"
            static func deletingFrom(_ drive: String) -> String { "Deleting from \(drive)" }
            /// The same while it checks copies.
            static let verifyingTitle = "Verifying"

            /// What the file being copied is at, on the card and on each file in its list.
            static let copying = "Copying"
            /// The same while it's checked.
            static let verifying = "Verifying"
            /// A file in the list that didn't make it.
            static let failed = "Failed"
            /// A file in the list that was copied, and stays on the Mac.
            static let copied = "Copied"
            /// A file in the list that was moved.
            static let moved = "Moved"
            /// A file in the list whose copy matched, moving or verifying.
            static let verified = "Verified"
            /// A file in the list that came back to the Mac.
            static let movedBack = "Moved back"
            /// A file in the list the Mac already had.
            static let alreadyOnThisMac = "Already on this Mac"
            /// A file in the list the drive already had. alreadyOn("Spare") → "Already on Spare"
            static func alreadyOn(_ drive: String) -> String { "Already on \(drive)" }
            /// A file in the list deleted from the drive. inDriveTrash("Spare") → "In Spare's Trash"
            static func inDriveTrash(_ drive: String) -> String { "In \(drive)'s Trash" }

            // Why a file in the list failed, under it

            /// Its copy has no checksum on record.
            static let noHashToCompareWith = "No hash to compare with"
            /// The run was stopped.
            static let stopped = "Stopped"
            /// It couldn't be read.
            static let couldntReadIt = "Couldn't read it"
            /// The copy's checksum differs.
            static let doesntMatch = "Doesn't match"
            /// Deleting from the drive: the Mac's copy is gone, so the drive's is the last.
            static let notOnThisMacAnyMore = "Not on this Mac any more, so it stays"
            /// The same: the Mac's copy changed size since.
            static let macCopyChanged = "This Mac's copy is different now, so it stays"
            /// The same: the Mac's copy's checksum differs.
            static let macCopyDiffers = "This Mac's copy is different, so it stays"
            /// Moving: it's gone from the Mac.
            static let notFound = "Not found."
            /// Moving: it's a folder or a link.
            static let onlyFilesCanBeMoved = "Only files can be moved."
            /// Moving: the drive has another file at its path. differentFileAt("Spare/Headroom/film.mov") →
            /// "A different file is already at Spare/Headroom/film.mov."
            static func differentFileAt(_ path: String) -> String { "A different file is already at \(path)." }
            /// Moving: something else is at its path. somethingAt("Spare/Headroom/film.mov") → "Something is already at Spare/Headroom/film.mov."
            static func somethingAt(_ path: String) -> String { "Something is already at \(path)." }
            /// Moving: no room. needsRoom("12 GB", free: "3 GB") → "Needs 12 GB. The drive has 3 GB free."
            static func needsRoom(_ needed: String, free: String) -> String { "Needs \(needed). The drive has \(free) free." }
            /// Moving back, or copying to the Mac: no room. needsRoomOnMac("12 GB", free: "3 GB") → "Needs 12 GB. This Mac has 3 GB free."
            static func needsRoomOnMac(_ needed: String, free: String) -> String { "Needs \(needed). This Mac has \(free) free." }
            /// Moving: the copy's checksum didn't match.
            static let theCopyDidntMatch = "The copy didn't match, so it was removed."
            /// Moving: it changed while it was copied.
            static let changedWhileCopying = "Changed while copying."
            /// Moving: the run was stopped.
            static let stoppedWhileMoving = "Stopped."
            /// Moving: macOS wouldn't let it go.
            static let protected = "Protected."
            /// Moving: the drive filled up.
            static let theDriveIsFull = "The drive is full."
            /// Moving back, or copying to the Mac: the Mac filled up.
            static let thisMacIsFull = "This Mac is full."
            /// Moving: it couldn't be written. couldntWrite("Spare/Headroom/film.mov") → "Couldn't write Spare/Headroom/film.mov."
            static func couldntWrite(_ path: String) -> String { "Couldn't write \(path)." }
            /// Verifying a moved file: it's gone from the drive.
            static let missingFromTheDrive = "Missing from the drive"
            /// Verifying: it's different on the drive.
            static let changedOnTheDrive = "Changed on the drive"
            /// Verifying: the drive is unplugged.
            static let driveUnplugged = "Drive not connected"
            /// It isn't on the drive. notOnDrive("Spare") → "Not on Spare any more"
            static func notOnDrive(_ drive: String) -> String { "Not on \(drive) any more" }
            /// The drive was unplugged. driveNotConnected("Spare") → "Spare isn't connected."
            static func driveNotConnected(_ drive: String) -> String { "\(drive) isn't connected." }
            /// An app has it open. inUseBy("Final Cut Pro") → "In use by Final Cut Pro."
            static func inUseBy(_ app: String) -> String { "In use by \(app)." }
            /// Copied, but not moved. copiedButOriginalStays("It's locked.") →
            /// "Copied, but the original couldn't go to the Trash. It's locked."
            static func copiedButOriginalStays(_ why: String) -> String { "Copied, but the original couldn't go to the Trash. \(why)" }
            /// A file in the list that wasn't done because the run was stopped.
            static let skipped = "Skipped"
            /// What the move gave back on this Mac. freedOnThisMac("12 GB", running: true) → "Freed 12 GB on this Mac so far";
            /// running: false → "Freed 12 GB on this Mac"
            static func freedOnThisMac(_ size: String, running: Bool) -> String {
                running ? "Freed \(size) on this Mac so far" : "Freed \(size) on this Mac"
            }
            /// At the end of the room bar on the run's card: the drive's free space. free("1.2 TB") → "1.2 TB free"
            static func free(_ size: String) -> String { "\(size) free" }
            /// A folder in the run's list: how many of its files are done. folderProgress(3, of: 10) → "3 of 10"
            static func folderProgress(_ done: Int, of count: Int) -> String { "\(done) of \(count)" }
            /// The button that closes the card when the run is over.
            static let done = "Done"
            /// The run's line under the ring: how many are done. runProgress(3, of: 10) → "3 of 10"
            static func runProgress(_ done: Int, of total: Int) -> String { "\(done) of \(total)" }
            /// The same line: how fast. perSecond("45 MB") → "45 MB/s"
            static func perSecond(_ size: String) -> String { "\(size)/s" }
            /// The same line: how long is left. timeLeft("2 min") → "2 min left"
            static func timeLeft(_ time: String) -> String { "\(time) left" }
            /// The same line afterwards: how long it took. took("4 min") → "Took 4 min"
            static func took(_ time: String) -> String { "Took \(time)" }
            /// A time under a minute. seconds(12) → "12 s"
            static func seconds(_ count: Int) -> String { "\(count) s" }
            /// A time under an hour. minutes(4) → "4 min"
            static func minutes(_ count: Int) -> String { "\(count) min" }
            /// A longer time. hoursMinutes(1, 5) → "1 h 5 min"
            static func hoursMinutes(_ hours: Int, _ minutes: Int) -> String { "\(hours) h \(minutes) min" }
            /// The card's title when a move is over. movedFiles(3, to: "Spare") → "3 files moved to Spare"
            static func movedFiles(_ count: Int, to drive: String) -> String {
                count == 1 ? "1 file moved to \(drive)" : "\(count) files moved to \(drive)"
            }
            /// The same for a copy. copiedFiles(3, to: "Spare") → "3 files copied to Spare"
            static func copiedFiles(_ count: Int, to drive: String) -> String {
                count == 1 ? "1 file copied to \(drive)" : "\(count) files copied to \(drive)"
            }
            /// The same for Move Back. filesBackOnMac(3) → "3 files back on this Mac"
            static func filesBackOnMac(_ count: Int) -> String { count == 1 ? "1 file back on this Mac" : "\(count) files back on this Mac" }
            /// The same for Copy to Mac. filesCopiedToMac(3) → "3 files copied to this Mac"
            static func filesCopiedToMac(_ count: Int) -> String {
                count == 1 ? "1 file copied to this Mac" : "\(count) files copied to this Mac"
            }
            /// The same for Verify. filesVerified(3) → "3 files verified"
            static func filesVerified(_ count: Int) -> String { count == 1 ? "1 file verified" : "\(count) files verified" }
            /// The same for Delete from. filesInDriveTrash(3, of: "Spare") → "3 files moved to Spare's Trash"
            static func filesInDriveTrash(_ count: Int, of drive: String) -> String {
                count == 1 ? "1 file moved to \(drive)'s Trash" : "\(count) files moved to \(drive)'s Trash"
            }
            /// After that title, when some failed. failedCount(2) → "2 failed"
            static func failedCount(_ count: Int) -> String { "\(count) failed" }
            /// After that title, when it was stopped.
            static let wasStopped = "stopped"

            // Large Files

            /// The heading over the big files you can pick.
            static let largeFiles = "Large Files"
            /// The age picker's choice for every big file.
            static let anyTime = "Any time"
            /// The age picker's choice for a month or more.
            static let oneMonth = "1 month"
            /// The age picker's choice for six months or more.
            static let sixMonths = "6 months"
            /// The age picker's choice for a year or more.
            static let oneYear = "1 year"
            /// Any other age in days. days(90) → "90 days"
            static func days(_ count: Int) -> String { "\(count) days" }
            /// The tooltip on Any time.
            static let showEveryLargeFile = "Show every large file"
            /// The tooltip on the other choices, with the choice. showUnchangedFor("6 months") → "Show files unchanged for 6 months or more"
            static func showUnchangedFor(_ age: String) -> String { "Show files unchanged for \(age) or more" }
            /// Under a big file's name: its folder, and how long since it changed. folderAndAge("Movies", "3 months ago") →
            /// "Movies · 3 months ago"
            static func folderAndAge(_ folder: String, _ age: String) -> String { "\(folder) · \(age)" }
            /// Keeps it on the Mac and off Backup's suggestions: a big file's right-click menu, and the action for what's selected.
            static let keepOnMac = "Keep on Mac"
            /// The list with no big files in the folder at all. noFilesOverHere("10 MB") → "No files over 10 MB here"
            static func noFilesOverHere(_ size: String) -> String { "No files over \(size) here" }
            /// The list when every big file is picked or on the drive already.
            static let nothingElseHere = "Nothing else here"

            // Moved, and kept

            /// The heading over the files moved to drives.
            static let movedList = "Moved"
            /// The button under it.
            static let verifyAll = "Verify all"
            /// That button's tooltip.
            static let verifyAllHelp = "Check each moved file on its drive"
            /// Under a moved file's name: its drive, and the folder it was in. movedDetail("Spare", connected: true, "Movies") →
            /// "Spare · Movies"; connected: false → "Spare · not connected · Movies"
            static func movedDetail(_ drive: String, connected: Bool, _ folder: String) -> String {
                connected ? "\(drive) · \(folder)" : "\(drive) · not connected · \(folder)"
            }
            /// A moved file's right-click menu: copies it back, and takes it off the record with its note.
            static let moveBack = "Move Back"
            /// Checks the copy on the drive: a moved file's right-click menu, and the action for files picked on the drive's half.
            static let verify = "Verify"
            /// The same menu: the note left where the file was, when it has one.
            static let showNoteInFinder = "Show Note in Finder"
            /// The same menu: Headroom forgets the moved file. It stays on its drive.
            static let removeFromList = "Remove from List"
            /// The same menu: the file on its drive. showOn("Spare") → "Show on Spare"
            static func showOn(_ drive: String) -> String { "Show on \(drive)" }
            /// The heading of files you keep on the Mac, folded.
            static let keptOnMac = "Kept on Mac"
        }

        /// The panel in Changes: which changes the ring colours.
        enum Changes {
            /// What VoiceOver calls the picker of how far back.
            static let changedIn = "Changed in"
            /// That picker's choice: against the last scan.
            static let lastScan = "Last scan"
            /// That picker's choice: a day.
            static let hours24 = "24 hours"
            /// That picker's choice, and the Untouched picker's: days. days(7) → "7 days"
            static func days(_ count: Int) -> String { "\(count) days" }
            /// The Untouched picker's choice: a month.
            static let oneMonth = "1 month"
            /// The Untouched picker's choice: three months.
            static let threeMonths = "3 months"
            /// The Untouched picker's choice: a year.
            static let oneYear = "1 year"
            /// How long, in a sentence, for a month untouched. ("untouched for a month")
            static let forAMonth = "for a month"
            /// The same for a year.
            static let forAYear = "for a year"
            /// The same for any other choice. forSpan("3 months") → "for 3 months"
            static func forSpan(_ choice: String) -> String { "for \(choice)" }

            // Captions: not on screen; the scripted checks print them

            /// Untouched. notChanged("for a year", stillReading: false) → "Not changed for a year, going by file dates."
            static func notChanged(_ span: String, stillReading: Bool) -> String {
                stillReading
                    ? "Not changed \(span), going by file dates. Still reading, so this may grow."
                    : "Not changed \(span), going by file dates."
            }
            /// A window of days. newOrChanged(inTheLast: "7 days", stillReading: false) →
            /// "New or changed in the last 7 days, going by file dates. History builds up from today."
            static func newOrChanged(inTheLast window: String, stillReading: Bool) -> String {
                stillReading
                    ? "New or changed in the last \(window), going by file dates. Still reading, so this may grow."
                    : "New or changed in the last \(window), going by file dates. History builds up from today."
            }
            /// Last scan, against an earlier one. comparedWith("17 Nov 2026 at 09:12") → "Compared with the scan from 17 Nov 2026 at 09:12."
            static func comparedWith(_ date: String) -> String { "Compared with the scan from \(date)." }
            /// Last scan, while the scan still reads.
            static let canCompareOnceFinished = "This can compare once the scan has finished."
            /// Last scan, with no earlier scan.
            static let noEarlierScan = "There's no earlier scan to compare with yet. Come back after your next scan."
            /// The low end of the colour scale under the pickers.
            static let scaleLow = "0%"
            /// The high end.
            static let scaleHigh = "100%"
        }

        /// Copies' panel: the duplicate sets, and the links folded under them.
        enum Copies {
            /// The panel's title once the sets are found. inDuplicates("3.4 GB") → "3.4 GB in duplicates"
            static func inDuplicates(_ size: String) -> String { "\(size) in duplicates" }
            /// The title while they're looked for.
            static let lookingForDuplicates = "Looking for duplicates…"
            /// The title when there are none.
            static let noDuplicates = "No duplicates"
            /// Under the title while files are compared. comparing("1.2 GB") → "Comparing… 1.2 GB read"
            static func comparing(_ size: String) -> String { "Comparing… \(size) read" }
            /// The tooltip on the ? button by the title.
            static let helpButton = "Delete, hardlink, symlink"
            /// What the ? button shows: each way to free the space and what it means.
            static let helpRows: [(term: String, means: String)] = [
                (delete, "Moves the other copies to the Trash."),
                (hardlink, "One file, several paths. Editing it anywhere changes it everywhere."),
                (symlink, "The other paths point to the copy you keep. They break if it moves."),
                ("Clone", "Separate files that share space until one of them changes."),
            ]
            /// Under those.
            static let helpFooter = "The space comes back when the Trash is emptied. Undo puts the copies back."
            /// The tooltip on a set's tick.
            static let deleteDuplicatesHelp = "Delete the duplicates on the next Clean"
            /// A set's arrow (tooltip) and what VoiceOver can do on it, to close it.
            static let hideCopies = "Hide copies"
            /// The same, to open it.
            static let showCopies = "Show copies"
            /// A set's action that moves the other copies to the Trash. Also a term in the ? button's help.
            static let delete = "Delete"
            /// A set's action that replaces them with hard links.
            static let hardlink = "Hardlink"
            /// A set's action that replaces them with symlinks.
            static let symlink = "Symlink"
            /// The tooltip on Delete in a set's menu.
            static let deleteHelp = "Move the other copies to the Trash"
            /// The tooltip on Hardlink.
            static let hardlinkHelp = "Replace the other copies with hard links to the one you keep"
            /// The tooltip on Symlink.
            static let symlinkHelp = "Replace the other copies with symlinks to the one you keep"
            /// By the copy that stays, and under the pointer on the others: click to keep that one.
            static let keep = "Keep"
            /// Under a copy that's a folder's files: how many and how much. folderFiles(3, "2 GB") → "3 files · 2 GB"
            static func folderFiles(_ count: Int, _ size: String) -> String { count == 1 ? "1 file · \(size)" : "\(count) files · \(size)" }
            /// Under a copy's name, which shortens first: its date and size. copyFacts("12 Nov 2025", "2 GB") → " · 12 Nov 2025 · 2 GB"
            static func copyFacts(_ date: String, _ size: String) -> String { " · \(date) · \(size)" }
            /// A kind of set: duplicates. (Copy List writes kinds in lower case, and agents read them.)
            static let duplicates = "Duplicates"
            /// A kind of set: hard links.
            static let hardlinks = "Hardlinks"
            /// A kind of set: clones.
            static let clones = "Clones"
            /// A kind of set: symlinks whose target is gone.
            static let brokenSymlinks = "Broken symlinks"
            /// A set's title: duplicates in one folder. duplicatesIn(3, "Movies") → "3 duplicates in Movies"
            static func duplicatesIn(_ count: Int, _ place: String) -> String { "\(count) duplicates in \(place)" }
            /// The same across folders. duplicatesInFolders(3, 2) → "3 duplicates in 2 folders"
            static func duplicatesInFolders(_ count: Int, _ folders: Int) -> String { "\(count) duplicates in \(folders) folders" }
            /// A set of links' title. filesIn(3, "Movies") → "3 files in Movies"
            static func filesIn(_ count: Int, _ place: String) -> String { "\(count) files in \(place)" }
            /// Under a set of many files: where their originals are, two at most, and how many more.
            /// originalsIn(["Movies", "Desktop"], more: 0) → "Originals in Movies, Desktop"; more: 2 → "… Desktop +2"
            static func originalsIn(_ places: [String], more: Int) -> String {
                let list = places.joined(separator: ", ")
                return more > 0 ? "Originals in \(list) +\(more)" : "Originals in \(list)"
            }
            /// Under a set in one folder. copiesIn(3, "Movies") → "3 copies in Movies"
            static func copiesIn(_ count: Int, _ place: String) -> String { "\(count) copies in \(place)" }
            /// Under a set across folders: the first two, and how many more. copiesAt(3, "Movies", "Desktop", more: 0) →
            /// "3 copies · Movies, Desktop"; more: 1 → "3 copies · Movies, Desktop +1"
            static func copiesAt(_ count: Int, _ first: String, _ second: String, more: Int) -> String {
                more > 0 ? "\(count) copies · \(first), \(second) +\(more)" : "\(count) copies · \(first), \(second)"
            }
            /// A symlink's target on a disk that isn't plugged in. targetNotConnected("/Volumes/Spare/film.mov") →
            /// "/Volumes/Spare/film.mov (not connected)"
            static func targetNotConnected(_ place: String) -> String { "\(place) (not connected)" }
            /// A symlink's target that's gone. targetMissing("~/film.mov") → "~/film.mov (missing)"
            static func targetMissing(_ place: String) -> String { "\(place) (missing)" }
            /// The heading folded under the sets for files that already share their space.
            static let hardlinksAndClones = "Hardlinks and clones"
            /// A kind of set: symlinks. Also the heading folded under the sets for them.
            static let symlinks = "Symlinks"
            /// Under a hardlinked file: where its other paths are, two at most, and how many more.
            /// hardlinked(["Movies", "Desktop"], more: 0) → "Hardlink · Movies, Desktop"; more: 3 → "Hardlink · Movies, Desktop +3"
            static func hardlinked(_ places: [String], more: Int) -> String {
                let list = places.joined(separator: ", ")
                return more > 0 ? "Hardlink · \(list) +\(more)" : "Hardlink · \(list)"
            }
            /// The same for a clone. cloned(["Movies"], more: 0) → "Clone · Movies"
            static func cloned(_ places: [String], more: Int) -> String {
                let list = places.joined(separator: ", ")
                return more > 0 ? "Clone · \(list) +\(more)" : "Clone · \(list)"
            }
            /// Under a symlink: where it is and what it points to. points("Desktop/film", to: "~/Movies/film.mov") →
            /// "Desktop/film → ~/Movies/film.mov"
            static func points(_ place: String, to target: String) -> String { "\(place) → \(target)" }
        }

        /// The panel while searching, and the small files listed under it.
        enum Search {
            /// The title, searching in a folder, with how much it all takes. inFolder("12", "Documents", "4.1 GB") →
            /// "12 in Documents · 4.1 GB"
            static func inFolder(_ count: String, _ folder: String, _ size: String) -> String { "\(count) in \(folder) · \(size)" }
            /// The title, searching the whole disk. found("12", "4.1 GB") → "12 found · 4.1 GB"
            static func found(_ count: String, _ size: String) -> String { "\(count) found · \(size)" }
            /// The title, searching the whole disk with small files listed too. onTheMap("12", "4.1 GB") →
            /// "12 on the map · 4.1 GB"
            static func onTheMap(_ count: String, _ size: String) -> String { "\(count) on the map · \(size)" }
            /// Under the title when the list is cut: the first 120 in the order chosen.
            static let top120Shown = "First 120 shown"
            /// Sorted by Date Modified, the line under a find: when it changed, then its folder. dated("12 Nov", "Movies") →
            /// "12 Nov · Movies"
            static func dated(_ date: String, _ folder: String) -> String { "\(date) · \(folder)" }
            /// The ? beside the title (tooltip).
            static let helpButton = "Searching"
            /// What the ? shows: how to search and the keys, a line each.
            static let helpRows: [(term: String, means: String)] = [
                ("bad s02", "Words in any order, in the name or its folders."),
                (".mp4", "Names that end with it. Several mean any of them."),
                ("\"…\"", "Exactly this, spaces and all."),
                ("↓ ↑ ↩", "Move through what's found, and open it."),
                ("⌘", "Hold for Quick Look. ⌘Y keeps it open."),
            ]
            /// Under those.
            static let helpFooter = "A click shows where a file is and keeps the list. A double-click opens it."
            /// The heading of files under 1 MiB, with Search Small Files on.
            static let smallFiles = "Small Files"
            /// That heading's tooltip.
            static let smallFilesHelp = "Files under 1 MiB, too small to be on the map"
            /// That heading's count. smallFilesFound("12") → "12 found"
            static func smallFilesFound(_ count: String) -> String { "\(count) found" }
            /// The same when there are more than it lists. smallFilesFound("1,204", top: 500) → "1,204 found · top 500"
            static func smallFilesFound(_ count: String, top: Int) -> String { "\(count) found · top \(top)" }
            /// Under the heading, on a drive: they're only read on the Mac.
            static let onlyOnTheMac = "Only on the Mac"
            /// Under that.
            static let smallFilesNotSearched = "Small files on the drive aren't searched"
            /// Under the heading, when the last scan didn't read them.
            static let notReadYet = "Not read yet"
            /// Under that.
            static let scanAgainReadsThem = "Scan Again reads them"
            /// Under the heading, when none match.
            static let noneFound = "None found"
        }
    }
    // MARK: - Bar under Free Up's list

    /// The bar at the bottom of the inspector in Free Up: the button that cleans, and what follows a clean.
    enum BottomBar {
        /// Brings back what was selected before Deselect all.
        static let restoreSelection = "Restore selection"
        /// The button when only the Trash is selected. emptyTrash("3.87 GB") → "Empty Trash: 3.87 GB"
        static func emptyTrash(_ size: String) -> String { "Empty Trash: \(size)" }
        /// The button. clean("12.3 GB") → "Clean 12.3 GB"
        static func clean(_ size: String) -> String { "Clean \(size)" }
        /// The button when the checks hold some back. clean(3, of: 5, "9.6 GB") → "Clean 3 of 5: 9.6 GB"
        static func clean(_ ready: Int, of count: Int, _ size: String) -> String { "Clean \(ready) of \(count): \(size)" }
        /// The button's tooltip.
        static let cleanHelp = "Moves everything to the Trash. Undo puts it back."

        // After a clean

        /// Empties the Trash, when it held things from before.
        static let emptyTrash = "Empty Trash"
        /// Empties the Trash of only what was just cleaned.
        static let deletePermanently = "Delete permanently"
        /// Takes back a clean that moved nothing.
        static let cancel = "Cancel"
        /// What's still selected because it couldn't go. stillSelected(2) → "2 still selected"
        static func stillSelected(_ count: Int) -> String { "\(count) still selected" }
        /// Leaves what was cleaned in the Trash for now.
        static let notNow = "Not now"
        /// Not now's tooltip.
        static let leaveInTrashHelp = "Leave it in the Trash"
    }

    // MARK: - Card

    /// The card for what's selected (Quick Look, Shift-Space). Back, Open, Show in Finder, Free Up and Backup are in `Shared`.
    enum Card {
        /// The tooltip on the close button.
        static let close = "Close (Esc)"
        /// Facts under the title: how many files a folder holds. files(1) → "1 file"; files(1204) → "1,204 files"
        static func files(_ count: Int) -> String { count == 1 ? "1 file" : "\(count.formatted()) files" }
        /// Facts under the title: when it last changed. changedAgo("3 days ago") → "changed 3 days ago"
        static func changedAgo(_ ago: String) -> String { "changed \(ago)" }
        /// The row for what's too small to list on its own.
        static let smallerItems = "Smaller items here"
        /// The footer button that goes into a folder.
        static let goInto = "Go Into"
        /// The Free Up button's tooltip, when it's on Free Up's list.
        static let deselectInFreeUp = "Deselect in Free Up"
        /// The same, when it isn't.
        static let selectInFreeUp = "Select in Free Up"
        /// The Backup button's tooltip, when it's on Backup's list.
        static let deselectForBackup = "Deselect for Backup"
        /// The same, when it isn't.
        static let selectForBackup = "Select for Backup"
        /// A picture's or film's size. dimensions(1920, 1080) → "1920 × 1080"
        static func dimensions(_ width: Int, _ height: Int) -> String { "\(width) × \(height)" }
        /// A film's frame rate. framesPerSecond("24") → "24 fps"
        static func framesPerSecond(_ rate: String) -> String { "\(rate) fps" }
    }
    // MARK: - Windows

    /// The app's windows.
    enum Windows {
        /// The Agents window: its title and heading, and the tooltip on the capsule over the map that opens it.
        static let agents = "Agents"
        /// The Full Disk Access guide's window title.
        static let fullDiskAccess = "Full Disk Access"
        /// The update window's title.
        static let update = "Update Headroom"

        /// The About window. Its title is Shared.aboutHeadroom, its heading Shared.appName.
        enum About {
            /// Under the name. version("1.0", build: "296") → "Version 1.0  ·  Build 296"
            static func version(_ version: String, build: String) -> String { "Version \(version)  ·  Build \(build)" }
            /// The button when a new version is out. updateTo("Headroom 1.1") → "Update to Headroom 1.1"
            static func updateTo(_ name: String) -> String { "Update to \(name)" }
        }

        /// The Agents window, top to bottom, and the capsule over the map that says which agents are connected.
        enum Agents {
            /// The capsule over the map. connected("Claude Code and Codex") → "Claude Code and Codex connected"
            static func connected(_ names: String) -> String { "\(names) connected" }
            /// Two agents' names in the capsule. bothNames("Claude Code", "Codex") → "Claude Code and Codex"
            static func bothNames(_ first: String, _ second: String) -> String { "\(first) and \(second)" }
            /// Three or more in the capsule. andMore("Claude Code", 2) → "Claude Code and 2 more"
            static func andMore(_ first: String, _ more: Int) -> String { "\(first) and \(more) more" }

            /// In the window, with none.
            static let noAgents = "No agents"
            /// The heading over the agents connected now.
            static let connected = "Connected"
            /// An agent's state, and the heading over the agents allowed.
            static let allowed = "Allowed"
            /// An agent's state: refused.
            static let notAllowed = "Not allowed"
            /// An agent's state: asking, waiting for you.
            static let waiting = "Waiting"
            /// Under an agent's name: its program and who signed it. origin("claude", signer: "Anthropic PBC") → "claude  ·  Anthropic PBC"
            static func origin(_ program: String, signer: String) -> String { "\(program)  ·  \(signer)" }
            /// Who signed it, when no one did.
            static let unsigned = "Unsigned"
            /// What allowing an agent lets it do.
            static let whatAllowingMeans =
                "It can see the names and sizes of your files and folders, and select them for Free Up or Backup. Only you can clean or move them."
            /// When an agent was last used. lastUsed("3 days ago") → "Last used 3 days ago"
            static func lastUsed(_ ago: String) -> String { "Last used \(ago)" }
            /// The same, never used.
            static let notUsedYet = "Not used yet"
            /// What VoiceOver calls the switch of what an agent may do.
            static let access = "Access"
            /// The switch's choice: may look and select.
            static let lookAndSelect = "Look and select"
            /// Look and select's tooltip.
            static let lookAndSelectHelp = "Let it select files for Free Up and Backup"
            /// The switch's choice: may only look.
            static let lookOnly = "Look only"
            /// Look only's tooltip.
            static let lookOnlyHelp = "Let it only look"
            /// Takes an agent off the list.
            static let remove = "Remove"
            /// Remove's tooltip.
            static let removeHelp = "Take back its access"
            /// The heading over the command an agent runs to reach Headroom.
            static let mcpCommand = "MCP server command"
            /// Copies the command.
            static let copy = "Copy"
            /// Copy, just after copying.
            static let copied = "Copied"
            /// The command's tooltip.
            static let mcpHelp = "Add to an agent as an MCP server"
            /// The heading over what agents asked for, and when.
            static let activity = "Activity"
        }

        /// The update window, state by state, and what the updater calls versions and says went wrong.
        enum Update {
            // Checking

            /// The heading while checking.
            static let checking = "Checking for updates…"
            /// Under it, the version you have. youHave("1.0") → "You have 1.0."
            static func youHave(_ version: String) -> String { "You have \(version)." }

            // Up to date

            /// The heading.
            static let upToDate = "Headroom is up to date"
            /// Under it. newest("1.0") → "1.0 is the newest version."
            static func newest(_ version: String) -> String { "\(version) is the newest version." }
            /// Closes the window, up to date or after a failed check.
            static let ok = "OK"

            // Couldn't check (the reason, below, is under it)

            /// The heading.
            static let couldntCheck = "Couldn't check for updates"
            /// Checks again, or installs again after a failed update.
            static let tryAgain = "Try again"

            // A new version

            /// The heading. available("1.1") → "Headroom 1.1 is available"
            static func available(_ name: String) -> String { "Headroom \(name) is available" }
            /// Won't offer this version again.
            static let skipThisVersion = "Skip This Version"
            /// Skip's tooltip.
            static let skipHelp = "Don't offer this version again"
            /// Installs it.
            static let installUpdate = "Install Update"
            /// Install's tooltip.
            static let installHelp = "Install and relaunch Headroom"
            /// The heading over the new version's notes.
            static let whatsNew = "What's new"
            /// Before each note.
            static let bullet = "•"

            // Downloading and installing

            /// The heading while downloading. downloading("1.1") → "Downloading 1.1"
            static func downloading(_ name: String) -> String { "Downloading \(name)" }
            /// Under it. progress("12 MB", of: "48 MB") → "12 MB of 48 MB"
            static func progress(_ received: String, of total: String) -> String { "\(received) of \(total)" }
            /// Stops the download.
            static let cancel = "Cancel"
            /// The heading while installing. installing("1.1") → "Installing 1.1…"
            static func installing(_ name: String) -> String { "Installing \(name)…" }
            /// Under it.
            static let willRelaunch = "Headroom will relaunch."

            // Failed (the reason, below, is under it)

            /// The heading.
            static let failed = "Update failed"
            /// Opens the release's web page.
            static let downloadPage = "Download Page"

            // Names of versions

            /// A version with its stage. withStage("1.1", "beta") → "1.1 beta"
            static func withStage(_ number: String, _ stage: String) -> String { "\(number) \(stage)" }
            /// A version with its build. withBuild("1.1 beta", build: 296) → "1.1 beta, build 296"
            static func withBuild(_ shown: String, build: Int) -> String { "\(shown), build \(build)" }

            // What went wrong

            /// GitHub's answer wasn't what was expected.
            static let noAnswer = "GitHub sent an unexpected response. Try again later."
            /// The download isn't a disk image.
            static let notADisk = "The download isn't a valid disk image."
            /// The download is another version than offered.
            static let notThisApp = "The download contains a different version."
            /// The download's signature doesn't match.
            static let damaged = "The new version's signature doesn't match, so it wasn't installed."
            /// The installed app couldn't be replaced.
            static let cantWrite = "Headroom couldn't replace the installed version."
            /// No internet.
            static let noInternet = "No internet connection."
            /// GitHub didn't answer in time.
            static let timedOut = "The connection to GitHub timed out."
        }

        /// The guide to allowing Full Disk Access, top to bottom.
        enum AccessGuide {
            /// Its heading.
            static let title = "Allow Full Disk Access"
            /// Under the heading: why it's needed.
            static let why = "Required to scan Desktop, Documents, Downloads, Mail, Messages and other app data. Without it, Headroom reads nothing."
            /// Step 1.
            static let step1 = "Open System Settings › Privacy & Security › Full Disk Access."
            /// Step 2.
            static let step2 = "Turn on Headroom. If it's already on, turn it off and on again. If it's not listed, click + and add it."
            /// Step 3.
            static let step3 = "If asked, click Quit & Reopen. The scan starts by itself."
            /// Under the steps.
            static let privacy = "Nothing about your disk leaves your Mac."
            /// Closes the guide until the next version.
            static let notNow = "Not now"
            /// Not now's tooltip.
            static let notNowHelp = "Hide until the next version"
            /// Opens the Full Disk Access settings.
            static let openSystemSettings = "Open System Settings"
        }
    }

    // MARK: - Messages

    /// Alerts, cards over the map, and the tips at the bottom of the map after something is done.
    enum Messages {
        // Tips: copying (Edit › Copy Name, Copy Path, Copy List)

        /// After Copy Name or Copy Path. copied("film.mov") → "Copied: film.mov"
        static func copied(_ text: String) -> String { "Copied: \(text)" }
        /// After Copy Path of several. copiedPaths(3) → "Copied 3 paths"
        static func copiedPaths(_ count: Int) -> String { "Copied \(count) paths" }
        /// After Copy List. copiedLines(1) → "Copied 1 line"; copiedLines(12) → "Copied 12 lines"
        static func copiedLines(_ count: Int) -> String { count == 1 ? "Copied 1 line" : "Copied \(count) lines" }
        /// Copy List with nothing listed.
        static let nothingToCopy = "Nothing to copy."
        /// Copy Path of something with no path. hasNoPath("Free") → "Free has no path."; with no name → "This has no path."
        static func hasNoPath(_ name: String?) -> String { name.map { "\($0) has no path." } ?? "This has no path." }

        // Tips: selecting

        /// Space, or a select shortcut, with nothing pointed at.
        static let pointToAnItemFirst = "Point to an item first"
        /// After selecting one thing. selected("Caches") → "Selected: Caches"
        static func selected(_ name: String) -> String { "Selected: \(name)" }
        /// After deselecting it. deselected("Caches") → "Deselected: Caches"
        static func deselected(_ name: String) -> String { "Deselected: \(name)" }
        /// After selecting files for Backup. selectedFiles(1) → "Selected 1 file"; selectedFiles(3) → "Selected 3 files"
        static func selectedFiles(_ count: Int) -> String { count == 1 ? "Selected 1 file" : "Selected \(count) files" }
        /// The same, with small ones left out. selectedFiles(3, leftOut: 2, under: "10 MB") → "Selected 3 files · 2 under 10 MB left out"
        static func selectedFiles(_ count: Int, leftOut: Int, under size: String) -> String {
            "\(selectedFiles(count)) · \(leftOut) under \(size) left out"
        }
        /// After deselecting them. deselectedFiles(3) → "Deselected 3 files"
        static func deselectedFiles(_ count: Int) -> String { count == 1 ? "Deselected 1 file" : "Deselected \(count) files" }
        /// Selecting for Backup where no file is big enough. noFilesOf("10 MB") → "No files of 10 MB or more here"
        static func noFilesOf(_ size: String) -> String { "No files of \(size) or more here" }
        /// Selecting in Backup's picture where nothing is on that side. nothingHereOn("Spare") → "Nothing here on Spare"
        static func nothingHereOn(_ drive: String) -> String { "Nothing here on \(drive)" }
        /// The same on the Mac's side.
        static let nothingHereOnThisMac = "Nothing here on this Mac"
        /// Selecting a moved file, in Free Up or Backup.
        static let alreadyMoved = "Already moved. Move it back from the Moved list."
        /// Selecting what Headroom can't read.
        static let headroomCantReadThis = "Headroom can't read this."
        /// Selecting part of macOS. isPartOfMacOS("System") → "System is part of macOS."
        static func isPartOfMacOS(_ name: String) -> String { "\(name) is part of macOS." }
        /// Selecting a row that can't be selected and says nothing why. cantSelectHere("Mail") → "Mail can't be selected here."
        static func cantSelectHere(_ title: String) -> String { "\(title) can't be selected here." }
        /// Selecting, or cleaning, something protected. isProtected("Photos Library") → "Photos Library is protected."
        static func isProtected(_ name: String) -> String { "\(name) is protected." }
        /// Selecting while a clean runs.
        static let stillCleaning = "Still cleaning."
        /// Selecting for Backup what Free Up had. removedFromFreeUp("film.mov") → "Removed from Free Up: film.mov"
        static func removedFromFreeUp(_ name: String) -> String { "Removed from Free Up: \(name)" }
        /// The same for several. removedFromFreeUp(count: 3) → "3 removed from Free Up"
        static func removedFromFreeUp(count: Int) -> String { "\(count) removed from Free Up" }
        /// Selecting for Free Up what Backup had. removedFromBackup("film.mov") → "Removed from Backup: film.mov"
        static func removedFromBackup(_ name: String) -> String { "Removed from Backup: \(name)" }
        /// The same for several. removedFromBackup(count: 3) → "3 removed from Backup"
        static func removedFromBackup(count: Int) -> String { "\(count) removed from Backup" }

        // Tips and messages: cleaning, and Copies' actions

        /// Cleaning or a Copies action before the scan has finished.
        static let stillScanning = "Still scanning."
        /// A Copies action on files that are all protected.
        static let theseFilesAreProtected = "These files are protected."
        /// A Copies action that changed nothing; the reason follows when there is one.
        static let nothingChanged = "Nothing changed."
        /// After Delete in Copies. movedCopies(1, of: "film.mov") → "Moved 1 copy of film.mov to the Trash."
        static func movedCopies(_ count: Int, of title: String) -> String {
            count == 1 ? "Moved 1 copy of \(title) to the Trash." : "Moved \(count) copies of \(title) to the Trash."
        }
        /// After Hardlink. hardlinkedCopies(3, of: "film.mov") → "Hardlinked 3 copies of film.mov."
        static func hardlinkedCopies(_ count: Int, of title: String) -> String {
            count == 1 ? "Hardlinked 1 copy of \(title)." : "Hardlinked \(count) copies of \(title)."
        }
        /// After Symlink. symlinkedCopies(3, of: "film.mov") → "Symlinked 3 copies of film.mov."
        static func symlinkedCopies(_ count: Int, of title: String) -> String {
            count == 1 ? "Symlinked 1 copy of \(title)." : "Symlinked \(count) copies of \(title)."
        }
        /// After those, when some were left. skippedSome("2 are in use.") → "Skipped some: 2 are in use."
        static func skippedSome(_ why: String) -> String { "Skipped some: \(why)" }
        /// Move to Trash Anyway, when it's gone meanwhile. noLongerThere("film.mov") → "film.mov is no longer there."
        static func noLongerThere(_ title: String) -> String { "\(title) is no longer there." }
        /// After Move to Trash. movedToTrash("film.mov", renamed: nil) → "Moved to Trash: film.mov";
        /// renamed: "film 2.mov" → "Moved to Trash: film.mov (shown as film 2.mov)"
        static func movedToTrash(_ title: String, renamed shownAs: String?) -> String {
            shownAs.map { "Moved to Trash: \(title) (shown as \($0))" } ?? "Moved to Trash: \(title)"
        }
        /// Move to Trash that didn't go; the reason follows. wasntMoved("film.mov") → "film.mov wasn't moved."
        static func wasntMoved(_ title: String) -> String { "\(title) wasn't moved." }
        /// After Undo. putBack(1, first: "Caches") → "Put back: Caches"; putBack(3, …) → "Put back 3 items"
        static func putBack(_ count: Int, first: String) -> String { count == 1 ? "Put back: \(first)" : "Put back \(count) items" }
        /// The message when a clean couldn't move some. couldntMoveToTrash(1) →
        /// "1 item couldn't be moved to the Trash. Details in Free Up."
        static func couldntMoveToTrash(_ count: Int) -> String {
            count == 1
                ? "1 item couldn't be moved to the Trash. Details in Free Up."
                : "\(count) items couldn't be moved to the Trash. Details in Free Up."
        }
        /// The message when Undo couldn't put some back. couldntPutBack(1) → "1 item couldn't be put back. It's still in the
        /// Trash."; couldntPutBack(3) → "3 items couldn't be put back. They're still in the Trash."
        static func couldntPutBack(_ count: Int) -> String {
            count == 1
                ? "1 item couldn't be put back. It's still in the Trash."
                : "\(count) items couldn't be put back. They're still in the Trash."
        }
        /// The message after Undo of a clean that moved files to another disk.
        static let everythingIsBack = "Everything is back. The copies on the other disk remain."

        // Tips: Backup

        /// A move or Move Back with the drive unplugged. connectFirst("Spare") → "Connect Spare first."
        static func connectFirst(_ drive: String) -> String { "Connect \(drive) first." }
        /// A move with nothing selected.
        static let nothingSelectedForBackup = "Nothing selected for Backup."
        /// Choosing a location while Headroom cleans or moves.
        static let headroomIsBusy = "Headroom is busy."
        /// The question before turning notes off, when there are notes. removeNotesTitle(284) → "Remove 284 notes?"
        static func removeNotesTitle(_ count: Int) -> String { count == 1 ? "Remove 1 note?" : "Remove \(count) notes?" }
        /// Under it.
        static let removeNotesMessage = "The files stay on their drives and in Moved. The notes go to the Trash."
        /// Its buttons.
        static let removeNotes = "Remove"
        static let removeNotesCancel = "Cancel"
        /// Notes that couldn't go. notesNotRemoved(3) → "3 notes couldn't be moved to the Trash."
        static func notesNotRemoved(_ count: Int) -> String {
            count == 1 ? "1 note couldn't be moved to the Trash." : "\(count) notes couldn't be moved to the Trash."
        }
        /// Choosing a folder that's gone.
        static let thatFolderIsntThere = "That folder isn't there."
        /// Choosing a folder on the disk shown.
        static let chooseAFolderOnAnother = "Choose a folder on another disk."
        /// Choosing a folder on a drive that can't be written to. driveIsReadOnly("Spare") → "Spare is read-only."
        static func driveIsReadOnly(_ drive: String) -> String { "\(drive) is read-only." }

        // Something to move to the Trash is in use

        /// The alert's title. inUse("Final Cut Pro") → "Final Cut Pro is in use"; with no name → "This is in use"
        static func inUse(_ name: String?) -> String { name.map { "\($0) is in use" } ?? "This is in use" }
        /// The alert's message: why it's in use, then that Undo still works.
        /// inUseMessage("It's open in Final Cut Pro.") → "It's open in Final Cut Pro. Undo works until the Trash is emptied."
        static func inUseMessage(_ why: String) -> String { "\(why) Undo works until the Trash is emptied." }
        /// Moves it anyway.
        static let moveToTrashAnyway = "Move to Trash Anyway"
        /// Leaves it.
        static let inUseCancel = "Cancel"

        // The Full Disk Access card over the map (its title is Shared.needsFullDiskAccess)

        /// Opens the guide to allowing access.
        static let allowAccess = "Allow…"
        /// Allow's tooltip.
        static let allowAccessHelp = "Show how to allow access"
        /// The tooltip on the card's close button.
        static let accessNotNowHelp = "Not now"
    }

    // MARK: - Free Up's catalog

    /// What Free Up knows and suggests. A row's title and the line under it show in Free Up's list; its detail shows when the
    /// row is opened, and as its tooltip. Agents read the same words through their tools.
    enum Catalog {
        /// How safe a kind of thing is to remove: its name, then what that means. Agents read these; the list shows safety by
        /// colour.
        enum Safety {
            /// Nothing of yours is in it.
            static let noLoss = "No loss"
            /// Its app makes it again.
            static let rebuildsItself = "Rebuilds itself"
            /// It can be downloaded again.
            static let reDownloadable = "Re-downloadable"
            /// Only you can say.
            static let reviewFirst = "Review first"
            /// macOS looks after it; never offered.
            static let managedByMacOS = "Managed by macOS"
            /// What No loss means.
            static let nothingIsLost = "Nothing is lost."
            /// What Rebuilds itself means.
            static let madeAgainWhenNeeded = "Made again when needed."
            /// What Re-downloadable means.
            static let comesBackButYouWait = "Comes back, but you wait for the download."
            /// What Review first means.
            static let onlyYouKnowIfThese = "Only you know if these still matter."
            /// What Managed by macOS means.
            static let macOSLooksAfterThis = "macOS looks after this."
            /// What agents are told removing it means. removingIt("No loss", "Nothing is lost.") → "No loss. Nothing is lost."
            static func removingIt(_ safety: String, _ means: String) -> String { "\(safety). \(means)" }
        }

        /// The folders Free Up knows by where they are or what they're called: each one's title, by the folder it's for, then
        /// its detail. Some titles are the ring's own names, in `RingNames`.
        enum Folders {
            /// Android SDK tools and emulator images, as one row when there are several.
            static let androidTools = "Android tools"
            /// Its detail.
            static let androidSDKToolsAndEmulator = "Android SDK tools and emulator system images. Android Studio re-downloads them when needed."
            /// The detail for RingNames.memorySwap.
            static let memorySwapDetail = "Memory that macOS moved to disk. It fills up when many apps are open and resets on restart."
            /// The detail for RingNames.startupAndUpdates.
            static let startupAndUpdatesDetail =
                "The startup volumes, plus any downloaded macOS update. Installing a waiting update frees most of the extra space."
            /// The detail for RingNames.macOS.
            static let macOSDetail = "The operating system, on its own sealed volume. It can't be changed or removed."
            /// The detail for RingNames.recovery.
            static let recoveryDetail = "macOS Recovery, for repairing or reinstalling macOS."
            /// The detail for RingNames.hidden.
            static let hiddenDetail = "In use, but Headroom can't read it: private macOS folders, root-only data and APFS snapshots."
            /// ~/.cache/huggingface, and any huggingface folder.
            static let huggingFaceModels = "Hugging Face models"
            /// Its detail.
            static let huggingFaceModelsDetail = "AI model weights. Each is re-downloaded on next use."
            /// The detail for RingNames.apps.
            static let appsDetail = "Installed apps. Deleting one leaves its settings behind."
            /// /Library.
            static let systemLibrary = "System Library"
            /// Its detail.
            static let systemLibraryDetail = "Files shared by every user and by the system."
            /// /System.
            static let system = "System"
            /// Its detail.
            static let systemDetail = "The parts of macOS that live on your data volume."
            /// /private.
            static let systemData = "System data"
            /// Its detail.
            static let systemDataDetail = "Logs, temporary files and the working data of macOS."
            /// /usr.
            static let systemTools = "System tools"
            /// Its detail.
            static let systemToolsDetail = "Command-line tools."
            /// /opt.
            static let installedTools = "Installed tools"
            /// Its detail.
            static let installedToolsDetail = "Command-line tools, usually from Homebrew."
            /// ~/.Trash: the Trash's row (and the Trash folder at the top of another disk).
            static let trash = "Trash"
            /// Its detail.
            static let trashDetail = "Deleted items. They use space until the Trash is emptied."
            /// /private/tmp.
            static let temporaryFiles = "Temporary files"
            /// Its detail.
            static let temporaryFilesDetail = "Scratch files from running apps and sessions. A restart clears them."
            /// /private/var/folders/*/*/X/com.google.Chrome.code_sign_clone.
            static let chromeSigningCopies = "Chrome signing copies"
            /// Its detail.
            static let chromeSigningCopiesDetail =
                "Copies Chrome makes of itself to check its signature. Mostly clones of Chrome. A restart clears them."
            /// /System/Library/AssetsV2.
            static let systemDownloads = "System downloads"
            /// Its detail.
            static let systemDownloadsDetail = "Siri voices, Apple Intelligence models and other things macOS fetches for itself. macOS manages them."
            /// /Library/Caches/*.
            static let systemCache = "System cache"
            /// Its detail.
            static let systemCacheDetail = "Cached files shared by every user. They rebuild themselves."
            /// ~/Library/Caches/*.
            static let appCache = "App cache"
            /// Its detail.
            static let appCacheDetail = "An app's cache. Rebuilt as you use the app, which may be slower at first."
            /// ~/Library/Logs.
            static let logs = "Logs"
            /// Its detail.
            static let logsDetail = "Log files and crash reports. Apps write new ones."
            /// ~/Library/Caches/Homebrew.
            static let homebrewDownloads = "Homebrew downloads"
            /// Its detail.
            static let homebrewDownloadsDetail = "Installers Homebrew kept after installing."
            /// ~/Library/Caches/pip.
            static let pipDownloads = "pip downloads"
            /// Its detail.
            static let pipDownloadsDetail = "Python packages pip kept after installing."
            /// ~/Library/Caches/Google.
            static let chromeCache = "Chrome cache"
            /// Its detail.
            static let chromeCacheDetail = "Copies of web pages. Sites load a little slower at first. Your logins aren't stored here."
            /// ~/Library/Caches/ms-playwright.
            static let playwrightBrowsers = "Playwright browsers"
            /// Its detail.
            static let playwrightBrowsersDetail = "Browsers Playwright downloads for testing."
            /// ~/.cache/*.
            static let toolCache = "Tool cache"
            /// Its detail.
            static let toolCacheDetail = "A command-line tool's cache. It rebuilds the next time the tool runs."
            /// ~/.cache/uv.
            static let uvCache = "uv cache"
            /// Its detail.
            static let uvCacheDetail = "Python packages cached by uv. Quit tools using them first."
            /// ~/.npm/_cacache.
            static let npmCache = "npm cache"
            /// Its detail.
            static let npmCacheDetail = "Packages npm has downloaded before."
            /// ~/.npm/_npx.
            static let npxCache = "npx cache"
            /// Its detail.
            static let npxCacheDetail = "Tools npx has downloaded before."
            /// ~/.gradle/caches.
            static let gradleCache = "Gradle cache"
            /// Its detail.
            static let gradleCacheDetail = "Android and Java build dependencies. The next build downloads them again and takes longer."
            /// ~/.gradle/wrapper/dists.
            static let gradleVersions = "Gradle versions"
            /// Its detail.
            static let gradleVersionsDetail = "Copies of Gradle itself, downloaded by project builds."
            /// ~/.cargo/registry.
            static let cargoPackages = "Cargo packages"
            /// Its detail.
            static let cargoPackagesDetail = "Rust dependencies. The next build downloads them again."
            /// ~/go/pkg/mod.
            static let goModules = "Go modules"
            /// Its detail.
            static let goModulesDetail = "Go dependencies. The next build downloads them again."
            /// ~/Library/pnpm/store and ~/.pnpm-store.
            static let pnpmStore = "pnpm store"
            /// Its detail.
            static let pnpmStoreDetail = "Packages shared between your projects."
            /// ~/.bun/install/cache.
            static let bunCache = "Bun cache"
            /// Its detail.
            static let bunCacheDetail = "Packages Bun has downloaded before."
            /// ~/Library/Developer/Xcode/DerivedData, and any DerivedData folder.
            static let xcodeBuildOutput = "Xcode build output"
            /// Its detail.
            static let xcodeBuildOutputDetail = "Xcode makes this again on the next build, which takes longer."
            /// ~/Library/Developer/CoreSimulator/Caches.
            static let simulatorCaches = "Simulator caches"
            /// Its detail.
            static let simulatorCachesDetail = "Rebuild the next time a simulator starts."
            /// ~/Library/Application Support/Claude/Cache.
            static let claudeAppCache = "Claude app cache"
            /// Its detail.
            static let claudeAppCacheDetail = "Web content cached by the Claude app."
            /// ~/Library/Application Support/Claude/Code Cache.
            static let claudeAppCodeCache = "Claude app code cache"
            /// Its detail.
            static let claudeAppCodeCacheDetail = "Compiled code cached by the Claude app."
            /// ~/Library/Application Support/Code/Cache.
            static let vsCodeCache = "VS Code cache"
            /// Its detail.
            static let vsCodeCacheDetail = "Web content cached by VS Code."
            /// ~/Library/Application Support/Code/CachedData.
            static let vsCodeCompiledCache = "VS Code compiled cache"
            /// Its detail.
            static let vsCodeCompiledCacheDetail = "Compiled code cached by VS Code."
            /// ~/Library/Developer/Xcode/iOS DeviceSupport.
            static let iPhoneDebugSymbols = "iPhone debug symbols"
            /// Its detail.
            static let iPhoneDebugSymbolsDetail =
                "Xcode copies these from each iPhone or iOS version you've debugged. It copies them again when needed."
            /// ~/Library/Developer/CoreSimulator/Devices.
            static let simulatorDevices = "Simulator devices"
            /// Its detail.
            static let simulatorDevicesDetail = "Simulated iPhones and their data. Apps and files inside them are lost."
            /// ~/Library/Application Support/Steam/steamapps/common/*.
            static let steamGame = "Steam game"
            /// Its detail.
            static let steamGameDetail = "Steam can download this game again. Check first that your saves are in Steam Cloud."
            /// ~/.ollama/models.
            static let ollamaModels = "Ollama models"
            /// Its detail.
            static let ollamaModelsDetail = "AI model weights. Pull them again with Ollama."
            /// ~/.lmstudio/models.
            static let lmStudioModels = "LM Studio models"
            /// Its detail.
            static let lmStudioModelsDetail = "AI model weights. Download them again from LM Studio."
            /// ~/LLM/*.
            static let localAIModels = "Local AI models"
            /// Its detail.
            static let localAIModelsDetail = "AI model weights. Re-downloadable if you know where they came from."
            /// ~/Library/Android/sdk/system-images.
            static let androidSystemImages = "Android system images"
            /// Its detail.
            static let androidSystemImagesDetail = "Emulator system images. Android Studio re-downloads them when needed."
            /// ~/Library/Android/sdk/ndk/*.
            static let androidNDK = "Android NDK"
            /// Its detail.
            static let androidNDKDetail = "A version of the native build tools. A project that asks for it downloads it again."
            /// ~/.rustup/toolchains.
            static let rustToolchains = "Rust toolchains"
            /// Its detail.
            static let rustToolchainsDetail = "Versions of the Rust compiler. rustup installs them again."
            /// ~/Library/Application Support/com.apple.wallpaper.
            static let aerialWallpapers = "Aerial wallpapers"
            /// Its detail.
            static let aerialWallpapersDetail = "Video wallpapers. macOS downloads them again when you pick one."
            /// ~/.android/avd/*.
            static let androidEmulator = "Android emulator"
            /// Its detail.
            static let androidEmulatorDetail = "A virtual Android device and everything on it. Removing it loses that data."
            /// ~/Library/Developer/Xcode/Archives.
            static let xcodeArchives = "Xcode archives"
            /// Its detail.
            static let xcodeArchivesDetail = "Past app builds, only needed to debug crashes in those versions."
            /// ~/Library/Application Support/MobileSync/Backup.
            static let iPhoneBackups = "iPhone backups"
            /// Its detail.
            static let iPhoneBackupsDetail = "Local backups of your iPhone or iPad. They can't be recreated if the device is gone."
            /// ~/Library/Containers/com.docker.docker.
            static let docker = "Docker"
            /// Its detail.
            static let dockerDetail = "Docker's images and volumes. Prune inside Docker: moving this folder removes everything at once."
            /// Any node_modules folder next to a package.json.
            static let nodeModules = "node_modules"
            /// Its detail.
            static let nodeModulesDetail = "JavaScript packages for a project. `npm install` brings them back."
            /// Any .venv or venv folder.
            static let pythonEnvironments = "Python environments"
            /// Its detail.
            static let pythonEnvironmentsDetail = "A project's Python packages. Recreate them with its requirements or `uv sync`."
            /// Any __pycache__ folder.
            static let pythonBytecode = "Python bytecode"
            /// Its detail.
            static let pythonBytecodeDetail = "Compiled Python. It's made again the next time the code runs."
            /// Any .pytest_cache, .mypy_cache or .ruff_cache folder.
            static let pythonToolCaches = "Python tool caches"
            /// Its detail.
            static let pythonToolCachesDetail = "Caches from Python tools. They rebuild on the next run."
            /// Any .build folder next to a Package.swift.
            static let swiftBuildOutput = "Swift build output"
            /// Its detail.
            static let swiftBuildOutputDetail = "SwiftPM makes this again on the next build."
            /// Any .gradle folder.
            static let gradleProjectCaches = "Gradle project caches"
            /// Its detail.
            static let gradleProjectCachesDetail = "Gradle makes these again on the next build."
            /// Any Pods folder next to a Podfile.
            static let cocoaPodsPackages = "CocoaPods packages"
            /// Its detail.
            static let cocoaPodsPackagesDetail = "`pod install` brings these back."
            /// Any .next, .nuxt, .turbo or .parcel-cache folder.
            static let webBuildOutput = "Web build output"
            /// Its detail.
            static let webBuildOutputDetail = "The framework makes this again on the next build."
            /// Any .dart_tool folder.
            static let flutterBuildOutput = "Flutter build output"
            /// Its detail.
            static let flutterBuildOutputDetail = "`flutter pub get` and the next build make this again."
            /// Any .terraform folder.
            static let terraformPlugins = "Terraform plugins"
            /// Its detail.
            static let terraformPluginsDetail = "`terraform init` brings these back."
            /// Any .tox folder.
            static let pythonTestEnvironments = "Python test environments"
            /// Its detail.
            static let pythonTestEnvironmentsDetail = "tox makes these again on the next run."
            /// The line under Android tools' row. sdkVersions(3) → "3 SDK versions and system images"
            static func sdkVersions(_ count: Int) -> String { "\(count) SDK versions and system images" }
        }

        /// Rows Free Up works out from what's on the disk.
        enum Found {
            /// A folder of a known kind, or a version of one, by its title and version. versioned("Android NDK", "26.1") →
            /// "Android NDK 26.1"
            static func versioned(_ title: String, _ version: String) -> String { "\(title) \(version)" }
            /// Under a row of several folders. folders(3) → "3 folders"
            static func folders(_ count: Int) -> String { count == 1 ? "1 folder" : "\(count) folders" }
            /// Under the row of small app caches. apps(5) → "5 apps"
            static func apps(_ count: Int) -> String { count == 1 ? "1 app" : "\(count) apps" }
            /// After that line, when there's no file to rebuild them from. withNoManifest("3 folders") → "3 folders · No manifest"
            static func withNoManifest(_ line: String) -> String { "\(line) · No manifest" }
            /// The detail instead, then.
            static let noManifestNextToThese = "No manifest next to these, so it's unclear what to reinstall."
            /// The note on a row that changed lately, so may be in use: a known folder, and Android tools.
            static let changedInTheLast2Weeks = "Changed in the last 2 weeks"
            /// The note on a tool's cache used lately.
            static let usedInTheLast2Weeks = "Used in the last 2 weeks"
            /// The note on a cache whose app is open. isOpen("Xcode") → "Xcode is open"
            static func isOpen(_ app: String) -> String { "\(app) is open" }
            /// The detail of a cache from a tool Free Up doesn't know.
            static let unknownTool = "Unknown tool. It may hold more than a cache, such as a model."
            /// The row of app caches under 100 MB, together.
            static let smallerAppCaches = "Smaller app caches"
            /// Its detail.
            static let smallerAppCachesDetail = "App caches under 100 MB each. Rebuilt as you use the apps."
            /// The row of downloads that never finished.
            static let unfinishedDownloads = "Unfinished downloads"
            /// Its line. files(3) → "3 files"
            static func files(_ count: Int) -> String { count == 1 ? "1 file" : "\(count) files" }
            /// Its detail.
            static let unfinishedDownloadsDetail = "Downloads that stopped and were left for over a week."
            /// The Trash's line. trashItems(12) → "12 items"
            static func trashItems(_ count: Int) -> String { count == 1 ? "1 item" : "\(count.formatted()) items" }
            /// The Trash's detail as a row.
            static let trashRowDetail = "Freed when the Trash is emptied, always the last step."
            /// The row for what a restart clears.
            static let restartYourMac = "Restart your Mac"
            /// Its line: the swap. swap("4 GB") → "4 GB swap"
            static func swap(_ size: String) -> String { "\(size) swap" }
            /// Its line: the rest. temporaryFiles("1.2 GB") → "1.2 GB temporary files"
            static func temporaryFiles(_ size: String) -> String { "\(size) temporary files" }
            /// Its detail.
            static let restartDetail = "A restart clears swap and temporary files. Swap grows again as you work."
            /// The row for a macOS update waiting to install.
            static let installMacOSUpdate = "Install macOS update"
            /// Its line.
            static let downloadedWaitingToInstall = "Downloaded, waiting to install"
            /// Its detail.
            static let installMacOSUpdateDetail =
                "A downloaded update waits on the startup volumes. Installing it frees most of this. The size is an estimate."
        }

        /// The rows Free Up's advisors make: films and series, apps, games, AI models, projects, frames, screenshots, what other
        /// apps manage, and leftover app data.
        enum Advisors {
            // Joining names

            /// The first few names, then how many more. listed(["Arc", "Figma"], more: 3) → "Arc, Figma and 3 more"
            static func listed(_ names: [String], more: Int) -> String {
                let list = names.joined(separator: ", ")
                return more > 0 ? "\(list) and \(more) more" : list
            }

            // Films and series

            /// A series' line: how many episodes, and how big they are next to your other series.
            /// episodes(12, each: "2 GB", times: nil) → "12 episodes, 2 GB each"; times: "nearly 3x" →
            /// "12 episodes, 2 GB each, nearly 3x your other series"; episodes(1, …) → "1 episode"
            static func episodes(_ count: Int, each size: String, times: String?) -> String {
                switch (count == 1, times) {
                case (true, nil): "1 episode"
                case (true, let times?): "1 episode, \(times) your other series"
                case (false, nil): "\(count) episodes, \(size) each"
                case (false, let times?): "\(count) episodes, \(size) each, \(times) your other series"
                }
            }
            /// How many times bigger, near a whole number from below. nearly(3) → "nearly 3x"
            static func nearly(_ whole: Int) -> String { "nearly \(whole)x" }
            /// The same, at it. times(3) → "3x"
            static func times(_ whole: Int) -> String { "\(whole)x" }
            /// The same, past it. over(3) → "over 3x"
            static func over(_ whole: Int) -> String { "over \(whole)x" }
            /// The same, under twice.
            static let biggerThan = "bigger than"
            /// When a film or series was last opened. opened("12 Mar") → "Opened 12 Mar"
            static func opened(_ day: String) -> String { "Opened \(day)" }
            /// A film or series Plex shows as unwatched.
            static let notWatchedInPlex = "Not watched in Plex"
            /// A film Plex shows as watched.
            static let watchedInPlex = "Watched in Plex"
            /// A series, all watched. allWatchedInPlex(1) → "Watched in Plex"; allWatchedInPlex(12) → "All 12 watched in Plex"
            static func allWatchedInPlex(_ watched: Int) -> String { watched == 1 ? "Watched in Plex" : "All \(watched) watched in Plex" }
            /// A series, some watched. watchedOfInPlex(3, 12) → "3 of 12 watched in Plex"
            static func watchedOfInPlex(_ watched: Int, _ count: Int) -> String { "\(watched) of \(count) watched in Plex" }
            /// A series also on another disk. sameNameAndSizeAll(12, "Spare") → "All 12 have the same name and size on Spare";
            /// sameNameAndSizeAll(1, "Spare") → "Same name and size on Spare"
            static func sameNameAndSizeAll(_ count: Int, _ disk: String) -> String {
                count == 1 ? "Same name and size on \(disk)" : "All \(count) have the same name and size on \(disk)"
            }
            /// Some of a series on another disk. sameNameAndSizeSome(3, 12, "Spare") → "3 of 12 have the same name and size on Spare"
            static func sameNameAndSizeSome(_ some: Int, _ count: Int, _ disk: String) -> String {
                "\(some) of \(count) have the same name and size on \(disk)"
            }
            /// A film also on another disk. sameNameAndSizeOn("Spare") → "Same name and size on Spare"
            static func sameNameAndSizeOn(_ disk: String) -> String { "Same name and size on \(disk)" }
            /// A film's line when nothing else is known: its folder. inFolder("~/Movies") → "In ~/Movies"
            static func inFolder(_ folder: String) -> String { "In \(folder)" }
            /// A series' detail.
            static let seriesDetail = "TV series. Deleted episodes disappear from Plex."
            /// A film's detail.
            static let filmDetail = "Film. Deleting it removes it from Plex."
            /// A film in several qualities: the row. versions("Dune", 3) → "Dune: 3 versions"
            static func versions(_ name: String, _ count: Int) -> String { "\(name): \(count) versions" }
            /// Its detail.
            static let versionsDetail = "Same film in several qualities. Open to choose which to delete."
            /// One of those versions' line. oneOfVersions(3) → "1 of 3 versions"
            static func oneOfVersions(_ count: Int) -> String { "1 of \(count) versions" }
            /// One of those versions' detail.
            static let versionDetail = "Same film, another quality. Plex shows the versions as one film."

            // Other copies of a film: torrents, or the same files elsewhere

            /// The button that selects the torrent's copy too. includeTorrentCopies(1) → "Include the torrent copy";
            /// includeTorrentCopies(2) → "Include the 2 torrent copies"
            static func includeTorrentCopies(_ count: Int) -> String {
                count > 1 ? "Include the \(count) torrent copies" : "Include the torrent copy"
            }
            /// Its note. freesStopsSeeding("4 GB", many: false) → "Frees 4 GB. Transmission stops seeding it."
            static func freesStopsSeeding(_ size: String, many: Bool) -> String {
                many ? "Frees \(size). Transmission stops seeding them." : "Frees \(size). Transmission stops seeding it."
            }
            /// Its note when a torrent finished lately. freesNewestTorrent("4 GB", many: false, when: "3 days ago") →
            /// "Frees 4 GB. The torrent finished 3 days ago and may still be seeding."
            static func freesNewestTorrent(_ size: String, many: Bool, when: String) -> String {
                many
                    ? "Frees \(size). The newest torrent finished \(when) and may still be seeding."
                    : "Frees \(size). The torrent finished \(when) and may still be seeding."
            }
            /// The film's own note then. torrentFinished(many: false, when: "today") → "Torrent finished today, may still be seeding."
            static func torrentFinished(many: Bool, when: String) -> String {
                many ? "Newest torrent finished \(when), may still be seeding." : "Torrent finished \(when), may still be seeding."
            }
            /// When, in those notes. daysAgo(0) → "today"; daysAgo(1) → "yesterday"; daysAgo(3) → "3 days ago"
            static func daysAgo(_ days: Int) -> String { days == 0 ? "today" : (days == 1 ? "yesterday" : "\(days) days ago") }
            /// The button that selects a copy elsewhere too. includeCopyIn("Downloads") → "Include the copy in Downloads"
            static func includeCopyIn(_ folder: String) -> String { "Include the copy in \(folder)" }
            /// Its note. frees("4 GB") → "Frees 4 GB."
            static func frees(_ size: String) -> String { "Frees \(size)." }

            // Apps

            /// The row of apps with no sign of use. appsNoSignOfUse(5) → "5 apps, no sign of use in 6 months"
            static func appsNoSignOfUse(_ count: Int) -> String { "\(count) apps, no sign of use in 6 months" }
            /// Its detail.
            static let appsNoSignOfUseDetail = "Based on each app's settings, caches, saved state and Spotlight. Open to review each app."
            /// An app's line. noSignOfUseFor("8 months") → "No sign of use for 8 months"
            static func noSignOfUseFor(_ time: String) -> String { "No sign of use for \(time)" }
            /// After that, for an App Store app.
            static let reDownloadableFromTheAppStore = "Re-downloadable from the App Store"
            /// An app's detail.
            static let appDetail =
                "Uninstall moves the app, its settings and caches to the Trash. Apps that only run in the background may show no sign of use."
            /// The button that selects an app's data too. includeItsData("1.2 GB") → "Include its data: 1.2 GB"
            static func includeItsData(_ size: String) -> String { "Include its data: \(size)" }
            /// Its note.
            static let mayHoldYourOwnWork = "May hold your own work."
            /// The note on an app whose maker has another app running. byTheSameDeveloperRunning("Adobe Creative Cloud") →
            /// "Adobe Creative Cloud, by the same developer, is running"
            static func byTheSameDeveloperRunning(_ app: String) -> String { "\(app), by the same developer, is running" }
            /// The same for a background item.
            static let backgroundItemBySameDeveloper = "A background item by the same developer is installed"

            // Games

            /// A game's line. lastPlayed("12 Mar") → "Last played 12 Mar"
            static func lastPlayed(_ day: String) -> String { "Last played \(day)" }
            /// After that.
            static let reDownloadableFromSteam = "Re-downloadable from Steam"
            /// A game's detail.
            static let gameDetail = "Check that your saves are in Steam Cloud first. Steam then lists the game as not installed."
            /// The note on a game played lately.
            static let playedInTheLast2Weeks = "Played in the last 2 weeks"

            // AI models

            /// The row of Hugging Face models. aiModels(3) → "3 AI models"
            static func aiModels(_ count: Int) -> String { "\(count) AI models" }
            /// Its detail.
            static let aiModelsDetail = "AI model weights from Hugging Face. Each is re-downloaded on next use."
            /// A model's line.
            static let reDownloadableFromHuggingFace = "Re-downloadable from Hugging Face"
            /// When a model arrived: after that, and under a model in the AI models box. downloaded("12 Mar") → "Downloaded 12 Mar"
            static func downloaded(_ day: String) -> String { "Downloaded \(day)" }
            /// A model's detail.
            static let aiModelDetail = "AI model weights. Re-downloaded on next use."
            /// The note on Android tools in use.
            static let androidToolsAreRunning = "Android tools are running"
            /// The note on an emulator used lately.
            static let emulatorUsedInTheLast2Weeks = "Emulator used in the last 2 weeks"

            // Projects

            /// The row of idle projects that are pushed. pushedProjects(4) → "4 pushed projects"
            static func pushedProjects(_ count: Int) -> String { "\(count) pushed projects" }
            /// Its line.
            static let idleAndPushed = "Idle for 6 months · Clean and pushed"
            /// Its detail.
            static let pushedProjectsDetail = "No uncommitted changes, every branch pushed, no stashes. Ignored files aren't on the remote."
            /// A project's line. lastCommitPushed("8 months", "github.com/me/app") → "Last commit 8 months ago · Pushed to github.com/me/app"
            static func lastCommitPushed(_ time: String, _ remote: String) -> String { "Last commit \(time) ago · Pushed to \(remote)" }
            /// A project's detail.
            static let projectDetail = "Ignored files, such as settings, data and generated files, aren't on the remote. Check them first."

            // Frames

            /// The row of folders of frames. foldersOfFrames(3) → "3 folders of numbered frames"
            static func foldersOfFrames(_ count: Int) -> String { "\(count) folders of numbered frames" }
            /// A folder of frames: where it is. framesPath("Film", "renders", "shot1") → "Film › renders › shot1"
            static func framesPath(_ above: String, _ parent: String, _ name: String) -> String { "\(above) › \(parent) › \(name)" }
            /// Its line. numberedFrames("1,440", nextTo: nil) → "1,440 numbered frames"; nextTo: "shot1.mp4" →
            /// "1,440 numbered frames next to shot1.mp4"
            static func numberedFrames(_ count: String, nextTo video: String?) -> String {
                video.map { "\(count) numbered frames next to \($0)" } ?? "\(count) numbered frames"
            }
            /// Its detail, and the row's.
            static let framesDetail = "Likely rendered frames. They can be rendered again from the project."

            // Screenshots

            /// Screenshots' line. files(12) → "12 files"
            static func files(_ count: Int) -> String { count == 1 ? "1 file" : "\(count) files" }
            /// Their detail.
            static let screenshotsDetail = "Screenshots and screen recordings."

            // What other apps manage

            /// Photos' library: the row.
            static let photosLibrary = "Photos library"
            /// Its app.
            static let photos = "Photos"
            /// Its detail.
            static let photosDetail = "Manage it in Photos. With iCloud Photos, Optimize Mac Storage keeps smaller copies here."
            /// Messages: the row, and its app.
            static let messages = "Messages"
            /// Its detail.
            static let messagesDetail = "Manage it in Messages: Settings › General › Keep Messages."
            /// Mail: the row, and its app.
            static let mail = "Mail"
            /// Its detail.
            static let mailDetail = "Manage it in Mail. Deleting mailboxes or accounts frees this space."
            /// Music's library: the row.
            static let musicLibrary = "Music library"
            /// Its app.
            static let music = "Music"
            /// Its detail.
            static let musicDetail = "Manage it in Music by removing downloads."
            /// Their line. managedBy("Photos") → "Managed by Photos"
            static func managedBy(_ app: String) -> String { "Managed by \(app)" }

            // Leftover app data

            /// The row of app data with no app. Also a box's title.
            static let leftoverAppData = "Leftover app data"
            /// Its detail.
            static let leftoverAppDataDetail = "Folders named with an app ID whose app isn't installed. An app on a disconnected disk looks the same."
            /// One folder's line. idAndPlace("com.example.app", "~/Library/Containers") → "com.example.app · ~/Library/Containers"
            static func idAndPlace(_ id: String, _ place: String) -> String { "\(id) · \(place)" }
            /// One folder's detail.
            static let appDataDetail = "App data with no matching app. The app may have been deleted, or be on a disk that isn't connected."

            // How long, in those lines

            /// Under two weeks. days(1) → "a day"; days(9) → "9 days"
            static func days(_ days: Int) -> String { days <= 1 ? "a day" : "\(days) days" }
            /// Under two months. weeks(3) → "3 weeks"
            static func weeks(_ count: Int) -> String { "\(count) weeks" }
            /// Under two years. months(8) → "8 months"
            static func months(_ count: Int) -> String { "\(count) months" }
            /// Longer. years(3) → "3 years"
            static func years(_ count: Int) -> String { "\(count) years" }
        }

        /// The boxes Free Up's list is sorted into: each title, then the line under it.
        enum Boxes {
            /// The Trash's box.
            static let trash = "Trash"
            /// Caches.
            static let caches = "Caches"
            /// Junk: logs, unfinished downloads and the like.
            static let junk = "Junk"
            /// Developer tools and build output.
            static let developer = "Developer"
            /// AI models.
            static let aiModels = "AI models"
            /// Games.
            static let games = "Games"
            /// Unused apps.
            static let unusedApps = "Unused apps"
            /// iPhone backups.
            static let iPhoneBackups = "iPhone backups"
            /// Old installers.
            static let oldInstallers = "Old installers"
            /// Screenshots.
            static let screenshots = "Screenshots"
            /// Anything else.
            static let other = "Other"
            /// The biggest files anywhere.
            static let largestFiles = "Largest files"
            /// What's left in your projects.
            static let projectLeftovers = "Project leftovers"
            /// Its line.
            static let projectLeftoversDetail = "Old versions, renders, review stills"
            /// The line under most boxes: the biggest names, then how many more. names(["Spotify", "Chrome", "Slack"], more: 14)
            /// → "Spotify, Chrome, Slack +14". (Under Caches a cache is named for its app alone.)
            static func names(_ names: [String], more: Int) -> String {
                let list = names.joined(separator: ", ")
                return more > 0 ? "\(list) +\(more)" : list
            }
            /// Under AI models. models(3) → "3 models"
            static func models(_ count: Int) -> String { count == 1 ? "1 model" : "\(count) models" }
            /// Under Games. gameCount(3) → "3 games"
            static func gameCount(_ count: Int) -> String { count == 1 ? "1 game" : "\(count) games" }
            /// Under Unused apps. apps(3) → "3 apps"
            static func apps(_ count: Int) -> String { count == 1 ? "1 app" : "\(count) apps" }
            /// Under Leftover app data. removedApps(3) → "3 removed apps"
            static func removedApps(_ count: Int) -> String { count == 1 ? "1 removed app" : "\(count) removed apps" }
            /// Under iPhone backups. backups(2) → "2 backups"
            static func backups(_ count: Int) -> String { count == 1 ? "1 backup" : "\(count) backups" }
            /// Under Old installers, Screenshots and Largest files. files(12) → "12 files"
            static func files(_ count: Int) -> String { count == 1 ? "1 file" : "\(count) files" }
            /// Under a box of project leftovers of one kind. folders(3) → "3 folders"
            static func folders(_ count: Int) -> String { count == 1 ? "1 folder" : "\(count) folders" }
            /// Under an AI model, when it changed (when it arrived isn't known). changed("12 Mar") → "Changed 12 Mar"
            static func changed(_ day: String) -> String { "Changed \(day)" }

            // Project leftovers, by kind: the box, then each row's detail

            /// Test and scratch folders.
            static let testsAndScratch = "Tests and scratch"
            /// Their detail.
            static let testsAndScratchDetail = "Test or scratch folder, mostly media files."
            /// Scene renders and frames.
            static let sceneRendersAndFrames = "Scene renders and frames"
            /// Their detail.
            static let sceneRendersAndFramesDetail = "Scene renders or frames. They can be rendered again from the project."
            /// Review stills and clips.
            static let reviewStillsAndClips = "Review stills and clips"
            /// Their detail.
            static let reviewStillsAndClipsDetail = "Review stills or clips. They can be rendered again from the project."
            /// Older versions of a file.
            static let olderVersions = "Older versions"
            /// Their detail.
            static let olderVersionsDetail = "A newer version is nearby. Names with saved, keep or master are skipped."
            /// Folders of older versions.
            static let oldVersionFolders = "Old version folders"
            /// Their detail.
            static let oldVersionFoldersDetail = "An earlier version's folder, or an older one in a numbered set."
            /// Working folders.
            static let workingFolders = "Working folders"
            /// Their detail.
            static let workingFoldersDetail = "Working folder, mostly media files. Review before deleting."
            /// Backups inside projects.
            static let backups = "Backups"
            /// Their detail.
            static let backupsDetail = "Backup inside a project. Review before deleting."
            /// Older finals.
            static let olderFinals = "Older finals"
            /// Their detail.
            static let olderFinalsDetail = "Older version among finals. A newer one is there too."
            /// An installer's detail, in Old installers.
            static let installerDetail = "Disk image or archive. Rarely needed once installed or unpacked."
        }
    }

    // MARK: - Kinds of file

    /// Kinds of file, as the agents' tools name them (the MCP server's `kind`).
    enum FileKinds {
        /// Video files.
        static let video = "Video"
        /// Audio files.
        static let audio = "Audio"
        /// Pictures.
        static let images = "Images"
        /// Documents.
        static let documents = "Documents"
        /// Source code.
        static let code = "Code"
        /// Apps.
        static let apps = "Apps"
        /// Archives and disk images.
        static let archives = "Archives"
        /// AI models.
        static let aiModels = "AI models"
        /// Caches.
        static let caches = "Caches"
        /// macOS's own files.
        static let system = "System"
        /// Anything else.
        static let other = "Other"
    }

    // MARK: - VoiceOver

    /// What only VoiceOver reads: a part's state, said after its name.
    enum VoiceOver {
        /// A Free Up box that's open.
        static let boxOpen = "Open"
        /// A Free Up box that's closed.
        static let boxClosed = "Closed"
        /// A check in Free Up's Needs attention whose paths are shown.
        static let pathsShown = "Paths shown"
        /// What the ring is, said after its title.
        static let diskMap = "disk map"
        /// The ring's title. mapTitle("Macintosh HD") → "Map of Macintosh HD"; with no name → "Map of the disk"
        static func mapTitle(_ name: String?) -> String { name.map { "Map of \($0)" } ?? "Map of the disk" }
        /// The same before the app has a model behind it.
        static let diskMapUntitled = "Disk map"
        /// A piece: its size and share, after its name. piece("2 GB", 12) → "2 GB, 12%"
        static func piece(_ size: String, _ percent: Int) -> String { "\(size), \(percent)%" }
    }
}
