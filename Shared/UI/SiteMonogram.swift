import SwiftUI

/// A site's stand-in icon: the first letter on a soft tile, in a colour picked from the site's id
/// so it stays the same everywhere.
struct SiteMonogram: View {
    let name: String
    let id: String
    var size: CGFloat = 22

    private static let tints: [Color] = [
        Palette.series, Palette.lamp, Color(light: 0xD95926, dark: 0xEB6834), Color(light: 0x7C3AED, dark: 0xA78BFA),
        Color(light: 0xC98500, dark: 0xEDA100), Color(light: 0xD55181, dark: 0xE87BA4), Color(light: 0x0E7490, dark: 0x22D3EE),
    ]

    var body: some View {
        let tint = Self.tints[Self.stableIndex(id, count: Self.tints.count)]
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(tint.opacity(0.16))
            .overlay {
                Text(String(name.first(where: \.isLetter) ?? name.first ?? "?").uppercased())
                    .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// A small hash that doesn't change between launches, unlike `hashValue`.
    static func stableIndex(_ text: String, count: Int) -> Int {
        Int(text.unicodeScalars.reduce(UInt32(5381)) { ($0 << 5) &+ $0 &+ $1.value } % UInt32(count))
    }
}
