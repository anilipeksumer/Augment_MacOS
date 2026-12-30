import Foundation

/// How a picked colour is written on the clipboard.
enum ColorCode: String, CaseIterable, Identifiable {
    case hex, rgb, hsl, swiftUI

    var id: String { rawValue }

    /// Shown in Settings, so the choice explains itself.
    var example: String { text(red: 0.2, green: 0.4, blue: 0.8) }

    /// Components from 0 to 1, in sRGB.
    func text(red: Double, green: Double, blue: Double) -> String {
        let c = [red, green, blue].map { min(max($0, 0), 1) }
        let bytes = c.map { Int(($0 * 255).rounded()) }
        switch self {
        case .hex: return String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
        case .rgb: return "rgb(\(bytes[0]), \(bytes[1]), \(bytes[2]))"
        case .hsl:
            let top = c.max()!, low = c.min()!, range = top - low, light = (top + low) / 2
            var hue = 0.0
            if range > 0 {
                if top == c[0] { hue = ((c[1] - c[2]) / range).truncatingRemainder(dividingBy: 6) }
                else if top == c[1] { hue = (c[2] - c[0]) / range + 2 }
                else { hue = (c[0] - c[1]) / range + 4 }
            }
            let degrees = (Int((hue * 60).rounded()) + 360) % 360
            let saturation = range == 0 ? 0 : range / (1 - abs(2 * light - 1))
            return "hsl(\(degrees), \(Int((saturation * 100).rounded()))%, \(Int((light * 100).rounded()))%)"
        case .swiftUI:
            let parts = c.map { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0) }
            return "Color(red: \(parts[0]), green: \(parts[1]), blue: \(parts[2]))"
        }
    }
}
