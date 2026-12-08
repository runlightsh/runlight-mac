import Charts
import SwiftUI

/// Who is on the site now, in brief, with a button to the live view.
struct LiveBox: View {
    let report: SiteReport
    let openLive: () -> Void
    @State private var tab = "pages"

    var body: some View {
        let live = report.realtime
        Card(title: "Live", trailing: AnyView(Button(action: openLive) { LivePill(count: live?.visitors) }.buttonStyle(.plain))) {
            DashTabs(tabs: [("Pages", "pages"), ("Sources", "sources"), ("Cities", "cities"), ("Devices", "devices")], selection: $tab)
            BarList(rows: live.map { LiveRows.rows($0, tab: tab, limit: 6) }, empty: "No one is on the site right now",
                    columns: (LiveRows.title(tab), nil, "Visitors"))
            Button(action: openLive) {
                Label("Open live view", systemImage: "dot.radiowaves.left.and.right")
            }
            .buttonStyle(.dash)
        }
    }
}

enum LiveRows {
    static func title(_ tab: String) -> String {
        switch tab {
        case "sources": "Source"
        case "cities": "City"
        case "devices": "Device"
        default: "Page"
        }
    }

    static func rows(_ live: Realtime, tab: String, limit: Int) -> [BarList.Row] {
        switch tab {
        case "sources":
            return live.sources.prefix(limit).map { BarList.Row(id: $0.value, label: DimensionText.label($0.value, dimension: "source"), value: $0.visitors) }
        case "cities":
            return (live.cities ?? []).prefix(limit).map {
                BarList.Row(id: "\($0.country)/\($0.region ?? "")/\($0.city)",
                            label: $0.city.isEmpty ? (Locale.current.localizedString(forRegionCode: $0.country) ?? $0.country) : $0.city,
                            value: $0.visitors, flag: DimensionText.flag($0.country))
            }
        case "devices":
            return (live.devices ?? []).enumerated().map { index, row in
                BarList.Row(id: row.value, label: DimensionText.label(row.value, dimension: "device"), value: row.visitors, color: Dash.series[index % 8])
            }
        default:
            return live.pages.prefix(limit).map { BarList.Row(id: $0.value, label: $0.value, value: $0.visitors) }
        }
    }
}

/// The live view: how many are here, pageviews in each of the last thirty minutes, where they are and what they
/// read, and what each of them did last. It refreshes every ten seconds while open.
struct LiveSheet: View {
    let report: SiteReport
    @Environment(\.dismiss) private var dismiss
    @State private var tab = "pages"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let live = report.realtime {
                        Card {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(live.visitors > 0 ? Palette.lamp : Dash.faint).frame(width: 10, height: 10)
                                Text(live.visitors.formatted(.number))
                                    .font(.system(size: 44, weight: .bold))
                                    .monospacedDigit()
                                    .contentTransition(.numericText())
                                Text(live.visitors == 1 ? "person here now" : "people here now")
                                    .font(.title3)
                                    .foregroundStyle(Dash.muted)
                            }
                            LiveMap(live: live)
                            if let minutes = live.minutes, !minutes.isEmpty {
                                Text("Pageviews, last 30 minutes")
                                    .font(.caption2.weight(.medium))
                                    .tracking(0.8)
                                    .textCase(.uppercase)
                                    .foregroundStyle(Dash.faint)
                                Chart(Array(minutes.enumerated()), id: \.offset) { index, count in
                                    BarMark(x: .value("Minute", index), y: .value("Pageviews", count))
                                        .foregroundStyle(Dash.s1)
                                        .clipShape(RoundedRectangle(cornerRadius: 2))
                                }
                                .chartXAxis(.hidden)
                                .chartYAxis {
                                    AxisMarks(position: .leading, values: .automatic(desiredCount: 2)) { _ in
                                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(Dash.line)
                                        AxisValueLabel().foregroundStyle(Dash.faint)
                                    }
                                }
                                .frame(height: 90)
                                .accessibilityLabel("Pageviews in each of the last 30 minutes")
                            }
                        }
                        Card {
                            DashTabs(tabs: [("Pages", "pages"), ("Sources", "sources"), ("Cities", "cities"), ("Devices", "devices")], selection: $tab)
                            BarList(rows: LiveRows.rows(live, tab: tab, limit: 50), empty: "No one is on the site right now",
                                    columns: (LiveRows.title(tab), nil, "Visitors"))
                        }
                        if let recent = live.recent, !recent.isEmpty {
                            Card(title: "Just now") {
                                VStack(spacing: 0) {
                                    ForEach(Array(recent.enumerated()), id: \.offset) { index, item in
                                        RecentRow(item: item)
                                        if index < recent.count - 1 { Divider().overlay(Dash.line) }
                                    }
                                }
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    }
                }
                .padding()
            }
            .background(Dash.page)
            .navigationTitle("Live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                while !Task.isCancelled {
                    await report.refreshLive()
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        }
    }
}

