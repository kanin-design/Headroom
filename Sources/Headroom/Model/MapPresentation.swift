import AppKit
import Observation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

/// The three questions the map can answer. The geometry stays put, so changing the question never loses your place.
enum Lens: String, CaseIterable, Identifiable {
    // What each is saved as, for the view you left. Not what it's called: renaming a tab mustn't forget which one you were in.
    case map = "Map"
    case changes = "Changes"
    case freeUp = "Free Up"
    case copies = "Copies"
    case backup = "Backup"
    var id: String { rawValue }

    /// Ways of looking at the disk, and the two things you can do: Free Up, which cleans, and Backup, which moves.
    static let views: [Lens] = [.map, .changes, .copies]
    static let actions: [Lens] = [.freeUp, .backup]
    var isAction: Bool { self == .freeUp || self == .backup }

    /// What the tab says.
    var title: String {
        switch self {
        case .map: UIText.Shared.map
        case .changes: UIText.Shared.changes
        case .freeUp: UIText.Shared.freeUp
        case .copies: UIText.Shared.copies
        case .backup: UIText.Shared.backup
        }
    }

    var help: String {
        switch self {
        case .map: UIText.Toolbar.mapHelp
        case .changes: UIText.Toolbar.changesHelp
        case .freeUp: UIText.Toolbar.freeUpHelp
        case .copies: UIText.Toolbar.copiesHelp
        case .backup: UIText.Toolbar.backupHelp
        }
    }
}

/// Where the ring sits in the map's part of the window, which is all of it but the inspector. The ring stays centred there.
struct RingGeometry: Equatable {
    var center: CGPoint
    var radius: CGFloat
    var mapWidth: CGFloat
    var windowHeight: CGFloat
    /// Where the ring's room starts, from the top of the map: under the toolbar, with a little air.
    var top: CGFloat = 0

    /// The ring in a map of this size, under a toolbar this tall: the window's own top inset, so with View › Hide Toolbar
    /// the ring moves up into the room the toolbar left.
    static func make(size: CGSize, toolbar: CGFloat) -> RingGeometry {
        let usable = max(size.width, 320)
        // Under the toolbar, and at the bottom the drive row and a little air above it.
        let top = toolbar + 8, bottom: CGFloat = 58
        let height = max(size.height - top - bottom, 240)
        let side = sideRoom(mapWidth: usable)
        let radius = max(min(height / 2 - 12, (usable - 2 * side) / 2), 120)
        return RingGeometry(
            center: CGPoint(x: usable / 2, y: top + height / 2), radius: radius, mapWidth: usable, windowHeight: size.height, top: top)
    }

    /// Room at each side of the ring for the names around it, as the map gets wider: 40 points up to 676, then up by half of
    /// each point to 102 at 800, the narrowest the map gets beside the inspector (the names at the sides need more than
    /// 100), then more slowly to 168 at 1040 and after.
    /// It never grows faster than half the width does, so the ring never gets smaller as the window gets wider, and it
    /// changes size smoothly, with no jump as the inspector slides or its edge is dragged.
    static func sideRoom(mapWidth width: CGFloat) -> CGFloat {
        if width <= 676 { return 40 }
        if width <= 800 { return 40 + (width - 676) / 2 }
        if width <= 1040 { return 102 + (width - 800) * 66 / 240 }
        return 168
    }
}

struct HoverInfo: Equatable {
    var pieceIndex: Int
    var node: UInt32
    var title: String
    var bytes: UInt64
    var share: String
    var note: String
    /// What it is, if its files also have another path.
    var links: String?
    /// Whether the line under the size says when it was last used, once that's worked out.
    var tellsUse = false
    /// It's in the Trash, which is all the line says.
    var inTrash = false
    /// In Changes: the line says it got smaller.
    var shrank = false
    /// What it is, at a glance, above its name.
    var icon: CentreIcon?
    /// Its name, then shorter ways of writing it, longest first: the middle shows the longest that fits.
    var titles: [String] = []
}
