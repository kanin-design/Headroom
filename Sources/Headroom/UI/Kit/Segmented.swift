import AppKit
import SwiftUI

/// A choice of one out of a few, as macOS draws it: its own segmented control, as wide as its words. The toolbar's two
/// pickers and the inspector's (Changes' time windows, Large Files' age, an agent's access) are this one control, small in
/// the inspector. A value that isn't among the options lights none, so two pickers can share one choice.
struct Segmented<Value: Hashable>: View {
    /// What VoiceOver calls it.
    let name: String
    let options: [Value]
    let selection: Value
    let title: (Value) -> String
    var help: ((Value) -> String)? = nil
    /// Small in the inspector. Nil leaves it the size of where it is: the toolbar sizes its own.
    var size: ControlSize? = .small
    /// Every title its segments can show, for a control whose words change (the toolbar's View: Copies is Backed Up in
    /// Backup). Given, its segments are of equal width, each as wide as the widest of these, so the control is the same
    /// size whatever it says and never pushes what's beside it. Empty, each segment is as wide as its words.
    var allTitles: [String] = []
    /// Its own glass, as the toolbar draws round an item: for the toolbar's two switches, which share one item so that the
    /// room between them is the app's, and so get none from the toolbar. It's round the control as macOS draws it.
    var glass = false
    /// As wide as it's given, in equal segments: for pickers in the inspector, which start and end with the rows under them.
    var fills = false
    let select: (Value) -> Void

    var body: some View {
        if let size { control.controlSize(size) } else { control }
    }

    @ViewBuilder private var control: some View {
        // Nil while the choice is one of another picker's options.
        let chosen = Binding<Value?>(get: { options.contains(selection) ? selection : nil }, set: { if let new = $0 { select(new) } })
        let picker = Picker(name, selection: chosen) {
            ForEach(options, id: \.self) { option in
                Text(title(option))
                    .help(help?(option) ?? "")
                    .tag(Optional(option))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        if fills {
            steady
        } else if let widest = Self.widest(allTitles) {
            // A stand-in that's never seen, SwiftUI's own control with the widest title on every segment, gives the size,
            // as the toolbar lays such a control out. The control fills it, in equal segments.
            WidestSegments(name: name, title: widest, count: options.count)
                .overlay { steady.glassRound(glass) }
        } else {
            picker.fixedSize().glassRound(glass)
        }
    }

    private var steady: some View {
        SteadySegments(
            name: name, titles: options.map(title), helps: options.map { help?($0) ?? "" }, selected: options.firstIndex(of: selection)
        ) { index in
            if options.indices.contains(index) { select(options[index]) }
        }
    }

    /// The widest of these titles. Which one that is doesn't depend on the size they're set at, so the system's font tells.
    private static func widest(_ titles: [String]) -> String? {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        func width(_ title: String) -> CGFloat { (title as NSString).size(withAttributes: [.font: font]).width }
        return titles.max { width($0) < width($1) }
    }
}

/// SwiftUI's own control with one title on every segment, never seen: it gives a control in equal segments its size. A view
/// of its own, so a new choice doesn't have it made and laid out again.
private struct WidestSegments: View {
    let name: String
    let title: String
    let count: Int

    var body: some View {
        Picker(name, selection: .constant(0)) {
            ForEach(0..<count, id: \.self) { Text(title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .hidden()
        .accessibilityHidden(true)
    }
}

extension View {
    /// Glass round it, in a capsule, when `on`.
    @ViewBuilder fileprivate func glassRound(_ on: Bool) -> some View {
        if on { glassEffect(.regular, in: .capsule) } else { self }
    }
}

/// A quiet word before a picker, saying what it picks: Untouched.
struct PickerLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Kit.Font.label)
            .foregroundStyle(Kit.Text.tertiary)
            .fixedSize()
    }
}

/// macOS's segmented control, as wide as it's given, in equal segments. SwiftUI's own picker makes its segments as wide as
/// the widest title shown now, and can't be made wider.
private struct SteadySegments: NSViewRepresentable {
    let name: String
    let titles: [String]
    let helps: [String]
    let selected: Int?
    let select: (Int) -> Void

    final class Coordinator: NSObject {
        var select: (Int) -> Void = { _ in }
        @objc func changed(_ control: NSSegmentedControl) { select(control.selectedSegment) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: titles, trackingMode: .selectOne, target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.segmentDistribution = .fillEqually
        control.setAccessibilityLabel(name)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.select = select
        let size = Self.size(context.environment.controlSize)
        if control.controlSize != size { control.controlSize = size }
        // A small control keeps the regular size's words unless it's told: SwiftUI's own small picker has them at 11.
        let words = NSFont.systemFontSize(for: size)
        if size == .small, control.font?.pointSize != words { control.font = .systemFont(ofSize: words) }
        // Only what changed: a title set again, the same, has the toolbar laid out again.
        for (index, title) in titles.enumerated() where index < control.segmentCount {
            if control.label(forSegment: index) != title { control.setLabel(title, forSegment: index) }
            if control.toolTip(forSegment: index) != helps[index] { control.setToolTip(helps[index], forSegment: index) }
        }
        if control.selectedSegment != selected ?? -1 { control.selectedSegment = selected ?? -1 }
    }

    /// As wide as the stand-in, and its own height: SwiftUI lays the stand-in out by the control's outline, which is less
    /// tall than the view macOS draws it in, so the height given would leave the top and bottom of each segment out of
    /// reach of a click.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        let own = nsView.intrinsicContentSize
        return CGSize(width: proposal.width ?? own.width, height: own.height)
    }

    private static func size(_ size: ControlSize) -> NSControl.ControlSize {
        switch size {
        case .mini: .mini
        case .small: .small
        case .regular: .regular
        case .large: .large
        case .extraLarge: .extraLarge
        @unknown default: .regular
        }
    }
}
