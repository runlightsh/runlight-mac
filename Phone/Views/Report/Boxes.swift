import Charts
import SwiftUI

/// A titled panel, as each of the dashboard's boxes is.
struct Card<Content: View>: View {
    var title: String?
    var trailing: AnyView?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || trailing != nil {
                HStack(spacing: 8) {
                    if let title { Text(title).font(.headline) }
                    Spacer(minLength: 0)
                    trailing
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }
}

/// Labels with a count each and a bar behind each in proportion to the largest. A row can be tapped.
struct BarList: View {
    struct Row: Identifiable {
        let id: String
        let label: String
        let value: Int
        var note: String?
        var flag: String?
        var action: (@MainActor () -> Void)?
    }

    let rows: [Row]?
    let empty: String

    var body: some View {
        if let rows {
            if rows.isEmpty {
                Text(empty)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                let peak = max(rows.map(\.value).max() ?? 1, 1)
                VStack(spacing: 6) {
                    ForEach(rows) { row in
                        Button {
                            row.action?()
                        } label: {
                            line(row, peak: peak)
                        }
                        .buttonStyle(.plain)
                        .disabled(row.action == nil)
                    }
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
        }
    }

    private func line(_ row: Row, peak: Int) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                if let flag = row.flag { Text(flag) }
                Text(row.label)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.subheadline)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                GeometryReader { geometry in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Palette.series.opacity(0.14))
                        .frame(width: max(4, geometry.size.width * CGFloat(row.value) / CGFloat(peak)))
                }
            }
            if let note = row.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Text(NumberText.compact(row.value))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .frame(minWidth: 40, alignment: .trailing)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One of the dashboard's tabs: what it is called and the dimension its rows come from.
struct BoxTab: Hashable {
    let title: String
    let dimension: String
    init(_ title: String, _ dimension: String) {
        self.title = title
        self.dimension = dimension
    }
}

/// A box of rows with tabs, such as Pages with its top, entry, and exit pages. Tapping a row filters the screen by
/// it, and Show more opens the whole list.
struct BreakdownBox: View {
    let report: SiteReport
    let title: String
    let tabs: [BoxTab]
    @State private var tab: BoxTab?

