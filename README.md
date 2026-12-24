<p align="center">
  <img src="docs/banner.png" alt="Headroom" width="100%">
</p>

<p align="center">
  <b>See where your disk space went, and get it back.</b><br>
  A disk space analyzer for macOS, written in Swift and Metal. Version 0.0.13, an early beta.
</p>

![Headroom's map of a whole disk: folders in rings around the centre, each group in its own colour, free space as an empty segment, and the largest folders labelled around the map](docs/map.jpg)

<sub>The names in these screenshots are made up, with `--hide-names` or on a test disk.</sub>

## Speed

Headroom reads each folder's metadata in one system call (`getattrlistbulk`) on several threads. It reads folders with
few entries first, since that's where large files are, so most of the disk is on the map within a second. Files under
1 MiB are added to their folder's total instead of being kept one by one, and the map is drawn on the GPU.

Measured on an M5 MacBook Air with 1.8 million files on a 494 GB disk, median of three runs:

| | |
|---|---|
| First launch | Half of the used space on the map in 0.6 s, 71% in 1 s, the whole scan in 5.7 s |
| Later launches | The last scan on screen in 0.5 s, then only folders that changed are read again |
| Rescan (⌘R) | 5.6 s. `du -sx` takes 34 s on the same disk |
| Search | 9 ms, across every file and folder name |
| Sizing up `~/Library` | 1.3 s |
| Idle | Under 0.1% CPU, about 165 MB of memory |

## Safety

Clean moves items to the Trash. Undo puts them back, and emptying the Trash is a separate step. Before anything moves,
Headroom checks that each item still exists and isn't in use, and that anything that doesn't rebuild itself hasn't
changed since you selected it. If an app has it open, Headroom names the app and you decide.

Nothing is selected until you tick it, click Select recommended, or an agent you allowed selects it. macOS folders, the
standard folders in your home folder, your keychains and your mail can't be deleted.

Headroom shows the space a clean actually frees, which can be less than the size. A hardlinked or cloned file frees
nothing until every copy goes, so Headroom says so and offers to include the others. The map adds up to the whole
disk: free space, macOS, swap and what Headroom can't read are on it too.

## Privacy

What Headroom reads stays on your Mac. It only goes online to check GitHub for a new version, at launch or when you
choose Check for Updates…, and to download it if you agree. To rank suggestions it reads Spotlight's last-used dates,
and Plex's watched state, Transmission's torrents, Steam's last-played dates and git status if you have them. It never
writes to them.

## Using Headroom

In the toolbar, the view (Map, Changes or Copies) sets what the map shows, and the mode (Free Up or Backup) sets the
inspector, what Space selects and the button at the bottom. Each mode keeps its own selection. Click a
folder on the map to open it, the centre to go back up, and a file to show it in the inspector. Point to an item to see
its name, size and when it was last used.

### Map

Each folder is a segment, sized by the space it uses and coloured by the group it belongs to. Items go round from 12
o'clock by size, date modified or name: Sort By, beside Scan Again, or View › Sort By. By name, episodes sort as the
Finder sorts them. The View menu also sets Compact Folders (a folder that's nearly all one subfolder is drawn as one
segment), ring widths, the palette and glow.

### Free Up

![Free Up: categories largest first, with the files of the one being pointed to, Developer, highlighted on the map](docs/free-up.jpg)

Free Up lists what you may want to delete by category, largest first, after the Trash: Caches, Junk, Developer, AI
models, Games, Unused apps, iPhone backups, Old installers, Screenshots and more. Largest files, at the end, lists large
files no category covers. Point to a category to see its files on the map.

Select recommended ticks caches not in use and junk. To select something on the map, point to it and press Space. The
top of the inspector sums up the selection: its size, the free space after, and the space it frees when that's less than
its size. Nothing happens until you click Clean. Then Delete permanently frees the space, and Undo puts it all back. A
row's Keep button stops it being suggested, and Move sends it to another disk instead.

### Changes

![Changes: what was new or changed in the last seven days, each folder coloured from red for a little to yellow for all of it, with the folders responsible labelled around the map](docs/changes.jpg)

Changes colours each folder and file by how much of it is new or changed since the last scan, or in the last 24 hours,
7 days or 30 days: red for a little, yellow for all of it. The centre shows how much free space changed. Untouched shows
the opposite, what hasn't changed in 1 month, 3 months or 1 year: deep blue for a little, pale blue for all of it. An
app you opened, a film you watched or a game you played counts as touched, however old its files are. The inspector lists
the folders and files that grew and shrank the most.

### Copies

![Copies: each set of duplicates in its own colour on the map, with the three copies of one film highlighted and labelled, and a few sets listed in the inspector](docs/copies.jpg)

Copies finds duplicate files by content. Each set has its own colour on the map, and in Free Up the inspector lists the
sets. Point to a set to light every copy, even ones too small to see, with the copy to keep marked. Open a set to choose
another copy to keep, then Delete, Hardlink or Symlink the rest. Each copy is compared byte for byte first, and Undo
puts it back. Or tick the set to delete the duplicates with the next Clean. Many duplicates between the same folders,
such as an exported photo folder, show as one set.

Hardlinks, clones and symlinks are listed below the duplicates; they take no extra space. Copies reads files only when
you open it, and skips files that are only in iCloud.

### Search

![Search: 49 matches for "mkv", each with its path and size, all of them highlighted on the map](docs/search.jpg)

Press ⌘F and type. Matches are listed as you type, in the Sort By order, with their path and size, and lit on the map.
Search ignores case.

| Type | To find |
|---|---|
| `breaking e03` | Every word, in the name or a folder above it, at least one in the name: `Breaking Bad/Season 2/S02E03.mkv` |
| `.mp4` | Names ending in `.mp4`. `.mp4 .mkv` finds either |
| `"breaking bad"` | That exact text, spaces and all |

↓ and ↑ move through the matches while you type, and Return opens one. Hold ⌘ for Quick Look beside the row; ⌘Y keeps
it open. Click a row to show it on the map, double-click to open it, or drag it to an app or a Finder folder.

Files under 1 MiB aren't on the map, so they're listed apart, under Small Files. Their names are written to a catalogue
in `~/Library/Caches` during the scan and searched there, so they don't stay in memory. Edit › Search Small Files turns
this off and deletes the catalogue.

### Quick Look

![Quick Look for one folder, over the map, listing what's inside it, largest first](docs/card.jpg)

Point to an item and press Shift-Space. Quick Look shows a folder's size and contents, with thumbnails when it's mostly
photos or video, or a preview of a file; click a film to play it. It also shows when the item was last opened, how much
deleting it frees, and a film's duration, resolution and frame rate. From there you can select the item for Free Up or
Backup, or move it to the Trash. The window reopens where you left it.

Double-click a file on the map to open it. Right-click an item to copy its name or path, open it, show it in Finder,
open a folder in Terminal, find others with the same name, or move it to the Trash.

### Backup

![Backup: a disk and its backup drive side by side on the map, with four files selected and summed up at the top of the inspector, ready to move to the drive](docs/backup.jpg)

Backup moves files of 10 MB or more to another drive. Choose the location at the bottom right, select files in the list
or on the map, and click Move to the drive. Each file goes in a folder named for the Mac, at its full path:
`/Users/you/Downloads/F.mkv` from a Mac named Studio lands at `Backup from Studio/Users/you/Downloads/F.mkv`. The copy is
read back and checked against the original's SHA-256 before the original goes to the Trash, and Undo brings it back
until you empty the Trash.

Headroom keeps a record of every moved file, and leaves a note in its place: `name.hrmoved`, a text file with where the
file went and its SHA-256. View › Leave Notes for Moved Files turns the notes off and moves the existing ones to the
Trash. Nothing else is written to the drive.

With a location chosen, the map shows the folder you're in on this Mac on the left and the same folder on the drive on
the right. Click one side to see it alone. Pointing to an item lights its copy on the other side. Backed Up, which
replaces Copies in Backup, colours each file by where it is: on both, only on this Mac, only on the drive, different on
each, missing from the drive, moved, or not for Backup (under 10 MB, or part of macOS or an app). Moved files are drawn
as outlines where they were. While the drive is disconnected, its side shows what was there last time, dimmed.

The button at the bottom does the main action, Move to the drive or Copy to Mac. The others that apply are on the
selection's card: Copy to the drive, Keep on Mac, Verify and Delete from the drive. Delete checks both copies again
first, and keeps the drive's copy if this Mac's is different. Select, beside Only on this Mac, selects everything the
drive doesn't have. Show Moved Files (⇧⌘M) lists what was moved; from there you can Move Back, Verify, Show Note in Finder,
Show on the drive, or Remove from List. A file can be on Free Up's list or Backup's, not both.

### Agents

An AI agent such as Claude Code can look through your disk with its own tools and select in Headroom what it thinks can
go, with a reason for each, so you see it on the map and decide. Add Headroom to the agent as an MCP server, with the
command shown in Headroom › Agents…. The first time an agent connects, Headroom asks: Allow, Look Only or Don't Allow.
The answer is kept for that program and its signer, so it still holds after the agent updates.

What an agent selects is listed in Free Up under its name. It can also select files for Backup and choose the drive. An
agent can't delete or move anything: no tool removes a file, empties the Trash, or clicks Clean or Move.

## Install

Headroom requires macOS 26 or later on a Mac with Apple silicon. Download the disk image from [Releases](../../releases),
open it and drag Headroom to Applications. This beta isn't notarized, so macOS blocks the first launch: open System
Settings › Privacy & Security, click Open Anyway next to Headroom, and open it again.

On first launch, Headroom shows how to turn on Full Disk Access. Until then it reads nothing, so macOS never asks about
a folder, and the map shows only what the disk itself reports.

Headroom checks for new versions at launch and installs them itself. Skip This Version waits for the next one, and Check
for Updates…, in the Headroom menu or About, checks at any time. It only installs an update signed with the same
certificate, so Full Disk Access carries over.

Headroom is a personal project in early beta. It moves real files, so check what it shows before you click Clean.

To build it yourself, install Xcode's command line tools, and in the repository's folder run:

```bash
./build.sh
open build/Headroom.app
```

The build is signed with a certificate named Headroom if your keychain has one, otherwise with your development
certificate, so Full Disk Access survives rebuilds.

## Keys

| | |
|---|---|
| ⌘1, ⌘2, ⌘3 | Map, Changes, Copies (Backed Up in Backup) |
| ⌘4, ⌘5 | Free Up, Backup |
| ⇧⌘M | Show moved files |
| ⇧⌘↑ | Back to the whole disk |
| ⌃⌘I | Show or hide the inspector |
| ⌘F | Search |
| ⌃⌥⌘1, ⌃⌥⌘5, ⌃⌥⌘7 | Sort by name, date modified, size |
| Space | Select or deselect the item you're pointing to (in Backup, a folder's files) |
| Shift-Space | Quick Look |
| Esc | Back out, the way you came in |
| ⌘↑ | Enclosing folder |
| ⌘←, ⌘→ or ⌘[, ⌘] | Back and forward |
| ⌘C, ⌥⌘C | Copy name, copy path |
| ⌘O, ⌥⌘R | Open, show in Finder |
| ⌘⌫ | Select or deselect in Free Up, or for Backup |
| ⌘Z | Undo the last Move to Trash or clean |
| ⌘R | Rescan at full speed |
| Hold ⌥ in Free Up | Preview the disk after cleaning |
| ↓ ↑ | Move through the inspector's list |
| → ← in the list | Open or close a row |
| ⌫, K, M in the list | Tick, keep, move to another disk |
| Space in the list | Quick Look |
| Return in Free Up's list | Clean |

Keys apply to the item you're pointing to, otherwise to what's selected, otherwise to the folder you're in. In the
inspector's list, they apply to the lit row, and in the search field, to the lit match.

With Reduce Motion on, the map fades between folders instead of zooming. VoiceOver reads the map as a list of what's in
the folder you're in, largest first.

## For developers

How Headroom is designed, with every measurement, is in [DESIGN.md](DESIGN.md).

| Where | What |
|---|---|
| `Model/Scanner.swift` | The scan: `getattrlistbulk` on a thread pool, folders with few entries first. A refresh reads only what changed |
| `Model/ChangeJournal.swift` | Which folders changed since a scan, from the FSEvents journal |
| `Advice/Walker.swift` | One folder in detail: its size, newest change, largest file and hardlinked files |
| `Advice/Cleaner.swift` | Checks for cleanup, Trash and Undo |
| `Backup/` | Drive comparison, verified copies, moves and restores |
| `Storage/` | SQLite drive listings, typed JSON saves, file versions, small-file indexes and preferences |
| `Model/AppModel.swift` and `AppModel+…` | The window’s state and the workflows that update it |
| `Model/Search.swift`, `Model/SmallFiles.swift` | Search over the map and the separate small-file catalogue |
| `App/Script/` | Commands for repeatable app checks, grouped by feature |
| `Advice/Sections.swift` | The Free Up categories |
| `Model/Duplicates.swift` | Duplicate detection: files of the same size, then compared in growing chunks |
| `Model/Copies.swift` | Duplicate sets, hardlinks, clones and symlinks, which copy to keep, and their colours |
| `Packages/SunburstKit` | The sunburst chart: layout, Metal drawing, animation and labels, as a separate package ([README](Packages/SunburstKit/README.md)) |
| `UI/Kit` | Shared controls: ticks, buttons, pickers, cards, file rows and folds |
| `App/Updater.swift` | Updates from GitHub releases, installed only when signed with the same certificate |

`swift test` runs the tests, on made-up disks; `swift test --package-path Packages/SunburstKit` runs the chart's.
`benchmarks/run.py` measures launch, scans, memory, search, typing and the chart, and keeps each run in
`benchmarks/results.jsonl`; `--view` charts them over time. What each number means is in [BENCHMARKS.md](BENCHMARKS.md).
The [December review](docs/REVIEW-2026-12-16.md) explains the storage migration and how to repeat the speed
and memory measurements on generated data.

`./release.sh` makes the release disk image, signed with the certificate named Headroom, and a JSON file with its
version and build number. Both go on the GitHub release. Installed copies compare build numbers, so a rebuilt release of
the same version still reaches them, and they turn down a release signed any other way. The app icon is an Icon
Composer document, `Resources/AppIcon.icon`; after changing it, run `Resources/make-icon.sh`.

Launch options:

| | |
|---|---|
| `--script steps.txt` | Drives the app from a script, without the mouse. Left out of released builds. The steps are listed at the top of `App/ScriptRunner.swift`. A scripted run can only clean a disk image named `HeadroomTest` |
| `--hide-names` | Replaces every file and folder name with a made-up one, for screenshots. With `--script`, put it last |
| `--no-cache` | Starts without the saved scan, as on a first launch |
| `--reduce-motion` | Acts as if Reduce Motion were on |
| `--locked` | With `--script`: acts as if Full Disk Access were off |
| `--demo-scale 200`, `--demo-disks /a:/b` | With `--script`: multiplies every size, and lists only those disks, for a demo on disk images |
| `--remember-window` | With `--script`: keeps the window, inspector and view between runs, in your own settings |
| `--update-feed releases.json` | Reads the list of releases from that file instead of GitHub |
