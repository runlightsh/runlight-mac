import Charts
import SwiftUI

/// One site, as the dashboard shows it: the numbers for the range, a chart of whichever one is picked, who is on
/// now, and every report the dashboard has, each box with its own tabs. Tapping a row filters the whole screen by it.
struct SiteScreen: View {
    let key: SiteKey

    @Environment(PhoneModel.self) private var model
    @State private var report: SiteReport?
    @State private var loaded = false

    /// The report is made here rather than once the screen appears, so the push slides the real screen in instead
    /// of a spinner that is swapped for it a frame later.
    init(key: SiteKey, model: PhoneModel) {
        self.key = key
        _report = State(initialValue: model.client(for: key.connection).map { client in
            SiteReport(key: key, client: client, query: ReportQuery(span: .period(model.period.rawValue), compare: "off"),
                       canEdit: model.canEdit(key.connection))
        })
    }

    var body: some View {
        Group {
            if let site = model.site(key) {
                if let report {
                    SiteReportView(site: site, report: report)
                } else {
                    ContentUnavailableView("This site's install is no longer connected", systemImage: "questionmark.circle")
                }
            } else {
                ContentUnavailableView("This site is no longer on its install", systemImage: "questionmark.circle")
            }
        }
        .background(Dash.page)
        .task {
            // Once: coming back from a screen pushed on top of this one keeps what is already here.
            guard !loaded, let report else { return }
            loaded = true
            await report.load()
        }
    }
}

private struct SiteReportView: View {
    let site: Site
    @Bindable var report: SiteReport
    @State private var showingLive = false
    @State private var showingSettings = false
    @State private var showingAssistant = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    SiteHeader(site: site, report: report, openLive: { showingLive = true }, openSettings: { showingSettings = true })
                    ReportControls(report: report, openAssistant: { showingAssistant = true })
                    if let failure = report.failure {
                        Label(failure.message, systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(Dash.poor)
                    }
                    Headline(report: report)
                    MetricCards(report: report)
                    Card {
                        MetricChart(report: report)
                    }
                    .id("chart")
                    LiveBox(report: report, openLive: { showingLive = true }).id("live")
                    BreakdownBox(report: report, title: "Pages", tabs: [.init("Top", "page"), .init("Entry", "entry"), .init("Exit", "exit")], journeys: true).id("pages")
                    BreakdownBox(report: report, title: "Sources", tabs: [.init("Channels", "channel"), .init("Sources", "source"), .init("Referrers", "referrer")]).id("sources")
                    BreakdownBox(report: report, title: "Locations", tabs: [.init("Countries", "country"), .init("Regions", "region"), .init("Cities", "city")], map: true).id("locations")
                    RhythmBox(report: report).id("rhythm")
                    BreakdownBox(report: report, title: "AI agents", tabs: [.init("Agents", "ai_agent"), .init("Pages", "ai_page")]).id("ai")
                    BreakdownBox(report: report, title: "Devices", tabs: [.init("Device", "device"), .init("Browser", "browser"), .init("OS", "os"), .init("Screen", "screen"), .init("Language", "language")]).id("devices")
                    VitalsBox(report: report).id("vitals")
                    EventsBox(report: report).id("events")
                    BreakdownBox(report: report, title: "Campaigns", tabs: [.init("Campaign", "utm_campaign"), .init("Source", "utm_source"), .init("Medium", "utm_medium"), .init("Content", "utm_content"), .init("Term", "utm_term")]).id("campaigns")
                    LinksBox(report: report).id("links")
                    ConversionsBox(report: report).id("conversions")
                }
                .padding()
            }
            #if DEBUG
            // `-ScrollTo pages` (or live, sources, rhythm, vitals, and the rest) scrolls there once loaded, and
            // `-OpenSheet live` (or goal, funnel, link) opens that sheet, for the Simulator.
            .task {
                try? await Task.sleep(for: .seconds(4))
                if let target = UserDefaults.standard.string(forKey: "ScrollTo") { proxy.scrollTo(target, anchor: .top) }
                switch UserDefaults.standard.string(forKey: "OpenSheet") {
                case "live": showingLive = true
                case "settings": showingSettings = true
                case "assistant": showingAssistant = true
                default: break
                }
            }
            #endif
        }
        .refreshable { await report.load() }
        .navigationTitle(site.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingLive) { LiveSheet(report: report) }
        .sheet(isPresented: $showingSettings) { SiteSettingsView(report: report) }
        .sheet(isPresented: $showingAssistant) {
            AssistantSheet(report: report, siteName: site.name, openSettings: {
                Task { try? await Task.sleep(for: .milliseconds(600)); showingSettings = true }
            })
        }
        .task {
            // Who is on the site now, every 15 seconds while it is open.
            while !Task.isCancelled {
                await report.refreshLive()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }
}