    var body: some View {
        let current = tab ?? tabs[0]
        Card(title: title) {
            if tabs.count > 1 {
                Picker(title, selection: Binding(get: { current }, set: { tab = $0 })) {
                    ForEach(tabs, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            BarList(rows: report.rows(for: current.dimension).map { BreakdownRows.rows($0.prefix(8), dimension: current.dimension, report: report) },
                    empty: "Nothing in this range yet")
            if (report.rows(for: current.dimension)?.count ?? 0) >= 8 {
                NavigationLink {
                    FullBreakdownList(report: report, title: "\(title): \(current.title)", dimension: current.dimension)
                } label: {
                    Label("Show more", systemImage: "list.bullet")
                        .font(.subheadline.weight(.medium))
                }
            }
        }
        .task(id: current.dimension) { await report.want(current.dimension) }
    }
}

/// Turns a dimension's rows into bar rows: the number each shows, its label and flag, and the filter it applies.
@MainActor
enum BreakdownRows {
    static func rows(_ rows: some Sequence<BreakdownRow>, dimension: String, report: SiteReport) -> [BarList.Row] {
        rows.map { row(for: $0, dimension: dimension, report: report) }
    }

    private static func row(for row: BreakdownRow, dimension: String, report: SiteReport) -> BarList.Row {
        let fetched = dimension == "ai_agent" || dimension == "ai_page"
        let value: Int = fetched ? (row.fetches ?? row.visitors) : dimension == "event" ? (row.events ?? row.visitors) : row.visitors
        var label: String = DimensionText.label(row.value, dimension: dimension)
        if row.claimed == true { label += " (claimed)" }
        let id: String = row.value + (row.claimed == true ? ":claimed" : "")
        let flag: String? = dimension == "country" ? DimensionText.flag(row.value) : nil
        var action: (@MainActor () -> Void)?
        if DimensionText.filterable(dimension) {
            // Entry and exit pages are pages, so they filter by page.
            let filter = ReportFilter(dimension: dimension == "entry" || dimension == "exit" ? "page" : dimension, value: row.value)
            action = { report.addFilter(filter) }
        }
        return BarList.Row(id: id, label: label, value: value, note: nil, flag: flag, action: action)
    }
}

/// The whole list for one dimension, a hundred rows at a time.
struct FullBreakdownList: View {
    let report: SiteReport
    let title: String
    let dimension: String
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [BreakdownRow] = []
    @State private var page = 1
    @State private var done = false
    @State private var failure: RunlightError?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                BarList(rows: BreakdownRows.rows(rows, dimension: dimension, report: report).map { row in
                    var tapped = row
                    if let action = row.action { tapped.action = { action(); dismiss() } }
                    return tapped
                }, empty: "Nothing in this range yet")
                if let failure { ErrorText(failure.message) }
                if !done {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .task(id: page) { await next() }
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func next() async {
        do throws(RunlightError) {
            let found = try await report.more(dimension, page: page)
            rows += found
            if found.count < 100 { done = true } else { page += 1 }
        } catch {
            failure = error
            done = true
        }
    }
}

/// What the dashboard calls dimensions and their values.
enum DimensionText {
    static func title(_ dimension: String) -> String {
        switch dimension {
        case "page": "Page"
        case "entry": "Entry page"
        case "exit": "Exit page"
        case "channel": "Channel"
        case "source": "Source"
        case "referrer": "Referrer"
        case "country": "Country"
        case "region": "Region"
        case "city": "City"
        case "device": "Device"
        case "browser": "Browser"
        case "os": "OS"
        case "screen": "Screen"
        case "language": "Language"
        case "event": "Event"
        case "utm_source": "UTM source"
        case "utm_medium": "UTM medium"
        case "utm_campaign": "UTM campaign"
        case "utm_content": "UTM content"
        case "utm_term": "UTM term"
        case "hostname": "Hostname"
        default: dimension
        }
    }

    static func label(_ value: String, dimension: String) -> String {
        if value.isEmpty { return dimension == "source" || dimension == "referrer" || dimension == "channel" ? "Direct" : "(none)" }
        switch dimension {
        case "country": return Locale.current.localizedString(forRegionCode: value) ?? value
        case "device": return value.prefix(1).uppercased() + value.dropFirst()
        case "language": return Locale.current.localizedString(forIdentifier: value) ?? value
        default: return value
        }
    }

    /// The flag for a two-letter country code, made of the regional indicator letters.
    static func flag(_ code: String) -> String? {
        guard code.count == 2 else { return nil }
        let scalars = code.uppercased().unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }
        return scalars.count == 2 ? String(String.UnicodeScalarView(scalars)) : nil
    }

    /// AI agents are counted from server logs, so their rows cannot filter visits.
    static func filterable(_ dimension: String) -> Bool { dimension != "ai_agent" && dimension != "ai_page" }
}

/// The picked number over the range, against the comparison as a faint dashed line lined up by position.
struct MetricChart: View {
    let report: SiteReport

    private struct Point: Identifiable {
        let date: Date
        let value: Double
        let before: Bool
        var id: String { "\(before)-\(date.timeIntervalSince1970)" }
    }

    var body: some View {
        let metric = report.metric
        VStack(alignment: .leading, spacing: 10) {
            Text(metric.title).font(.headline)
            if let series = report.series {
                let now = Date()
                let points = series.points.filter { $0.start <= now }.compactMap { p in metric.value(p).map { Point(date: p.start, value: $0, before: false) } }
                let previous = (series.previous ?? []).enumerated().compactMap { index, p -> Point? in
                    guard index < series.points.count, let value = metric.value(p) else { return nil }
                    return Point(date: series.points[index].start, value: value, before: true)
                }
                Chart {
                    ForEach(previous) { point in
                        LineMark(x: .value("Time", point.date), y: .value(metric.title, point.value), series: .value("Series", "Before"))
                            .foregroundStyle(Color.primary.opacity(0.28))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                            .interpolationMethod(.monotone)
                    }
                    ForEach(points) { point in
                        AreaMark(x: .value("Time", point.date), y: .value(metric.title, point.value), series: .value("Series", "Now"))
                            .foregroundStyle(LinearGradient(colors: [Palette.series.opacity(0.25), Palette.series.opacity(0)], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Time", point.date), y: .value(metric.title, point.value), series: .value("Series", "Now"))
                            .foregroundStyle(Palette.series)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                            .interpolationMethod(.monotone)
                    }
                }
                .chartXScale(domain: (series.points.first?.start ?? now)...(series.points.last?.start ?? now))
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisValueLabel { if let number = value.as(Double.self) { Text(metric.text(number)) } }
                    }
                }
                .frame(height: 190)
                .accessibilityLabel("\(metric.title) over \(report.query.title)")
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 190)
            }
        }
    }
}
