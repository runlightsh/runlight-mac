import Foundation

/// What the iPhone app leaves for its widgets in the App Group container: the installs and their sites (never a
/// token; those stay in the Keychain group the two share), each site's icon, and today's last numbers, so a widget
/// can show something the moment it's added and when the phone is offline.
struct WidgetShelf: Codable, Sendable {
    static let appGroup = "group.sh.runlight.mac"
    /// The Keychain group both read tokens from: the app's own identifier, so tokens saved before widgets existed
    /// are in it already.
    static let keychainGroup = "JV2VUU6R4W.sh.runlight.mac"

    struct Install: Codable, Sendable, Identifiable {
        let id: UUID
        let name: String
        let baseURL: URL
    }

    struct Site: Codable, Sendable, Hashable, Identifiable {
        let connection: UUID
        let site: String
        let name: String
        let timezone: String
        var id: String { "\(connection.uuidString)/\(site)" }
        var key: SiteKey { SiteKey(connection: connection, site: site) }
    }

    var installs: [Install] = []
    /// In the order the app shows them, busiest first.
    var sites: [Site] = []
    /// Today's numbers by site id.
    var today: [String: SiteSnapshot] = [:]
    var icons: [String: Data] = [:]
    var savedAt = Date.distantPast

    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appending(path: "widgets.json")
    }

    static func read() -> WidgetShelf? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(WidgetShelf.self, from: data)
    }

    func write() {
        guard let file = Self.file, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
