import Charts
import SwiftUI

/// Who is on the site now: how many, what they are reading, where they came from, and the cities they are in.
struct LiveBox: View {
    let report: SiteReport
    @State private var tab = 0

    var body: some View {
        let live = report.realtime
        Card(title: "Live", trailing: live.map { AnyView(LivePill(count: $0.visitors)) }) {
            Picker("Live", selection: $tab) {
                Text("Pages").tag(0)
                Text("Sources").tag(1)
                Text("Cities").tag(2)
                Text("Devices").tag(3)
            }
            .pickerStyle(.segmented)
            switch tab {
            case 0: BarList(rows: live.map { $0.pages.prefix(8).map { BarList.Row(id: $0.value, label: $0.value, value: $0.visitors) } }, empty: "No one is on the site right now")
            case 1: BarList(rows: live.map { $0.sources.prefix(8).map { BarList.Row(id: $0.value, label: DimensionText.label($0.value, dimension: "source"), value: $0.visitors) } }, empty: "No one is on the site right now")
            case 2: BarList(rows: live.map { ($0.cities ?? []).prefix(8).map { BarList.Row(id: "\($0.country)/\($0.city)", label: $0.city.isEmpty ? (Locale.current.localizedString(forRegionCode: $0.country) ?? $0.country) : $0.city, value: $0.visitors, flag: DimensionText.flag($0.country)) } }, empty: "No one is on the site right now")
            default: BarList(rows: live.map { ($0.devices ?? []).map { BarList.Row(id: $0.value, label: DimensionText.label($0.value, dimension: "device"), value: $0.visitors) } }, empty: "No one is on the site right now")
            }
        }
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
                        HStack(spacing: 3) {
                            Text(days[day])
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(width: 28, alignment: .leading)
                            ForEach(0..<24, id: \.self) { hour in
                                let count = hour < grid[day].count ? grid[day][hour] : 0
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(count == 0 ? Color.primary.opacity(0.06) : Palette.series.opacity(0.15 + 0.85 * Double(count) / Double(peak)))
                                    .aspectRatio(1, contentMode: .fit)
                                    .accessibilityLabel("\(days[day]) \(hour):00, \(count) visits")
                            }
                        }
                    }
                    HStack {
                        Text("12 AM").frame(maxWidth: .infinity, alignment: .leading)
                        Text("12 PM")
                        Text("11 PM").frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 31)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }
}

/// Events by how often they were sent. Tapping one shows its properties.
struct EventsBox: View {
    let report: SiteReport
    @State private var opened: String?

    var body: some View {
        Card(title: "Events") {
            BarList(rows: report.rows(for: "event").map { rows in
                rows.prefix(8).map { row in BarList.Row(id: row.value, label: row.value, value: row.events ?? row.visitors, action: { opened = row.value }) }
            }, empty: "No events in this range")
        }
        .task { await report.want("event") }
        .sheet(item: Binding(get: { opened.map { EventName(name: $0) } }, set: { opened = $0?.name })) { event in
            EventPropsSheet(report: report, event: event.name)
        }
    }

