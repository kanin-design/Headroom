import SwiftUI

struct ChangesWindow: View {
    let model: AppModel

    private var windows: [ChangeWindow] { [.lastScan, .days(1), .days(7), .days(30)] }

    private var untouched: Bool { model.changeWindow.isUntouched }

    var body: some View {
        VStack(alignment: .leading, spacing: Kit.Space.medium) {
            Grid(alignment: .leading, horizontalSpacing: Kit.Space.regular, verticalSpacing: Kit.Space.medium) {
                GridRow {
                    PickerLabel(text: UIText.Inspector.Changes.changed)
                    picker(windows, name: UIText.Inspector.Changes.changedIn)
                }
                GridRow {
                    PickerLabel(text: UIText.Inspector.untouched)
                    picker(ChangeWindow.untouchedWindows, name: UIText.Inspector.untouchedFor)
                }
            }
            scale
                .padding(.top, Kit.Space.tight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Kit.panelInset + Kit.rowInset)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    /// Both rows choose the one window: each lights only when it's one of its own.
    private func picker(_ windows: [ChangeWindow], name: String) -> some View {
        Segmented(name: name, options: windows, selection: model.changeWindow, title: \.title, fills: true) { model.setChangeWindow($0) }
    }

    /// The ring's colours as a scale, taken from the ring itself: how much of each piece is new or changed, or untouched. None
    /// of it stays quiet, as on the ring, and the first sliver fades in from there; the bar gives that its own short stretch
    /// at the start, because on the ring it all happens in the first percent.
    private var scale: some View {
        let colour: (Double) -> Color =
            untouched
            ? { Lenses.untouchedLab(untouched: UInt64($0 * 1e9), bytes: 1_000_000_000).swiftUI }
            : { Lenses.changeLab(delta: Int64($0 * 1e9), bytes: 1_000_000_000).swiftUI }
        let fade = 0.08
        let stops = (0...24).map { i -> Gradient.Stop in
            let at = Double(i) / 24
            let share = at < fade ? at / fade * 0.01 : 0.01 + (at - fade) / (1 - fade) * 0.99
            return Gradient.Stop(color: colour(share), location: at)
        }
        return HStack(spacing: 6) {
            Text(UIText.Inspector.Changes.scaleLow)
            LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
                .frame(width: 112, height: 6)
                .clipShape(Capsule())
                // The ring's colours give off light, and so does their scale.
                .shadow(color: colour(0.8).opacity(0.4), radius: 3)
            Text(UIText.Inspector.Changes.scaleHigh)
            // Only a comparison with an earlier scan knows what's gone.
            if model.changeUsesHistory, !untouched {
                HStack(spacing: 5) {
                    ListDot(colour: Lenses.changeLab(delta: -1_000_000_000, bytes: 1_000_000_000).swiftUI)
                    Text(UIText.Inspector.Changes.shrank)
                }
                .padding(.leading, Kit.Space.large)
            }
        }
        .font(Kit.Font.caption.weight(.medium).monospacedDigit())
        .foregroundStyle(Kit.Text.tertiary)
    }
}
