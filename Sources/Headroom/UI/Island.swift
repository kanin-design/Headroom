import AppKit
import SwiftUI

/// A view tree of its own inside the window's: a plain view holding a hosting view that fills it. The plain view is what
/// the window's tree sees, so nothing that changes inside (not even the hosting view saying its size might have) reaches
/// the window's layout. The pointer goes straight through to what's under it.
final class Island: NSView {
    private let passesThrough: Bool

    /// `passesThrough` false for one with controls of its own, such as the path bar.
    init(_ content: some View, passesThrough: Bool = true) {
        self.passesThrough = passesThrough
        super.init(frame: .zero)
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { passesThrough ? nil : super.hitTest(point) }
}
