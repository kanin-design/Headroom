import AppKit
import Foundation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension ScriptRunner {
    static func resolve(_ path: String, _ model: AppModel) -> UInt32? {
        guard let tree = model.tree else { return nil }
        var p = path
        if p.hasPrefix("~") { p = NSHomeDirectory() + p.dropFirst() }
        return tree.find(path: p) ?? tree.find(visible: p)
    }

    static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.contentView != nil && $0.frame.width > 400 && !($0 is NSPanel) }
    }

    /// A point given from a window's top left, as AppKit counts it: from the bottom left.
    static func flipped(_ x: Double, _ y: Double, in window: NSWindow) -> NSPoint {
        NSPoint(x: x, y: window.frame.height - y)
    }

    /// A mouse event for a window, made now, at a point counted AppKit's way.
    static func mouseEvent(
        _ type: NSEvent.EventType, at location: NSPoint, in window: NSWindow, clicks: Int = 0,
        pressure: Float = 0, flags: NSEvent.ModifierFlags = []
    ) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: pressure)
    }

    /// A key pressed in a window, made now.
    static func keyDown(_ code: UInt16, typing characters: String, flags: NSEvent.ModifierFlags, in window: NSWindow) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code)
    }

    /// The pointer moved here, handed to the ring's view alone.
    static func moveOnMap(to location: NSPoint, in window: NSWindow, _ model: AppModel) {
        if let event = mouseEvent(.mouseMoved, at: location, in: window) { model.mapView?.mouseMoved(with: event) }
    }

    /// The kind of view a click at this point would reach, cut to `longest` letters.
    static func viewKind(at location: NSPoint, in window: NSWindow, longest: Int = .max) -> String {
        window.contentView?.superview?.hitTest(location).map { String(String(describing: type(of: $0)).prefix(longest)) } ?? "nothing"
    }

    /// A step's number of seconds, or nil after a line saying why it's skipped: it has to be a number, and no more than a day
    /// either way. That's longer than any check needs, and short enough for a `Duration`, which traps on more, or on NaN.
    static func seconds(_ text: String, for step: String) -> Double? {
        guard let value = Double(text), value.isFinite, abs(value) <= 86_400 else {
            print("\(step) \(text): not a number of seconds up to a day, so skipped")
            return nil
        }
        return value
    }

    /// How many clicks a step asked for, from 1 to 10, saying so when it asked for more. Any more would only hold the run up.
    static func clickCount(_ asked: Int, for step: String) -> Int {
        if asked > 10 { print("\(step): \(asked) clicks is too many, so 10") }
        return min(max(asked, 1), 10)
    }

    /// The window size a step asked for, at least the smallest the window can be, or nil after a line saying why not. A
    /// window smaller than that is no longer found as the main window, so every step after it would quietly do nothing,
    /// and one that isn't a number takes AppKit down.
    static func windowSize(_ width: Double, _ height: Double, of window: NSWindow, for step: String) -> CGSize? {
        guard width.isFinite, height.isFinite else { print("\(step): \(width) × \(height) isn't a size"); return nil }
        let least = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).size
        let size = CGSize(width: max(width, least.width, window.minSize.width), height: max(height, least.height, window.minSize.height))
        if size.width != width || size.height != height {
            print(String(format: "%@: %.0f × %.0f is too small, so %.0f × %.0f", step, width, height, size.width, size.height))
        }
        return size
    }

    /// The two numbers of `x y`, or nil when there aren't two.
    static func point(in argument: String) -> CGPoint? {
        let numbers = argument.split(separator: " ").compactMap { Double($0) }
        return numbers.count == 2 ? CGPoint(x: numbers[0], y: numbers[1]) : nil
    }

    /// The point at this angle, clockwise from 12 o'clock, and this far from the ring's centre, in points from the window's
    /// top left.
    static func onRing(angle: Double, radius: Double, _ model: AppModel) -> CGPoint {
        CGPoint(x: model.ring.center.x + sin(angle) * radius, y: model.ring.center.y - cos(angle) * radius)
    }

    /// The middle of a piece of the ring, in points from the window's top left.
    static func middle(of piece: Piece, _ model: AppModel) -> CGPoint {
        onRing(angle: Double(piece.a0 + piece.a1) / 2, radius: Double(piece.r0 + piece.r1) / 2 * model.ring.radius, model)
    }

    /// The biggest folder on the ring, leaving out "smaller items".
    static func biggestPiece(_ model: AppModel) -> Piece? {
        model.engine.layout.pieces.filter { !$0.isSmaller && $0.role == .container }.max { $0.size < $1.size }
    }

    nonisolated static func milliseconds(since start: DispatchTime) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
    }

    nonisolated static func seconds(since start: DispatchTime) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e9
    }
}
