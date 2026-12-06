import CoreGraphics
import SwiftUI

/// How an icon reads against a background: a dark or light mark on a clear background, or an icon
/// that brings its own.
enum IconTone: Equatable, Sendable {
    case darkMark, lightMark, opaque

    func backing(in scheme: ColorScheme) -> Color? {
        switch (self, scheme) {
        case (.darkMark, .dark): Color.white.opacity(0.92)
        case (.lightMark, .light): Color(light: 0x27272A, dark: 0x27272A)
        default: nil
        }
    }

    /// Looks at the icon small: how much of it is clear, and how bright what isn't clear is.
    static func of(_ image: CGImage) -> IconTone {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .opaque }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        var clear = 0
        var weight = 0.0
        var light = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[index + 3]) / 255
            if alpha < 0.1 { clear += 1; continue }
            // Premultiplied, so divide the alpha back out before weighing the colour.
            let r = Double(pixels[index]) / 255 / alpha, g = Double(pixels[index + 1]) / 255 / alpha, b = Double(pixels[index + 2]) / 255 / alpha
            light += (0.2126 * r + 0.7152 * g + 0.0722 * b) * alpha
            weight += alpha
        }
        // An icon with a background of its own fills nearly all of its square.
        guard Double(clear) / Double(side * side) > 0.15, weight > 0 else { return .opaque }
        let luminance = light / weight
        if luminance < 0.3 { return .darkMark }
        if luminance > 0.75 { return .lightMark }
        return .opaque
    }
}
