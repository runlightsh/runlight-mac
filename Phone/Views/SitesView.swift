import SwiftUI

/// Every site of every connected install, grouped by install, with the visitors for the period
/// shown and the change against the one before.
struct SitesView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                TotalsHeader()
                Picker("Period", selection: $model.period) {
                    ForEach(Period.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 8, trailing: 4))
            ForEach(model.connections) { state in
                Section {
                    if !state.status.isOK && state.status != .checking {
                        ConnectionProblem(state: state)
                    }
                    if state.sites.isEmpty && state.status.isOK {
                        Text("This install has no sites yet.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.rankedSites(state)) { site in
                        let key = SiteKey(connection: state.id, site: site.id)
                        NavigationLink(value: key) {
                            SiteRow(key: key, site: site)
                        }
                    }
                } header: {
                    if model.connections.count > 1 { Text(state.connection.name) }
                }
            }
            if let updated = model.updatedAt {
                Section {
                } footer: {
                    Text("Updated \(updated.formatted(date: .omitted, time: .shortened))")
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle("Sites")
        .navigationDestination(for: SiteKey.self) { key in
            SiteScreen(key: key)
        }
        .refreshable {
            await model.checkAll()
            await model.refreshNumbers()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    ConnectionsView()
                } label: {
                    Label("Connections", systemImage: "server.rack")
                }
            }
        }
        .task(id: model.period) {
            await model.checkAll(skippingFresh: true)
            // Every two minutes while the list is on screen.
            while !Task.isCancelled {
                await model.refreshNumbers()
                try? await Task.sleep(for: .seconds(120))
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active { Task { await model.refreshNumbers() } }
        }
    }
}

/// The visitors across every site, and how that compares.
private struct TotalsHeader: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        let totals = model.totals
        VStack(alignment: .leading, spacing: 4) {
            Text(model.period == .today ? "Visitors today" : "Visitors, last \(model.period.title)")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(totals.visitors.map { $0.formatted(.number) } ?? "…")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                ChangeText(change: totals.change)
                    .font(.headline)
            }
            if totals.change != nil {
                Text(model.period.comparison)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.default, value: totals)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(totals.visitors.map { $0.formatted(.number) } ?? "Loading") visitors \(model.period == .today ? "today" : "in the last \(model.period.title)"), \(NumberText.spokenChange(totals.change, period: model.period))")
    }
}

/// One site: its icon and name, a small line of the period, the visitors, and the change.
struct SiteRow: View {
    let key: SiteKey
    let site: Site

    @Environment(PhoneModel.self) private var model

    var body: some View {
        let summary = model.summary(key)
        HStack(spacing: 12) {
            SiteIconView(key: key, site: site, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(site.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                if let failure = model.failures[key] {
                    Text(failure.message)
                        .font(.footnote)
                        .foregroundStyle(Palette.down)
                        .lineLimit(1)
                } else if let host = site.hostnames.first {
                    Text(host)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 4)
            Sparkline(values: summary.sparkline, compare: summary.sparklineCompare, slots: summary.sparklineSlots)
                .frame(width: 54, height: 26)
            VStack(alignment: .trailing, spacing: 2) {
                Text(summary.visitors.map(NumberText.compact) ?? "…")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                ChangeText(change: summary.change)
                    .font(.footnote.weight(.medium))
            }
            .frame(minWidth: 52, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .animation(.default, value: summary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(site.name), \(summary.visitors.map { "\($0.formatted(.number)) visitors" } ?? "loading")")
        .accessibilityValue(NumberText.spokenChange(summary.change, period: model.period))
    }
}

/// A rise or fall as an arrow and a percentage, in green or red. Nothing when there's no comparison.
struct ChangeText: View {
    let change: Double?
    /// Whether a rise is good news, so it shows green. A bounce rate going up is not.
    var risingIsGood = true

    var body: some View {
        if let change {
            let flat = abs(change) < 0.005
            HStack(spacing: 2) {
                if !flat { Image(systemName: change > 0 ? "arrow.up" : "arrow.down").imageScale(.small) }
                Text(flat ? "Same" : NumberText.percent(change))
            }
            .foregroundStyle(flat ? AnyShapeStyle(.secondary) : AnyShapeStyle((change > 0) == risingIsGood ? Palette.up : Palette.down))
            .monospacedDigit()
        }
    }
}

/// Why an install's numbers can't be fetched, and where to fix it.
struct ConnectionProblem: View {
    let state: ConnectionState

    var body: some View {
        NavigationLink {
            ConnectionDetailView(id: state.id)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.status.label)
                        .font(.body.weight(.medium))
                    Text(state.status.needsToken ? "Replace its token to see this install's numbers." : "The numbers below may be out of date.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.down)
            }
        }
    }
}
