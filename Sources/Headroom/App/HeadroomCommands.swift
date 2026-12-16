import AppKit
import SwiftUI

/// The main window’s commands, in menu order.
struct HeadroomCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            OpenWindowCommand(title: UIText.Shared.aboutHeadroom, id: "about")
            OpenWindowCommand(title: UIText.Shared.checkForUpdates, id: "update") { Updater.shared.checkNow() }
            OpenWindowCommand(title: UIText.Menu.agents, id: "agents")
        }
        CommandGroup(replacing: .newItem) {
            Button(UIText.Shared.scanAgain) { AppModel.shared.scan(hurry: true) }
                .keyboardShortcut("r", modifiers: .command)
            Divider()
            Button(UIText.Shared.open) { AppModel.shared.open(AppModel.shared.actionTarget) }
                .keyboardShortcut(.openThing)
            Button(UIText.Shared.showInFinder) { AppModel.shared.reveal(AppModel.shared.actionTarget) }
                .keyboardShortcut(.revealThing)
            Button(UIText.Shared.quickLook) { AppModel.shared.toggleLook() }
                .keyboardShortcut(.quickLook)
            Divider()
            Menu(UIText.Shared.delete) {
                SendToTrashCommand()
                Divider()
                Button(UIText.Menu.selectOrDeselect) { AppModel.shared.selectCommand() }
                    .keyboardShortcut(.selectThing)
            }
        }
        CommandGroup(replacing: .undoRedo) {
            Button(UIText.Shared.undo) { AppModel.shared.undoCommand() }
                .keyboardShortcut("z")
            Button(UIText.Menu.redo) { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        // These are the usual ones, with the name and the path where a file manager has them. ⌘C still copies selected text.
        CommandGroup(replacing: .pasteboard) {
            Button(UIText.Menu.cut) { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                .keyboardShortcut("x")
            Button(UIText.Shared.copyName) { AppModel.shared.copyCommand() }
                .keyboardShortcut(.copyName)
            Button(UIText.Shared.copyPath) { AppModel.shared.copyPath(of: AppModel.shared.actionTarget) }
                .keyboardShortcut(.copyPath)
            Button(UIText.Menu.copyList) { AppModel.shared.copyList() }
                .keyboardShortcut(.copyList)
            Button(UIText.Menu.paste) { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
                .keyboardShortcut("v")
            Button(UIText.Menu.selectAll) { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                .keyboardShortcut("a")
        }
        CommandGroup(after: .toolbar) {
            Button(UIText.Shared.map) { AppModel.shared.setLens(.map) }
                .keyboardShortcut("1", modifiers: .command)
            Button(UIText.Shared.changes) { AppModel.shared.setLens(.changes) }
                .keyboardShortcut("2", modifiers: .command)
            Button(AppModel.shared.mode == .backup ? UIText.Shared.backedUp : UIText.Shared.copies) { AppModel.shared.setLens(.copies) }
                .keyboardShortcut("3", modifiers: .command)
            Divider()
            Button(UIText.Shared.freeUp) { AppModel.shared.setLens(.freeUp) }
                .keyboardShortcut("4", modifiers: .command)
            Button(UIText.Shared.backup) { AppModel.shared.setLens(.backup) }
                .keyboardShortcut("5", modifiers: .command)
            ShowMovedFilesCommand()
            LeaveNotesCommand()
            Divider()
            Button(UIText.Shared.back) { AppModel.shared.goBack() }
                .keyboardShortcut("[", modifiers: .command)
            Button(UIText.Shared.forward) { AppModel.shared.goForward() }
                .keyboardShortcut("]", modifiers: .command)
            EnclosingFolderCommand()
            Button(UIText.Menu.backToWholeDisk) { AppModel.shared.go(to: 0) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .shift])
            SortCommand()
            CompactFoldersCommand()
            RingsCommand()
            PaletteCommand()
            GlowCommand()
            Divider()
        }
        // Help is the README, where everything is explained. There's no sidebar to toggle.
        CommandGroup(replacing: .help) {
            Button(UIText.Menu.headroomHelp) { NSWorkspace.shared.open(Updater.readme) }
                .keyboardShortcut("?", modifiers: .command)
        }
        CommandGroup(replacing: .sidebar) {}
        // Show Inspector and Hide Inspector, on ⌃⌘I: SwiftUI's own, the way ⌃⌘S shows and hides a sidebar.
        InspectorCommands()
        // Show or Hide Toolbar, as in any Mac app.
        ToolbarCommands()
        CommandGroup(after: .textEditing) {
            Button(UIText.Menu.find) {
                AppModel.shared.searchActive = true
                AppModel.shared.showPanel(true)
            }
            .keyboardShortcut("f", modifiers: .command)
            SmallFilesCommand()
        }
    }
}

private struct SendToTrashCommand: View {
    let model = AppModel.shared

    var body: some View {
        let node = model.selected ?? model.focus
        // The same rule as the Delete submenu on the thing itself: what's protected stays, and says so by being off.
        Button(model.trashTitle) { model.sendToTrash(NamedThing(node)) }
            .disabled(!model.canSendToTrash(node))
    }
}

private struct SortCommand: View {
    let model = AppModel.shared

    var body: some View {
        Menu(UIText.Shared.sortBy) {
            Toggle(UIText.Shared.sortByName, isOn: Binding(get: { model.sortBy == .name }, set: { _ in model.sortBy = .name }))
                .keyboardShortcut("1", modifiers: [.control, .option, .command])
            Toggle(UIText.Shared.sortByDate, isOn: Binding(get: { model.sortBy == .date }, set: { _ in model.sortBy = .date }))
                .keyboardShortcut("5", modifiers: [.control, .option, .command])
            Toggle(UIText.Shared.sortBySize, isOn: Binding(get: { model.sortBy == .size }, set: { _ in model.sortBy = .size }))
                .keyboardShortcut("7", modifiers: [.control, .option, .command])
        }
    }
}

private struct RingsCommand: View {
    let model = AppModel.shared

    var body: some View {
        Menu(UIText.Menu.rings) {
            ForEach(1...RingSizes.most, id: \.self) { count in
                Toggle("\(count)", isOn: Binding(get: { model.ringsDrawn == count }, set: { _ in model.ringSizes.depth = count }))
                    .disabled(count > model.ringReach)
            }
            Divider()
            ForEach(RingStyle.allCases, id: \.self) { style in
                Toggle(Self.title(style), isOn: Binding(get: { model.ringSizes.style == style }, set: { _ in model.ringSizes.style = style }))
            }
        }
    }

    private static func title(_ style: RingStyle) -> String {
        switch style {
        case .standard: UIText.Menu.standardWidths
        case .tapered: UIText.Menu.taperedWidths
        case .adaptive: UIText.Menu.adaptiveWidths
        }
    }
}

private struct PaletteCommand: View {
    let model = AppModel.shared

    var body: some View {
        Menu(UIText.Menu.palette) {
            ForEach(SunburstPalette.all) { palette in
                Toggle(palette.name, isOn: Binding(get: { model.palette == palette }, set: { _ in model.palette = palette }))
            }
        }
    }
}

private struct GlowCommand: View {
    let model = AppModel.shared

    var body: some View {
        Toggle(UIText.Menu.glow, isOn: Binding(get: { model.showsGlow }, set: { model.showsGlow = $0 }))
    }
}

private struct SmallFilesCommand: View {
    let model = AppModel.shared

    var body: some View {
        Toggle(UIText.Menu.searchSmallFiles, isOn: Binding(get: { model.searchesSmallFiles }, set: { model.setSearchesSmallFiles($0) }))
            .help(UIText.Menu.searchSmallFilesHelp)
    }
}

private struct EnclosingFolderCommand: View {
    let model = AppModel.shared

    var body: some View {
        Button(UIText.Menu.enclosingFolder) { model.goToEnclosingFolder() }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(model.focus == 0 && model.selected == nil)
    }
}

private struct CompactFoldersCommand: View {
    let model = AppModel.shared

    var body: some View {
        Toggle(UIText.Menu.compactFolders, isOn: Binding(get: { model.compactFolders }, set: { model.compactFolders = $0 }))
    }
}

private struct ShowMovedFilesCommand: View {
    let model = AppModel.shared

    var body: some View {
        Toggle(UIText.Menu.showMovedFiles, isOn: Binding(get: { model.showGhosts }, set: { model.setShowGhosts($0) }))
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(model.movedNotes.isEmpty && !model.showGhosts)
    }
}

private struct LeaveNotesCommand: View {
    let model = AppModel.shared

    var body: some View {
        Toggle(UIText.Menu.leaveNotes, isOn: Binding(get: { model.leavesNotes }, set: { model.setLeavesNotes($0) }))
    }
}

private struct OpenWindowCommand: View {
    let title: String
    let id: String
    var first: () -> Void = {}
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(title) {
            first()
            openWindow(id: id)
        }
    }
}
