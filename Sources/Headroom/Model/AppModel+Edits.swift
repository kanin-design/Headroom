import AppKit
import Observation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension AppModel {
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
    static var guideAtLaunch: Bool {
        showsGuide(
            declined: UserDefaults.standard.string(forKey: accessGuideDeclinedKey), version: Updater.currentNumber,
            scripted: ScriptRunner.path != nil, locked: actsLocked)
    }

    /// A scripted check only shows it when it acts as if access were off.
    nonisolated static func showsGuide(declined: String?, version: String, scripted: Bool, locked: Bool) -> Bool {
        (!scripted || locked) && declined != version
    }

    /// A scripted check with --locked acts as if Full Disk Access were off, to see what that looks like.
    static let actsLocked = ScriptRunner.path != nil && CommandLine.arguments.contains("--locked")

    /// Whether every folder may be read. Without Full Disk Access, the ones macOS guards are left alone, so no prompt ever
    /// comes up: Full Disk Access is the one thing Headroom asks for.
    static func mayReadEverything() -> Bool { !actsLocked && DiskScan.hasFullDiskAccess() }
}
