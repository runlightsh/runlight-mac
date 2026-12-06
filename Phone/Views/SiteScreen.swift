import Charts
import SafariServices
import SwiftUI

/// One site: its numbers for the period, the period as a chart against the one before, who's on now,
/// its top pages and sources, its goals, and the full dashboard.
struct SiteScreen: View {
    let key: SiteKey

    @Environment(PhoneModel.self) private var model
    @State private var showingDashboard = false

    var body: some View {
        @Bindable var model = model
        if let site = model.site(key) {
            let snapshot = model.snapshot(key)
            let detail = model.details[key]
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header(site, detail: detail)
                    Picker("Period", selection: $model.period) {
                        ForEach(Period.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    StatGrid(stats: snapshot?.stats?.stats, change: model.summary(key).change, period: model.period)
                    if let series = snapshot?.series {
                        Card(title: "Visitors") { VisitorsChart(series: series, period: model.period, now: model.now()) }
                    }
                    Card(title: "Now", live: detail?.liveVisitors(at: model.now())) {
                        BarList(rows: detail?.realtime.map { $0.pages.prefix(5).map { BarList.Row(label: $0.value, value: $0.visitors) } }, empty: "No one is on the site right now")
                    }
                    let breakdowns = detail?.breakdowns[model.period]
                    Card(title: "Top pages") {
                        BarList(rows: breakdowns.map { $0.pages.map { BarList.Row(label: $0.value, value: $0.visitors) } }, empty: "No pages viewed yet")
                    }
                    Card(title: "Top sources") {
                        BarList(rows: breakdowns.map { $0.sources.map { BarList.Row(label: $0.value.isEmpty ? "Direct" : $0.value, value: $0.visitors) } }, empty: "No visits yet")
                    }
                    if let goals = snapshot?.goals, !goals.goals.isEmpty {
                        Card(title: "Goals") {
                            BarList(rows: goals.goals.sorted { $0.numbers.conversions > $1.numbers.conversions }.map {
                                BarList.Row(label: $0.goal.name, value: $0.numbers.conversions, note: NumberText.share($0.numbers.rate))
                            }, empty: "")
                        }
                    }
                    Button {
                        showingDashboard = true
                    } label: {
                        Label("Open Dashboard", systemImage: "safari")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(model.dashboardURL(key) == nil)
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(site.name)
            .navigationBarTitleDisplayMode(.inline)
            .refreshable {
                await model.refreshNumbers()
                await model.refreshDetail(key)
            }
            .task(id: model.period) {
                await model.refreshDetail(key)
                if model.snapshot(key) == nil { await model.refreshNumbers() }
                // Who's on now, every 15 seconds while the site is open.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(15))
                    await model.refreshLive(key)
                }
            }
            .sheet(isPresented: $showingDashboard) {
                if let url = model.dashboardURL(key) { SafariView(url: url).ignoresSafeArea() }
            }
        } else {
            ContentUnavailableView("This site is no longer on its install", systemImage: "questionmark.circle")
        }
    }

    private func header(_ site: Site, detail: SiteDetail?) -> some View {
        HStack(spacing: 14) {
            SiteIconView(key: key, site: site, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(site.name)
                    .font(.title2.weight(.bold))
                    .lineLimit(1)
                if let host = site.hostnames.first {
                    Text(host)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Visitors, visits, pageviews, bounce rate, and the average visit.
private struct StatGrid: View {
    let stats: Stats?
    let change: Double?
    let period: Period

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            cell("Visitors", stats.map { NumberText.compact($0.visitors) }, change: change)
            cell("Visits", stats.map { NumberText.compact($0.visits) })
            cell("Pageviews", stats.map { NumberText.compact($0.pageviews) })
            cell("Bounce rate", stats.map { NumberText.share($0.bounceRate) })
            cell("Avg. visit", stats.map { NumberText.duration($0.visitDuration) })
        }
        .animation(.default, value: stats)
    }

    private func cell(_ title: String, _ value: String?, change: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value ?? "…")
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            ChangeText(change: change)
                .font(.caption.weight(.medium))
        }
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(value ?? "loading")")
        .accessibilityValue(NumberText.spokenChange(change, period: period))
    }
}

/// The period's visitors as a line, over a faint line of the period before, lined up by position.
private struct VisitorsChart: View {
    let series: SeriesResponse
    let period: Period
    let now: Date

    private struct Point: Identifiable {
        let date: Date
        let visitors: Int
        let previous: Bool
        var id: String { "\(previous)-\(date.timeIntervalSince1970)" }
    }

    var body: some View {
        let points = series.points.filter { $0.start <= now }.map { Point(date: $0.start, visitors: $0.visitors, previous: false) }
        let previous = (series.previous ?? []).enumerated().compactMap { index, point in
            index < series.points.count ? Point(date: series.points[index].start, visitors: point.visitors, previous: true) : nil
        }
        Chart {
            ForEach(previous) { point in
                LineMark(x: .value("Time", point.date), y: .value("Visitors", point.visitors), series: .value("Series", "Before"))
                    .foregroundStyle(Color.primary.opacity(0.28))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    .interpolationMethod(.monotone)
            }
            ForEach(points) { point in
                AreaMark(x: .value("Time", point.date), y: .value("Visitors", point.visitors), series: .value("Series", "Now"))
                    .foregroundStyle(LinearGradient(colors: [Palette.series.opacity(0.25), Palette.series.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", point.date), y: .value("Visitors", point.visitors), series: .value("Series", "Now"))
                    .foregroundStyle(Palette.series)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
        }
        .chartXScale(domain: (series.points.first?.start ?? now)...(series.points.last?.start ?? now))
        .chartXAxis {
            if period == .today {
                AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour())
                }
            } else {
                AxisMarks(values: .stride(by: .day, count: period == .sevenDays ? 1 : 7)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                }
            }
        }
        .frame(height: 180)
        .accessibilityLabel("Visitors over \(period == .today ? "today" : "the last \(period.title)")")
    }
}

/// A titled panel on the site screen.
private struct Card<Content: View>: View {
    let title: String
    var live: Int?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.headline)
                if let live {
                    Circle().fill(live > 0 ? Palette.lamp : Color.secondary).frame(width: 7, height: 7)
                    Text(live == 1 ? "1 here now" : "\(live.formatted(.number)) here now")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(live > 0 ? AnyShapeStyle(Palette.up) : AnyShapeStyle(.secondary))
                        .contentTransition(.numericText())
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }
}

/// Labels with a count each and a bar behind each in proportion to the largest.
struct BarList: View {
    struct Row: Identifiable {
        let label: String
        let value: Int
        var note: String?
        var id: String { label }
    }

    let rows: [Row]?
    let empty: String

    var body: some View {
        if let rows {
            if rows.isEmpty {
                Text(empty)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                let peak = max(rows.map(\.value).max() ?? 1, 1)
                VStack(spacing: 6) {
                    ForEach(rows) { row in
                        HStack(spacing: 10) {
                            Text(row.label)
                                .font(.subheadline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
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
                            Text(row.value.formatted(.number))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .frame(minWidth: 36, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
        }
    }
}

/// Safari inside the app, for the install's own dashboard and its sign-in.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(Palette.lamp)
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