    private struct EventName: Identifiable {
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
                VStack(alignment: .leading, spacing: 14) {
                    if let props {
                        if props.keys.isEmpty {
                            Text("This event is sent with no properties.").foregroundStyle(.secondary)
                        } else {
                            Picker("Property", selection: Binding(get: { key ?? props.key ?? props.keys[0].key }, set: { key = $0 })) {
                                ForEach(props.keys, id: \.key) { Text($0.key).tag($0.key) }
                            }
                            .pickerStyle(.menu)
                            BarList(rows: props.rows.map { BarList.Row(id: $0.value, label: $0.value.isEmpty ? "(none)" : $0.value, value: $0.events) }, empty: "No values")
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
                        Label("Show only visits with this event", systemImage: "line.3.horizontal.decrease.circle")
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
            }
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

/// Goals with their conversions and rate, and funnels with how many visits reached each step.
struct ConversionsBox: View {
    let report: SiteReport
    @State private var tab = 0

    var body: some View {
        Card(title: "Conversions") {
            Picker("Conversions", selection: $tab) {
                Text("Goals").tag(0)
                Text("Funnels").tag(1)
            }
            .pickerStyle(.segmented)
            if tab == 0 {
                BarList(rows: report.goals.map { response in
                    response.goals.sorted { $0.numbers.conversions > $1.numbers.conversions }.map {
                        BarList.Row(id: $0.goal.id, label: $0.goal.name, value: $0.numbers.conversions, note: NumberText.share($0.numbers.rate))
                    }
                }, empty: "No goals yet. Add them in the dashboard for now.")
            } else if let funnels = report.funnels?.funnels {
                if funnels.isEmpty {
                    Text("No funnels yet.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(funnels) { funnel in FunnelView(funnel: funnel) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }
}

/// A funnel's steps, each bar as wide as the share of the first step's visits that reached it.
private struct FunnelView: View {
    let funnel: FunnelsResponse.Funnel

    var body: some View {
        let first = max(funnel.steps.first?.visits ?? 0, 1)
        VStack(alignment: .leading, spacing: 6) {
            Text(funnel.name).font(.subheadline.weight(.semibold))
            ForEach(Array(funnel.steps.enumerated()), id: \.offset) { index, step in
                let visits = step.visits ?? 0
                HStack(spacing: 10) {
                    Text("\(index + 1). \(step.match)")
                        .font(.footnote)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(alignment: .leading) {
                            GeometryReader { geometry in
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Palette.lamp.opacity(0.18))
                                    .frame(width: max(4, geometry.size.width * CGFloat(visits) / CGFloat(first)))
                            }
                        }
                    Text(NumberText.share(Double(visits) / Double(first)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text(NumberText.compact(visits))
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .frame(minWidth: 36, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Short links with their clicks in the range.
struct LinksBox: View {
    let report: SiteReport

    var body: some View {
        Card(title: "Links") {
            BarList(rows: report.links.map { response in
                response.links.sorted { ($0.clicks ?? 0) > ($1.clicks ?? 0) }.prefix(10).map {
                    BarList.Row(id: $0.id, label: $0.name.isEmpty ? "/\($0.slug)" : $0.name, value: $0.clicks ?? 0, note: "/\($0.slug)")
                }
            }, empty: "No short links yet.")
        }
    }
}

/// Core Web Vitals: the share of page loads good on LCP, INP, and CLS at once, and a tile for each vital that opens
/// it in full. Shown only for a site that measures them.
struct VitalsBox: View {
    let report: SiteReport
    @State private var opened: VitalKind?

    var body: some View {
        if let vitals = report.vitals, vitals.measuring, let metrics = vitals.metrics {
            Card(title: "Core Web Vitals", trailing: vitals.loads.map { AnyView(Text("\(NumberText.compact($0)) page loads").font(.footnote).foregroundStyle(.secondary)) }) {
                if let share = vitals.passed?.share {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(NumberText.share(share))
                            .font(.system(.title2, design: .rounded).weight(.bold))
                            .monospacedDigit()
                        Text("of page loads were good on LCP, INP, and CLS at once.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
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

    func text(_ value: Double) -> String {
        switch self {
        case .cls: (value / 1000).formatted(.number.precision(.fractionLength(2)))
        case .inp, .ttfb: value >= 1000 ? "\((value / 1000).formatted(.number.precision(.fractionLength(2)))) s" : "\(Int(value)) ms"
        case .lcp, .fcp: "\((value / 1000).formatted(.number.precision(.fractionLength(2)))) s"
        }
    }

    func grade(_ value: Double) -> (String, Color) {
        value <= good ? ("Good", Palette.up) : value <= poor ? ("Needs work", Color(light: 0xB45309, dark: 0xFBBF24)) : ("Poor", Palette.down)
    }
}

private struct VitalTile: View {
    let kind: VitalKind
    let metric: VitalsResponse.Metric

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(kind.title).font(.caption.weight(.semibold))
                Spacer()
                if let p75 = metric.p75 {
                    let grade = kind.grade(p75)
                    Text(grade.0).font(.caption2.weight(.semibold)).foregroundStyle(grade.1)
                }
            }
            Text(metric.p75.map(kind.text) ?? "No data")
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .monospacedDigit()
            ShareBar(good: metric.good ?? 0, improve: metric.improve ?? 0, poor: metric.poor ?? 0)
            Text("\(NumberText.share(metric.good ?? 0)) good")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemGroupedBackground)))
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
                Rectangle().fill(Palette.up).frame(width: geometry.size.width * good)
                Rectangle().fill(Color(light: 0xD97706, dark: 0xFBBF24)).frame(width: geometry.size.width * improve)
                Rectangle().fill(Palette.down).frame(width: geometry.size.width * poor)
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
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 10) {
                        stat("p50", metric.p50)
                        stat("p75", metric.p75)
                        stat("p90", metric.p90)
                    }
                    ShareBar(good: metric.good ?? 0, improve: metric.improve ?? 0, poor: metric.poor ?? 0)
                    HStack {
                        Text("\(NumberText.share(metric.good ?? 0)) good")
                        Spacer()
                        Text("\(NumberText.share(metric.improve ?? 0)) needs work")
                        Spacer()
                        Text("\(NumberText.share(metric.poor ?? 0)) poor")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if let bins = metric.bins, !bins.isEmpty {
                        Text("Page loads by \(kind.title)").font(.headline)
                        Chart(Array(bins.enumerated()), id: \.offset) { index, bin in
                            BarMark(x: .value("Up to", index), y: .value("Page loads", bin.n))
                                .foregroundStyle(bin.to.map { $0 <= kind.good ? Palette.up : $0 <= kind.poor ? Color(light: 0xD97706, dark: 0xFBBF24) : Palette.down } ?? Palette.down)
                        }
                        .chartXAxis(.hidden)
                        .frame(height: 140)
                    }
                    if let p75 = metric.series?.p75, let starts = vitals.starts, starts.count == p75.count {
                        Text("p75 over the range").font(.headline)
                        Chart(Array(zip(starts, p75).enumerated()), id: \.offset) { _, pair in
                            if let value = pair.1 {
                                LineMark(x: .value("Day", Date(timeIntervalSince1970: pair.0 / 1000)), y: .value("p75", value))
                                    .foregroundStyle(Palette.series)
                                    .interpolationMethod(.monotone)
                            }
                        }
                        .chartYAxis {
                            AxisMarks { value in
                                AxisGridLine()
                                AxisValueLabel { if let number = value.as(Double.self) { Text(kind.text(number)) } }
                            }
                        }
                        .frame(height: 160)
                    }
                    slowest("Slowest pages", rows: vitals.pages ?? [], label: { $0.path ?? "" })
                    slowest("Slowest countries", rows: vitals.countries ?? [], label: { row in
                        let code = row.country ?? ""
                        return "\(DimensionText.flag(code) ?? "") \(Locale.current.localizedString(forRegionCode: code) ?? code)"
                    })
                }
                .padding()
            }
            .navigationTitle(kind.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func stat(_ title: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(value.map(kind.text) ?? "No data")
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(value.map { kind.grade($0).1 } ?? .secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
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
            Text(title).font(.headline)
            VStack(spacing: 6) {
                ForEach(Array(sorted.enumerated()), id: \.offset) { _, row in
                    HStack {
                        Text(label(row)).font(.subheadline).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(value(row).map(kind.text) ?? "").font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(value(row).map { kind.grade($0).1 } ?? .secondary)
                    }
                }
            }
        }
    }
}
