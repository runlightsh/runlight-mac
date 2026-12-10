import SwiftUI

/// A figure with its title above and, under it, a line that puts it in proportion, as the dashboard's goal panel
/// shows them. A marker in a chart line's colour ties it to that line.
struct StatTile: View {
    let title: String
    let value: String
    var foot: String?
    var marker: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if let marker {
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(marker).frame(width: 8, height: 8)
                }
                Text(title).font(.footnote.weight(.medium)).foregroundStyle(Dash.muted).lineLimit(1)
            }
            Text(value)
                .font(.title2.weight(.bold))
                .foregroundStyle(Dash.ink)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            // A tile with nothing to add keeps the line's height, so tiles side by side line up.
            Text(foot ?? " ").font(.caption).foregroundStyle(Dash.faint).lineLimit(1).minimumScaleFactor(0.85)
                .accessibilityHidden(foot == nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: Dash.radius, style: .continuous)
                .fill(LinearGradient(colors: [Dash.card, Dash.sunk], startPoint: .top, endPoint: .bottom))
        )
        .overlay(RoundedRectangle(cornerRadius: Dash.radius, style: .continuous).strokeBorder(Dash.line))
        .accessibilityElement(children: .combine)
    }
}

/// Times as a path says them, in the site's timezone.
enum PathTime {
    /// The hour a conversion happened in: "Dec 1, 10:00 AM to 11:00 AM", or 10:00 to 11:00 where clocks run to 24.
    /// Times go out only to the hour.
    static func hour(_ start: Date, timeZone: TimeZone) -> String {
        "\(format(start, "MMMd", timeZone)), \(format(start, "jmm", timeZone)) to \(format(start.addingTimeInterval(3600), "jmm", timeZone))"
    }

    /// A YYYY-MM-DD day written out: "Nov 29, 2026".
    static func day(_ date: String) -> String {
        guard let parsed = try? Date(date, strategy: .iso8601.year().month().day()) else { return date }
        return format(parsed, "MMMdyyyy", TimeZone(identifier: "UTC")!)
    }

    private static func format(_ date: Date, _ template: String, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}

/// Where a visit came from, in a few words: its source, its channel when that says more, and its campaign.
private func cameFrom(source: String?, channel: String?, campaign: String? = nil) -> String {
    let named = DimensionText.label(source ?? "", dimension: "source")
    var parts = [named]
    if let channel, !channel.isEmpty, channel != named { parts.append(channel) }
    if let campaign, !campaign.isEmpty { parts.append("campaign \(campaign)") }
    return parts.joined(separator: " · ")
}

/// A goal's newest conversions, each opening the way that visit got there. An install too old to answer, or one
/// that refuses, leaves the card out.
struct LatestConversionsCard: View {
    let report: SiteReport
    let goal: Goal
    @State private var list: ConversionsResponse?
    @State private var gone = false
    /// Why the list didn't load, when the install could have answered: offline, a timeout, a server error.
    @State private var failure: RunlightError?
    /// Counts Try Again taps, so each one asks again.
    @State private var attempt = 0
    /// The conversion whose path is open, pushed inside the goal's sheet.
    @State private var opened: ConversionsResponse.Conversion?

