import AppKit
import Foundation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

/// Runs the real app through a written list of steps and photographs its window, so the whole interface can be
/// checked by eye without anyone at the mouse. Started with `--script steps.txt`, and it keeps its data apart from yours.
/// It can look and click, but it can't move your files: the app may hold Full Disk Access, and that shouldn't be
/// something another program can script. Its clean, empty and undo steps are stopped by `Cleaner.onlyInside` anywhere but
/// a throwaway test disk. `--no-cache` starts without the saved scan, and `--locked` acts as if Full Disk Access were off,
/// so nothing is read, as on a first launch without it. `--reduce-motion` acts as if Reduce Motion were on. Its window
/// opens at the default size and saves neither its size nor its place, so a check can't move or resize yours.
/// `--remember-window` keeps the window, the inspector and the view between runs as your copy does, in your settings, so a
/// check that uses it puts them back afterwards. Pictures need a permission to record the screen that's already there; a
/// check never asks for it, so a copy without it, such as one started with `open`, goes on without pictures. A step given
/// something it can't use (a number that isn't one, a wait of more than a day, more than 10 clicks, a window smaller than
/// it can be, a row that isn't there) says so and the run goes on.
///
///     wait 1.5                 pause, in seconds
///     scanned                  wait until the running scan has finished
///     lens map|changes|freeUp|copies
///     copies                   wait until Copies has looked for duplicates, then say what it found and how long it took
///     copyrow 2, copytick 0    point at a row in Copies, or tick a row of duplicates
///     copyopen links|symlinks  open or close one of Copies' folded lists
///     copyopenrow 0, copykeep 0  open a row of duplicates, or keep its first extra copy instead
///     copylink 0               link a row of duplicates' extra copies to the one that stays: only on the throwaway test disk
///     focus ~/some/folder      zoom straight to a folder
///     up
///     bench                    what everything costs on this disk, in milliseconds
///     meter start, meter name  how busy the main thread was between the two, and its longest stall
///     pacing start, pacing name  whether every frame of the ring reached the screen on time between the two, what each
///                              cost, and how busy the main thread was
///     gpucost                  what a frame of the ring costs the GPU, drawn back to back at the screen's size
///     sweep ring 5            the pointer travelling over the ring or the inspector, without your real one moving
///     back, forward            the arrows in the toolbar
///     select ~/some/file       as if it had been clicked: the inspector shows it
///     hover ~/some/folder
///     links ~/some/folder      what the middle of the ring says about its hard links or clones, and how long that takes
///     lastuse ~/some/folder    what the middle of the ring says about when it was last used, and how long that takes
///     pointname ~/some/folder  as if the pointer were on a row with this name. Nothing after it: the pointer leaves
///     moveto x y               tell the window the pointer is here, without moving your real one
///     axlist, axpress Text     what can be pressed in the window, and pressing the first whose name has that text: the
///                              control's own action, run from inside the app, with no pointer and no permission. The ring
///                              and the toolbar only: the inspector's rows aren't described to anything inside the app
///     pointerpost x y          the same through the system's own path, which SwiftUI's hover follows too. Only when this
///                              app may already post events (Accessibility): it never asks, and says so when it may not
///     rightclick x y           right-click here, say what the menu offers, and close it
///     target                   what an action would apply to now, what the pointer is on, and how many pieces are lit
///     where                    which folder it's in, and what's selected
///     sizes name               what the map says the disk, free space, the Trash and each thing in the folder in view hold
///     agents                   the socket agents come in by, and who is connected, asking and allowed, with what they did
///     agentanswer allow|look|deny  your answer to the next agent that asks, given as soon as it does
///     agentremove              takes back every agent that was allowed
///     agentswindow             opens Agents from the app menu, and says each window's number, for a photograph of it
///     menu ~/some/folder       what a right-click offers for it, or for what an action would apply to now
///     action Copy Path         do this from that list, to what an action would apply to now
///     clipboard                what's been copied, on a clipboard of its own, and what the pill says
///     menubar                  what's in every menu, with ✓ by what's ticked
///     key c cmd opt            give the menu bar this shortcut
///     menuitem Edit Copy List  choose this from the menu bar. `menuitem View Rings > 8` goes into a submenu
///     rings                    how many rings were asked for, can be filled and are drawn, the pieces in each, and the time
///     ringbench name           each way of sizing the rings, laid out 20 times for the folder in view: the time, the pieces
///     changeinfo ~/some/folder over the last day, how it changed and what grew and shrank inside it, and in each thing in it
///     copyroute                what ⌘C would copy now
///     tick 0                 tick the nth row in Free Up, or the row with this title
///     plan ~/some/folder       add it to the planned actions, or take it out
///     box quick                tick a box in the inspector, by id or title
///     point models             point at a box in the inspector. Nothing after it: the pointer leaves
///     pointat Caches           point at one thing in the inspector
///     press x y clicks dx dy   a click, double-click or drag on the window, given to the app alone. `press piece 1` hits the ring
///     frame                    where the window is, and whether it fills the screen
///     memory, footprint        how much memory it uses, and what that's made of
///     open models              open a box
///     review                   check what's selected
///     labelpoint 2             the pointer on a name around the ring, and what's lit while it moves there
///     labelleave 2, ringpoint  the pointer leaves that name, or moves onto the ring itself, and what's lit then
///     panelhover 2             the pointer on that thing's row in the inspector, moving a little, and what's lit
///     labelclick 2             what a click on that name does. `labelclick 2 2` is the second click of a double-click
///     ringclick 2              a click on this piece of the ring. `ringclick 2 2` is a double-click
///     button                   how much of what's selected is ready, and why the rest isn't
///     busy anyway              what Send to Trash asks when something is using the folder, and the answer: anyway or cancel
///     cleananyway /some/path   the Clean anyway button, for something selected that's in use
///     leaks                    with --hide-names, look for real names in everything the app has ready to show
///     about picture.png        open About Headroom from the app menu, and take its picture
///     clean, empty, undo       only ever act inside the throwaway test disk. `clean nowait`, `empty nowait` and
///                              `undo nowait` go on to the next step at once, while things are still going or coming back
///     keep Title               keep a suggestion
///     after on|off             show the disk as it will be after the clean
///     expand Title             open a suggestion
///     window 7                 pick a Changes window, in days, or 0 for the last scan
///     search text
///     found                    what the search found on the map and among the small files, once that's done, and how long
///                              the small files took
///     finds                    the search's list as shown: title, first rows and their lines, the lit row, the card
///     findclick 3 [2]          a click on that row of the search's list, or the second click of a double-click
///     findhover 2 [cmd]        the pointer moving onto that row, with ⌘ held or not
///     flags cmd|none           the modifier keys held change to these
///     smallfiles on|off        Edit › Search Small Files. Nothing after it: whether the map has its catalogue, and how big
///                              that is
///     panel on|off             show or hide the inspector, as its button does
///     scrolls                  where each list starts and is scrolled to, beside the room kept for the toolbar
///     voiceover [press]        what VoiceOver hears for the ring, and with press, what pressing its first piece does
///     size 1440 900            the window's size. size 1440 900 0 40 also puts its top left corner there on the screen,
///                              away from wherever your real pointer is resting
///     jiggle 6                 for this many seconds, the window's right edge moves 3 points out and back every 8 ms, as
///                              in a live resize, a zoom or a window manager, while the steps after it go on
///     collide 860 620 [mode]   switch the view (or with mode, the mode) as the switcher does, and give the window this
///                              size in the same instant
///     toolbar label            the toolbar's items, its two switches and the room between them, the search field, and
///                              where the ring is under the toolbar. `toolbar tree` adds the views each switch sits in;
///                              `toolbar hide` and `toolbar show` hide or show the toolbar first; `toolbar pick Changes`
///                              chooses that segment as a click does
///     timescale 0.1            slow every animation down
///     mouse x y                move the real pointer path, in window points
///     click x y
///     activate                 bring the app to the front
///     look ~/some/file         open the card Shift-Space opens, for this or for what an action would apply to now
///     card                     what the card is showing, where its window is, and what it has worked out
///     cardpress x y [clicks]   a click on the card's window, at points from its top left
///     carddrag x y dx dy       a press on the card's window that drags the pointer this far
///     cardframe x y w h        as if the card's window had been dragged and sized there
///     carddrawn file.png       the card's window as the app draws it, with no screen: glass comes out flat
///     cardhit x y              what a click on the card would land on; on a film's picture only, it clicks there and says
///                              whether the film plays
///     closemain, reopenmain    close the main window while another is open, and open it again
///     keydown 49 [cmd opt ...] a key as the app gets it, by key code. 49 is space, and keydown 123 cmd is ⌘←
///     type text                each letter as a key to whatever has the keyboard in the window, such as the search field
///                              after ⌘F. Nothing after it: says what has the keyboard
///     volume /Volumes/Name     switch to another disk
///     shot file.png
///     clock, at 3.25           start a director's clock; wait until 3.25 s after it (late steps run at once, so nothing drifts)
///     titlemenu Travel SSD     the window title's menu, opened as a click opens it, and that item chosen from it
///     piece ~/some/folder      where its piece is on the ring now, in points from the window's top left
///     pointer x y              the pointer is here now, quietly, for one moved sixty times a second
///     mark name                print the moment, on the clock every process shares, for something outside to line up with
///     windowid                 the window's number and frame, for a recorder outside the app
///     film 3 0.1 name          keep photographing in the background without holding anything up: 3 s, every 0.1 s
///     memory label             say how much memory is in use, and the most so far
///     checkupdates             Check for Updates, as from the menu. `--update-feed releases.json` reads GitHub's list of
///                              releases from that file, and a release's files can be file URLs
///     updatestate              what the updater found, and what its window says about it
///     installupdate            put in place what it found
///     quit
@MainActor
enum ScriptRunner {
    #if HEADROOM_RELEASE
        /// A released app takes no steps: whatever started it would act with what you've let Headroom read.
        nonisolated static var path: String? { nil }
    #else
        /// The file of steps the app was started with, if it was. Asked all over the app, so it's worked out once.
        nonisolated static let path = CommandLine.arguments.value(after: "--script")
    #endif

