import Charts
import SwiftUI

/// A titled panel, as each of the dashboard's boxes is: white on the grey page, with a thin border.
struct Card<Content: View>: View {
    var title: String?
    var trailing: AnyView?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if title != nil || trailing != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let title {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(Dash.ink)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 0)
                    trailing
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(RoundedRectangle(cornerRadius: Dash.radius, style: .continuous).fill(Dash.card))
        .overlay(RoundedRectangle(cornerRadius: Dash.radius, style: .continuous).strokeBorder(Dash.line))
        .shadow(color: .black.opacity(0.03), radius: 1, y: 1)
    }
}

/// Rows of labels and counts under small column headings, each with a grey bar behind it in proportion to the
/// largest, as the dashboard's lists are. A row can be tapped.
struct BarList: View {
    struct Row: Identifiable {
        let id: String
        let label: String
        let value: Int
        /// A second column, such as a page's time or a goal's rate.
        var note: String?
        var flag: String?
        /// The row's colour in a share strip above, shown as a small square.
        var color: Color?
        /// Smaller text after the label, such as a goal's revenue.
        var aside: String?
        var action: (@MainActor () -> Void)?
    }

    let rows: [Row]?
    let empty: String
    var columns: (label: String, note: String?, value: String)?

    var body: some View {
        if let rows {
            if rows.isEmpty {
                Text(empty)
                    .font(.subheadline)
                    .foregroundStyle(Dash.faint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                let peak = max(rows.map(\.value).max() ?? 1, 1)
                VStack(spacing: 5) {
                    if let columns {
                        HStack(spacing: 10) {
                            Text(columns.label).frame(maxWidth: .infinity, alignment: .leading)
                            if let note = columns.note { Text(note).frame(minWidth: 44, alignment: .trailing) }
                            Text(columns.value).frame(minWidth: 52, alignment: .trailing)
                        }
                        .font(.caption2.weight(.medium))
                        .tracking(0.8)
                        .textCase(.uppercase)
                        .foregroundStyle(Dash.faint)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 2)
                        .accessibilityHidden(true)
                    }
                    ForEach(rows) { row in
                        Button {
                            row.action?()
                        } label: {
                            line(row, peak: peak)
                        }
                        .buttonStyle(BarRowStyle())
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
            HStack(spacing: 7) {
                if let color = row.color { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9) }
                if let flag = row.flag { Text(flag).font(.footnote) }
                Text(row.label)
                    .foregroundStyle(Dash.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let aside = row.aside {
                    Text(aside).font(.footnote).foregroundStyle(Dash.faint).lineLimit(1)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 31, alignment: .leading)
            .background(alignment: .leading) {
                GeometryReader { geometry in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Dash.bar)
                        .frame(width: max(6, geometry.size.width * CGFloat(row.value) / CGFloat(peak)))
                }
            }
            if let note = row.note {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(Dash.muted)
                    .monospacedDigit()
                    .frame(minWidth: 44, alignment: .trailing)
            }
            Text(NumberText.compact(row.value))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Dash.ink)
                .monospacedDigit()
                .frame(minWidth: 52, alignment: .trailing)
        }
        .padding(.trailing, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// What a box shows when its rows could not be fetched: why, and a button to ask again.
struct RowsFailed: View {
    let failure: RunlightError
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            ErrorText(failure.message)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Try Again", action: retry)
                .buttonStyle(.dash)
        }
        .padding(.vertical, 4)
    }
}

/// A row that darkens a little while pressed.
private struct BarRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(configuration.isPressed ? Dash.barHover.opacity(0.6) : .clear))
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
    /// Pages has a button for Journeys, and Locations one for the map, as on the dashboard.
    var journeys = false
    var map = false
    @State private var tab: BoxTab?
    @State private var showingMap = false
    @State private var showingJourneys = false
    @State private var mapRows: [BreakdownRow]?

    var body: some View {
        let current = tab ?? tabs[0]
        let rows = report.rows(for: current.dimension)
        Card(title: title) {
            HStack(spacing: 8) {
                if tabs.count > 1 {
                    DashTabs(tabs: tabs.map { ($0.title, $0) }, selection: Binding(get: { current }, set: { tab = $0; showingMap = false }))
                }
                if journeys {
                    Button { showingJourneys = true } label: {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").frame(height: 34)
                    }
                    .buttonStyle(.dash)
                    .accessibilityLabel("Journeys")
                }
                if map {
                    Button { showingMap.toggle() } label: {
                        Image(systemName: showingMap ? "list.bullet" : "map").frame(height: 34)
                    }
                    .buttonStyle(.dash)
                    .accessibilityLabel(showingMap ? "Show the list" : "Show the map")
                }
            }
            if showingMap {
                if let mapRows {
                    CountryMap(rows: mapRows) { country in report.addFilter(ReportFilter(dimension: "country", value: country)) }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                }
            } else {
            if BreakdownRows.shared(current.dimension), let rows, !rows.isEmpty {
                ShareStrip(parts: rows.prefix(8).map { .init(id: $0.value, label: DimensionText.label($0.value, dimension: current.dimension), value: Double($0.visitors)) })
            }
            if rows == nil, let failure = report.rowFailures[current.dimension] {
                RowsFailed(failure: failure) { report.want(current.dimension) }
            } else {
                BarList(rows: rows.map { BreakdownRows.rows($0.prefix(8), dimension: current.dimension, report: report) },
                        empty: "Nothing in this range yet",
                        columns: BreakdownRows.columns(current))
            }
            if (rows?.count ?? 0) >= 8 {
                NavigationLink {
                    FullBreakdownList(report: report, title: "\(title): \(current.title)", tab: current)
                } label: {
                    Label("Show more", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.dash)
            }
            }
        }
        .task(id: current.dimension) { report.want(current.dimension) }
        .task(id: showingMap ? report.query : nil) {
            guard showingMap else { return }
            mapRows = try? await report.more("country", page: 1)
        }
        .sheet(isPresented: $showingJourneys) { JourneysSheet(report: report) }
        #if DEBUG
        // `-ShowMap YES` opens the Locations map, and `-OpenSheet journeys` the Journeys sheet, for the Simulator.
        .task {
            if map, UserDefaults.standard.bool(forKey: "ShowMap") { showingMap = true }
            try? await Task.sleep(for: .seconds(4))
            if journeys, UserDefaults.standard.string(forKey: "OpenSheet") == "journeys" { showingJourneys = true }
        }
        #endif
    }
}

/// Turns a dimension's rows into bar rows: the number each shows, its label and flag, and the filter it applies.
@MainActor
enum BreakdownRows {
    /// Dimensions the dashboard draws a share strip for, with a coloured square on each row.
    static func shared(_ dimension: String) -> Bool { dimension == "channel" || dimension == "device" }

    static func columns(_ tab: BoxTab) -> (label: String, note: String?, value: String) {
        let page = tab.dimension == "page" || tab.dimension == "entry" || tab.dimension == "exit"
        let fetched = tab.dimension == "ai_agent" || tab.dimension == "ai_page"
        return (tab.title, page ? "Time" : nil, fetched ? "Fetches" : tab.dimension == "event" ? "Events" : "Visitors")
    }

    static func rows(_ rows: some Sequence<BreakdownRow>, dimension: String, report: SiteReport) -> [BarList.Row] {
        rows.enumerated().map { index, row in self.row(for: row, index: index, dimension: dimension, report: report) }
    }

    private static func row(for row: BreakdownRow, index: Int, dimension: String, report: SiteReport) -> BarList.Row {
        let fetched = dimension == "ai_agent" || dimension == "ai_page"
        let value: Int = fetched ? (row.fetches ?? row.visitors) : dimension == "event" ? (row.events ?? row.visitors) : row.visitors
        var label: String = DimensionText.label(row.value, dimension: dimension)
        if row.claimed == true { label += " (claimed)" }
        let id: String = row.value + (row.claimed == true ? ":claimed" : "")
        let flag: String? = dimension == "country" ? DimensionText.flag(row.value) : nil
        let note: String? = row.timeOnPage.map { NumberText.duration($0) }
        let color: Color? = shared(dimension) && index < 8 ? Dash.series[index] : nil
        var action: (@MainActor () -> Void)?
        if DimensionText.filterable(dimension) {
            // Entry and exit pages are pages, so they filter by page.
            let filter = ReportFilter(dimension: dimension == "entry" || dimension == "exit" ? "page" : dimension, value: row.value)
            action = { report.addFilter(filter) }
        }
        return BarList.Row(id: id, label: label, value: value, note: note, flag: flag, color: color, action: action)
    }
}

/// The whole list for one dimension, a hundred rows at a time.
struct FullBreakdownList: View {
    let report: SiteReport
    let title: String
    let tab: BoxTab
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [BreakdownRow] = []
    @State private var page = 1
    @State private var done = false
    @State private var failure: RunlightError?

    var body: some View {
        ScrollView {
            Card {
                BarList(rows: BreakdownRows.rows(rows, dimension: tab.dimension, report: report).map { row in
                    var tapped = row
                    if let action = row.action { tapped.action = { action(); dismiss() } }
                    return tapped
                }, empty: "Nothing in this range yet", columns: BreakdownRows.columns(tab))
                if let failure { ErrorText(failure.message) }
                if !done {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .task(id: page) { await next() }
                }
            }
            .padding()
        }
        .background(Dash.page)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ExportButton(report: report, dimension: tab.dimension, name: "\(report.key.site) \(tab.title.lowercased())") } }
    }

    private func next() async {
        do throws(RunlightError) {
            let found = try await report.more(tab.dimension, page: page)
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
                            .foregroundStyle(Dash.faint.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                            .interpolationMethod(.monotone)
                    }
                    ForEach(points) { point in
                        AreaMark(x: .value("Time", point.date), y: .value(metric.title, point.value), series: .value("Series", "Now"))
                            .foregroundStyle(LinearGradient(colors: [Dash.s1.opacity(0.25), Dash.s1.opacity(0)], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Time", point.date), y: .value(metric.title, point.value), series: .value("Series", "Now"))
                            .foregroundStyle(Dash.s1)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                            .interpolationMethod(.monotone)
                    }
                }
                .chartXScale(domain: (series.points.first?.start ?? now)...(series.points.last?.start ?? now))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(Dash.line)
                        AxisValueLabel { if let number = value.as(Double.self) { Text(metric.text(number)).foregroundStyle(Dash.faint) } }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel().foregroundStyle(Dash.faint)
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
