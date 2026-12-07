import SwiftUI

/// One site, as the dashboard shows it: the numbers for the range, a chart of whichever one is picked, who is on
/// now, and every report the dashboard has, each box with its own tabs. Tapping a row filters the whole screen by it.
struct SiteScreen: View {
    let key: SiteKey

    @Environment(PhoneModel.self) private var model
    @State private var report: SiteReport?

    var body: some View {
        Group {
            if let site = model.site(key) {
                if let report {
                    SiteReportView(site: site, report: report)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ContentUnavailableView("This site is no longer on its install", systemImage: "questionmark.circle")
            }
        }
        .background(Color(.systemGroupedBackground))
        .task {
            guard report == nil, let client = model.client(for: key.connection) else { return }
            let made = SiteReport(key: key, client: client, query: ReportQuery(span: .period(model.period.rawValue)))
            report = made
            await made.load()
        }
    }
}

private struct SiteReportView: View {
    let site: Site
    @Bindable var report: SiteReport

    @Environment(PhoneModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                SiteHeader(site: site, report: report)
                ReportControls(report: report)
                if let failure = report.failure {
                    Label(failure.message, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(Palette.down)
                }
                MetricCards(report: report)
                Card {
                    MetricChart(report: report)
                }
                LiveBox(report: report)
                    .id("live")
                BreakdownBox(report: report, title: "Pages", tabs: [.init("Top", "page"), .init("Entry", "entry"), .init("Exit", "exit")])
                    .id("pages")
                BreakdownBox(report: report, title: "Sources", tabs: [.init("Channels", "channel"), .init("Sources", "source"), .init("Referrers", "referrer")])
                    .id("sources")
                BreakdownBox(report: report, title: "Locations", tabs: [.init("Countries", "country"), .init("Regions", "region"), .init("Cities", "city")])
                    .id("locations")
                RhythmBox(report: report)
                    .id("rhythm")
                BreakdownBox(report: report, title: "AI agents", tabs: [.init("Agents", "ai_agent"), .init("Pages", "ai_page")])
                    .id("ai")
                BreakdownBox(report: report, title: "Devices", tabs: [.init("Device", "device"), .init("Browser", "browser"), .init("OS", "os"), .init("Screen", "screen"), .init("Language", "language")])
                    .id("devices")
                VitalsBox(report: report)
                    .id("vitals")
                EventsBox(report: report)
                    .id("events")
                BreakdownBox(report: report, title: "Campaigns", tabs: [.init("Campaign", "utm_campaign"), .init("Source", "utm_source"), .init("Medium", "utm_medium"), .init("Content", "utm_content"), .init("Term", "utm_term")])
                    .id("campaigns")
                ConversionsBox(report: report)
                    .id("conversions")
                LinksBox(report: report)
                    .id("links")
            }
            .padding()
        }
        #if DEBUG
        // `-ScrollTo pages` (or live, sources, rhythm, vitals, and the rest) scrolls there once loaded, for the Simulator.
        .task {
            guard let target = UserDefaults.standard.string(forKey: "ScrollTo") else { return }
            try? await Task.sleep(for: .seconds(4))
            proxy.scrollTo(target, anchor: .top)
        }
        #endif
        }
        .refreshable { await report.load() }
        .navigationTitle(site.name)
        .navigationBarTitleDisplayMode(.inline)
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

    var body: some View {
        HStack(spacing: 14) {
            SiteIconView(key: report.key, site: site, size: 48)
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
            if let live = report.realtime?.visitors {
                LivePill(count: live)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "3 here now", with the lamp lit while anyone is.
struct LivePill: View {
    let count: Int

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(count > 0 ? Palette.lamp : Color.secondary).frame(width: 7, height: 7)
            Text("\(count.formatted(.number)) here now")
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .foregroundStyle(count > 0 ? AnyShapeStyle(Palette.up) : AnyShapeStyle(.secondary))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color(.secondarySystemGroupedBackground)))
        .animation(.default, value: count)
    }
}

/// The period, what it is compared with, and the filters, as the dashboard's top bar has them.
private struct ReportControls: View {
    @Bindable var report: SiteReport
    @State private var choosingDates = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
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
                    Label(report.query.title, systemImage: "calendar")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                Menu {
                    Picker("Compare", selection: $report.query.compare) {
                        Text("Previous period").tag("previous")
                        Text("Same time last year").tag("year")
                        Text("No comparison").tag("off")
                    }
                } label: {
                    Label(compareTitle, systemImage: "arrow.left.arrow.right")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                Spacer(minLength: 0)
                if report.loading { ProgressView() }
            }
            if !report.query.filters.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(report.query.filters) { filter in
                            Button {
                                report.removeFilter(filter)
                            } label: {
                                HStack(spacing: 6) {
                                    Text("\(DimensionText.title(filter.dimension)) \(filter.op == "is" ? "is" : filter.op == "not" ? "is not" : "contains") \(DimensionText.label(filter.value, dimension: filter.dimension))")
                                        .lineLimit(1)
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                }
                                .font(.subheadline)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Remove the filter \(DimensionText.title(filter.dimension)) \(filter.value)")
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $choosingDates) { DateRangeSheet(report: report) }
    }

    private var compareTitle: String {
        switch report.query.compare {
        case "year": "Last year"
        case "off": "No comparison"
        default: "Previous"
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

/// The six numbers, each with its change against the comparison. The one tapped is the one the chart shows.
private struct MetricCards: View {
    @Bindable var report: SiteReport

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(ReportMetric.allCases) { metric in
                card(metric)
            }
        }
    }

    private func card(_ metric: ReportMetric) -> some View {
        let now = report.stats.map { metric.value($0.stats) }
        let before = report.stats?.previous.map { metric.value($0) }
        let change = now.flatMap { value in before.flatMap { $0 > 0 ? (value - $0) / $0 : nil } }
        let selected = report.metric == metric
        return Button {
            report.metric = metric
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(metric.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(now.map(metric.text) ?? "…")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.primary)
                ChangeText(change: change, risingIsGood: metric.risingIsGood)
                    .font(.caption.weight(.medium))
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Palette.series : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(metric.title), \(now.map(metric.text) ?? "loading")")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
