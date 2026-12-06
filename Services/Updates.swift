import Foundation
#if !APP_STORE
import Sparkle
#endif

#if APP_STORE
/// The App Store build has no updater of its own, since the App Store does the updating, so
/// Settings leaves the update controls out.
@MainActor
@Observable
final class Updates {
    static let isBuiltIn = false

    var checksAutomatically = false
    var lastChecked: Date? { nil }

    func checkNow() {}
}
#else
/// What Settings shows of the updater: whether it checks on its own, and a way to check now.
@MainActor
@Observable
final class Updates {
    static let isBuiltIn = true

    private let updater: SPUUpdater?

    init(updater: SPUUpdater? = nil) {
        self.updater = updater
        checksAutomatically = updater?.automaticallyChecksForUpdates ?? false
    }

    var checksAutomatically: Bool {
        didSet { updater?.automaticallyChecksForUpdates = checksAutomatically }
    }

    var lastChecked: Date? { updater?.lastUpdateCheckDate }

    func checkNow() {
        updater?.checkForUpdates()
    }
}
#endif