/// One thing a visitor did: the page they opened or the event they sent, from where, and how long ago.
private struct RecentRow: View {
    let item: RecentActivity

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.kind == "event" ? "bolt.fill" : "doc.text")
                .font(.footnote)
                .foregroundStyle(item.kind == "event" ? Dash.series[3] : Dash.s1)
                .frame(width: 18)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.kind == "event" ? (item.name ?? "Event") : item.path)
                    .font(.subheadline)
                    .foregroundStyle(Dash.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(details)
                    .font(.caption)
                    .foregroundStyle(Dash.faint)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(item.ts, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                .font(.caption)
                .foregroundStyle(Dash.faint)
                .monospacedDigit()
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        var parts: [String] = []
        if let country = item.country, !country.isEmpty {
            let place = [item.city, Locale.current.localizedString(forRegionCode: country)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
            parts.append("\(DimensionText.flag(country) ?? "") \(place)".trimmingCharacters(in: .whitespaces))
        }
        if let source = item.source { parts.append(source.isEmpty ? "Direct" : source) }
        if let device = item.device, !device.isEmpty { parts.append(DimensionText.label(device, dimension: "device")) }
        if item.kind == "event" { parts.append(item.path) }
        return parts.joined(separator: " · ")
    }
}

/// Visits by weekday and hour, darker where there are more, as the dashboard's When people visit box.
struct RhythmBox: View {
    let report: SiteReport

    var body: some View {
        Card(title: "When people visit") {
            if let grid = report.rhythm?.grid, grid.count == 7 {
                let peak = max(grid.flatMap { $0 }.max() ?? 1, 1)
                let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(0..<7, id: \.self) { day in
                        HStack(spacing: 2.5) {
                            Text(days[day])
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(Dash.muted)
                                .frame(width: 30, alignment: .leading)
                            ForEach(0..<24, id: \.self) { hour in
                                let count = hour < grid[day].count ? grid[day][hour] : 0
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(Self.colour(count, peak: peak))
                                    .aspectRatio(1, contentMode: .fit)
                                    .accessibilityLabel("\(days[day]) \(hour):00, \(count) visits")
                            }
                        }
                    }
                    HStack(spacing: 0) {
                        ForEach(["12 AM", "6 AM", "12 PM", "6 PM"], id: \.self) { label in
                            Text(label).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(Dash.faint)
                    .padding(.leading, 32.5)
                    HStack(spacing: 4) {
                        Spacer()
                        Text("Fewer")
                        ForEach(0..<6, id: \.self) { step in
                            RoundedRectangle(cornerRadius: 2).fill(Dash.steps[step]).frame(width: 11, height: 11)
                        }
                        Text("More")
                    }
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(Dash.faint)
                    .padding(.top, 6)
                    .accessibilityHidden(true)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    private static func colour(_ count: Int, peak: Int) -> Color {
        guard count > 0 else { return Dash.bar }
        let step = min(5, Int((Double(count) / Double(peak) * 6).rounded(.up)) - 1)
        return Dash.steps[max(0, step)]
    }
}

/// Events by how often they were sent. Tapping one shows its properties.
struct EventsBox: View {
    let report: SiteReport
    @State private var opened: EventName?

    var body: some View {
        Card(title: "Events") {
            if report.rows(for: "event") == nil, let failure = report.rowFailures["event"] {
                RowsFailed(failure: failure) { report.want("event") }
            } else {
                BarList(rows: report.rows(for: "event").map { rows in
                    rows.prefix(8).map { row in
                        BarList.Row(id: row.value, label: row.value, value: row.events ?? row.visitors, note: nil, action: { opened = EventName(name: row.value) })
                    }
                }, empty: "No events in this range", columns: ("Event", nil, "Events"))
            }
        }
        .task { report.want("event") }
        .sheet(item: $opened) { event in EventPropsSheet(report: report, event: event.name) }
    }

    struct EventName: Identifiable {
        let name: String
        var id: String { name }
    }
}

/// One event's properties: their names, and the values of the one picked.
private struct EventPropsSheet: View {
    let report: SiteReport
    let event: String
    @Environment(\.dismiss) private var dismiss
    @State private var props: EventPropsResponse?
    @State private var key: String?
    @State private var failure: RunlightError?

    var body: some View {
        NavigationStack {
            ScrollView {
                Card {
                    if let props {
                        if props.keys.isEmpty {
                            Text("This event is sent with no properties.").foregroundStyle(Dash.muted)
                        } else {
                            DashTabs(tabs: props.keys.map { ($0.key, $0.key) }, selection: Binding(get: { key ?? props.key ?? props.keys[0].key }, set: { key = $0 }))
                            BarList(rows: props.rows.map { BarList.Row(id: $0.value, label: $0.value.isEmpty ? "(none)" : $0.value, value: $0.events) },
                                    empty: "No values", columns: (key ?? props.key ?? "Value", nil, "Events"))
                        }
                    } else if let failure {
                        ErrorText(failure.message)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    Button {
                        report.addFilter(ReportFilter(dimension: "event", value: event))
                        dismiss()
                    } label: {
                        Label("Show only visits with this event", systemImage: "line.3.horizontal.decrease")
                    }
                    .buttonStyle(.dash)
                }
                .padding()
            }
            .background(Dash.page)
            .navigationTitle(event)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: key) {
                do throws(RunlightError) {
                    props = try await report.eventProps(event, key: key)
                } catch {
                    failure = error
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A plus button for a box's header, shown only when the connection may make changes.
struct AddButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.subheadline.weight(.semibold))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.dash)
        .accessibilityLabel(label)
    }
}

/// Goals with their rate, conversions, and revenue, and funnels with each step's visits. Either can be added,
/// changed, or removed from here when the connection may make changes.
struct ConversionsBox: View {
    let report: SiteReport
    @State private var tab = "goals"
    @State private var editingGoal: GoalSheet?
    @State private var openGoal: GoalSheet?
    @State private var editingFunnel: FunnelSheet?

    var body: some View {
        Card(title: "Conversions", trailing: trailing) {
            DashTabs(tabs: [("Goals", "goals"), ("Funnels", "funnels")], selection: $tab)
            if tab == "goals" {
                BarList(rows: goalRows, empty: report.canEdit ? "No goals yet. Add one with the plus button." : "No goals yet.", columns: ("Goal", "Rate", "Conversions"))
            } else if let funnels = report.funnels?.funnels {
                if funnels.isEmpty {
                    Text(report.canEdit ? "No funnels yet. Add one with the plus button." : "No funnels yet.").font(.subheadline).foregroundStyle(Dash.faint)
                } else {
                    VStack(spacing: 18) {
                        ForEach(funnels) { funnel in
                            FunnelView(funnel: funnel, edit: report.canEdit ? { editingFunnel = FunnelSheet(funnel: funnel) } : nil)
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .sheet(item: $editingGoal) { sheet in GoalEditor(report: report, goal: sheet.goal) }
        .sheet(item: $openGoal) { sheet in if let goal = sheet.goal { GoalDetailSheet(report: report, goal: goal) } }
        .sheet(item: $editingFunnel) { sheet in FunnelEditor(report: report, funnel: sheet.funnel) }
        #if DEBUG
        // `-OpenSheet goal` (or edit-goal, funnel, edit-funnel) opens that editor once loaded, for the Simulator.
        .task {
            try? await Task.sleep(for: .seconds(5))
            switch UserDefaults.standard.string(forKey: "OpenSheet") {
            case "goal": editingGoal = GoalSheet(goal: nil)
            case "edit-goal": editingGoal = GoalSheet(goal: report.goals?.goals.first?.goal)
            case "goal-detail": openGoal = GoalSheet(goal: report.goals?.goals.first?.goal)
            case "funnel": editingFunnel = FunnelSheet(funnel: nil)
            case "edit-funnel": tab = "funnels"; editingFunnel = report.funnels?.funnels.first.map { FunnelSheet(funnel: $0) }
            default: break
            }
        }
        #endif
    }

    private var goalRows: [BarList.Row]? {
        guard let response = report.goals else { return nil }
        let sorted = response.goals.sorted { $0.numbers.conversions > $1.numbers.conversions }
        return sorted.map(goalRow)
    }

    private func goalRow(_ result: GoalResult) -> BarList.Row {
        let revenue: Double = result.numbers.revenue ?? 0
        let aside: String? = revenue > 0 ? Money.text(revenue, currency: result.goal.currency) : nil
        let goal = result.goal
        let action: (@MainActor () -> Void)? = { openGoal = GoalSheet(goal: goal) }
        return BarList.Row(id: result.goal.id, label: result.goal.name, value: result.numbers.conversions,
                           note: NumberText.share(result.numbers.rate), aside: aside, action: action)
    }

    private var trailing: AnyView {
        AnyView(HStack(spacing: 10) {
            if let revenue = totalRevenue {
                Text("\(revenue) revenue").font(.footnote).foregroundStyle(Dash.muted)
            }
            if report.canEdit {
                AddButton(label: tab == "goals" ? "Add a goal" : "Add a funnel") {
                    if tab == "goals" { editingGoal = GoalSheet(goal: nil) } else { editingFunnel = FunnelSheet(funnel: nil) }
                }
            }
        })
    }

    private var totalRevenue: String? {
        guard let goals = report.goals?.goals else { return nil }
        let total = goals.compactMap(\.numbers.revenue).reduce(0, +)
        return total > 0 ? Money.text(total, currency: goals.first { $0.numbers.revenue ?? 0 > 0 }?.goal.currency) : nil
    }

    struct GoalSheet: Identifiable {
        let goal: Goal?
        let id = UUID()
    }

    struct FunnelSheet: Identifiable {
        let funnel: FunnelsResponse.Funnel?
        let id = UUID()
    }
}

enum Money {
    static func text(_ amount: Double, currency: String?) -> String {
        amount.formatted(.currency(code: currency ?? "USD").precision(.fractionLength(0)))
    }
}

/// A funnel's steps, each bar as wide as the share of the first step's visits that reached it.
private struct FunnelView: View {
    let funnel: FunnelsResponse.Funnel
    let edit: (() -> Void)?

    var body: some View {
        let first = max(funnel.steps.first?.visits ?? 0, 1)
        let last = funnel.steps.last?.visits ?? 0
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(funnel.name).font(.subheadline.weight(.semibold)).foregroundStyle(Dash.ink)
                Text("\(NumberText.share(Double(last) / Double(first))) convert").font(.footnote).foregroundStyle(Dash.muted)
                Spacer()
                if let edit {
                    Button("Edit", action: edit).font(.footnote.weight(.medium)).foregroundStyle(Dash.s1)
                }
            }
            ForEach(Array(funnel.steps.enumerated()), id: \.offset) { index, step in
                let visits = step.visits ?? 0
                let previous = index == 0 ? visits : (funnel.steps[index - 1].visits ?? 0)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("\(index + 1)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Dash.muted)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Dash.bar))
                        Image(systemName: step.kind == "event" ? "bolt" : "doc").font(.caption2).foregroundStyle(Dash.faint)
                        Text(step.match).font(.footnote).foregroundStyle(Dash.ink).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        if index > 0, previous > 0, previous > visits {
                            Text("−\(NumberText.share(Double(previous - visits) / Double(previous)))")
                                .font(.caption)
                                .foregroundStyle(Dash.poor)
                                .monospacedDigit()
                        }
                        Text(NumberText.compact(visits)).font(.footnote.weight(.semibold)).monospacedDigit()
                    }
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Dash.bar)
                            Capsule().fill(Dash.s1).frame(width: max(4, geometry.size.width * CGFloat(visits) / CGFloat(first)))
                        }
                    }
                    .frame(height: 6)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Short links with their clicks in the range. Tapping one shows it, to copy, share, change, or remove.
struct LinksBox: View {
    let report: SiteReport
    @State private var opened: LinkSheet?

    var body: some View {
        Card(title: "Links", trailing: report.canEdit ? AnyView(AddButton(label: "Add a short link") { opened = LinkSheet(link: nil) }) : nil) {
            BarList(rows: report.links.map { response in
                Self.rows(Self.byClicks(response.links).prefix(10)) { opened = LinkSheet(link: $0) }
            }, empty: report.canEdit ? "No short links yet. Add one with the plus button." : "No short links yet.", columns: ("Link", nil, "Clicks"))
            // As on the dashboard: the ten with the most clicks here, and every link behind Show more.
            if let links = report.links?.links, links.count > 10 {
                NavigationLink {
                    AllLinksList(report: report)
                } label: {
                    Label("Show more", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.dash)
            }
        }
        .sheet(item: $opened) { sheet in LinkEditor(report: report, link: sheet.link) }
        #if DEBUG
        .task {
            try? await Task.sleep(for: .seconds(5))
            switch UserDefaults.standard.string(forKey: "OpenSheet") {
            case "link": opened = LinkSheet(link: nil)
            case "edit-link": opened = report.links?.links.first.map { LinkSheet(link: $0) }
            default: break
            }
        }
        #endif
    }

    struct LinkSheet: Identifiable {
        let link: ShortLink?
        let id = UUID()
    }

    /// Most clicks first, and the newest first among links with the same clicks.
    static func byClicks(_ links: [ShortLink]) -> [ShortLink] {
        links.sorted { ($0.clicks ?? 0) != ($1.clicks ?? 0) ? ($0.clicks ?? 0) > ($1.clicks ?? 0) : ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }

    static func rows(_ links: some Sequence<ShortLink>, open: @escaping @MainActor (ShortLink) -> Void) -> [BarList.Row] {
        links.map { link in
            BarList.Row(id: link.id, label: link.name.isEmpty ? "/\(link.slug)" : link.name, value: link.clicks ?? 0,
                        aside: link.name.isEmpty ? nil : "/\(link.slug)", action: { open(link) })
        }
    }
}

/// Every short link, by clicks in the range. Tapping one shows it, as in the box.
struct AllLinksList: View {
    let report: SiteReport
    @State private var opened: LinksBox.LinkSheet?

    var body: some View {
        ScrollView {
            Card {
                BarList(rows: report.links.map { LinksBox.rows(LinksBox.byClicks($0.links)) { opened = LinksBox.LinkSheet(link: $0) } },
                        empty: "No short links yet.", columns: ("Link", nil, "Clicks"))
            }
            .padding()
        }
        .background(Dash.page)
        .navigationTitle("Links")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if report.canEdit {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { opened = LinksBox.LinkSheet(link: nil) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add a short link")
                }
            }
        }
        .sheet(item: $opened) { sheet in LinkEditor(report: report, link: sheet.link) }
    }
}

/// Core Web Vitals: the share of page loads good on LCP, INP, and CLS at once, and a tile for each vital that opens
/// it in full. Shown only for a site that measures them.
struct VitalsBox: View {
    let report: SiteReport
    @State private var opened: VitalKind?

    var body: some View {
        if let vitals = report.vitals, vitals.measuring, let metrics = vitals.metrics {
            Card(title: "Core Web Vitals", trailing: vitals.loads.map { AnyView(Text("\(NumberText.compact($0)) page loads").font(.footnote).foregroundStyle(Dash.muted)) }) {
                if let share = vitals.passed?.share {
                    (Text(NumberText.share(share)).fontWeight(.bold).foregroundColor(Dash.ink)
                        + Text(" of page loads were good on LCP, INP, and CLS at once.").foregroundColor(Dash.muted))
                        .font(.subheadline)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(VitalKind.allCases) { kind in
                        if let metric = metrics[kind.rawValue] {
                            Button { opened = kind } label: { VitalTile(kind: kind, metric: metric) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .sheet(item: $opened) { kind in
                if let metric = metrics[kind.rawValue] { VitalDetail(kind: kind, metric: metric, vitals: vitals) }
            }
        }
    }
}

/// The five vitals, with Google's thresholds for good and poor.
enum VitalKind: String, CaseIterable, Identifiable {
    case lcp, inp, cls, fcp, ttfb

    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
    var name: String {
        switch self {
        case .lcp: "Largest Contentful Paint"
        case .inp: "Interaction to Next Paint"
        case .cls: "Cumulative Layout Shift"
        case .fcp: "First Contentful Paint"
        case .ttfb: "Time to First Byte"
        }
    }

    /// The p75 at or under which a vital is good, and over which it is poor, in its own units (thousandths for CLS).
    var good: Double { switch self { case .lcp: 2500; case .inp: 200; case .cls: 100; case .fcp: 1800; case .ttfb: 800 } }
    var poor: Double { switch self { case .lcp: 4000; case .inp: 500; case .cls: 250; case .fcp: 3000; case .ttfb: 1800 } }

    /// The number and its unit apart, so the unit can be drawn smaller, as the dashboard does.
    func parts(_ value: Double) -> (number: String, unit: String) {
        switch self {
        case .cls: ((value / 1000).formatted(.number.precision(.fractionLength(2))), "")
        case .inp, .ttfb: value >= 1000 ? ((value / 1000).formatted(.number.precision(.fractionLength(2))), "s") : ("\(Int(value))", "ms")
        case .lcp, .fcp: ((value / 1000).formatted(.number.precision(.fractionLength(2))), "s")
        }
    }

    func text(_ value: Double) -> String {
        let parts = parts(value)
        return parts.unit.isEmpty ? parts.number : "\(parts.number) \(parts.unit)"
    }

    func grade(_ value: Double) -> (title: String, color: Color, soft: Color) {
        value <= good ? ("Good", Dash.good, Dash.goodSoft) : value <= poor ? ("Needs work", Dash.improve, Dash.improveSoft) : ("Poor", Dash.poor, Dash.poorSoft)
    }
}

private struct VitalTile: View {
    let kind: VitalKind
    let metric: VitalsResponse.Metric

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(kind.title).font(.caption.weight(.semibold)).tracking(0.5).foregroundStyle(Dash.ink)
                Spacer()
                if let p75 = metric.p75 {
                    let grade = kind.grade(p75)
                    Text(grade.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(grade.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(grade.soft))
                }
            }
            if let p75 = metric.p75 {
                let parts = kind.parts(p75)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(parts.number).font(.title.weight(.bold)).foregroundStyle(Dash.ink)
                    Text(parts.unit).font(.subheadline.weight(.semibold)).foregroundStyle(Dash.muted)
                }
                .monospacedDigit()
            } else {
                Text("No data").font(.title3).foregroundStyle(Dash.faint)
            }
            if let series = metric.series?.p75.compactMap({ $0 }), series.count > 1 {
                Chart {
                    RuleMark(y: .value("Good", kind.good))
                        .foregroundStyle(Dash.good.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    ForEach(Array(series.enumerated()), id: \.offset) { index, value in
                        LineMark(x: .value("Day", index), y: .value("p75", value))
                            .foregroundStyle(Dash.good)
                            .lineStyle(StrokeStyle(lineWidth: 1.25))
                            .interpolationMethod(.monotone)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: 0...max(kind.good * 1.4, (series.max() ?? 0) * 1.1))
                .frame(height: 28)
                .accessibilityHidden(true)
            }
            HStack(spacing: 8) {
                ShareBar(good: metric.good ?? 0, improve: metric.improve ?? 0, poor: metric.poor ?? 0)
                Text("\(NumberText.share(metric.good ?? 0)) good")
                    .font(.caption2)
                    .foregroundStyle(Dash.muted)
                    .fixedSize()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Dash.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Dash.line))
        .accessibilityElement(children: .combine)
    }
}

/// Good, needs work, and poor as one bar in three colours.
private struct ShareBar: View {
    let good: Double
    let improve: Double
    let poor: Double

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 2) {
                Rectangle().fill(Dash.good).frame(width: geometry.size.width * good)
                Rectangle().fill(Dash.improve).frame(width: geometry.size.width * improve)
                Rectangle().fill(Dash.poor).frame(width: geometry.size.width * poor)
            }
        }
        .frame(height: 5)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

/// One vital in full: p50, p75, and p90, how its page loads spread, the p75 over the range, and the slowest pages
/// and countries.
private struct VitalDetail: View {
    let kind: VitalKind
    let metric: VitalsResponse.Metric
    let vitals: VitalsResponse
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        stat("p50", metric.p50)
                        stat("p75", metric.p75)
                        stat("p90", metric.p90)
                    }
                    Card {
                        ShareBar(good: metric.good ?? 0, improve: metric.improve ?? 0, poor: metric.poor ?? 0)
                        HStack {
                            Text("\(NumberText.share(metric.good ?? 0)) good")
                            Spacer()
                            Text("\(NumberText.share(metric.improve ?? 0)) needs work")
                            Spacer()
                            Text("\(NumberText.share(metric.poor ?? 0)) poor")
                        }
                        .font(.caption)
                        .foregroundStyle(Dash.muted)
                        if let bins = metric.bins, !bins.isEmpty {
                            Text("Page loads by \(kind.title)").font(.subheadline.weight(.semibold))
                            Chart(Array(bins.enumerated()), id: \.offset) { index, bin in
                                BarMark(x: .value("Up to", index), y: .value("Page loads", bin.n))
                                    .foregroundStyle(bin.to.map { $0 <= kind.good ? Dash.good : $0 <= kind.poor ? Dash.improve : Dash.poor } ?? Dash.poor)
                            }
                            .chartXAxis(.hidden)
                            .chartYAxis(.hidden)
                            .frame(height: 120)
                        }
                    }
                    if let p75 = metric.series?.p75, let starts = vitals.starts, starts.count == p75.count {
                        Card(title: "p75 over the range") {
                            Chart {
                                RuleMark(y: .value("Good", kind.good))
                                    .foregroundStyle(Dash.good.opacity(0.6))
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                ForEach(Array(zip(starts, p75).enumerated()), id: \.offset) { _, pair in
                                    if let value = pair.1 {
                                        LineMark(x: .value("Day", Date(timeIntervalSince1970: pair.0 / 1000)), y: .value("p75", value))
                                            .foregroundStyle(Dash.s1)
                                            .interpolationMethod(.monotone)
                                    }
                                }
                            }
                            .chartYAxis {
                                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(Dash.line)
                                    AxisValueLabel { if let number = value.as(Double.self) { Text(kind.text(number)).foregroundStyle(Dash.faint) } }
                                }
                            }
                            .frame(height: 160)
                        }
                    }
                    slowest("Slowest pages", rows: vitals.pages ?? [], label: { $0.path ?? "" })
                    slowest("Slowest countries", rows: vitals.countries ?? [], label: { row in
                        let code = row.country ?? ""
                        return "\(DimensionText.flag(code) ?? "") \(Locale.current.localizedString(forRegionCode: code) ?? code)"
                    })
                }
                .padding()
            }
            .background(Dash.page)
            .navigationTitle(kind.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func stat(_ title: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(Dash.muted)
            Text(value.map(kind.text) ?? "No data")
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(value.map { kind.grade($0).color } ?? Dash.faint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Dash.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Dash.line))
    }

    @ViewBuilder
    private func slowest(_ title: String, rows: [VitalsResponse.Row], label: @escaping (VitalsResponse.Row) -> String) -> some View {
        let value: (VitalsResponse.Row) -> Double? = { row in
            switch kind {
            case .lcp: row.lcp
            case .inp: row.inp
            case .cls: row.cls
            case .fcp: row.fcp
            case .ttfb: row.ttfb
            }
        }
        let sorted = rows.filter { value($0) != nil }.sorted { (value($0) ?? 0) > (value($1) ?? 0) }.prefix(8)
        if !sorted.isEmpty {
            Card(title: title) {
                VStack(spacing: 8) {
                    ForEach(Array(sorted.enumerated()), id: \.offset) { _, row in
                        HStack {
                            Text(label(row)).font(.subheadline).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(value(row).map(kind.text) ?? "").font(.subheadline.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(value(row).map { kind.grade($0).color } ?? Dash.faint)
                        }
                    }
                }
            }
        }
    }
}