    var body: some View {
        Group {
            if gone {
                EmptyView()
            } else {
                Card(title: "Latest conversions") {
                    Text("Tap one to see the way that visit got there.")
                        .font(.footnote)
                        .foregroundStyle(Dash.muted)
                        .padding(.top, -8)
                    if list == nil, let failure {
                        RowsFailed(failure: failure) { attempt += 1 }
                    } else if let list {
                        if list.conversions.isEmpty {
                            Text("No conversions in this range").font(.subheadline).foregroundStyle(Dash.faint)
                        } else {
                            rows(list)
                            if list.conversions.count >= list.limit {
                                Text("The newest \(list.limit) in this range.").font(.caption).foregroundStyle(Dash.faint).padding(.top, 2)
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 60)
                    }
                }
            }
        }
        .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
            if let opened {
                ConversionPathView(report: report, goal: goal, conversion: opened, timeZone: timeZone)
            }
        }
        .task(id: Load(query: report.query, attempt: attempt)) {
            failure = nil
            do throws(RunlightError) {
                list = try await report.client.conversions(site: report.key.site, goal: goal.id, query: report.query)
                gone = false
                #if DEBUG
                // A debug launch argument opens one path, for screenshots: -OpenConversion 0 for the newest.
                let wanted = UserDefaults.standard.integer(forKey: "OpenConversion")
                if UserDefaults.standard.object(forKey: "OpenConversion") != nil, let list, list.conversions.indices.contains(wanted) {
                    opened = list.conversions[wanted]
                }
                #endif
            } catch {
                // A load cut short by a newer query says nothing; the newer one is on its way.
                if Task.isCancelled { return }
                // Only an install that can't answer (older than conversion paths) or won't (a share link) leaves the
                // card out; anything else says so and offers to ask again.
                if error.status == 404 || error.status == 403 {
                    gone = true
                } else {
                    // The list for an earlier query mustn't stand in for this one.
                    list = nil
                    failure = error
                }
            }
        }
    }

    /// What the list is loaded for: the query, and each Try Again.
    private struct Load: Equatable {
        let query: ReportQuery
        let attempt: Int
    }

    private var timeZone: TimeZone { list?.range?.timezone.flatMap(TimeZone.init(identifier:)) ?? .current }