private struct SiteHeader: View {
    let site: Site
    let report: SiteReport
    let openLive: () -> Void
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            SiteIconView(key: report.key, site: site, size: 52)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(site.name)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Dash.ink)
                        .lineLimit(1)
                    Button(action: openSettings) {
                        Image(systemName: "gearshape").foregroundStyle(Dash.muted)
                    }
                    .accessibilityLabel("Settings")
                }
                Button(action: openLive) {
                    LivePill(count: report.realtime?.visitors)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows who is on the site now")
            }
            Spacer()
        }
    }
}

/// "5 here now" in a green-edged pill, as the dashboard shows it beside the site's name. It opens the live view.
struct LivePill: View {
    let count: Int?

    var body: some View {
        let lit = (count ?? 0) > 0
        HStack(spacing: 6) {
            Circle()
                .fill(lit ? Palette.lamp : Dash.faint)
                .frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(Dash.card, lineWidth: 1.5))
            // While it checks, a placeholder in the shape of "0 here now" holds the pill's size, so only the number
            // changes when the count comes, instead of the words morphing and the pill changing width.
            Text("\((count ?? 0).formatted(.number)) here now")
                .font(.footnote.weight(.medium))
                .monospacedDigit()
                .contentTransition(.numericText())
                .redacted(reason: count == nil ? .placeholder : [])
                .accessibilityLabel(count == nil ? "Checking who's here" : "\(count ?? 0) here now")
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Dash.faint)
        }
        .foregroundStyle(lit ? Palette.up : Dash.muted)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(lit ? Dash.goodSoft : Dash.bar))
        .overlay(Capsule().strokeBorder(lit ? Palette.lamp.opacity(0.35) : Dash.line))
        .animation(.default, value: count)
    }
}

