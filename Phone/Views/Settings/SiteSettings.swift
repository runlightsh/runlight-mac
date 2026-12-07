import SwiftUI

/// A site's settings, as the dashboard's Settings has them: the site's own, then the install's, which the owner
/// and admins change. Each screen loads when opened and shows the install's own message when it refuses.
struct SiteSettingsView: View {
    let report: SiteReport
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var addingSite = false
    @State private var debugScreen: String?

    private var signedIn: Bool {
        model.connections.first { $0.id == report.key.connection }?.token?.scope == .account
    }

    var body: some View {
        NavigationStack {
            List {
                if signedIn {
                    Section {
                        NavigationLink { AccountSettings(report: report) } label: { Label("Your account", systemImage: "person.crop.circle") }
                    }
                }
                if let site = model.site(report.key) {
                    Section("This site") {
                        NavigationLink { GeneralSettings(report: report, site: site) } label: { Label("General", systemImage: "slider.horizontal.3") }
                        NavigationLink { InstallSettings(report: report, site: site) } label: { Label("Install", systemImage: "chevron.left.forwardslash.chevron.right") }
                        NavigationLink { VitalsSettings(report: report, site: site) } label: { Label("Core Web Vitals", systemImage: "gauge.with.dots.needle.33percent") }
                        NavigationLink { DataSettings(report: report, site: site, closeAll: { dismiss() }) } label: { Label("Data", systemImage: "externaldrive") }
                    }
                    Section("Sharing and reports") {
                        NavigationLink { SharingSettings(report: report) } label: { Label("Sharing", systemImage: "link") }
                        NavigationLink { EmailReportsSettings(report: report) } label: { Label("Email reports", systemImage: "envelope") }
                        NavigationLink { LinkDomainsSettings(report: report) } label: { Label("Custom domains", systemImage: "globe") }
                    }
                    Section {
                        NavigationLink { PeopleSettings(report: report, site: site) } label: { Label("Team members", systemImage: "person.2") }
                        NavigationLink { TokensSettings(report: report, site: site) } label: { Label("MCP & API", systemImage: "key") }
                        NavigationLink { MailSettings(report: report) } label: { Label("Email service", systemImage: "paperplane") }
                        NavigationLink { AssistantSettings(report: report) } label: { Label("AI Assistant", systemImage: "sparkles") }
                        NavigationLink { ImportSettings(report: report) } label: { Label("Import", systemImage: "square.and.arrow.down") }
                        Button { addingSite = true } label: { Label("Add a Site", systemImage: "plus") }
                    } header: {
                        Text("Every site")
                    } footer: {
                        Text("These are for the whole install. The owner and admins can change them.")
                    }
                }
            }
            .sheet(isPresented: $addingSite) { AddSiteSheet(report: report) }
            #if DEBUG
            // `-OpenSettings account` (or import) opens that screen, for the Simulator.
            .navigationDestination(isPresented: Binding(get: { debugScreen == "account" }, set: { if !$0 { debugScreen = nil } })) { AccountSettings(report: report) }
            .navigationDestination(isPresented: Binding(get: { debugScreen == "import" }, set: { if !$0 { debugScreen = nil } })) { ImportSettings(report: report) }
            .task { debugScreen = UserDefaults.standard.string(forKey: "OpenSettings") }
            #endif
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// A row that shows the install's message for something that failed.
struct FailureRow: View {
    let failure: RunlightError?

    var body: some View {
        if let failure {
            Section { ErrorText(failure.message) }
        }
    }
}

/// Runs a change, holding the screen while it goes and keeping what went wrong.
@MainActor
@Observable
final class Change {
    private(set) var running = false
    var failure: RunlightError?
    var notice: String?

    func run(_ work: @MainActor () async throws(RunlightError) -> Void) async {
        running = true
        failure = nil
        notice = nil
        do throws(RunlightError) {
            try await work()
        } catch {
            failure = error
        }
        running = false
    }
}

// MARK: General

private struct GeneralSettings: View {
    let report: SiteReport
    let site: Site
    @Environment(PhoneModel.self) private var model
    @State private var name: String
    @State private var timezone: String
    @State private var change = Change()

    init(report: SiteReport, site: Site) {
        self.report = report
        self.site = site
        _name = State(initialValue: site.name)
        _timezone = State(initialValue: site.timezone)
    }

    var body: some View {
        Form {
            Section("Site name") {
                TextField("Name", text: $name)
            }
            Section {
                NavigationLink {
                    TimeZonePicker(selection: $timezone)
                } label: {
                    LabeledContent("Timezone", value: timezone.replacingOccurrences(of: "_", with: " "))
                }
            } footer: {
                Text("Days in your reports start at midnight here.")
            }
            Section("Domains") {
                ForEach(site.hostnames, id: \.self) { Text($0) }
            }
            if let notice = change.notice { Section { Label(notice, systemImage: "checkmark").foregroundStyle(Dash.good) } }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("General")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if change.running { ProgressView() } else {
                    Button("Save") {
                        Task {
                            await change.run { () throws(RunlightError) in
                                _ = try await report.client.updateSite(site.id, .init(name: name.trimmingCharacters(in: .whitespaces), timezone: timezone))
                                await model.check(report.key.connection)
                                change.notice = "Saved"
                            }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (name == site.name && timezone == site.timezone))
                }
            }
        }
    }
}

private struct TimeZonePicker: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let zones = TimeZone.knownTimeZoneIdentifiers.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search.replacingOccurrences(of: " ", with: "_")) }
        List(zones, id: \.self) { zone in
            Button {
                selection = zone
                dismiss()
            } label: {
                HStack {
                    Text(zone.replacingOccurrences(of: "_", with: " ")).foregroundStyle(Dash.ink)
                    Spacer()
                    if zone == selection { Image(systemName: "checkmark").foregroundStyle(Dash.s1) }
                }
            }
        }
        .searchable(text: $search)
        .navigationTitle("Timezone")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Install

private struct InstallSettings: View {
    let report: SiteReport
    let site: Site
    @Environment(PhoneModel.self) private var model
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    Circle().fill(site.lastSeen != nil ? Palette.lamp : Dash.faint).frame(width: 8, height: 8)
                    if let seen = site.lastSeen {
                        Text("Receiving visits. The last one was \(seen.formatted(.relative(presentation: .named))).")
                    } else {
                        Text("No visits yet. Add the script below and open the site.")
                    }
                }
                .font(.subheadline)
            }
            Section {
                Text(snippet)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = snippet
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy the script", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                ShareLink(item: snippet) { Label("Send it to whoever runs the site", systemImage: "square.and.arrow.up") }
            } header: {
                Text("Tracking script")
            } footer: {
                Text("Put it in the site's <head>, on every page. On WordPress, Drupal, or Craft, the Runlight plugin adds it for you.")
            }
        }
        .navigationTitle("Install")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The tag the dashboard gives the standalone server: the script names its site when the install counts several.
    private var snippet: String {
        let base = report.client.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let several = (model.connections.first { $0.id == report.key.connection }?.sites.count ?? 1) > 1
        let escaped = site.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? site.id
        return several
            ? "<script defer src=\"\(base)/s.js?site=\(escaped)\" data-site=\"\(site.id)\"></script>"
            : "<script defer src=\"\(base)/s.js\"></script>"
    }
}

