import AppKit
import SwiftUI

/// Reduce Motion, in System Settings › Accessibility › Display. With it on, the ring dissolves from one picture to the next
/// instead of zooming, springs settle without overshooting, and what would slide in fades in. It's read each time, so a
/// change in System Settings shows at once.
enum Motion {
    /// A scripted check started with `--reduce-motion` sees it on, whatever System Settings says.
    private static let forced = CommandLine.arguments.contains("--reduce-motion")
    static var isReduced: Bool { forced || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Something coming in from an edge, or fading in where it is.
    static func arrival(from edge: Edge) -> AnyTransition {
        isReduced ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    /// Numbers that roll from one value to the next, or change in place.
    static func rolling() -> ContentTransition {
        isReduced ? .opacity : .numericText()
    }

    /// Switching to another view or mode, as the toolbar's pickers do it.
    static var switching: Animation { .spring(response: 0.34, dampingFraction: 0.82) }

    /// What `withAnimation` does, except SwiftUI takes the change in at once instead of at the end of this turn of the run
    /// loop. A change still waiting there can meet a new window frame from the same turn (macOS tiling the window, a zoom,
    /// Stage Manager, a window manager), and on macOS 27 SwiftUI then fights over the window's size: the window shrinks to
    /// its smallest, or AppKit stops the app.
    ///
    /// Every animated change the app makes goes through here instead of `withAnimation`: the inspector, the view and the
    /// mode, what's opened and ticked in the panel. Not through here: the `.animation(_:value:)` modifiers and `RingCard`'s
    /// spinners, which animate one part from inside it. In the main window each of those parts sits in a frame the window
    /// sets (the bottom row and the path bar in the map's, the bar under the inspector in its column), so what they change
    /// can't reach the window's size; the small windows that take their content's size can't be resized or tiled. `jiggle`
    /// and `collide` in ScriptRunner check both kinds against new window frames: `collide … mode` switches the mode, which
    /// animates the bottom row as well, and `collide … hot` points at a suggestion's box, which scrolls the inspector to it.
    ///
    /// A scroll is no exception. `withAnimation { proxy.scrollTo(…) }` still waiting when a new frame came stopped the app
    /// in the same way, though it changes no size (checked on macOS 27.3). Where the forced layout is in the way, as in an
    /// `onChange` that's part of a layout already, call this a turn later instead of leaving it out.
    ///
    /// Apple advises against calling `CATransaction.flush()` yourself: it can split what would reach the screen as one
    /// update. It stays because the crashes above are worse than a change reaching the screen a frame early, and nothing
    /// else found so far makes SwiftUI take the change in at once.
    @MainActor @discardableResult
    static func animate<Result>(_ animation: Animation?, _ change: () throws -> Result) rethrows -> Result {
        let result = try withAnimation(animation, change)
        CATransaction.flush()
        return result
    }
}
