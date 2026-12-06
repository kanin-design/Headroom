import Foundation

/// Every piece of text the kit itself shows or speaks, in one place, so wording is changed here and nowhere else. These are
/// the ring's own words, the same in any app that uses the kit; an app hands in its own (names, what VoiceOver calls the
/// chart) through the chart's properties. Grouped by where it shows. A text with something filled in is a function that
/// returns the whole text; its comment shows what a call gives.
enum SunburstText {
    /// The middle of the ring and the names around it.
    enum Readout {
        /// Under the size in the middle: the share of the piece pointed at, or of the folder you're in, of what contains it.
        /// share("12%", of: "Movies") → "12% of Movies"
        static func share(_ percent: String, of name: String) -> String { "\(percent) of \(name)" }
        /// The name of the piece that gathers the smallest things. smallerItems(1) → "1 smaller item";
        /// smallerItems(240) → "240 smaller items"
        static func smallerItems(_ count: Int) -> String { count == 1 ? "1 smaller item" : "\(count) smaller items" }
        /// A name's value at the side of the ring, with its share of the middle. valueAndShare("45.2 GB", "9%") → "45.2 GB · 9%"
        static func valueAndShare(_ value: String, _ share: String) -> String { "\(value) · \(share)" }
        /// A share, as the readout and the names write it. percent("9") → "9%"; percent("0.4") → "0.4%"
        static func percent(_ number: String) -> String { "\(number)%" }
    }

    /// What VoiceOver says about the chart.
    enum Accessibility {
        /// What the chart is, said after its title, unless the app names it (Headroom: "disk map").
        static let kind = "chart"
        /// The chart's title before it has anything in it.
        static let chart = "Chart"
        /// The chart's title, unless the app gives one. chartOf("Movies") → "Chart of Movies"
        static func chartOf(_ name: String) -> String { "Chart of \(name)" }
        /// A piece: its amount and share, after its name. pieceValue("2 GB", "12%") → "2 GB, 12%"
        static func pieceValue(_ amount: String, _ share: String) -> String { "\(amount), \(share)" }
    }

    /// The names of the palettes the kit comes with, as an app's palette menu lists them.
    enum Palettes {
        /// Every hue around the colour wheel.
        static let spectrum = "Spectrum"
        /// Greens, blues and purples.
        static let cool = "Cool"
        /// Reds, oranges and yellows.
        static let warm = "Warm"
        /// The Okabe–Ito colours, told apart with any colour vision.
        static let colourBlindSafe = "Colour-Blind Safe"
        /// Soft, light colours.
        static let pastel = "Pastel"
        /// One hue in shades.
        static let mono = "Mono"
    }

    /// How sizes are written.
    enum Sizes {
        /// The units, smallest first, each 1000 of the one before.
        static let units = ["B", "KB", "MB", "GB", "TB", "PB", "EB"]
        /// A size with its unit. size("12.3", "GB") → "12.3 GB"
        static func size(_ value: String, _ unit: String) -> String { "\(value) \(unit)" }
    }

    /// Names cut short.
    enum Names {
        /// Where a name is cut short to fit: "Final Cut…", "…renders".
        static let ellipsis = "…"
    }
}
