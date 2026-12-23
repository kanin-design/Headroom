import Foundation

/// How sizes are written: three significant digits, in units of 1000, so numbers next to each other line up and read alike:
/// "812 MB", "92.0 GB", "3.20 GB".
public enum SunburstFormat {
    /// "3.20 GB".
    public static func bytes(_ bytes: UInt64) -> String {
        let (value, unit) = splitBytes(bytes)
        return SunburstText.Sizes.size(value, unit)
    }

    /// "3.20" and "GB", for showing the unit apart.
    public static func splitBytes(_ bytes: UInt64) -> (value: String, unit: String) {
        var value = Double(bytes)
        var index = 0
        while value >= 999.5 && index < units.count - 1 {
            value /= 1000
            index += 1
        }
        let text: String
        if index == 0 || value >= 99.95 {
            text = decimal(value, places: 0)
        } else if value >= 9.995 {
            text = decimal(value, places: 1)
        } else {
            text = decimal(value, places: 2)
        }
        return (text, units[index])
    }

    /// A number with this many decimals, with the decimal sign of where you are, as the Finder writes its sizes.
    public static func decimal(_ value: Double, places: Int) -> String {
        let text = String(format: "%.\(places)f", value)
        return decimalSign == "." ? text : text.replacingOccurrences(of: ".", with: decimalSign)
    }

    /// "." or ",", by the region this Mac is set to.
    public static let decimalSign = Locale.current.decimalSeparator ?? "."

    private static let units = SunburstText.Sizes.units
}
