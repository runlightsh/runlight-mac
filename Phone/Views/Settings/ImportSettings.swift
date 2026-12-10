import SwiftUI
import UniformTypeIdentifiers

/// Settings, Import: visits from Plausible, Umami, or a CSV file, and short links from another service or a CSV,
/// as the dashboard has them. Keys and passwords are used for the import only and never saved.
struct ImportSettings: View {
    let report: SiteReport

    var body: some View {
        Form {
            Section {
                NavigationLink { PlausibleImport(report: report) } label: { Label("From Plausible", systemImage: "chart.bar.doc.horizontal") }
                NavigationLink { UmamiVisitsImport(report: report) } label: { Label("From Umami", systemImage: "arrow.down.circle") }
                NavigationLink { CSVVisitsImport(report: report) } label: { Label("From a CSV file", systemImage: "tablecells") }
            } header: {
                Text("Visits")
            } footer: {
                Text("Plausible's export brings daily totals, which you review before they show. Umami and CSV files bring each visit, like Runlight's own.")
            }
            Section {
                NavigationLink { LinksImport(report: report) } label: { Label("Short links", systemImage: "link") }
            } header: {
                Text("Links")
            } footer: {
                Text("From Umami, Dub, Bitly, Short.io, Rebrandly, or a CSV file, with their click history where the service shares it.")
            }
            ImportsList(report: report)
        }
        .navigationTitle("Import")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The site's imports of daily totals, each kept or still under review.
private struct ImportsList: View {
    let report: SiteReport
    @State private var imports: [ImportSummary]?

    var body: some View {
        Section("Imports") {
            if let imports {
                if imports.isEmpty { Text("No imports yet.").foregroundStyle(.secondary) }
                ForEach(imports) { summary in
                    NavigationLink { ImportReview(report: report, id: summary.id) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(summary.source.capitalized), \(summary.from) to \(summary.to)")
                            Text("\(summary.state == "kept" ? "Kept" : "Waiting for review"). \(summary.visitors.formatted(.number)) visitors over \(summary.days) days.")
                                .font(.footnote)
                                .foregroundStyle(summary.state == "kept" ? AnyShapeStyle(.secondary) : AnyShapeStyle(Dash.warn))
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .task { imports = (try? await report.client.imports(site: report.key.site)) ?? [] }
    }
}

/// One import of daily totals: its months, to check against Plausible before keeping it, or to delete.
struct ImportReview: View {
    let report: SiteReport
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var detail: (summary: ImportSummary, months: [ImportMonth])?
    @State private var change = Change()
    @State private var confirmingDelete = false

    var body: some View {
        Form {
            if let detail {
                Section {
                    LabeledContent("Days", value: "\(detail.summary.from) to \(detail.summary.to)")
                    LabeledContent("Visitors", value: detail.summary.visitors.formatted(.number))
                    LabeledContent("Visits", value: detail.summary.visits.formatted(.number))
                    LabeledContent("Pageviews", value: detail.summary.pageviews.formatted(.number))
                } footer: {
                    Text(detail.summary.state == "kept"
                         ? "Kept. These days show in the reports, before Runlight's own first visit."
                         : "Check these against Plausible, then keep them so they show in the reports.")
                }
                Section("By month") {
                    ForEach(detail.months, id: \.month) { month in
                        LabeledContent(month.month) {
                            Text("\(month.visitors.formatted(.number)) visitors, \(month.pageviews.formatted(.number)) pageviews").monospacedDigit()
                        }
                    }
                }
                Section {
                    if detail.summary.state != "kept" {
                        Button("Keep This Import") {
                            Task { await change.run { () throws(RunlightError) in try await report.client.keepImport(site: report.key.site, id: id); await load(); await report.load() } }
                        }
                    }
                    Button("Delete This Import", role: .destructive) { confirmingDelete = true }
                        .confirmationDialog("Delete this import?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                            Button("Delete Import", role: .destructive) {
                                Task { await change.run { () throws(RunlightError) in try await report.client.deleteImport(site: report.key.site, id: id); await report.load(); dismiss() } }
                            }
                        } message: {
                            Text(detail.summary.state == "kept" ? "Its days leave the reports. Your own visits stay." : "Nothing from it shows anywhere yet.")
                        }
                }
                .disabled(change.running)
            } else if change.failure == nil {
                ProgressView()
            }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("Import")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do throws(RunlightError) { detail = try await report.client.importDetail(site: report.key.site, id: id) } catch { change.failure = error }
    }
}

/// A Plausible export, read on the phone as the dashboard reads it in the browser, sent a day at a time, then reviewed.
private struct PlausibleImport: View {
    let report: SiteReport
    @Environment(PhoneModel.self) private var model
    @State private var choosing = false
    @State private var read: PlausibleExport?
    @State private var fileName = ""
    @State private var sent = 0
    @State private var importID: String?
    @State private var days = (added: 0, skipped: 0)
    @State private var change = Change()
    /// True while the chosen ZIP is being read.
    @State private var reading = false

    var body: some View {
        Form {
            Section {
                Text("In Plausible, open Site Settings, Imports & Exports, and export your data. Save the ZIP it emails you to Files, then choose it here.")
                    .font(.subheadline)
                if reading {
                    ProgressView { Text("Reading the file") }
                } else {
                    Button { choosing = true } label: { Label(read == nil ? "Choose the ZIP File" : "Choose Another File", systemImage: "doc.zipper") }
                        .disabled(change.running)
                }
            } footer: {
                Text("The file is read on this phone. Cities and custom properties stay behind, since Runlight keeps them differently.")
            }
            if let read {
                Section(fileName) {
                    LabeledContent("Days", value: read.days == 0 ? "None" : "\(read.from) to \(read.to)")
                    LabeledContent("Reports", value: "\(read.tables.count)")
                    LabeledContent("Rows", value: read.rows.count.formatted(.number))
                    if change.running {
                        ProgressView(value: Double(sent), total: Double(max(read.rows.count, 1))) {
                            Text("Sending \(sent.formatted(.number)) of \(read.rows.count.formatted(.number)) rows")
                        }
                    } else if let importID {
                        Text("\(days.added.formatted(.number)) days came across\(days.skipped > 0 ? ". \(days.skipped.formatted(.number)) were left out because Runlight already has visits for them, or they fall outside what this site keeps" : "").")
                            .font(.footnote)
                        NavigationLink("Review the Import") { ImportReview(report: report, id: importID) }
                    } else {
                        Button("Import These Days") { Task { await send(read) } }
                            .disabled(read.rows.isEmpty)
                    }
                }
            }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("From Plausible")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.zip]) { result in
            guard case .success(let url) = result else { return }
            Task { await open(url) }
        }
    }

    /// Reads the export off the main thread, since a big one takes a while and a lot of memory.
    private func open(_ url: URL) async {
        change.failure = nil
        importID = nil
        let hostnames = model.site(report.key)?.hostnames ?? []
        guard let sources = SourceTable.bundled else { return }
        reading = true
        defer { reading = false }
        do throws(RunlightError) {
            let found = try await ImportFile.read(url) { data throws(RunlightError) in
                let files: [String: String]
                do {
                    files = try Unzip.textFiles(data)
                } catch Unzip.Failure.tooBig {
                    throw ImportFile.tooBig
                } catch {
                    throw .local("That file isn't a ZIP Runlight can read.")
                }
                return PlausibleExport.read(files, hostnames: hostnames, sources: sources)
            }
            read = found
            fileName = url.lastPathComponent
            if found.tables.isEmpty { change.failure = .local("That ZIP has no Plausible export in it. Plausible names its files imported_visitors and so on.") }
        } catch {
            read = nil
            change.failure = error
        }
    }

    private func send(_ read: PlausibleExport) async {
        sent = 0
        await change.run { () throws(RunlightError) in
            let started = try await report.client.startImport(site: report.key.site, source: "plausible")
            days = (0, 0)
            for batch in PlausibleExport.batches(read.rows) {
                let counted = try await report.client.importRows(site: report.key.site, id: started.id, rows: batch)
                days.added += counted.added
                days.skipped += counted.skipped
                sent += batch.count
            }
            importID = started.id
        }
    }
}

/// Visits from Umami's API, a batch at a time, with progress.
private struct UmamiVisitsImport: View {
    let report: SiteReport
    @State private var address = ""
    @State private var withKey = true
    @State private var apiKey = ""
    @State private var username = ""
    @State private var password = ""
    @State private var websites: [(id: String, name: String, domain: String)] = []
    @State private var website = ""
    @State private var progress: UmamiVisitsStep?
    @State private var totals = (pageviews: 0, visits: 0)
    @State private var stopping = false
    @State private var finished = false
    @State private var change = Change()

    private var credentials: [String: String] {
        withKey ? ["url": address, "apiKey": apiKey] : ["url": address, "username": username, "password": password]
    }

    var body: some View {
        Form {
            Section {
                TextField("Umami address, like https://stats.example.com", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("Sign in with", selection: $withKey) {
                    Text("API key").tag(true)
                    Text("Username and password").tag(false)
                }
                if withKey {
                    SecureField("API key", text: $apiKey)
                } else {
                    TextField("Username", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password)
                }
                Button("Find My Websites") {
                    Task { await change.run { () throws(RunlightError) in websites = try await report.client.umamiWebsites(credentials: credentials); website = websites.first?.id ?? "" } }
                }
                .disabled(address.isEmpty || (withKey ? apiKey.isEmpty : username.isEmpty || password.isEmpty) || change.running)
            } footer: {
                Text("In Umami, create an API key under Settings, API keys. Stock self-hosted Umami has no API keys, so sign in with your username and password instead. Either one is used for this import only and never saved.")
            }
            if !websites.isEmpty {
                Section {
                    Picker("Website", selection: $website) {
                        ForEach(websites, id: \.id) { Text("\($0.name) (\($0.domain))").tag($0.id) }
                    }
                    if let progress, !finished {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                            Text("\(progress.done.formatted(.number)) of \(progress.total.formatted(.number)) visits")
                        }
                        Button("Stop") { stopping = true }
                    } else {
                        Button("Import Visits") { Task { await run() } }.disabled(website.isEmpty || change.running)
                    }
                    if finished {
                        Label("Finished: \(totals.visits.formatted(.number)) visits and \(totals.pageviews.formatted(.number)) pageviews.", systemImage: "checkmark").foregroundStyle(Dash.good)
                    }
                }
            }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("From Umami")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func run() async {
        stopping = false
        finished = false
        totals = (0, 0)
        var cursor: String?
        await change.run { () throws(RunlightError) in
            repeat {
                let step = try await report.client.importUmamiVisits(site: report.key.site, credentials: credentials, website: website, cursor: cursor)
                // A step that hands back the cursor it was given would go round for ever.
                if step.cursor != nil, step.cursor == cursor { throw ImportFile.stuck }
                progress = step
                totals.pageviews += step.pageviews
                totals.visits += step.visits
                cursor = step.cursor
            } while cursor != nil && !stopping
            finished = cursor == nil
            progress = nil
            await report.load()
        }
    }
}

/// Visits from a CSV file: Umami's export or Runlight's own columns, oldest first, 2,000 rows at a time.
private struct CSVVisitsImport: View {
    let report: SiteReport
    @State private var choosing = false
    @State private var file: (name: String, format: CSVVisits.Format, rows: [[String: String]])?
    @State private var sent = 0
    @State private var totals = (pageviews: 0, visits: 0, skipped: 0)
    @State private var finished = false
    @State private var change = Change()

    var body: some View {
        Form {
            Section {
                if change.running && file == nil {
                    ProgressView { Text("Reading the file") }
                } else {
                    Button { choosing = true } label: { Label(file == nil ? "Choose a CSV File" : "Choose Another File", systemImage: "tablecells") }
                        .disabled(change.running)
                }
            } footer: {
                Text("Use the CSV from Umami's data export, or a file with a row for each pageview in Runlight's visit format. Importing the same file again is safe, since rows already brought in are replaced.")
            }
            if let file {
                Section {
                    Text("\(file.name) is \(file.format == .umami ? "an Umami export" : "in Runlight's visit format") with \(file.rows.count.formatted(.number)) rows.")
                    if change.running {
                        ProgressView(value: Double(sent), total: Double(max(file.rows.count, 1))) {
                            Text("\(sent.formatted(.number)) of \(file.rows.count.formatted(.number)) rows sent, \(totals.pageviews.formatted(.number)) pageviews so far")
                        }
                    } else if finished {
                        Label("Finished: \(totals.visits.formatted(.number)) visits and \(totals.pageviews.formatted(.number)) pageviews.", systemImage: "checkmark").foregroundStyle(Dash.good)
                        if totals.skipped > 0 {
                            Text("\(totals.skipped.formatted(.number)) rows were left out because they came after Runlight's own first visit, fell before what this site keeps, or were not a pageview or a named event.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Button("Import Visits") { Task { await send(file) } }
                    }
                }
            }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("From a CSV file")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            guard case .success(let url) = result else { return }
            finished = false
            change.failure = nil
            file = nil
            Task {
                await change.run { () throws(RunlightError) in
                    let rows = try await ImportFile.rows(url)
                    guard let format = CSVVisits.format(Array(rows.first?.keys ?? [:].keys)) else {
                        throw .local("That file isn't an Umami export or in Runlight's visit format.")
                    }
                    file = (url.lastPathComponent, format, rows)
                }
            }
        }
    }

    private func send(_ file: (name: String, format: CSVVisits.Format, rows: [[String: String]])) async {
        guard let batches = CSVVisits.batches(file.rows, file.format) else {
            change.failure = .local("More than \(CSVVisits.batch.formatted(.number)) rows share one moment, more than one batch can hold.")
            return
        }
        sent = 0
        totals = (0, 0, file.rows.count - batches.reduce(0) { $0 + $1.count })
        await change.run { () throws(RunlightError) in
            var secret: String?
            for batch in batches {
                let step = try await report.client.importCSVVisits(site: report.key.site, rows: batch, secret: secret)
                secret = step.secret ?? secret
                sent += batch.count
                totals.pageviews += step.pageviews
                totals.visits += step.visits
                totals.skipped += step.skipped
            }
            finished = true
            await report.load()
        }
    }
}

/// Short links from another service, a few at a time with progress, or from a CSV file.
private struct LinksImport: View {
    let report: SiteReport

    private struct Service: Identifiable {
        let id: String
        let name: String
        let help: String
        let fields: [(name: String, label: String, secret: Bool)]
    }

    private static let services = [
        Service(id: "umami", name: "Umami", help: "In Umami, create an API key under Settings, API keys. Stock self-hosted Umami has no API keys, so sign in with your username and password instead.",
                fields: [("url", "Umami address", false)]),
        Service(id: "dub", name: "Dub", help: "In Dub, create an API key under Settings, API Keys, with read access to links and analytics. Every click comes across on Business plans, daily counts on Pro, links only on Free.",
                fields: [("apiKey", "API key", true)]),
        Service(id: "bitly", name: "Bitly", help: "In Bitly, go to Settings, API, enter your password, and generate a token. Bitly keeps daily counts only, as far back as your plan allows (none on Free).",
                fields: [("token", "Access token", true)]),
        Service(id: "shortio", name: "Short.io", help: "In Short.io, open Integrations and API and create a secret API key (a public key cannot read links). Short.io allows 60 statistics requests a minute, so this import paces itself.",
                fields: [("apiKey", "API key", true)]),
        Service(id: "rebrandly", name: "Rebrandly", help: "In Rebrandly, create an API key under Settings, API keys. Rebrandly shares only total clicks, so links come across without history.",
                fields: [("apiKey", "API key", true), ("workspace", "Workspace id (optional)", false)]),
        Service(id: "csv", name: "CSV", help: "Use the columns name and url, plus slug and domain when you have them.", fields: []),
    ]

    @State private var source = "umami"
    @State private var umamiWithKey = true
    @State private var values: [String: String] = [:]
    @State private var choosing = false
    @State private var step: LinkImportStep?
    @State private var totals = (links: 0, clicks: 0, skipped: 0)
    @State private var failed: [String] = []
    @State private var stopping = false
    @State private var finished = false
    @State private var change = Change()

    private var service: Service { Self.services.first { $0.id == source }! }

    private var fields: [(name: String, label: String, secret: Bool)] {
        guard source == "umami" else { return service.fields }
        return service.fields + (umamiWithKey ? [("apiKey", "API key", true)] : [("username", "Username", false), ("password", "Password", true)])
    }

    var body: some View {
        Form {
            Section {
                Picker("Import from", selection: $source) {
                    ForEach(Self.services) { Text($0.name).tag($0.id) }
                }
                if source == "umami" {
                    Picker("Sign in with", selection: $umamiWithKey) {
                        Text("API key").tag(true)
                        Text("Username and password").tag(false)
                    }
                }
                ForEach(fields, id: \.name) { field in
                    if field.secret {
                        SecureField(field.label, text: binding(field.name))
                    } else {
                        TextField(field.label, text: binding(field.name)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
            } footer: {
                Text("\(service.help) Your key or password is used for this import only and never saved.")
            }
            Section {
                if let step, change.running {
                    ProgressView(value: Double(step.done), total: Double(max(step.total ?? step.done, 1))) {
                        Text("Importing \(step.done.formatted(.number))\(step.total.map { " of \($0.formatted(.number))" } ?? "") links")
                    }
                    Button("Stop") { stopping = true }
                } else if change.running {
                    ProgressView()
                } else if source == "csv" {
                    Button { choosing = true } label: { Label("Choose a CSV File", systemImage: "tablecells") }
                } else {
                    Button("Start Import") { Task { await run() } }
                        .disabled(fields.contains { !$0.label.contains("optional") && (values[$0.name] ?? "").isEmpty })
                }
                if finished {
                    Label("Finished: \(totals.links.formatted(.number)) links and \(totals.clicks.formatted(.number)) clicks imported, \(totals.skipped.formatted(.number)) already here.", systemImage: "checkmark")
                        .foregroundStyle(Dash.good)
                } else if stopping, !change.running, step != nil {
                    Text("Stopped. Start again to carry on; links already imported are skipped.").font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Links on the service's own domain (bit.ly, dub.sh, rebrand.ly, short.gy) move to this install's link address with the same slug; branded domains are added under Custom domains.")
            }
            if !failed.isEmpty {
                Section("These could not be imported") {
                    ForEach(failed, id: \.self) { Text($0).font(.footnote) }
                }
            }
            FailureRow(failure: change.failure)
        }
        .navigationTitle("Import links")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            guard case .success(let url) = result else { return }
            Task {
                finished = false
                failed = []
                await change.run { () throws(RunlightError) in
                    let rows = try await ImportFile.rows(url)
                    let result = try await report.client.importLinks(site: report.key.site, rows: rows)
                    totals = (result.created, 0, 0)
                    failed = result.failed.map { "Row \($0.row): \($0.reason)" }
                    finished = true
                    await report.load()
                }
            }
        }
    }

    private func binding(_ name: String) -> Binding<String> {
        Binding(get: { values[name] ?? "" }, set: { values[name] = $0 })
    }

    private func run() async {
        stopping = false
        finished = false
        failed = []
        totals = (0, 0, 0)
        let credentials = Dictionary(uniqueKeysWithValues: fields.map { ($0.name, values[$0.name] ?? "") })
        var cursor: String?
        var done = 0
        await change.run { () throws(RunlightError) in
            repeat {
                let next = try await report.client.importLinksStep(site: report.key.site, source: source, credentials: credentials, cursor: cursor, done: done)
                // A step that hands back the cursor it was given would go round for ever.
                if next.cursor != nil, next.cursor == cursor { throw ImportFile.stuck }
                step = next
                done = next.done
                cursor = next.cursor
                totals.links += next.links
                totals.clicks += next.clicks
                totals.skipped += next.skipped
                failed += next.failed.map { "/\($0.slug): \($0.reason)" }
            } while cursor != nil && !stopping
            finished = cursor == nil
            await report.load()
        }
        step = nil
    }
}