    private func rows(_ list: ConversionsResponse) -> some View {
        let valued = (goal.valueMode ?? "none") != "none"
        return VStack(spacing: 0) {
            ForEach(Array(list.conversions.enumerated()), id: \.offset) { index, conversion in
                if index > 0 { Divider().overlay(Dash.line) }
                Button {
                    opened = conversion
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cameFrom(source: conversion.source, channel: conversion.channel))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Dash.ink)
                                .lineLimit(1)
                            Text(PathTime.hour(conversion.hour, timeZone: timeZone))
                                .font(.caption)
                                .foregroundStyle(Dash.muted)
                            Text(conversion.path.isEmpty ? "/" : conversion.path)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Dash.faint)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        if valued, let value = conversion.value {
                            Text(Money.text(value, currency: goal.currency)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Dash.ink)
                        }
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Dash.faint)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The way to one conversion: the same person's visits that day, one line down the left with each visit a node on
/// it, its pages and events hanging below, dashed where they left and came back, and the conversion as a card at
/// the end. Pushed inside the goal's sheet, so the back button returns to the goal.
struct ConversionPathView: View {
    let report: SiteReport
    let goal: Goal
    let conversion: ConversionsResponse.Conversion
    let timeZone: TimeZone
    @State private var path: ConversionPath?
    @State private var failure: RunlightError?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let path, let end = path.visits.last?.steps.last {
                    summary(path, end: end)
                    note(path)
                    timeline(path, end: end)
                } else if let failure {
                    ErrorText(failure.message)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding()
        }
        .background(Dash.page)
        .navigationTitle("Path to \(goal.name)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text("Path to \(goal.name)").font(.headline).lineLimit(1)
                    Text(PathTime.hour(conversion.hour, timeZone: timeZone)).font(.caption2).foregroundStyle(Dash.muted)
                }
            }
        }
        .task {
            do throws(RunlightError) {
                path = try await report.client.conversionPath(site: report.key.site, goal: goal.id, visit: conversion.session, query: report.query)
            } catch {
                failure = error
            }
        }
    }

    private var valued: Bool { (goal.valueMode ?? "none") != "none" }

    private func summary(_ path: ConversionPath, end: ConversionPath.Step) -> some View {
        let steps = path.visits.flatMap(\.steps)
        let pages = steps.filter { $0.kind == "page" }.count + path.visits.reduce(0) { $0 + ($1.skipped ?? 0) }
        let events = steps.filter { $0.kind == "event" && $0.conversion != true }.count
        let converted = steps.filter { $0.conversion == true }
        let worth = converted.reduce(0) { $0 + ($1.amount ?? 0) }
        let first = path.visits.first
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            StatTile(title: "Visits", value: path.visits.count.formatted(.number),
                     foot: "first from \(DimensionText.label(first?.source ?? "", dimension: "source"))")
            StatTile(title: "Pages", value: pages.formatted(.number),
                     foot: events > 0 ? "and \(events) \(events == 1 ? "event" : "events")" : nil)
            StatTile(title: "Time to convert", value: end.after < 1000 ? "Under 1s" : NumberText.duration(end.after),
                     foot: path.visits.count > 1 ? "across \(path.visits.count) visits" : "in one visit")
            if valued {
                StatTile(title: "Revenue", value: Money.text(worth, currency: goal.currency),
                         foot: converted.count > 1 ? "from \(converted.count) conversions" : nil)
            }
        }
    }

    private func note(_ path: ConversionPath) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "clock").font(.caption).foregroundStyle(Dash.faint)
            (Text("Only one day of this person's visits. ").fontWeight(.semibold).foregroundColor(Dash.ink)
                + Text("Runlight links visits by an id that lasts a day, so this path starts no earlier than midnight on \(PathTime.day(path.day)), in the site's timezone. Earlier visits, and visits from another browser or device, look like someone new and are not shown.")
                + Text(path.visits.count >= path.limit ? " Only the last \(path.limit) visits are shown." : ""))
                .font(.footnote)
                .foregroundStyle(Dash.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func timeline(_ path: ConversionPath, end: ConversionPath.Step) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(path.visits.enumerated()), id: \.offset) { index, visit in
                if index > 0 {
                    let before = path.visits[index - 1]
                    // Away from when the earlier visit's last step happened, not from when it began.
                    let left = before.steps.last?.after ?? before.after
                    PathRow(rail: .dashed) {
                        Text(visit.after - left < 60_000 ? "Came back moments later" : "Came back \(NumberText.duration(visit.after - left)) later")
                            .font(.caption)
                            .foregroundStyle(Dash.faint)
                            .frame(minHeight: 40, alignment: .center)
                    }
                }
                PathRow(rail: .node(index == 0 ? .first : .middle)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(cameFrom(source: visit.source, channel: visit.channel, campaign: visit.utmCampaign))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Dash.ink)
                        Text(meta(visit, number: index + 1)).font(.caption).foregroundStyle(Dash.muted)
                    }
                    .padding(.vertical, 4)
                }
                let shown = index == path.visits.count - 1 ? Array(visit.steps.dropLast()) : visit.steps
                ForEach(Array(shown.enumerated()), id: \.offset) { position, step in
                    if let skipped = visit.skipped, skipped > 0, position == visit.skippedAt {
                        PathRow(rail: .plain) {
                            Text("\(skipped) more \(skipped == 1 ? "step" : "steps")").font(.caption).italic().foregroundStyle(Dash.faint).frame(minHeight: 28)
                        }
                    }
                    PathRow(rail: .dot(step.conversion == true ? .conversion : step.kind == "event" ? .event : .page)) {
                        stepRow(step, start: visit.after)
                    }
                }
            }
            PathRow(rail: .end) {
                endCard(end, visitStart: path.visits.last?.after ?? 0)
                    .padding(.top, 6)
            }
        }
    }

    private func meta(_ visit: ConversionPath.Visit, number: Int) -> String {
        var parts = ["Visit \(number)"]
        if let host = visit.referrerHost, !host.isEmpty, host != visit.source { parts.append(host) }
        if let device = visit.device, !device.isEmpty { parts.append(DimensionText.label(device, dimension: "device")) }
        if let browser = visit.browser, !browser.isEmpty { parts.append(browser) }
        if let country = visit.country, !country.isEmpty {
            parts.append("\(DimensionText.flag(country) ?? "") \(DimensionText.label(country, dimension: "country"))".trimmingCharacters(in: .whitespaces))
        }
        return parts.joined(separator: " · ")
    }

    private func stepRow(_ step: ConversionPath.Step, start: Double) -> some View {
        HStack(spacing: 10) {
            if step.kind == "page" {
                Text(step.value.isEmpty ? "/" : step.value)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Dash.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if step.conversion == true {
                HStack(spacing: 6) {
                    Text(goal.name).font(.caption.weight(.semibold)).foregroundStyle(Dash.ink)
                    if valued, let amount = step.amount, amount > 0 {
                        Text(Money.text(amount, currency: goal.currency)).font(.caption.weight(.bold)).foregroundStyle(Dash.good)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Capsule().fill(Dash.good.opacity(0.12)))
            } else if step.kind == "event" {
                Text(step.value)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Dash.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Dash.series[6].opacity(0.12)))
            }
            Spacer(minLength: 8)
            Text(NumberText.duration(step.after - start)).font(.system(.caption2, design: .monospaced)).foregroundStyle(Dash.faint)
        }
        .frame(minHeight: 34)
    }

    private func endCard(_ end: ConversionPath.Step, visitStart: Double) -> some View {
        let into = end.after - visitStart
        let detail = [end.kind == "page" ? (end.value.isEmpty ? "/" : end.value) : nil, into >= 1000 ? "\(NumberText.duration(into)) into the visit" : nil].compactMap { $0 }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(goal.name).font(.subheadline.weight(.semibold)).foregroundStyle(Dash.ink)
                if !detail.isEmpty {
                    Text(detail.joined(separator: " · ")).font(.caption).foregroundStyle(Dash.muted).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if valued {
                Text(Money.text(end.amount ?? 0, currency: goal.currency))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(Dash.good)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Dash.good.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Dash.good.opacity(0.3)))
    }
}

