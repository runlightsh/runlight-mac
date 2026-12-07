import SwiftUI

// MARK: Sharing

/// Share links: read-only dashboards for one site, each at its own address.
struct SharingSettings: View {
    let report: SiteReport
    @State private var shares: [SiteShare]?
    @State private var change = Change()
    @State private var newName = ""
    @State private var renaming: SiteShare?
    @State private var renamed = ""

    var body: some View {
        Form {
            Section {
                if let shares {
                    if shares.isEmpty { Text("No share links yet.").foregroundStyle(.secondary) }
                    ForEach(shares) { share in
                        let url = shareURL(share)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(share.name).font(.body.weight(.medium))
                            Text(url.absoluteString).font(.footnote.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        .contextMenu {
                            Button { UIPasteboard.general.url = url } label: { Label("Copy Link", systemImage: "doc.on.doc") }
                            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                            Button { renamed = share.name; renaming = share } label: { Label("Rename", systemImage: "pencil") }
                        }
                        .swipeActions {
                            Button("Delete", role: .destructive) { Task { await change.run { () throws(RunlightError) in try await report.client.deleteShare(site: report.key.site, id: share.id); await load() } } }
                            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }.tint(Dash.s1)
                        }
                    }
                } else {
                    ProgressView()
                }
            } footer: {
                Text("Anyone with a share link sees this site's dashboard, read only, without signing in. Touch and hold one to copy, share, or rename it, or swipe to delete it.")
            }
            Section("New share link") {
                TextField("Name, like For the client", text: $newName)
                Button("Add Share Link") {
                    Task {
                        await change.run { () throws(RunlightError) in
                            try await report.client.addShare(site: report.key.site, name: newName.trimmingCharacters(in: .whitespaces))
                            newName = ""
                            await load()
                        }
                    }
                }
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || change.running)
            }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("Sharing")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert("Rename Share Link", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renamed)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                guard let share = renaming else { return }
                Task { await change.run { () throws(RunlightError) in try await report.client.renameShare(site: report.key.site, id: share.id, name: renamed); await load() } }
            }
        }
    }

    private func shareURL(_ share: SiteShare) -> URL {
        let base = report.client.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if share.path.hasPrefix("http") { return URL(string: share.path) ?? report.client.baseURL }
        let origin = report.client.baseURL.scheme.map { "\($0)://\(report.client.baseURL.host() ?? "")" } ?? base
        let port = report.client.baseURL.port.map { ":\($0)" } ?? ""
        return URL(string: share.path.hasPrefix("/") ? "\(origin)\(port)\(share.path)" : "\(base)/\(share.path)") ?? report.client.baseURL
    }

    private func load() async {
        do throws(RunlightError) { shares = try await report.client.shares(site: report.key.site) } catch { change.failure = error; shares = shares ?? [] }
    }
}

// MARK: Email reports

struct EmailReportsSettings: View {
    let report: SiteReport
    @State private var recipients: [ReportRecipient]?
    @State private var languages: [String] = ["en"]
    @State private var change = Change()
    @State private var email = ""
    @State private var frequency = "weekly"
    @State private var lang = "en"

