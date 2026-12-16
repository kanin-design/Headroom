import SunburstKit
import XCTest

@testable import Headroom

final class WindowPreferencesTests: XCTestCase {
    private func preferences() -> (WindowPreferences, UserDefaults) {
        let name = "WindowPreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return (WindowPreferences(defaults: defaults, remembers: true), defaults)
    }

    func testLensesKeepLegacyModeStoredUnderViewKey() {
        let (preferences, defaults) = preferences()
        defaults.set(Lens.backup.rawValue, forKey: "view")
        XCTAssertEqual(preferences.lenses().view, .map)
        XCTAssertEqual(preferences.lenses().mode, .backup)
        defaults.set(Lens.changes.rawValue, forKey: "view")
        defaults.set(Lens.freeUp.rawValue, forKey: "mode")
        XCTAssertEqual(preferences.lenses().view, .changes)
        XCTAssertEqual(preferences.lenses().mode, .freeUp)
    }

    func testInvalidRingValuesAreClampedOrDefaulted() {
        let (preferences, defaults) = preferences()
        defaults.set(999, forKey: "ringDepth")
        defaults.set("unknown", forKey: "ringStyle")
        let ring = preferences.ringSizes()
        XCTAssertEqual(ring.depth, RingSizes.most)
        XCTAssertEqual(ring.style, RingSizes().style)
    }

    func testRememberFalseNeverReadsOrWritesDefaults() {
        let (_, defaults) = preferences()
        defaults.set(false, forKey: "inspectorShown")
        let preferences = WindowPreferences(defaults: defaults, remembers: false)
        XCTAssertTrue(preferences.panelOpen())
        preferences.saveWindow(panelOpen: true, view: .changes, mode: .backup)
        XCTAssertEqual(defaults.object(forKey: "view") as? String, nil)
    }

    func testRoundTripsTypedChoicesAndOnlyChangedRingFields() {
        let (preferences, defaults) = preferences()
        preferences.saveWindow(panelOpen: false, view: .changes, mode: .backup)
        preferences.save(sortBy: .date)
        preferences.save(compactFolders: true)
        preferences.save(showsGlow: false)
        preferences.save(searchesSmallFiles: false)
        preferences.saveInspectorWidth(500)
        preferences.save(ringSizes: RingSizes(depth: 8, style: .adaptive), changedFrom: RingSizes())

        XCTAssertEqual(preferences.lenses().view, .changes)
        XCTAssertEqual(preferences.lenses().mode, .backup)
        XCTAssertFalse(preferences.panelOpen())
        XCTAssertEqual(preferences.sortBy(), .date)
        XCTAssertTrue(preferences.compactFolders())
        XCTAssertFalse(preferences.showsGlow())
        XCTAssertFalse(preferences.searchesSmallFiles())
        XCTAssertEqual(preferences.inspectorWidth(fallback: 384), 500)
        XCTAssertEqual(preferences.ringSizes(), RingSizes(depth: 8, style: .adaptive))
        XCTAssertNotNil(defaults.string(forKey: "ringDepth"))
    }
}