/// One row of the path: its piece of the line on the left, and what happened beside it.
private struct PathRow<Content: View>: View {
    enum Place { case first, middle }
    enum Dot { case page, event, conversion }
    enum Rail {
        case node(Place)
        case dot(Dot)
        case dashed
        case plain
        case end
    }

    let rail: Rail
    @ViewBuilder let content: Content

    private static var railColor: Color { Dash.s1.opacity(0.35) }
    private let column: CGFloat = 32

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            line
                .frame(width: column)
                .frame(maxHeight: .infinity)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var line: some View {
        switch rail {
        case .node(let place):
            VStack(spacing: 0) {
                Rectangle().fill(place == .first ? .clear : Self.railColor).frame(width: 2, height: 4)
                Circle()
                    .fill(Dash.card)
                    .overlay(Circle().strokeBorder(Self.railColor, lineWidth: 1.5))
                    .overlay(Image(systemName: "arrow.right.to.line").font(.system(size: 12, weight: .semibold)).foregroundStyle(Dash.s1))
                    .frame(width: 30, height: 30)
                Rectangle().fill(Self.railColor).frame(width: 2).frame(maxHeight: .infinity)
            }
        case .dot(let dot):
            VStack(spacing: 0) {
                Rectangle().fill(Self.railColor).frame(width: 2).frame(maxHeight: .infinity)
                marker(dot)
                Rectangle().fill(Self.railColor).frame(width: 2).frame(maxHeight: .infinity)
            }
        case .dashed:
            DashedLine()
                .stroke(Dash.faint.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [3, 4]))
                .frame(width: 2)
                .frame(maxHeight: .infinity)
        case .plain:
            Rectangle().fill(Self.railColor).frame(width: 2).frame(maxHeight: .infinity)
        case .end:
            VStack(spacing: 0) {
                Rectangle().fill(Self.railColor).frame(width: 2, height: 16)
                Circle()
                    .fill(Dash.good)
                    .overlay(Image(systemName: "scope").font(.system(size: 13, weight: .bold)).foregroundStyle(.white))
                    .frame(width: 30, height: 30)
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private func marker(_ dot: Dot) -> some View {
        switch dot {
        case .page:
            Circle().fill(Dash.card).overlay(Circle().strokeBorder(Dash.s1, lineWidth: 2)).frame(width: 10, height: 10)
        case .event:
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Dash.card)
                .overlay(RoundedRectangle(cornerRadius: 1.5, style: .continuous).strokeBorder(Dash.series[6], lineWidth: 2))
                .frame(width: 9, height: 9)
                .rotationEffect(.degrees(45))
        case .conversion:
            Circle().fill(Dash.good).frame(width: 10, height: 10)
        }
    }
}

/// A vertical line down the middle of its frame, for the dashed stretch between two visits.
private struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
    }
}