    static func startIfAsked() {
        guard let path, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        // Each line as it's written, so a run that gets stuck still says how far it got.
        setvbuf(stdout, nil, _IOLBF, 0)
        let model = AppModel.shared
        Task {
            for raw in text.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix("#") { continue }
                print("step \(line)")
                let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
                let argument = parts.count > 1 ? parts[1] : ""
                await run(parts[0], argument, model)
            }
        }
    }

    /// Each group declares its own vocabulary and handles it in an exhaustive switch.
    static func run(_ command: String, _ argument: String, _ model: AppModel) async {
        if let step = TimingStep(rawValue: command) { return await runTimingStep(step, argument, model) }
        if let step = CopiesStep(rawValue: command) { return await runCopiesStep(step, argument, model) }
        if let step = MapStep(rawValue: command) { return await runMapStep(step, argument, model) }
        if let step = MenusStep(rawValue: command) { return await runMenusStep(step, argument, model) }
        if let step = PlanStep(rawValue: command) { return await runPlanStep(step, argument, model) }
        if let step = MeasuringStep(rawValue: command) { return await runMeasuringStep(step, argument, model) }
        if let step = WindowStep(rawValue: command) { return await runWindowStep(step, argument, model) }
        if let step = CardStep(rawValue: command) { return await runCardStep(step, argument, model) }
        if let step = UpdatesStep(rawValue: command) { return await runUpdatesStep(step, argument, model) }
        if let step = ScriptAgents.AgentsStep(rawValue: command) {
            return await ScriptAgents.run(step, argument, chooseFromAppMenu: chooseFromAppMenu)
        }
        if let step = BackupStep(rawValue: command) { return await runBackupStep(step, argument, model) }
        print("unknown step: \(command)")
    }
}