    var body: some View {
        Form {
            Section {
                if let recipients {
                    if recipients.isEmpty { Text("Nobody gets this site's numbers by email yet.").foregroundStyle(.secondary) }
                    ForEach(recipients) { recipient in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(recipient.email)
                            Text("\(recipient.frequency == "monthly" ? "Monthly" : "Weekly"), in \(Locale.current.localizedString(forLanguageCode: recipient.lang) ?? recipient.lang)\(recipient.lastSentAt.map { ". Last sent \($0.formatted(.relative(presentation: .named)))" } ?? "")")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Delete", role: .destructive) { Task { await change.run { () throws(RunlightError) in try await report.client.deleteReport(site: report.key.site, id: recipient.id); await load() } } }
                            Button("Send now") {
                                Task { await change.run { () throws(RunlightError) in try await report.client.sendReport(site: report.key.site, id: recipient.id); change.notice = "Sent a report to \(recipient.email)." } }
                            }
                            .tint(Dash.s1)
                        }
                    }
                } else {
                    ProgressView()
                }
            } footer: {
                Text("Swipe a recipient to send them a report now or to remove them.")
            }
            Section("Add someone") {
                TextField("Email address", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("How often", selection: $frequency) {
                    Text("Weekly").tag("weekly")
                    Text("Monthly").tag("monthly")
                }
                Picker("Language", selection: $lang) {
                    ForEach(languages, id: \.self) { Text(Locale.current.localizedString(forLanguageCode: $0) ?? $0).tag($0) }
                }
                Button("Add") {
                    Task {
                        await change.run { () throws(RunlightError) in
                            try await report.client.addReport(site: report.key.site, email: email.trimmingCharacters(in: .whitespaces), frequency: frequency, lang: lang)
                            email = ""
                            await load()
                        }
                    }
                }
                .disabled(!email.contains("@") || change.running)
            }
            if let notice = change.notice { Section { Label(notice, systemImage: "checkmark").foregroundStyle(Dash.good) } }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("Email reports")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do throws(RunlightError) {
            let found = try await report.client.reports(site: report.key.site)
            recipients = found.recipients
            languages = found.languages
        } catch {
            change.failure = error
            recipients = recipients ?? []
        }
    }
}

// MARK: Custom domains

struct LinkDomainsSettings: View {
    let report: SiteReport
    @State private var domains: [String]?
    @State private var checks: [String: DomainCheck] = [:]
    @State private var change = Change()
    @State private var newDomain = ""

    var body: some View {
        Form {
            Section {
                if let domains {
                    if domains.isEmpty { Text("No custom domains yet.").foregroundStyle(.secondary) }
                    ForEach(domains, id: \.self) { domain in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(domain).font(.body.monospaced())
                                Spacer()
                                if let check = checks[domain] {
                                    Label(check.working ? "Working" : "Not yet", systemImage: check.working ? "checkmark.circle.fill" : "exclamationmark.circle")
                                        .font(.footnote)
                                        .foregroundStyle(check.working ? Dash.good : Dash.warn)
                                } else {
                                    ProgressView()
                                }
                            }
                            if let check = checks[domain], !check.working {
                                Text(check.reason).font(.footnote).foregroundStyle(.secondary)
                                if let target = check.target {
                                    Text("Point a CNAME record at \(target.host)\(target.addresses.isEmpty ? "" : ", or A and AAAA records at \(target.addresses.joined(separator: ", "))").")
                                        .font(.footnote)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .task { await check(domain) }
                        .swipeActions {
                            Button("Remove", role: .destructive) { Task { await change.run { () throws(RunlightError) in try await report.client.removeLinkDomain(site: report.key.site, domain: domain); await load() } } }
                            Button("Check") { checks[domain] = nil; Task { await check(domain) } }.tint(Dash.s1)
                        }
                    }
                } else {
                    ProgressView()
                }
            } footer: {
                Text("Short links can use a domain of your own, like go.example.com. Swipe one to check it again or remove it.")
            }
            Section("Add a domain") {
                TextField("go.example.com", text: $newDomain)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Add Domain") {
                    Task {
                        await change.run { () throws(RunlightError) in
                            try await report.client.addLinkDomain(site: report.key.site, domain: newDomain.trimmingCharacters(in: .whitespaces).lowercased())
                            newDomain = ""
                            await load()
                        }
                    }
                }
                .disabled(!newDomain.contains(".") || change.running)
            }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("Custom domains")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do throws(RunlightError) { domains = try await report.client.linkDomains(site: report.key.site) } catch { change.failure = error; domains = domains ?? [] }
    }

    private func check(_ domain: String) async {
        if let found = try? await report.client.checkLinkDomain(site: report.key.site, domain: domain) { checks[domain] = found }
    }
}

// MARK: Team members

struct PeopleSettings: View {
    let report: SiteReport
    let site: Site
    @State private var people: PeopleResponse?
    @State private var change = Change()
    @State private var inviting = false
    @State private var sent: InviteSent?
    /// Someone the owner is handing the install to, or whose two-factor sign-in is being turned off.
    @State private var handingTo: Person?
    @State private var resetting: Person?
    @State private var password = ""

