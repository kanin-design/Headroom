import SwiftUI

extension AppModel {
    /// Whether the fold of this name in a panel is open, kept here so it stays open while the panel is off screen.
    func fold(_ name: String) -> Binding<Bool> {
        Binding(
            get: { self.openFolds.contains(name) },
            set: { open in
                if open { self.openFolds.insert(name) } else { self.openFolds.remove(name) }
            })
    }

    /// What a search lights on the ring while no row of it is pointed at: the first of what it found.
    var searchLit: [UInt32] { Array(searchResults.prefix(400)) }
}

extension View {
    /// Keeps a panel's list where it was scrolled to while the panel is off screen: switching mode, view or a search and
    /// back finds it as it was.
    func keepsItsPlace(_ panel: String, in model: AppModel) -> some View {
        modifier(KeepsItsPlace(model: model, panel: panel))
    }
}

private struct KeepsItsPlace: ViewModifier {
    let model: AppModel
    let panel: String
    @State private var position: ScrollPosition

    init(model: AppModel, panel: String) {
        self.model = model
        self.panel = panel
        _position = State(initialValue: ScrollPosition(y: model.panelScroll[panel] ?? 0))
    }

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .scrollPosition($position)
                // The row the keyboard is on is kept in sight. A turn later, as the box under the pointer on the ring is.
                .onChange(of: model.cursorRow) { _, row in
                    if let row { Task { @MainActor in Motion.animate(.snappy(duration: 0.15)) { proxy.scrollTo(row) } } }
                }
                .onScrollGeometryChange(for: CGFloat.self) {
                    $0.contentOffset.y + $0.contentInsets.top
                } action: { _, y in
                    model.panelScroll[panel] = y
                }
        }
    }
}

extension KeptLine {
    /// The most kept things a fold lists before saying how many more.
    static let most = 80

    /// The line under a fold of kept things cut short, under their names.
    static func more(_ count: Int) -> some View {
        MoreLine(text: UIText.Inspector.more(count))
            .padding(.leading, Kit.rowInset + Kit.markSlot)
    }
}

struct PanelTitle: View {
    let title: String
    var subtitle: String? = nil
    var copyTitle: (() -> Void)? = nil
    var copySubtitle: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Kit.Font.title)
                .foregroundStyle(Kit.Text.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .clickToCopy(copyTitle, help: UIText.Shared.clickToCopyName)
            if let subtitle {
                Text(subtitle)
                    .font(Kit.Font.detail)
                    .foregroundStyle(Kit.Text.tertiary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .clickToCopy(copySubtitle, help: UIText.Inspector.clickToCopyPath)
            }
        }
    }
}

// MARK: Map

struct DeleteMenu: View {
    let model: AppModel
    let node: UInt32

    var body: some View {
        let planned = model.isPlanned(node)
        Menu {
            ThingMenuItems(actions: model.deleteActions(for: NamedThing(node)))
        } label: {
            Label(
                planned ? UIText.Inspector.deleteSelected : UIText.Shared.delete, systemImage: planned ? "checkmark.circle.fill" : "trash")
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .fixedSize()
    }
}