/// The period, what it is compared with, and the filters, as the dashboard's top bar has them on a phone.
private struct ReportControls: View {
    @Bindable var report: SiteReport
    let openAssistant: () -> Void
    @State private var choosingDates = false
    @State private var filtering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: openAssistant) {
                    Image(systemName: "sparkles").frame(height: 34)
                }
                .buttonStyle(.dash)
                .accessibilityLabel("Ask about your stats")
                Button {
                    filtering = true
                } label: {
                    Label("Filter", systemImage: "line.3.horizontal.decrease")
                }
                .buttonStyle(.dash)
                Spacer(minLength: 0)
                if report.loading { ProgressView() }
            }
            Menu {
                ForEach(ReportQuery.periods, id: \.id) { period in
                    Button {
                        report.query.span = .period(period.id)
                    } label: {
                        if case .period(period.id) = report.query.span { Label(period.title, systemImage: "checkmark") } else { Text(period.title) }
                    }
                }
                Divider()
                Button("Choose dates…") { choosingDates = true }
            } label: {
                SelectRow(icon: "calendar", lead: nil, title: report.query.title)
            }
            Menu {
                Picker("Compare", selection: $report.query.compare) {
                    Text("Previous period").tag("previous")
                    Text("Same time last year").tag("year")
                    Text("No comparison").tag("off")
                }
            } label: {
                SelectRow(icon: nil, lead: "vs", title: compareTitle)
            }
            if !report.query.filters.isEmpty {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(report.query.filters) { filter in
                        Button {
                            report.removeFilter(filter)
                        } label: {
                            HStack(spacing: 6) {
                                Text(DimensionText.title(filter.dimension)).foregroundStyle(Dash.muted)
                                Text(filter.op == "is" ? "is" : filter.op == "not" ? "is not" : "contains").foregroundStyle(Dash.faint)
                                Text(DimensionText.label(filter.value, dimension: filter.dimension)).fontWeight(.medium).lineLimit(1)
                                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(Dash.faint)
                            }
                        }
                        .buttonStyle(.dash)
                        .accessibilityLabel("Remove the filter \(DimensionText.title(filter.dimension)) \(filter.value)")
                    }
                    Button {
                        withAnimation(.snappy) { report.clearFilters() }
                    } label: {
                        Label("Reset", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.dash)
                    .accessibilityLabel("Remove every filter")
                }
            }
        }
        .sheet(isPresented: $choosingDates) { DateRangeSheet(report: report) }
        .sheet(isPresented: $filtering) { FilterSheet(report: report) }
        #if DEBUG
        // `-OpenSheet filter` opens the filter form, for the Simulator.
        .task {
            try? await Task.sleep(for: .seconds(4))
            if UserDefaults.standard.string(forKey: "OpenSheet") == "filter" { filtering = true }
        }
        #endif
    }

    private var compareTitle: String {
        switch report.query.compare {
        case "year": "Same time last year"
        case "off": "No comparison"
        default: "Previous period"
        }
    }
}

/// A full-width bordered row that opens a menu, as the dashboard's period and comparison selects are.
private struct SelectRow: View {
    let icon: String?
    let lead: String?
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon).foregroundStyle(Dash.muted) }
            if let lead { Text(lead).font(.caption).foregroundStyle(Dash.faint) }
            Spacer(minLength: 0)
            Text(title).foregroundStyle(Dash.ink)
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Dash.muted)
        }
        .font(.body)
        .padding(.horizontal, 14)
        .frame(minHeight: 42)
        .background(RoundedRectangle(cornerRadius: Dash.radiusSmall, style: .continuous).fill(Dash.card))
        .overlay(RoundedRectangle(cornerRadius: Dash.radiusSmall, style: .continuous).strokeBorder(Dash.line))
    }
}

/// "27,343 people visited in the last 30 days."
private struct Headline: View {
    let report: SiteReport

    var body: some View {
        // Until the numbers come, a placeholder holds the line's place, so the cards below don't jump down when
        // it arrives.
        let visitors = report.stats?.stats.visitors
        (Text("\((visitors ?? 0).formatted(.number)) \(visitors == 1 ? "person" : "people")").fontWeight(.bold).foregroundColor(Dash.ink)
            + Text(" visited \(report.query.rangePhrase).").foregroundColor(Dash.muted))
            .font(.title3)
            .padding(.top, 4)
            .redacted(reason: visitors == nil ? .placeholder : [])
            .accessibilityHidden(visitors == nil)
    }
}

private extension ReportQuery {
    /// The range as it ends a sentence: "today", "in the last 30 days", "since the start".
    var rangePhrase: String {
        switch span {
        case .period(let id):
            switch id {
            case "today": "today"
            case "yesterday": "yesterday"
            case "all": "since the start"
            default: "in the \(title.prefix(1).lowercased() + title.dropFirst())"
                .replacingOccurrences(of: "in the this ", with: "this ")
                .replacingOccurrences(of: "in the last month", with: "last month")
            }
        case .dates(let from, let to): from == to ? "on \(from)" : "from \(from) to \(to)"
        }
    }
}

