import Charts
import SwiftUI
import WidgetKit

/// "Updated 4 min ago": every widget says when its numbers are from.
struct UpdatedText: View {
    let at: Date?

    var body: some View {
        if let at {
            (Text("Updated ") + Text(at, style: .relative) + Text(" ago"))
                .font(.system(size: 10))
                .foregroundStyle(Dash.faint)
                .lineLimit(1)
        } else {
            Text("Not updated yet").font(.system(size: 10)).foregroundStyle(Dash.faint)
        }
    }
}

private struct Icon: View {
    let numbers: SiteNumbers
    let size: CGFloat

    var body: some View {
        Group {
            if let data = numbers.icon, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFill()
            } else {
                Text(numbers.site.name.prefix(1).uppercased())
                    .font(.system(size: size * 0.55, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Dash.s1)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

private struct Line: View {
    let numbers: SiteNumbers

    var body: some View {
        Chart(Array(numbers.sparkline.enumerated()), id: \.offset) { index, value in
            AreaMark(x: .value("Hour", index), y: .value("Visitors", value))
                .foregroundStyle(LinearGradient(colors: [Dash.s1.opacity(0.25), Dash.s1.opacity(0)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Hour", index), y: .value("Visitors", value))
                .foregroundStyle(Dash.s1)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
                .interpolationMethod(.monotone)
        }
        .chartXScale(domain: 0...max(numbers.slots - 1, 1))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
    }
}

private struct NothingYet: View {
    var body: some View {
        VStack(spacing: 6) {
            RunlightMark().frame(width: 26, height: 26)
            Text("Open Runlight and connect an install.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(Dash.muted)
        }
    }
}

struct SiteWidgetView: View {
    let entry: SitesEntry
    /// The size to draw at in the app's debug preview; a widget reads its own.
    var preview: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily
    private var family: WidgetFamily { preview ?? environmentFamily }

    var body: some View {
        if let numbers = entry.sites.first {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Icon(numbers: numbers, size: 18)
                    Text(numbers.site.name).font(.caption.weight(.semibold)).foregroundStyle(Dash.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    if let live = numbers.live, live > 0 {
                        HStack(spacing: 3) {
                            Circle().fill(Palette.lamp).frame(width: 6, height: 6)
                            Text("\(live)").font(.caption2.weight(.semibold)).foregroundStyle(Palette.up)
                        }
                        .accessibilityLabel("\(live) here now")
                    }
                }
                Spacer(minLength: 0)
                Text(numbers.visitors.map { NumberText.compact($0) } ?? "…")
                    .font(.system(size: family == .systemSmall ? 34 : 38, weight: .bold, design: .rounded))
                    .foregroundStyle(Dash.ink)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .accessibilityLabel("\(numbers.visitors ?? 0) visitors today")
                HStack(spacing: 4) {
                    Text("visitors today").font(.caption2).foregroundStyle(Dash.muted)
                    ChangeText(change: numbers.change).font(.caption2.weight(.semibold))
                }
                if family == .systemMedium, !numbers.sparkline.isEmpty {
                    Line(numbers: numbers).frame(height: 34)
                }
                UpdatedText(at: numbers.at)
            }
            .widgetURL(URL(string: "runlight-analytics://site/\(numbers.site.connection.uuidString)/\(numbers.site.site.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? numbers.site.site)"))
        } else {
            NothingYet()
        }
    }
}

struct SitesWidgetView: View {
    let entry: SitesEntry

    var body: some View {
        if entry.sites.isEmpty {
            NothingYet()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    RunlightMark().frame(width: 14, height: 14)
                    Text("Today").font(.caption.weight(.semibold)).foregroundStyle(Dash.muted)
                    Spacer()
                    UpdatedText(at: entry.sites.compactMap(\.at).min())
                }
                ForEach(entry.sites, id: \.site.id) { numbers in
                    Link(destination: URL(string: "runlight-analytics://site/\(numbers.site.connection.uuidString)/\(numbers.site.site.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? numbers.site.site)")!) {
                        HStack(spacing: 8) {
                            Icon(numbers: numbers, size: 22)
                            Text(numbers.site.name).font(.subheadline.weight(.medium)).foregroundStyle(Dash.ink).lineLimit(1)
                            Spacer(minLength: 4)
                            ChangeText(change: numbers.change).font(.caption2.weight(.semibold))
                            Text(numbers.visitors.map { NumberText.compact($0) } ?? "…")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Dash.ink)
                                .monospacedDigit()
                                .frame(minWidth: 40, alignment: .trailing)
                        }
                    }
                    .accessibilityLabel("\(numbers.site.name), \(numbers.visitors ?? 0) visitors today")
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct LockScreenView: View {
    let entry: SitesEntry
    /// The size to draw at in the app's debug preview; a widget reads its own.
    var preview: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily
    private var family: WidgetFamily { preview ?? environmentFamily }

    var body: some View {
        let numbers = entry.sites.first
        let count = numbers?.visitors.map { NumberText.compact($0) } ?? "…"
        switch family {
        case .accessoryCircular:
            VStack(spacing: 0) {
                Text(count).font(.system(.title3, design: .rounded).weight(.bold)).minimumScaleFactor(0.5).lineLimit(1)
                Text("today").font(.system(size: 9))
            }
            .widgetAccentable()
            .accessibilityLabel("\(numbers?.visitors ?? 0) visitors today on \(numbers?.site.name ?? "your site")")
        case .accessoryInline:
            Text("\(count) visitors on \(numbers?.site.name ?? "Runlight")")
        default:
            VStack(alignment: .leading, spacing: 1) {
                Text(numbers?.site.name ?? "Runlight").font(.headline).lineLimit(1).widgetAccentable()
                Text("\(count) visitors today").font(.body).monospacedDigit()
                if let numbers {
                    (Text(numbers.at ?? .now, style: .relative) + Text(" ago")).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}
