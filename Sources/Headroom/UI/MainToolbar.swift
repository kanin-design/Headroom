import SwiftUI

/// Back and forward at the start of the toolbar, the three views in the middle, and Scan Again at the end, before the search
/// field and the inspector's button. It can't be rearranged: on macOS 27 a toolbar that can be moves back and forward to the
/// other end and squeezes the inspector, and a small app built the same way stops at launch.
struct MainToolbar: ToolbarContent {
    let model: AppModel
    /// The room between the two switches, in points.
    static let switchGap: CGFloat = 16

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                model.goBack()
            } label: {
                Label(UIText.Shared.back, systemImage: "chevron.left")
            }
            .disabled(!model.canGoBack)
            .help(UIText.Shared.back)
            Button {
                model.goForward()
            } label: {
                Label(UIText.Shared.forward, systemImage: "chevron.right")
            }
            .disabled(!model.canGoForward)
            .help(UIText.Shared.forward)
        }
        // Two pickers with room between: the view, and the mode. They're one item, so the room between them is the app's own:
        // the toolbar spaces separate items as it sees fit, and a window that opened at its saved size packed them 6 points
        // tighter, so they nearly touched. The toolbar draws no glass round the pair; each has its own, as round an item.
        ToolbarItem(placement: .principal) {
            HStack(spacing: Self.switchGap) {
                LensPicker(model: model, lenses: Lens.views, name: UIText.Toolbar.viewSwitch)
                LensPicker(model: model, lenses: Lens.actions, name: UIText.Toolbar.modeSwitch)
            }
        }
        .sharedBackgroundVisibility(.hidden)
        // How a folder's contents are ordered, as the Finder's toolbar offers it, beside Scan Again.
        ToolbarItemGroup(placement: .primaryAction) {
            SortMenu(model: model)
            Button {
                model.scan(hurry: true)
            } label: {
                Label(UIText.Shared.scanAgain, systemImage: "arrow.clockwise")
            }
            .disabled(model.scanIsHurrying)
            .help(UIText.Toolbar.scanAgainHelp)
        }
    }
}

/// Sort By: what's in a folder by name or biggest first, on the ring and in the inspector's lists.
struct SortMenu: View {
    let model: AppModel

    var body: some View {
        Menu {
            Picker(UIText.Shared.sortBy, selection: Binding(get: { model.sortBy }, set: { model.sortBy = $0 })) {
                ForEach(SortBy.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label(UIText.Shared.sortBy, systemImage: "arrow.up.arrow.down")
        }
        .help(UIText.Toolbar.sortByHelp)
    }
}

/// One of the toolbar's two pickers: the view (Map, Changes, Copies) or the mode (Free Up, Backup). Each always has one
/// chosen, and choosing in one leaves the other as it is.
private struct LensPicker: View {
    let model: AppModel
    let lenses: [Lens]
    let name: String
    private static let backedUp = UIText.Shared.backedUp

    var body: some View {
        let isMode = lenses.first?.isAction == true
        // In Backup, Copies is Backed Up: what's on the drive and what isn't. The View switch stays the same size in both
        // modes, so switching mode never moves the Mode switch beside it.
        let backedUp = { (lens: Lens) in lens == .copies && model.mode == .backup }
        Segmented(
            name: name, options: lenses, selection: isMode ? model.mode : model.view,
            title: { backedUp($0) ? Self.backedUp : $0.title }, help: { backedUp($0) ? UIText.Toolbar.backedUpHelp : $0.help },
            size: nil, allTitles: isMode ? [] : lenses.map(\.title) + [Self.backedUp], glass: true,
            select: { lens in Motion.animate(Motion.switching) { isMode ? model.setMode(lens) : model.setView(lens) } })
    }
}