/// Two dates to report on, both included.
private struct DateRangeSheet: View {
    let report: SiteReport
    @Environment(\.dismiss) private var dismiss
    @State private var from = Calendar.current.date(byAdding: .day, value: -6, to: .now) ?? .now
    @State private var to = Date.now

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("From", selection: $from, in: ...to, displayedComponents: .date)
                DatePicker("To", selection: $to, in: from...Date.now, displayedComponents: .date)
            }
            .navigationTitle("Choose Dates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show") {
                        let day = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
                        report.query.span = .dates(from: from.formatted(day), to: to.formatted(day))
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Adds a filter by hand: what to match on, how, and the value, picked from the values seen in this range (as the
/// dashboard's filter offers them) or typed.
private struct FilterSheet: View {
    let report: SiteReport
    @Environment(\.dismiss) private var dismiss
    @State private var dimension = Self.firstDimension
    @State private var op = "is"
    @State private var value = ""
    /// The values seen for the dimension, most visitors first; nil while they load.
    @State private var seen: [BreakdownRow]?
    @State private var failure: RunlightError?

    /// Page, or in a debug build the one `-FilterDimension` names, for the Simulator.
    private static var firstDimension: String {
        #if DEBUG
        if let named = UserDefaults.standard.string(forKey: "FilterDimension"), dimensions.contains(named) { return named }
        #endif
        return "page"
    }

    private static let dimensions = ["page", "entry", "exit", "hostname", "channel", "source", "referrer", "country", "region", "city",
                                     "device", "browser", "os", "screen", "language", "event", "utm_source", "utm_medium", "utm_campaign", "utm_content", "utm_term"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Match", selection: $dimension) {
                        ForEach(Self.dimensions, id: \.self) { Text(DimensionText.title($0)).tag($0) }
                    }
                    Picker("How", selection: $op) {
                        Text("is").tag("is")
                        Text("is not").tag("not")
                        Text("contains").tag("contains")
                    }
                    .pickerStyle(.segmented)
                    TextField(placeholder, text: $value)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { if ready { add() } }
                } footer: {
                    Text("Tapping any row in a report filters by it too.")
                }
                Section {
                    if let failure {
                        ErrorText(failure.message).font(.subheadline)
                    } else if let seen {
                        let shown = matching(seen)
                        if shown.isEmpty {
                            Text(seen.isEmpty ? "Nothing seen in this range." : "None of the values seen match.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(shown, id: \.value) { row in
                            suggestion(row)
                        }
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Loading values").foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Seen \(report.query.rangePhrase)")
                }
            }
            .navigationTitle("Add a Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }.disabled(!ready)
                }
            }
            .onChange(of: dimension) { value = "" }
            .task(id: "\(dimension)|\(report.query.hashValue)") { await loadSeen() }
        }
        .presentationDetents([.medium, .large])
    }

    private var placeholder: String {
        if op == "contains" { return "Part of the value" }
        return dimension == "country" ? "Two-letter code, like US, or pick one" : "Value, or pick one below"
    }

    private var ready: Bool { !value.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Values with no text of their own (Direct, none) can't be typed, so they are left out; tapping their row in a
    /// report still filters by them. What is typed narrows the list, matching a value or what it is shown as.
    private func matching(_ rows: [BreakdownRow]) -> [BreakdownRow] {
        let typed = value.trimmingCharacters(in: .whitespaces)
        let found = rows.filter { !$0.value.isEmpty }
        guard !typed.isEmpty, !found.contains(where: { $0.value == typed }) else { return found }
        return found.filter { $0.value.localizedCaseInsensitiveContains(typed) || label($0).localizedCaseInsensitiveContains(typed) }
    }

    private func label(_ row: BreakdownRow) -> String { DimensionText.label(row.value, dimension: dimension) }

    private func suggestion(_ row: BreakdownRow) -> some View {
        let picked = row.value == value
        let count = dimension == "event" ? (row.events ?? row.visitors) : row.visitors
        return Button {
            value = row.value
        } label: {
            HStack(spacing: 8) {
                if dimension == "country", let flag = DimensionText.flag(row.value) { Text(flag) }
                Text(label(row))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text(NumberText.compact(count))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.lamp)
                    .opacity(picked ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label(row)), \(count) \(dimension == "event" ? "events" : "visitors")")
        .accessibilityAddTraits(picked ? [.isSelected] : [])
    }

    private func loadSeen() async {
        seen = nil
        failure = nil
        do throws(RunlightError) {
            seen = try await report.suggestions(for: dimension)
        } catch {
            if !Task.isCancelled { failure = error }
        }
    }

    private func add() {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        report.addFilter(ReportFilter(dimension: dimension == "entry" || dimension == "exit" ? "page" : dimension, op: op,
                                      value: dimension == "country" ? trimmed.uppercased() : trimmed))
        dismiss()
    }
}

/// The six numbers, two to a row as on the dashboard, each with its sparkline. Tapping one adds it to the chart
/// in its own colour, or takes it off.
private struct MetricCards: View {
    @Bindable var report: SiteReport

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(ReportMetric.allCases) { metric in
                card(metric)
            }
        }
    }

    private func card(_ metric: ReportMetric) -> some View {
        let now = report.stats.map { metric.value($0.stats) }
        let before = report.query.compare == "off" ? nil : report.stats?.previous.map { metric.value($0) }
        let change = now.flatMap { value in before.flatMap { $0 > 0 ? (value - $0) / $0 : nil } }
        let selected = report.charted.contains(metric)
        let color = metric.color
        let points = (report.series?.points ?? []).filter { $0.start <= .now }.compactMap { metric.value($0) }
        let shape = RoundedRectangle(cornerRadius: Dash.radius, style: .continuous)
        return Button {
            withAnimation(.snappy) { report.toggle(metric) }
        } label: {
            // As the dashboard's .metric: label, value, and change, the sparkline along the bottom edge, and, when
            // picked, a strip inset to where the corners begin, with only its lower corners rounded.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(selected ? color : Dash.line).frame(width: 9, height: 9)
                    Text(metric.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Dash.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Text(now.map(metric.text) ?? "…")
                    .font(.system(size: 28, weight: .semibold))
                    .kerning(-0.84)
                    .foregroundStyle(Dash.ink)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if change != nil {
                    ChangeText(change: change, risingIsGood: metric.risingIsGood)
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .padding(.top, 14)
            .padding(.horizontal, 16)
            .padding(.bottom, 34)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(alignment: .bottom) {
                CardSparkline(values: points, selected: selected, color: color)
                    .frame(height: 26)
            }
            .background(selected ? color.opacity(0.04) : .clear)
            .background(Dash.card)
            .overlay(alignment: .top) {
                if selected {
                    UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3)
                        .fill(color)
                        .frame(height: 3)
                        .padding(.horizontal, 14)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(selected ? color.opacity(0.45) : Dash.line))
            .shadow(color: .black.opacity(0.04), radius: 1, y: 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(metric.title), \(now.map(metric.text) ?? "loading")")
        .accessibilityHint(selected ? "Takes it off the chart" : "Adds it to the chart")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// The metric's shape through the range, faint along the bottom of its card and stronger once it is charted, as
/// the dashboard's .metric-spark: a thin line over a flat, light fill.
private struct CardSparkline: View {
    let values: [Double]
    let selected: Bool
    let color: Color

    var body: some View {
        let color = selected ? color : Dash.faint
        Chart(Array(values.enumerated()), id: \.offset) { index, value in
            AreaMark(x: .value("Slot", index), y: .value("Value", value))
                .foregroundStyle(color.opacity(selected ? 0.1 : 0.06))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Slot", index), y: .value("Value", value))
                .foregroundStyle(color.opacity(selected ? 0.7 : 0.5))
                .lineStyle(StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                .interpolationMethod(.monotone)
        }
        .chartXScale(domain: 0...max(values.count - 1, 1))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartPlotStyle { $0.frame(maxWidth: .infinity, maxHeight: .infinity) }
        .opacity(selected ? 1 : 0.35)
        .accessibilityHidden(true)
    }
}
