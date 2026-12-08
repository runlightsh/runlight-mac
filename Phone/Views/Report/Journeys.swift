import SwiftUI

/// The paths visits take through the site, a page at a time, as the dashboard's Journeys. Tapping a page follows
/// only the visits that passed through it there.
struct JourneysSheet: View {
    let report: SiteReport
    @Environment(\.dismiss) private var dismiss
    @State private var steps = 4
    @State private var start: String?
    @State private var end: String?
    /// The step (from 0) and page being followed.
    @State private var through: (step: Int, page: String)?
    @State private var journeys: JourneysResponse?
    @State private var failure: RunlightError?
    @State private var loading = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("The paths visits take through the site, a page at a time. Tap a page to follow only the visits that passed through it.")
                        .font(.subheadline)
                        .foregroundStyle(Dash.muted)
                    controls
                    if let through {
                        HStack(spacing: 8) {
                            Text("Following visits through \(through.page) at step \(through.step + 1).")
                                .font(.subheadline)
                                .foregroundStyle(Dash.ink)
                            Spacer(minLength: 0)
                            Button {
                                self.through = nil
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(.dash)
                            .accessibilityLabel("Stop following")
                        }
                    }
                    if let failure {
                        ErrorText(failure.message)
                    } else if let journeys {
                        if journeys.visits == 0 {
                            Text("Try a wider date range to see more visits.").foregroundStyle(Dash.faint)
                        } else {
                            ForEach(Array(journeys.columns.enumerated()), id: \.offset) { index, column in
                                StepCard(index: index, column: column, followed: through?.step == index ? through?.page : nil) { page in
                                    through = (index, page)
                                }
                            }
                            PathsCard(journeys: journeys)
                            if let sampled = journeys.sampled {
                                Text("These are the paths of the newest \(sampled.formatted(.number)) visits in these dates.")
                                    .font(.footnote)
                                    .foregroundStyle(Dash.faint)
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    }
                }
                .padding()
            }
            .background(Dash.page)
            .navigationTitle("Journeys")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if loading { ToolbarItem(placement: .topBarLeading) { ProgressView() } }
            }
            .task(id: "\(steps)|\(start ?? "")|\(end ?? "")|\(through.map { "\($0.step):\($0.page)" } ?? "")") { await load() }
        }
    }

    private var controls: some View {
        let pages = journeys?.columns.first?.items.map(\.value) ?? []
        return HStack(spacing: 8) {
            Menu {
                Picker("Steps", selection: $steps) {
                    ForEach(2...8, id: \.self) { Text("\($0) steps").tag($0) }
                }
            } label: {
                Label("\(steps) steps", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
            }
            .buttonStyle(.dash)
            Menu {
                Button("Any page") { start = nil }
                ForEach(pages, id: \.self) { page in Button(page) { start = page } }
            } label: {
                Text(start.map { "From \($0)" } ?? "Any start").lineLimit(1)
            }
            .buttonStyle(.dash)
            Menu {
                Button("Any page") { end = nil }
                ForEach(Array(Set(journeys?.columns.flatMap { $0.items.map(\.value) } ?? [])).sorted(), id: \.self) { page in Button(page) { end = page } }
            } label: {
                Text(end.map { "To \($0)" } ?? "Any end").lineLimit(1)
            }
            .buttonStyle(.dash)
        }
    }

    private func load() async {
        loading = true
        failure = nil
        do throws(RunlightError) {
            journeys = try await report.journeys(steps: steps, start: start, end: end, through: through.map { "\($0.step):\($0.page)" })
        } catch {
            failure = error
        }
        loading = false
    }
}

/// One step: the pages visits were on, and how many went no further.
private struct StepCard: View {
    let index: Int
    let column: JourneysResponse.Column
    let followed: String?
    let follow: (String) -> Void

    private func row(_ item: JourneysResponse.Column.Item) -> BarList.Row {
        let share: String = NumberText.share(Double(item.visits) / Double(max(column.visits, 1)))
        let color: Color? = item.value == followed ? Dash.s1 : nil
        var action: (@MainActor () -> Void)?
        if !item.value.isEmpty {
            let page = item.value
            let follow = self.follow
            action = { follow(page) }
        }
        return BarList.Row(id: item.value, label: item.value.isEmpty ? "Other pages" : item.value, value: item.visits, note: share, color: color, action: action)
    }

    var body: some View {
        Card(title: "Step \(index + 1)", trailing: AnyView(Text("\(column.visits.formatted(.number)) visits").font(.footnote).foregroundStyle(Dash.muted))) {
            BarList(rows: column.items.map(row), empty: "No visits reached this step", columns: ("Page", "Share", "Visits"))
            if let left = column.left, left > 0 {
                Label("\(left.formatted(.number)) went no further", systemImage: "arrow.down.right")
                    .font(.footnote)
                    .foregroundStyle(Dash.faint)
            }
        }
    }
}

/// The commonest whole paths, each with its pages in order: ten, as on the dashboard, and ten more each time
/// Show more is tapped.
private struct PathsCard: View {
    let journeys: JourneysResponse
    @State private var shown = 10

    var body: some View {
        let covered = journeys.paths.reduce(0) { $0 + $1.visits }
        Card(title: "Most common paths") {
            Text("\(NumberText.share(Double(covered) / Double(max(journeys.visits, 1)))) of these visits took one of the paths below.")
                .font(.footnote)
                .foregroundStyle(Dash.muted)
            VStack(spacing: 10) {
                ForEach(Array(journeys.paths.prefix(shown).enumerated()), id: \.offset) { _, path in
                    HStack(alignment: .top, spacing: 10) {
                        FlowLayout(spacing: 4, lineSpacing: 4) {
                            ForEach(Array(path.pages.enumerated()), id: \.offset) { index, page in
                                HStack(spacing: 4) {
                                    if index > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Dash.faint) }
                                    Text(page)
                                        .font(.footnote)
                                        .foregroundStyle(Dash.ink)
                                        .lineLimit(2)
                                        .truncationMode(.middle)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(RoundedRectangle(cornerRadius: 5).fill(Dash.bar))
                                }
                            }
                            if path.pages.count < (journeys.columns.count) {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Dash.faint)
                                    Text("Left the site here").font(.footnote).foregroundStyle(Dash.faint)
                                }
                                // The chips' own padding, so this lines up with the pages before it.
                                .padding(.vertical, 3)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(NumberText.compact(path.visits))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if journeys.paths.count > shown {
                Button {
                    shown += 10
                } label: {
                    Label("Show more", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.dash)
            }
        }
        .onChange(of: journeys.visits) { shown = 10 }
    }
}