    private static let roles: [(id: String, title: String, detail: String)] = [
        ("admin", "Admin", "Everything except handing over the install"),
        ("member", "Member", "Reads and changes their sites"),
        ("viewer", "Viewer", "Reads their sites"),
    ]

    var body: some View {
        Form {
            if let people {
                Section("People") {
                    ForEach(people.people) { person in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(person.email)
                                Text(roleText(person.role, site: person.site)).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if person.role != "owner" {
                                Menu {
                                    ForEach(Self.roles, id: \.id) { role in
                                        Button {
                                            Task { await change.run { () throws(RunlightError) in try await report.client.setRole(person: person.id, role: role.id); await load() } }
                                        } label: {
                                            if person.role == role.id { Label(role.title, systemImage: "checkmark") } else { Text(role.title) }
                                        }
                                    }
                                    Divider()
                                    if person.twoFactor == true {
                                        Button { password = ""; resetting = person } label: { Label("Turn Off Their Two-Factor Sign-In", systemImage: "lock.open") }
                                    }
                                    if person.role == "admin", person.site == nil {
                                        Button(role: .destructive) { password = ""; handingTo = person } label: { Label("Make Them the Owner", systemImage: "crown") }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle").imageScale(.large)
                                }
                                .accessibilityLabel("Change \(person.email)'s role")
                            }
                        }
                        .swipeActions {
                            if person.role != "owner" {
                                Button("Remove", role: .destructive) {
                                    Task { await change.run { () throws(RunlightError) in try await report.client.removePerson(id: person.id); await load() } }
                                }
                            }
                        }
                    }
                }
                if let invites = people.invites, !invites.isEmpty {
                    Section("Invited") {
                        ForEach(invites) { invite in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(invite.email)
                                Text("\(roleText(invite.role, site: invite.site))\(invite.expiresAt.map { ". The link runs out \($0.formatted(.relative(presentation: .named)))" } ?? "")")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .swipeActions {
                                Button("Cancel", role: .destructive) { Task { await change.run { () throws(RunlightError) in try await report.client.cancelInvite(id: invite.id); await load() } } }
                                Button("Resend") { Task { await change.run { () throws(RunlightError) in sent = try await report.client.resendInvite(id: invite.id); await load() } } }.tint(Dash.s1)
                            }
                        }
                    }
                }
                Section {
                    Button { inviting = true } label: { Label("Invite Someone", systemImage: "person.badge.plus") }
                } footer: {
                    Text("Swipe someone to remove them, or an invite to send it again or cancel it.")
                }
            } else if change.failure == nil {
                ProgressView()
            }
            if let sent { InviteResult(sent: sent) }
            if let notice = change.notice { Section { Label(notice, systemImage: "checkmark").foregroundStyle(Dash.good) } }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("Team members")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert("Make \(handingTo?.email ?? "") the owner?", isPresented: Binding(get: { handingTo != nil }, set: { if !$0 { handingTo = nil } })) {
            SecureField("Your password", text: $password)
            Button("Cancel", role: .cancel) {}
            Button("Make Owner", role: .destructive) {
                guard let person = handingTo else { return }
                Task { await change.run { () throws(RunlightError) in try await report.client.handOver(to: person.id, password: password); change.notice = "\(person.email) owns this install now, and you're an admin."; await load() } }
            }
        } message: {
            Text("They get the whole install, and you become an admin. Only they can hand it back.")
        }
        .alert("Turn off \(resetting?.email ?? "")'s two-factor sign-in?", isPresented: Binding(get: { resetting != nil }, set: { if !$0 { resetting = nil } })) {
            SecureField("Your password", text: $password)
            Button("Cancel", role: .cancel) {}
            Button("Turn Off", role: .destructive) {
                guard let person = resetting else { return }
                Task { await change.run { () throws(RunlightError) in try await report.client.resetTwoFactor(person: person.id, password: password); change.notice = "\(person.email) signs in with only a password now."; await load() } }
            }
        } message: {
            Text("For someone who lost their phone and their recovery codes. They can turn it on again after signing in.")
        }
        .sheet(isPresented: $inviting) {
            InviteSheet(report: report, site: site) { result in
                sent = result
                Task { await load() }
            }
        }
    }

    private func roleText(_ role: String, site: String?) -> String {
        let title = role == "owner" ? "Owner" : Self.roles.first { $0.id == role }?.title ?? role
        return site.map { "\(title) of \($0)" } ?? "\(title) of every site"
    }

    private func load() async {
        do throws(RunlightError) { people = try await report.client.people() } catch { change.failure = error }
    }
}

/// An invite just made or sent again: its link, to send by hand when no email went out.
private struct InviteResult: View {
    let sent: InviteSent

