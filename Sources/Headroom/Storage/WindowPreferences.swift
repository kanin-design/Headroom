import AppKit
import Foundation
@_spi(Diagnostics) import SunburstKit

/// Typed access to persisted window and display choices.
/// `defaults` and `remembers` are injectable so tests and scripted runs never touch live settings.
struct WindowPreferences {
    let defaults: UserDefaults
    let remembers: Bool

    init(defaults: UserDefaults = .standard, remembers: Bool? = nil) {
        self.defaults = defaults
        self.remembers = remembers ?? (ScriptRunner.path == nil || CommandLine.arguments.contains("--remember-window"))
    }

    static let inspectorWidthRange: ClosedRange<CGFloat> = 340...520

    func inspectorWidth(fallback: CGFloat) -> CGFloat {
        guard remembers else { return fallback }
        let saved = defaults.double(forKey: Keys.inspectorWidth)
        return Self.inspectorWidthRange.contains(CGFloat(saved)) ? CGFloat(saved) : fallback
    }

    func panelOpen(default value: Bool = true) -> Bool {
        guard remembers else { return value }
        return defaults.object(forKey: Keys.inspectorShown) as? Bool ?? value
    }

    func lenses(defaultView: Lens = .map, defaultMode: Lens = .freeUp) -> (view: Lens, mode: Lens) {
        guard remembers else { return (defaultView, defaultMode) }
        // Read both keys in order. Older releases sometimes stored the mode in
        // `view`; the later mode key wins when both are valid.
        let saved = [Keys.view, Keys.mode].compactMap { defaults.string(forKey: $0).flatMap(Lens.init(rawValue:)) }
        let view = saved.first { !$0.isAction } ?? defaultView
        let mode = saved.reversed().first { $0.isAction } ?? defaultMode
        return (view, mode)
    }

    func saveWindow(panelOpen: Bool, view: Lens, mode: Lens) {
        guard remembers else { return }
        defaults.set(panelOpen, forKey: Keys.inspectorShown)
        defaults.set(view.rawValue, forKey: Keys.view)
        defaults.set(mode.rawValue, forKey: Keys.mode)
    }

    func saveInspectorWidth(_ width: CGFloat) {
        guard remembers, Self.inspectorWidthRange.contains(width) else { return }
        defaults.set(Double(width), forKey: Keys.inspectorWidth)
    }

    func sortBy(default value: SortBy = .size) -> SortBy {
        guard remembers else { return value }
        return defaults.string(forKey: Keys.sortBy).flatMap(SortBy.init(rawValue:)) ?? value
    }

    func save(sortBy value: SortBy) { if remembers { defaults.set(value.rawValue, forKey: Keys.sortBy) } }

    func compactFolders(default value: Bool = false) -> Bool {
        guard remembers else { return value }
        return defaults.object(forKey: Keys.compactFolders) as? Bool ?? value
    }

    func save(compactFolders value: Bool) { if remembers { defaults.set(value, forKey: Keys.compactFolders) } }

    func palette(default value: SunburstPalette = .spectrum) -> SunburstPalette {
        guard remembers, let id = defaults.string(forKey: Keys.palette) else { return value }
        return SunburstPalette.all.first { $0.id == id } ?? value
    }

    func save(palette value: SunburstPalette) { if remembers { defaults.set(value.id, forKey: Keys.palette) } }

    func showsGlow(default value: Bool = true) -> Bool {
        guard remembers else { return value }
        return defaults.object(forKey: Keys.glow) as? Bool ?? value
    }

    func save(showsGlow value: Bool) { if remembers { defaults.set(value, forKey: Keys.glow) } }

    func searchesSmallFiles(default value: Bool = true) -> Bool {
        guard remembers else { return value }
        return defaults.object(forKey: Keys.smallFiles) as? Bool ?? value
    }

    func save(searchesSmallFiles value: Bool) { if remembers { defaults.set(value, forKey: Keys.smallFiles) } }

    func ringSizes(default value: RingSizes = RingSizes()) -> RingSizes {
        // Unlike window choices, ring command-line arguments are a one-run
        // UserDefaults argument-domain override and must work in scripted runs.
        let depth = defaults.integer(forKey: Keys.ringDepth)
        let style = defaults.string(forKey: Keys.ringStyle).flatMap(RingStyle.init(rawValue:))
        return RingSizes(depth: depth == 0 ? value.depth : min(max(depth, 1), RingSizes.most), style: style ?? value.style)
    }

    func save(ringSizes value: RingSizes, changedFrom old: RingSizes) {
        if value.depth != old.depth { defaults.set(value.depth, forKey: Keys.ringDepth) }
        if value.style != old.style { defaults.set(value.style.rawValue, forKey: Keys.ringStyle) }
    }

    private enum Keys {
        static let inspectorShown = "inspectorShown", inspectorWidth = "inspectorWidth", view = "view", mode = "mode"
        static let sortBy = "sortBy", compactFolders = "compactFolders", palette = "palette", glow = "glow"
        static let smallFiles = "searchSmallFiles", ringDepth = "ringDepth", ringStyle = "ringStyle"
    }
}
