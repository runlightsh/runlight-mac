import SwiftUI

/// A site's own icon from Runlight, or its letter tile when it has none. An icon that is a dark mark
/// on a clear background sits on a soft light tile in dark mode, and a light mark on a dark tile in
/// light mode, so it never vanishes into the background.
struct SiteIcon: View {
    let key: SiteKey
    let site: Site
    var size: CGFloat = 20

    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let entry = model.icons[key], !entry.data.isEmpty, let icon = IconImages.icon(entry, key: key) {
            let backing = icon.tone.backing(in: colorScheme)
            Image(nsImage: icon.image)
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
                .transition(.opacity)
        } else {
            SiteMonogram(name: site.name, id: site.id, size: size)
        }
    }
}

/// Decoded icons and their tone, kept so each is worked out once rather than on every redraw.
@MainActor
enum IconImages {
    struct Icon {
        let image: NSImage
        let tone: IconTone
    }

    private static var cache: [String: Icon] = [:]

    static func icon(_ entry: IconEntry, key: SiteKey) -> Icon? {
        let name = "\(key.connection)/\(key.site)/\(entry.checkedAt.timeIntervalSince1970)"
        if let icon = cache[name] { return icon }
        guard let image = NSImage(data: entry.data), image.isValid, image.size.width > 0 else { return nil }
        let tone = image.cgImage(forProposedRect: nil, context: nil, hints: nil).map(IconTone.of) ?? .opaque
        let icon = Icon(image: image, tone: tone)
        cache[name] = icon
        return icon
    }
}

/// Today, 7 days, or 30 days: a track with a raised pill that slides to the choice.
struct PeriodPicker: View {
    @Binding var selection: Period
    @Namespace private var pill
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(Period.allCases.enumerated()), id: \.element) { index, period in
                Button {
                    withAnimation(Theme.Motion.push) { selection = period }
                } label: {
                    Hovering { hovering in
                        Text(period.shortTitle)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(selection == period ? AnyShapeStyle(.primary) : AnyShapeStyle(hovering ? .primary : .secondary))
                            .padding(.horizontal, 9)
                            .frame(height: 22)
                            .background {
                                if selection == period {
                                    Capsule(style: .continuous)
                                        .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.white)
                                        .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.12), radius: 1.5, y: 0.5)
                                        .matchedGeometryEffect(id: "pill", in: pill)
                                }
                            }
                    }
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                .accessibilityLabel(period.title)
                .accessibilityAddTraits(selection == period ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(Capsule(style: .continuous).fill(.primary.opacity(0.07)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Period")
    }
}
