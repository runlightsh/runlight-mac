import SwiftUI
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// Runlight's colours, shared by the Mac app and the iPhone app: the dashboard and website's zinc
/// neutrals and the lamp green, so every app reads as the same product.
enum Palette {
    /// The lamp: Runlight's one accent. Live dots, rises, and the lit corner of the mark.
    static let lamp = Color(light: 0x16A34A, dark: 0x4ADE80)
    /// A rise in a number. Slightly deeper than the lamp in light mode so small text stays readable.
    static let up = Color(light: 0x15803D, dark: 0x4ADE80)
    /// A fall in a number.
    static let down = Color(light: 0xB91C1C, dark: 0xF87171)
    /// The first chart series, for sparklines.
    static let series = Color(light: 0x2A78D6, dark: 0x3987E5)
}

extension Color {
    /// A colour that follows the appearance it is drawn in, given as 0xRRGGBB for each.
    init(light: UInt32, dark: UInt32) {
        #if canImport(AppKit)
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua, .vibrantDark, .vibrantLight]).map { $0 == .darkAqua || $0 == .vibrantDark } ?? false
            return NSColor(srgbRed: Self.channel(isDark ? dark : light, 16), green: Self.channel(isDark ? dark : light, 8), blue: Self.channel(isDark ? dark : light, 0), alpha: 1)
        })
        #else
        self.init(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: Self.channel(rgb, 16), green: Self.channel(rgb, 8), blue: Self.channel(rgb, 0), alpha: 1)
        })
        #endif
    }

    private static func channel(_ rgb: UInt32, _ shift: UInt32) -> CGFloat {
        CGFloat((rgb >> shift) & 0xFF) / 255
    }
}
