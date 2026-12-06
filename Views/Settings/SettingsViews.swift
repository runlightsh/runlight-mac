import SwiftUI

/// Every pane is the same size, so switching tabs never resizes the window. Longer panes scroll.
enum SettingsLayout {
    static let paneSize = CGSize(width: 520, height: 440)
}

struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Updates.self) private var updates
    @State private var launchAtLogin = LaunchAtLogin()
    @AppStorage(AppAppearance.defaultsKey) private var appearance = AppAppearance.system

    var body: some View {
        Form {
            Section {
                LabeledContent("Appearance") {
                    AppearancePicker(selection: $appearance)
                        .padding(.vertical, Theme.Space.xs)
                }
            }
            .onChange(of: appearance) { _, new in AppAppearance.apply(new) }
            Section {
                @Bindable var model = model
                Picker(selection: $model.menuBarDisplay) {
                    Text("Icon only").tag(MenuBarDisplay.icon)
                    Text("Total visitors").tag(MenuBarDisplay.total)
                    if !model.shownSites.isEmpty {
                        Divider()
                        ForEach(model.shownSites, id: \.site.id) { entry in
                            Text(entry.site.name).tag(MenuBarDisplay.site(SiteKey(connection: entry.connection.id, site: entry.site.id)))
                        }
                    }
                } label: {
                    Text("Menu bar shows")
                    Text("Beside the icon, for the period chosen in the popover. Pin a site in Sites, too.")
                }
                Picker(selection: $model.refreshMinutes) {
                    ForEach(AppModel.refreshChoices, id: \.self) { minutes in
                        Text(minutes == 1 ? "Every minute" : "Every \(minutes) minutes").tag(minutes)
                    }
                } label: {
                    Text("Refresh")
                    Text("How often the numbers update in the background. An open site's live count updates every 15 seconds.")
                }
                Picker(selection: $model.opensSitesInWindow) {
                    Text("Runlight window").tag(true)
                    Text("Web browser").tag(false)
                } label: {
                    Text("Open dashboards in")
                    Text("Where a site opens from the popover.")
                }
            }
            Section {
                Toggle(isOn: Binding(get: { launchAtLogin.isOn }, set: { launchAtLogin.set($0) })) {
                    Text("Open Runlight at login")
                    Text("Runlight starts quietly in the menu bar when you log in.")
                }
                if launchAtLogin.state == .needsApproval {
                    HStack {
                        Label("Allow Runlight in Login Items to finish turning this on.", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items…") { launchAtLogin.openLoginItems() }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if let error = launchAtLogin.lastError {
                    Label(error, systemImage: "xmark.octagon")
                        .foregroundStyle(Theme.down)
                }
            }
            Section {
                @Bindable var updates = updates
                // The App Store build has no updater: the App Store updates it.
                if Updates.isBuiltIn {
                    Toggle(isOn: $updates.checksAutomatically) {
                        Text("Check for updates automatically")
                        Text(updates.lastChecked.map { "Last checked \($0.formatted(date: .abbreviated, time: .shortened))." } ?? "Updates come from runlight.sh, signed so only Runlight's own install.")
                    }
                }
                LabeledContent("Version") {
                    HStack(spacing: Theme.Space.s) {
                        Text(Bundle.main.versionDescription).foregroundStyle(.secondary)
                        if Updates.isBuiltIn {
                            Button("Check Now") { updates.checkNow() }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .animation(Theme.Motion.push, value: launchAtLogin.state)
        .frame(width: SettingsLayout.paneSize.width, height: SettingsLayout.paneSize.height, alignment: .top)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLogin.refresh()
        }
    }
}



extension Bundle {
    /// "0.1.0 (1)"
    var versionDescription: String {
        let version = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(version) (\(build))"
    }
}