    var body: some View {
        Section {
            Text(sent.emailed ? "Sent an invite to \(sent.invite.email)." : "No email went out\(sent.mailError.map { " (\($0))" } ?? ""). Send \(sent.invite.email) this link yourself.")
            if let url = URL(string: sent.link) {
                Text(sent.link).font(.footnote.monospaced()).textSelection(.enabled)
                ShareLink(item: url) { Label("Share the Invite Link", systemImage: "square.and.arrow.up") }
                Button { UIPasteboard.general.url = url } label: { Label("Copy the Invite Link", systemImage: "doc.on.doc") }
            }
        }
    }
}

private struct InviteSheet: View {
    let report: SiteReport
    let site: Site
    let done: (InviteSent) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var role = "viewer"
    @State private var everySite = false
    @State private var change = Change()

    var body: some View {
        NavigationStack {
            Form {
                TextField("Email address", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("Role", selection: $role) {
                    Text("Viewer").tag("viewer")
                    Text("Member").tag("member")
                    if everySite { Text("Admin").tag("admin") }
                }
                Toggle("Every site, not only \(site.name)", isOn: $everySite)
                    .onChange(of: everySite) { _, all in if !all, role == "admin" { role = "member" } }
                FailureRow(failure: change.failure)
            }
            .navigationTitle("Invite Someone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if change.running { ProgressView() } else {
                        Button("Invite") {
                            Task {
                                await change.run { () throws(RunlightError) in
                                    let sent = try await report.client.invite(email: email.trimmingCharacters(in: .whitespaces), role: role, site: everySite ? nil : site.id)
                                    done(sent)
                                    dismiss()
                                }
                            }
                        }
                        .disabled(!email.contains("@"))
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: Tokens

struct TokensSettings: View {
    let report: SiteReport
    let site: Site
    @State private var tokens: [APIToken]?
    @State private var change = Change()
    @State private var name = ""
    @State private var everySite = false
    @State private var scope = "read"
    @State private var secret: String?

    var body: some View {
        Form {
            if let secret {
                Section {
                    Text(secret).font(.footnote.monospaced()).textSelection(.enabled)
                    Button { UIPasteboard.general.string = secret } label: { Label("Copy the Token", systemImage: "doc.on.doc") }
                } header: {
                    Text("Your new token")
                } footer: {
                    Text("Copy it now. Runlight shows it only this once.")
                }
            }
            Section {
                if let tokens {
                    if tokens.isEmpty { Text("No tokens yet.").foregroundStyle(.secondary) }
                    ForEach(tokens) { token in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(token.name.isEmpty ? "Token" : token.name)
                            Text("\(scopeText(token.scope)), \(token.site.isEmpty ? "every site" : token.site). Ends in \(token.hint). \(token.lastUsedAt.map { "Used \($0.formatted(.relative(presentation: .named)))" } ?? "Never used")")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Delete", role: .destructive) { Task { await change.run { () throws(RunlightError) in try await report.client.deleteAPIToken(id: token.id); await load() } } }
                        }
                    }
                } else {
                    ProgressView()
                }
            } footer: {
                Text("Tokens let other apps and AI assistants read Runlight. Deleting one stops it at once. Swipe to delete.")
            }
            Section("New token") {
                TextField("Name, like Claude", text: $name)
                Toggle("Every site, not only \(site.name)", isOn: $everySite)
                Picker("Can", selection: $scope) {
                    Text("Read the numbers").tag("read")
                    Text("Also change settings").tag("manage")
                }
                Button("Make Token") {
                    Task {
                        await change.run { () throws(RunlightError) in
                            secret = try await report.client.createToken(name: name.trimmingCharacters(in: .whitespaces), site: everySite ? "" : site.id, scope: scope)
                            name = ""
                            await load()
                        }
                    }
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || change.running)
            }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("MCP & API")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func scopeText(_ scope: String?) -> String {
        switch scope {
        case "manage": "Reads and changes settings"
        case "embed": "Opens the dashboard in a CMS"
        case "account": "An app signed in as you"
        default: "Reads"
        }
    }

    private func load() async {
        do throws(RunlightError) { tokens = try await report.client.tokens() } catch { change.failure = error; tokens = tokens ?? [] }
    }
}

// MARK: Email service

struct MailSettings: View {
    let report: SiteReport
    @State private var state: MailState?
    @State private var service = ""
    @State private var values: [String: String] = [:]
    @State private var from = ""
    @State private var fromName = ""
    @State private var testTo = ""
    @State private var change = Change()

    var body: some View {
        Form {
            if let state {
                if state.source == "code" {
                    Section { Text("The mail service is set in this install's code, so it can't be changed here.").foregroundStyle(.secondary) }
                } else {
                    Section {
                        Picker("Service", selection: $service) {
                            ForEach(state.services) { Text($0.name).tag($0.id) }
                        }
                        TextField("From address", text: $from)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("From name", text: $fromName)
                    } footer: {
                        Text("Email reports and invites go out through this service.")
                    }
                    if let chosen = state.services.first(where: { $0.id == service }) {
                        Section(chosen.name) {
                            ForEach(chosen.fields, id: \.name) { field in
                                if let options = field.options {
                                    Picker(field.label, selection: binding(field.name)) {
                                        ForEach(options, id: \.self) { Text($0).tag($0) }
                                    }
                                } else if field.secret == true {
                                    SecureField(state.saved.contains(field.name) ? "\(field.label) (saved)" : field.label, text: binding(field.name))
                                } else {
                                    TextField(field.placeholder ?? field.label, text: binding(field.name))
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                }
                            }
                        }
                    }
                    Section {
                        Button("Save") {
                            Task {
                                await change.run { () throws(RunlightError) in
                                    var fields = values.filter { !$0.value.isEmpty }
                                    fields["service"] = service
                                    fields["from"] = from
                                    fields["fromName"] = fromName
                                    try await report.client.saveMail(fields)
                                    change.notice = "Saved"
                                    await load()
                                }
                            }
                        }
                        .disabled(service.isEmpty || from.isEmpty || change.running)
                        if state.source == "dashboard" {
                            Button("Remove the Mail Service", role: .destructive) {
                                Task { await change.run { () throws(RunlightError) in try await report.client.removeMail(); await load() } }
                            }
                        }
                    }
                    if state.source != nil {
                        Section("Send a test") {
                            TextField("Email address", text: $testTo)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button("Send Test Email") {
                                Task { await change.run { () throws(RunlightError) in try await report.client.testMail(to: testTo); change.notice = "Sent a test to \(testTo)." } }
                            }
                            .disabled(!testTo.contains("@") || change.running)
                        }
                    }
                }
            } else if change.failure == nil {
                ProgressView()
            }
            if let notice = change.notice { Section { Label(notice, systemImage: "checkmark").foregroundStyle(Dash.good) } }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("Email service")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func binding(_ name: String) -> Binding<String> {
        Binding(get: { values[name] ?? "" }, set: { values[name] = $0 })
    }

    private func load() async {
        do throws(RunlightError) {
            let found = try await report.client.mail()
            state = found
            service = found.service.isEmpty ? (found.services.first?.id ?? "") : found.service
            from = found.from
            fromName = found.fromName
            values = found.fields
        } catch {
            change.failure = error
        }
    }
}

// MARK: AI Assistant

struct AssistantSettings: View {
    let report: SiteReport
    @State private var state: AssistantState?
    @State private var provider = ""
    @State private var model = ""
    @State private var baseUrl = ""
    @State private var key = ""
    @State private var daily = 50
    @State private var change = Change()

    var body: some View {
        Form {
            if let state {
                Section {
                    Picker("Provider", selection: $provider) {
                        ForEach(state.providers ?? []) { Text($0.name).tag($0.id) }
                    }
                    .onChange(of: provider) { old, new in
                        guard old != new, !old.isEmpty, let chosen = state.providers?.first(where: { $0.id == new }) else { return }
                        model = chosen.model
                        baseUrl = chosen.baseUrl
                    }
                    TextField("Model", text: $model).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Address", text: $baseUrl).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if state.providers?.first(where: { $0.id == provider })?.key != "no" {
                        SecureField(state.keySaved == true && provider == state.provider ? "API key (saved)" : "API key", text: $key)
                    }
                } header: {
                    Text(state.configured ? "Set up" : "Not set up yet")
                } footer: {
                    Text("The assistant answers questions about your numbers with the AI provider you pick. Runlight keeps the key and never shows it again.")
                }
                Section {
                    Button("Save") {
                        Task {
                            await change.run { () throws(RunlightError) in
                                try await report.client.saveAssistant(provider: provider, model: model, baseUrl: baseUrl, key: key)
                                key = ""
                                change.notice = "Saved"
                                await load()
                            }
                        }
                    }
                    .disabled(provider.isEmpty || model.isEmpty || change.running)
                    if state.configured {
                        Button("Turn Off the Assistant", role: .destructive) {
                            Task { await change.run { () throws(RunlightError) in try await report.client.removeAssistant(); await load() } }
                        }
                    }
                }
                Section {
                    Stepper("\(daily) questions a day", value: $daily, in: 0...1000, step: 10)
                    Button("Save the Limit") {
                        Task { await change.run { () throws(RunlightError) in try await report.client.saveAssistantLimit(daily); change.notice = "Saved" } }
                    }
                    .disabled(daily == state.viewerDaily || change.running)
                } header: {
                    Text("Viewers")
                } footer: {
                    Text("How many questions each viewer can ask a day. Owners, admins, and members aren't limited.")
                }
            } else if change.failure == nil {
                ProgressView()
            }
            if let notice = change.notice { Section { Label(notice, systemImage: "checkmark").foregroundStyle(Dash.good) } }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("AI Assistant")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do throws(RunlightError) {
            let found = try await report.client.assistant()
            state = found
            provider = found.provider ?? found.providers?.first?.id ?? ""
            model = found.model ?? found.providers?.first(where: { $0.id == provider })?.model ?? ""
            baseUrl = found.baseUrl ?? found.providers?.first(where: { $0.id == provider })?.baseUrl ?? ""
            daily = found.viewerDaily ?? 50
        } catch {
            change.failure = error
        }
    }
}
