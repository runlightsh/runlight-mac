import Charts
import SwiftUI

/// One goal in full: conversions, rate, and revenue over the range, and which channels, sources, and pages brought
/// them, with its editor a tap away for a connection that may make changes.
struct GoalDetailSheet: View {
    let report: SiteReport
    let goal: Goal
    @Environment(\.dismiss) private var dismiss
    @State private var detail: GoalDetail?
    @State private var failure: RunlightError?
    @State private var editing = false
    @State private var tab = "channels"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let detail {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                            tile("Conversions", NumberText.compact(detail.totals.conversions))
                            tile("Conversion rate", NumberText.share(detail.totals.rate))
                            tile("Visitors", NumberText.compact(detail.totals.visitors))
                            if let revenue = detail.totals.revenue, revenue > 0 { tile("Revenue", Money.text(revenue, currency: goal.currency)) }
                        }
                        Card(title: "Conversions") {
                            Chart(detail.series, id: \.start) { point in
                                BarMark(x: .value("Day", point.start, unit: report.query.isOneDay ? .hour : .day), y: .value("Conversions", point.conversions))
                                    .foregroundStyle(Dash.s1)
                            }
                            .chartYAxis {
                                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(Dash.line)
                                    AxisValueLabel().foregroundStyle(Dash.faint)
                                }
                            }
                            .frame(height: 160)
                        }
                        Card(title: "Where they came from") {
                            DashTabs(tabs: [("Channels", "channels"), ("Sources", "sources"), ("Pages", "pages")], selection: $tab)
                            let rows = tab == "channels" ? detail.channels : tab == "sources" ? detail.sources : detail.pages
                            BarList(rows: (rows ?? []).map { row in
                                BarList.Row(id: row.value, label: DimensionText.label(row.value, dimension: tab == "pages" ? "page" : String(tab.dropLast())),
                                            value: row.conversions, aside: row.revenue.flatMap { $0 > 0 ? Money.text($0, currency: goal.currency) : nil })
                            }, empty: "No conversions in this range", columns: (tab == "pages" ? "Page" : tab == "sources" ? "Source" : "Channel", nil, "Conversions"))
                        }
                    } else if let failure {
                        ErrorText(failure.message)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    }
                }
                .padding()
            }
            .background(Dash.page)
            .navigationTitle(goal.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if report.canEdit {
                    ToolbarItem(placement: .topBarLeading) { Button("Edit") { editing = true } }
                }
            }
            .sheet(isPresented: $editing, onDismiss: { Task { await load() } }) { GoalEditor(report: report, goal: goal) }
            .task { await load() }
        }
    }

    private func tile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote).foregroundStyle(Dash.muted)
            Text(value).font(.title2.weight(.bold)).foregroundStyle(Dash.ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Dash.radius, style: .continuous).fill(Dash.card))
        .overlay(RoundedRectangle(cornerRadius: Dash.radius, style: .continuous).strokeBorder(Dash.line))
    }

    private func load() async {
        do throws(RunlightError) {
            detail = try await report.client.goalDetail(site: report.key.site, id: goal.id, query: report.query)
        } catch {
            if error.isUnknownSite || error.status == 404 { dismiss() } else { failure = error }
        }
    }
}

/// A link's clicks over the range and where they came from, shown above its editor.
struct LinkClicksSection: View {
    let report: SiteReport
    let link: ShortLink
    @State private var detail: LinkDetail?
    @State private var tab = "sources"

    var body: some View {
        Section {
            if let detail {
                Chart(detail.series, id: \.start) { point in
                    BarMark(x: .value("Day", point.start, unit: report.query.isOneDay ? .hour : .day), y: .value("Clicks", point.clicks))
                        .foregroundStyle(Dash.s1)
                }
                .chartYAxis(.hidden)
                .frame(height: 110)
                Picker("Breakdown", selection: $tab) {
                    Text("Sources").tag("sources")
                    Text("Countries").tag("countries")
                    Text("Devices").tag("devices")
                }
                .pickerStyle(.segmented)
                let rows = (tab == "sources" ? detail.sources : tab == "countries" ? detail.countries : detail.devices) ?? []
                if rows.isEmpty {
                    Text("No clicks in this range.").foregroundStyle(.secondary)
                } else {
                    ForEach(rows.prefix(8), id: \.value) { row in
                        LabeledContent {
                            Text((row.events ?? row.visitors).formatted(.number)).monospacedDigit()
                        } label: {
                            Text(tab == "countries" ? "\(DimensionText.flag(row.value) ?? "") \(DimensionText.label(row.value, dimension: "country"))" : DimensionText.label(row.value, dimension: tab == "devices" ? "device" : "source"))
                        }
                    }
                }
            } else {
                ProgressView()
            }
        } header: {
            Text("Clicks, \(report.query.title.lowercased())")
        }
        .task { detail = try? await report.client.linkDetail(site: report.key.site, id: link.id, query: report.query) }
    }
}

/// Shares a report's rows as the dashboard's CSV export.
struct ExportButton: View {
    let report: SiteReport
    let dimension: String
    let name: String
    @State private var file: URL?
    @State private var failure: RunlightError?
    /// Counts tries, so tapping after a failure asks again.
    @State private var attempt = 0
    @State private var showingFailure = false

    var body: some View {
        Group {
            if let file {
                ShareLink(item: file) { Label("Export CSV", systemImage: "square.and.arrow.up") }
            } else if let failure {
                // A failed export says why and offers to try again, rather than spinning for good.
                Button { showingFailure = true } label: { Label("Export CSV Failed", systemImage: "exclamationmark.arrow.circlepath") }
                    .accessibilityHint(failure.message)
                    .alert("The CSV couldn't be exported", isPresented: $showingFailure) {
                        Button("Try Again") { attempt += 1 }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(failure.message)
                    }
            } else {
                ProgressView()
            }
        }
        .task(id: "\(dimension)#\(attempt)") {
            failure = nil
            do throws(RunlightError) {
                file = try await report.client.exportCSV(site: report.key.site, query: report.query, dimension: dimension, name: name)
            } catch {
                failure = error
            }
        }
    }
}
