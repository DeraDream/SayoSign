import SwiftUI
import UIKit

/// The saved value is always opaque sRGB. Keep the exact color for fills; adjust
/// only standalone ink (links, ticks, progress) to remain visible on each canvas.
struct AccentPalette {
    static let defaultHex = "#2563EB"
    let hex: String
    private let r: Double, g: Double, b: Double

    init?(_ input: String) {
        var digits = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.first == "#" { digits.removeFirst() }
        guard digits.utf8.count == 6, digits.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }), let n = Int(digits, radix: 16) else { return nil }
        hex = "#" + digits.uppercased()
        r = Double(n >> 16) / 255; g = Double((n >> 8) & 255) / 255; b = Double(n & 255) / 255
    }

    var fill: Color { Color(.sRGB, red: r, green: g, blue: b) }
    var onFill: Color { luminance(r, g, b) > 0.179 ? .black : .white }

    private func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    func ink(dark: Bool) -> UIColor {
        let target = dark ? 1.0 : 0.0
        for i in 0...20 {
            let t = Double(i) / 20
            let x = r + (target-r)*t, y = g + (target-g)*t, z = b + (target-b)*t
            let lum = luminance(x,y,z)
            if dark ? lum >= 0.27 : lum <= 0.15 {
                return UIColor(red: CGFloat(x), green: CGFloat(y), blue: CGFloat(z), alpha: 1)
            }
        }
        return dark ? .white : .black
    }

    var adaptiveInk: Color { Theme.adaptive(light: ink(dark: false), dark: ink(dark: true)) }

    static func hex(from color: Color) -> String? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let rgb = UIColor(color).cgColor.converted(to: space, intent: .defaultIntent, options: nil)?.components,
              rgb.count >= 3 else { return nil }
        let bytes = rgb.prefix(3).map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
    }
}

private enum AccentPaletteKey: EnvironmentKey {
    static let defaultValue = AccentPalette(AccentPalette.defaultHex)!
}
extension EnvironmentValues {
    var sayoAccent: AccentPalette {
        get { self[AccentPaletteKey.self] }
        set { self[AccentPaletteKey.self] = newValue }
    }
}
