import SwiftUI

/// Your own account on the install, for an app signed in with Runlight: your password, two-factor sign-in, and
/// signing out of every browser.
struct AccountSettings: View {
    let report: SiteReport
    @State private var account: Person?
    @State private var change = Change()
    @State private var current = ""
    @State private var next = ""
    @State private var revokeTokens = false
    @State private var confirmingSignOut = false

    var body: some View {
        Form {
            if let account {
                Section {
                    LabeledContent("Email", value: account.email)
                    LabeledContent("Role", value: account.role.prefix(1).uppercased() + account.role.dropFirst())
                }
                Section {
                    SecureField("Current password", text: $current).textContentType(.password)
                    SecureField("New password", text: $next).textContentType(.newPassword)
                    Toggle("Also delete the tokens and apps I made", isOn: $revokeTokens)
                    Button("Change Password") {
                        Task {
                            await change.run { () throws(RunlightError) in
                                try await report.client.changePassword(current: current, next: next, revokeTokens: revokeTokens)
                                current = ""
                                next = ""
                                change.notice = "Changed. Every sign-in has ended, this app's too, so sign in again under Connections with the new password."
                            }
                        }
                    }
                    .disabled(current.isEmpty || next.count < 8 || change.running)
                } header: {
                    Text("Password")
                } footer: {
                    Text(revokeTokens
                         ? "For when a password got out. A new password ends every sign-in, this app's too, and this also stops every token you made."
                         : "A new password ends every sign-in, in every browser and app, this one too. Sign in again afterwards.")
                }
                TwoFactorSection(report: report, account: account, change: change) { await load() }
                Section {
                    Button("Sign Out Everywhere", role: .destructive) { confirmingSignOut = true }
                        .confirmationDialog("Sign out of Runlight everywhere, this app too?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
                            Button("Sign Out Everywhere", role: .destructive) {
                                Task { await change.run { () throws(RunlightError) in try await report.client.signOutEverywhere(); change.notice = "Signed out everywhere, this app too. Sign in again under Connections." } }
                            }
                        }
                } footer: {
                    Text("Ends every sign-in to your account, in every browser and app, this one too, for a computer or phone you can't get to.")
                }
            } else if change.failure == nil {
                ProgressView()
            }
            if let notice = change.notice { Section { Label(notice, systemImage: "checkmark").foregroundStyle(Dash.good) } }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("Your account")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do throws(RunlightError) { account = try await report.client.account() } catch { change.failure = error }
    }
}

/// Turning two-factor sign-in on, with the authenticator on this phone or another, new recovery codes, or off.
private struct TwoFactorSection: View {
    let report: SiteReport
    let account: Person
    let change: Change
    let reload: () async -> Void
    @Environment(\.openURL) private var openURL
    @State private var password = ""
    @State private var started: RunlightClient.TwoFactorStart?
    @State private var code = ""
    @State private var recovery: [String]?

    var body: some View {
        Section {
            if let recovery {
                Text("Keep these recovery codes somewhere safe. Each one signs you in once if you lose your phone, and they won't be shown again.")
                    .font(.footnote)
                Text(recovery.joined(separator: "\n")).font(.body.monospaced()).textSelection(.enabled)
                Button { UIPasteboard.general.string = recovery.joined(separator: "\n") } label: { Label("Copy the Codes", systemImage: "doc.on.doc") }
                Button("Done") { self.recovery = nil }
            } else if let started {
                if let url = URL(string: started.uri) {
                    Button { openURL(url) } label: { Label("Add to Passwords on This iPhone", systemImage: "key.viewfinder") }
                }
                LabeledContent("Setup key") { Text(started.secret).font(.footnote.monospaced()).textSelection(.enabled) }
                TextField("The 6-digit code it shows", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                Button("Turn On") {
                    Task {
                        await change.run { () throws(RunlightError) in
                            recovery = try await report.client.confirmTwoFactor(code: code.filter(\.isNumber))
                            self.started = nil
                            code = ""
                            await reload()
                        }
                    }
                }
                .disabled(code.filter(\.isNumber).count != 6 || change.running)
            } else {
                SecureField("Your password", text: $password).textContentType(.password)
                if account.twoFactor == true {
                    Button("New Recovery Codes") {
                        Task { await change.run { () throws(RunlightError) in recovery = try await report.client.newRecoveryCodes(password: password); password = "" } }
                    }
                    .disabled(password.isEmpty || change.running)
                    Button("Turn Off Two-Factor Sign-In", role: .destructive) {
                        Task { await change.run { () throws(RunlightError) in try await report.client.disableTwoFactor(password: password); password = ""; await reload() } }
                    }
                    .disabled(password.isEmpty || change.running)
                } else {
                    Button("Set Up Two-Factor Sign-In") {
                        Task { await change.run { () throws(RunlightError) in started = try await report.client.startTwoFactor(password: password); password = "" } }
                    }
                    .disabled(password.isEmpty || change.running)
                }
            }
        } header: {
            Text("Two-factor sign-in")
        } footer: {
            Text(account.twoFactor == true
                 ? "On. Signing in asks for a code from your authenticator app."
                 : "Off. With it on, signing in also asks for a code from an authenticator app, such as Passwords on this iPhone.")
        }
    }
}

/// Adds a site to an install that keeps its sites in the dashboard, as the standalone server does.
struct AddSiteSheet: View {
    let report: SiteReport
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var hostnames = ""
    @State private var timezone = TimeZone.current.identifier
    @State private var change = Change()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, like My Blog", text: $name)
                    TextField("Domain, like example.com", text: $hostnames)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Separate more than one domain with commas. Visits from any of them count for this site.")
                }
                Section {
                    Picker("Timezone", selection: $timezone) {
                        ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) }
                    }
                }
                FailureRow(failure: change.failure)
            }
            .navigationTitle("Add a Site")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if change.running { ProgressView() } else {
                        Button("Add") {
                            Task {
                                await change.run { () throws(RunlightError) in
                                    _ = try await report.client.addSite(name: name.trimmingCharacters(in: .whitespaces), hostnames: hostnames.trimmingCharacters(in: .whitespaces), timezone: timezone)
                                    await model.check(report.key.connection)
                                    dismiss()
                                }
                            }
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || !hostnames.contains("."))
                    }
                }
            }
        }
    }
}
