import SwiftUI

@main
struct RunlightPhoneApp: App {
    @State private var model = PhoneModel.launch()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Palette.lamp)
        }
    }
}

/// The welcome screen until an install is connected, then the sites.
struct RootView: View {
    @Environment(PhoneModel.self) private var model
    @State private var path: [SiteKey] = []

    var body: some View {
        NavigationStack(path: $path) {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "WidgetPreview") {
                WidgetPreview()
            } else if model.isEmpty {
                WelcomeView()
            } else {
                SitesView()
            }
            #else
            if model.isEmpty {
                WelcomeView()
            } else {
                SitesView()
            }
            #endif
        }
        .animation(.default, value: model.isEmpty)
        // A widget tapped opens its site.
        .onOpenURL { url in
            guard url.scheme == "runlight-analytics", url.host() == "site" else { return }
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count == 2, let connection = UUID(uuidString: parts[0]) else { return }
            let key = SiteKey(connection: connection, site: parts[1].removingPercentEncoding ?? parts[1])
            guard model.site(key) != nil else { return }
            path = [key]
        }
        #if DEBUG
        // `-OpenSite <site id>` opens that site of the first connection once it's there, for the Simulator.
        .onChange(of: model.connections.first?.sites.count) {
            guard path.isEmpty, let site = UserDefaults.standard.string(forKey: "OpenSite"), let state = model.connections.first,
                  state.sites.contains(where: { $0.id == site }) else { return }
            path = [SiteKey(connection: state.id, site: site)]
        }
        #endif
    }
}

extension PhoneModel {
    /// The model the app runs on. Debug builds take launch arguments for trying things in the
    /// Simulator: `-Scratch YES` keeps connections in a throwaway folder and in memory, never the
    /// Keychain, and `-ConnectAddress <address> -ConnectToken <token>` connects on launch.
    static func launch() -> PhoneModel {
        #if DEBUG
        let arguments = UserDefaults.standard
        let model: PhoneModel
        if arguments.bool(forKey: "Scratch") {
            let folder = FileManager.default.temporaryDirectory.appending(path: "Runlight-scratch-\(UUID().uuidString)", directoryHint: .isDirectory)
            model = PhoneModel(store: ConnectionStore(directory: folder), vault: MemoryVault())
            model.sharesWithWidgets = false
        } else {
            model = PhoneModel()
        }
        if let address = arguments.string(forKey: "ConnectAddress"), let token = arguments.string(forKey: "ConnectToken") {
            Task { try? await model.connect(address: address, token: token) }
        }
        return model
        #else
        return PhoneModel()
        #endif
    }
}

#if DEBUG
import WidgetKit

/// The widgets as the Home Screen and Lock Screen draw them, at their sizes, from what the app shared with them,
/// so they can be checked in the Simulator without adding them by hand.
private struct WidgetPreview: View {
    @Environment(PhoneModel.self) private var model
    @State private var entry: SitesEntry?

    var body: some View {
        ScrollView {
            if let entry {
                VStack(spacing: 18) {
                    HStack(spacing: 18) {
                        frame(SiteWidgetView(entry: entry, preview: .systemSmall), width: 170, height: 170, family: .systemSmall)
                        frame(LockScreenView(entry: entry, preview: .accessoryCircular), width: 72, height: 72, family: .accessoryCircular).colorScheme(.dark)
                    }
                    frame(SiteWidgetView(entry: entry, preview: .systemMedium), width: 364, height: 170, family: .systemMedium)
                    frame(SitesWidgetView(entry: entry), width: 364, height: 170, family: .systemMedium)
                    frame(SitesWidgetView(entry: entry), width: 364, height: 382, family: .systemLarge)
                    frame(LockScreenView(entry: entry, preview: .accessoryRectangular), width: 172, height: 76, family: .accessoryRectangular).colorScheme(.dark)
                }
                .padding()
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .background(Color(white: 0.55))
        .task {
            while model.connections.first?.sites.isEmpty ?? true { try? await Task.sleep(for: .milliseconds(300)) }
            await model.refreshNumbers()
            // Built in memory, so a scratch run previews its own sites without touching the widgets' real ones.
            let shelf = model.widgetShelf()
            entry = SitesEntry(date: .now, sites: await Fetch.numbers(Array(shelf.sites.prefix(7)), shelf: shelf, live: true), empty: shelf.sites.isEmpty)
        }
    }

    private func frame(_ view: some View, width: CGFloat, height: CGFloat, family: WidgetFamily) -> some View {
        view
            .padding(family.isAccessory ? 6 : 16)
            .frame(width: width, height: height)
            .background(family.isAccessory ? AnyShapeStyle(Color.black.opacity(0.35)) : AnyShapeStyle(Dash.card))
            .clipShape(RoundedRectangle(cornerRadius: family.isAccessory ? 14 : 22, style: .continuous))
    }
}

private extension WidgetFamily {
    var isAccessory: Bool { self == .accessoryCircular || self == .accessoryRectangular || self == .accessoryInline }
}
#endif
