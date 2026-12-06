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
            if model.isEmpty {
                WelcomeView()
            } else {
                SitesView()
            }
        }
        .animation(.default, value: model.isEmpty)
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