// MARK: Core Web Vitals

private struct VitalsSettings: View {
    let report: SiteReport
    let site: Site
    @Environment(PhoneModel.self) private var model
    @State private var on: Bool
    @State private var change = Change()

    init(report: SiteReport, site: Site) {
        self.report = report
        self.site = site
        _on = State(initialValue: site.vitals ?? false)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Measure Core Web Vitals", isOn: $on)
                    .disabled(change.running)
                    .onChange(of: on) { _, value in
                        guard value != (site.vitals ?? false) else { return }
                        Task {
                            await change.run { () throws(RunlightError) in
                                _ = try await report.client.updateSite(site.id, .init(vitals: value))
                                await model.check(report.key.connection)
                                await report.load()
                            }
                            if change.failure != nil { on = !value }
                        }
                    }
            } footer: {
                Text("How fast pages load and respond for real visitors: LCP, INP, CLS, FCP, and TTFB. The tracking script gets a little larger while this is on.")
            }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("Core Web Vitals")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Data

private struct DataSettings: View {
    let report: SiteReport
    let site: Site
    let closeAll: () -> Void
    @Environment(PhoneModel.self) private var model
    @State private var retention: Int
    @State private var privacy: Bool
    @State private var change = Change()
    @State private var deleting = false
    @State private var password = ""

    init(report: SiteReport, site: Site, closeAll: @escaping () -> Void) {
        self.report = report
        self.site = site
        self.closeAll = closeAll
        _retention = State(initialValue: site.retentionMonths ?? 0)
        _privacy = State(initialValue: site.privacySignals ?? false)
    }

    private var signedIn: Bool {
        model.connections.first { $0.id == report.key.connection }?.token?.scope == .account
    }

    var body: some View {
        Form {
            Section {
                Picker("Keep visits for", selection: $retention) {
                    Text("Always").tag(0)
                    ForEach([6, 12, 24, 36, 60], id: \.self) { months in
                        Text(months < 12 ? "\(months) months" : "\(months / 12) \(months == 12 ? "year" : "years")").tag(months)
                    }
                }
                Toggle("Drop visits that ask not to be tracked", isOn: $privacy)
            } footer: {
                Text("Older visits are deleted for good each night. Do Not Track and Global Privacy Control are the signals browsers send.")
            }
            Section {
                Button("Save") {
                    Task {
                        await change.run { () throws(RunlightError) in
                            _ = try await report.client.updateSite(site.id, .init(retentionMonths: .some(retention == 0 ? nil : retention), privacySignals: privacy))
                            await model.check(report.key.connection)
                            change.notice = "Saved"
                        }
                    }
                }
                .disabled(change.running || (retention == (site.retentionMonths ?? 0) && privacy == (site.privacySignals ?? false)))
                if let notice = change.notice { Label(notice, systemImage: "checkmark").foregroundStyle(Dash.good) }
            }
            Section {
                if signedIn {
                    SecureField("Your password", text: $password).textContentType(.password)
                }
                Button("Delete \(site.name)", role: .destructive) { deleting = true }
                    .disabled(change.running || (signedIn && password.isEmpty))
                    .confirmationDialog("Delete \(site.name) and everything recorded for it?", isPresented: $deleting, titleVisibility: .visible) {
                        Button("Delete Site", role: .destructive) {
                            Task {
                                await change.run { () throws(RunlightError) in
                                    try await report.client.deleteSite(site.id, password: signedIn ? password : nil)
                                    await model.check(report.key.connection)
                                    closeAll()
                                }
                            }
                        }
                    } message: {
                        Text("Every visit, goal, funnel, and link for this site goes, and it can't be undone.")
                    }
            } header: {
                Text("Delete this site")
            } footer: {
                Text(site.remote != nil ? "This site is connected from another install, so this only disconnects it." : "This deletes every visit and setting for the site, for good.")
            }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("Data")
        .navigationBarTitleDisplayMode(.inline)
    }
}
