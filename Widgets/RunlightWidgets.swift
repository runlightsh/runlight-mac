import AppIntents
import SwiftUI
import WidgetKit

@main
struct RunlightWidgets: WidgetBundle {
    var body: some Widget {
        SiteWidget()
        SitesWidget()
        LockScreenWidget()
    }
}

// MARK: Choosing a site

/// A site a widget can show, from the sites the app left in the App Group.
struct SiteChoice: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Site"
    static let defaultQuery = SiteChoiceQuery()

    let id: String
    let name: String
    let install: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(install)")
    }
}

struct SiteChoiceQuery: EntityQuery {
    func entities(for identifiers: [SiteChoice.ID]) async throws -> [SiteChoice] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [SiteChoice] {
        guard let shelf = WidgetShelf.read() else { return [] }
        let installs = Dictionary(uniqueKeysWithValues: shelf.installs.map { ($0.id, $0.name) })
        return shelf.sites.map { SiteChoice(id: $0.id, name: $0.name, install: installs[$0.connection] ?? "") }
    }

    func defaultResult() async -> SiteChoice? {
        try? await suggestedEntities().first
    }
}

struct PickSite: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a Site"
    static let description = IntentDescription("The site this widget shows.")

    @Parameter(title: "Site")
    var site: SiteChoice?
}

// MARK: One site

struct SiteProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SitesEntry { Fetch.placeholder }

    func snapshot(for configuration: PickSite, in context: Context) async -> SitesEntry {
        context.isPreview ? Fetch.placeholder : await entry(configuration)
    }

    func timeline(for configuration: PickSite, in context: Context) async -> Timeline<SitesEntry> {
        Timeline(entries: [await entry(configuration)], policy: .after(.now.addingTimeInterval(15 * 60)))
    }

    private func entry(_ configuration: PickSite) async -> SitesEntry {
        guard let shelf = WidgetShelf.read(), !shelf.sites.isEmpty else { return SitesEntry(date: .now, sites: [], empty: true) }
        let site = shelf.sites.first { $0.id == configuration.site?.id } ?? shelf.sites[0]
        return SitesEntry(date: .now, sites: await Fetch.numbers([site], shelf: shelf, live: true), empty: false)
    }
}

struct SiteWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "site", intent: PickSite.self, provider: SiteProvider()) { entry in
            SiteWidgetView(entry: entry)
                .containerBackground(Dash.card, for: .widget)
        }
        .configurationDisplayName("Site")
        .description("One site's visitors today, against the same time yesterday.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: Every site

struct SitesProvider: TimelineProvider, Sendable {
    func placeholder(in context: Context) -> SitesEntry { Fetch.placeholder }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (SitesEntry) -> Void) {
        if context.isPreview { completion(Fetch.placeholder); return }
        let count = limit(context.family)
        Task { completion(await entry(limit: count)) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<SitesEntry>) -> Void) {
        let count = limit(context.family)
        Task { completion(Timeline(entries: [await entry(limit: count)], policy: .after(.now.addingTimeInterval(15 * 60)))) }
    }

    private func limit(_ family: WidgetFamily) -> Int { family == .systemLarge ? 7 : 3 }

    private func entry(limit: Int) async -> SitesEntry {
        guard let shelf = WidgetShelf.read(), !shelf.sites.isEmpty else { return SitesEntry(date: .now, sites: [], empty: true) }
        return SitesEntry(date: .now, sites: await Fetch.numbers(Array(shelf.sites.prefix(limit)), shelf: shelf, live: false), empty: false)
    }
}

struct SitesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "sites", provider: SitesProvider()) { entry in
            SitesWidgetView(entry: entry)
                .containerBackground(Dash.card, for: .widget)
        }
        .configurationDisplayName("Sites")
        .description("Your busiest sites today, each with its visitors and change.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

// MARK: Lock Screen

struct LockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "lock", intent: PickSite.self, provider: SiteProvider()) { entry in
            LockScreenView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Visitors Today")
        .description("One site's visitors today, on the Lock Screen.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
