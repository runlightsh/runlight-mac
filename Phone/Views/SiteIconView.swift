import SwiftUI
import UIKit

/// A site's own icon from Runlight, or its letter tile when it has none. An icon that is a dark mark
/// on a clear background sits on a soft light tile in dark mode, and a light mark on a dark tile in
/// light mode, so it never vanishes into the background.
struct SiteIconView: View {
    let key: SiteKey
    let site: Site
    var size: CGFloat = 32

    @Environment(PhoneModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let entry = model.icons[key], !entry.data.isEmpty, let icon = DecodedIcons.icon(entry, key: key) {
            let backing = icon.tone.backing(in: colorScheme)
            Image(uiImage: icon.image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .padding(backing == nil ? 0 : size * 0.12)
                .frame(width: size, height: size)
                .background {
                    if let backing {
                        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(backing)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                .accessibilityHidden(true)
        } else {
            SiteMonogram(name: site.name, id: site.id, size: size)
        }
    }
}

/// Decoded icons and their tone, kept so each is worked out once rather than on every redraw.
@MainActor
enum DecodedIcons {
    struct Icon {
        let image: UIImage
        let tone: IconTone
    }

    private static var cache: [String: Icon] = [:]

    static func icon(_ entry: IconEntry, key: SiteKey) -> Icon? {
        let name = "\(key.connection)/\(key.site)/\(entry.checkedAt.timeIntervalSince1970)"
        if let icon = cache[name] { return icon }
        guard let image = UIImage(data: entry.data), image.size.width > 0 else { return nil }
        let icon = Icon(image: image, tone: image.cgImage.map(IconTone.of) ?? .opaque)
        cache[name] = icon
        return icon
    }
}
