import SwiftUI

/// Adds or changes a goal, with the same fields as the dashboard's goal form, and removes one.
struct GoalEditor: View {
    let report: SiteReport
    let goal: Goal?
    @Environment(\.dismiss) private var dismiss
    @State private var input: GoalInput
    @State private var valueText: String
    @State private var saving = false
    @State private var failure: RunlightError?
    @State private var confirmingDelete = false

    init(report: SiteReport, goal: Goal?) {
        self.report = report
        self.goal = goal
        let input = goal.map(GoalInput.init) ?? GoalInput()
        _input = State(initialValue: input)
        _valueText = State(initialValue: input.value.map { $0.formatted(.number.grouping(.never)) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, like Signed up", text: $input.name)
                }
                Section {
                    Picker("Counts", selection: $input.kind) {
                        Text("An event").tag("event")
                        Text("A page").tag("page")
                        Text("A click").tag("click")
                    }
                    .pickerStyle(.segmented)
                    if input.kind == "click" {
                        Picker("Match the click by", selection: Binding(get: { input.clickBy ?? "selector" }, set: { input.clickBy = $0 })) {
                            Text("CSS selector").tag("selector")
                            Text("Link address").tag("link")
                        }
                    }
                    TextField(matchPrompt, text: $input.match)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                } footer: {
                    Text(matchHelp)
                }
                Section("Revenue") {
                    Picker("Each conversion is worth", selection: $input.valueMode) {
                        Text("Nothing").tag("none")
                        Text("A fixed amount").tag("fixed")
                        if input.kind == "event" { Text("An event property").tag("prop") }
                    }
                    if input.valueMode == "fixed" {
                        LabeledContent("Amount") {
                            TextField("25", text: $valueText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                    }
                    if input.valueMode == "prop" {
                        LabeledContent("Property") {
                            TextField("revenue", text: Binding(get: { input.valueProp ?? "" }, set: { input.valueProp = $0 }))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    if input.valueMode != "none" {
                        LabeledContent("Currency") {
                            TextField("USD", text: $input.currency)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
                if let failure {
                    Section { ErrorText(failure.message) }
                }
                if let goal {
                    Section {
                        Button("Delete Goal", role: .destructive) { confirmingDelete = true }
                            .confirmationDialog("Delete \u{201C}\(goal.name)\u{201D}?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                                Button("Delete Goal", role: .destructive) { Task { await remove(goal) } }
                            } message: {
                                Text("Its conversions stop showing. The visits and events it counted stay.")
                            }
                    }
                }
            }
            .navigationTitle(goal == nil ? "New Goal" : "Edit Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("Save") { Task { await save() } }.disabled(!ready) }
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private var ready: Bool {
        !input.name.trimmingCharacters(in: .whitespaces).isEmpty && !input.match.trimmingCharacters(in: .whitespaces).isEmpty
            && (input.valueMode != "fixed" || Double(valueText.replacingOccurrences(of: ",", with: ".")) != nil)
    }

    private var matchPrompt: String {
        switch input.kind {
        case "page": "Page path, like /thanks"
        case "click": input.clickBy == "link" ? "Link address, like /pricing" : "Selector, like .signup-button"
        default: "Event name, like Signup"
        }
    }

    private var matchHelp: String {
        switch input.kind {
        case "page": "A visit converts when it opens this page. A * matches any part of a path, like /blog/*."
        case "click": "A visit converts when someone clicks something that matches."
        default: "A visit converts when the site sends this event."
        }
    }

    private func save() async {
        saving = true
        failure = nil
        var sending = input
        sending.name = sending.name.trimmingCharacters(in: .whitespaces)
        sending.match = sending.match.trimmingCharacters(in: .whitespaces)
        if sending.kind != "click" { sending.clickBy = nil } else if sending.clickBy == nil { sending.clickBy = "selector" }
        if sending.kind != "event", sending.valueMode == "prop" { sending.valueMode = "none" }
        sending.value = sending.valueMode == "fixed" ? Double(valueText.replacingOccurrences(of: ",", with: ".")) : nil
        if sending.valueMode != "prop" { sending.valueProp = nil }
        sending.currency = sending.currency.trimmingCharacters(in: .whitespaces).uppercased()
        if sending.currency.isEmpty { sending.currency = "USD" }
        do throws(RunlightError) {
            try await report.saveGoal(id: goal?.id, sending)
            dismiss()
        } catch {
            failure = error
        }
        saving = false
    }

    private func remove(_ goal: Goal) async {
        saving = true
        do throws(RunlightError) {
            try await report.deleteGoal(id: goal.id)
            dismiss()
        } catch {
            failure = error
        }
        saving = false
    }
}

/// Adds or changes a funnel: a name and two to eight steps, each a page or an event, in the order a visit takes them.
struct FunnelEditor: View {
    let report: SiteReport
    let funnel: FunnelsResponse.Funnel?
    @Environment(\.dismiss) private var dismiss
    @State private var input: FunnelInput
    @State private var saving = false
    @State private var failure: RunlightError?
    @State private var confirmingDelete = false

    init(report: SiteReport, funnel: FunnelsResponse.Funnel?) {
        self.report = report
        self.funnel = funnel
        _input = State(initialValue: funnel.map(FunnelInput.init) ?? FunnelInput())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, like Sign up", text: $input.name)
                }
                Section {
                    ForEach($input.steps) { $step in
                        let index = input.steps.firstIndex { $0.id == step.id } ?? 0
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Step \(index + 1)").font(.subheadline.weight(.semibold))
                                Spacer()
                                Picker("Kind", selection: $step.kind) {
                                    Text("Page").tag("page")
                                    Text("Event").tag("event")
                                }
                                .pickerStyle(.segmented)
                                .fixedSize()
                            }
                            TextField(step.kind == "page" ? "Page path, like /pricing" : "Event name, like Signup", text: $step.match)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.body.monospaced())
                        }
                        .padding(.vertical, 4)
                    }
                    .onDelete { offsets in
                        guard input.steps.count - offsets.count >= 2 else { return }
                        input.steps.remove(atOffsets: offsets)
                    }
                    .onMove { input.steps.move(fromOffsets: $0, toOffset: $1) }
                    if input.steps.count < 8 {
                        Button {
                            input.steps.append(.init())
                        } label: {
                            Label("Add a Step", systemImage: "plus")
                        }
                    }
                } header: {
                    HStack {
                        Text("Steps")
                        Spacer()
                        EditButton().font(.footnote).textCase(nil)
                    }
                } footer: {
                    Text("A visit counts at a step once it has reached every step before it, in order. A * matches any part of a path.")
                }
                if let failure {
                    Section { ErrorText(failure.message) }
                }
                if let funnel {
                    Section {
                        Button("Delete Funnel", role: .destructive) { confirmingDelete = true }
                            .confirmationDialog("Delete \u{201C}\(funnel.name)\u{201D}?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                                Button("Delete Funnel", role: .destructive) { Task { await remove(funnel) } }
                            }
                    }
                }
            }
            .navigationTitle(funnel == nil ? "New Funnel" : "Edit Funnel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("Save") { Task { await save() } }.disabled(!ready) }
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private var ready: Bool {
        !input.name.trimmingCharacters(in: .whitespaces).isEmpty && input.steps.count >= 2
            && input.steps.allSatisfy { !$0.match.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private func save() async {
        saving = true
        failure = nil
        var sending = input
        sending.name = sending.name.trimmingCharacters(in: .whitespaces)
        sending.steps = sending.steps.map { var step = $0; step.match = step.match.trimmingCharacters(in: .whitespaces); return step }
        do throws(RunlightError) {
            try await report.saveFunnel(id: funnel?.id, sending)
            dismiss()
        } catch {
            failure = error
        }
        saving = false
    }

    private func remove(_ funnel: FunnelsResponse.Funnel) async {
        saving = true
        do throws(RunlightError) {
            try await report.deleteFunnel(id: funnel.id)
            dismiss()
        } catch {
            failure = error
        }
        saving = false
    }
}

/// A short link: its address to copy or share and its clicks, and, for a connection that may make changes, its
/// destination, name, slug, and domain to change, or the link to remove. With no link, it adds one.
struct LinkEditor: View {
    let report: SiteReport
    let link: ShortLink?
    @Environment(\.dismiss) private var dismiss
    @State private var input: LinkInput
    @State private var saving = false
    @State private var failure: RunlightError?
    @State private var confirmingDelete = false
    @State private var copied = false

    init(report: SiteReport, link: ShortLink?) {
        self.report = report
        self.link = link
        _input = State(initialValue: link.map(LinkInput.init) ?? LinkInput())
    }

    var body: some View {
        NavigationStack {
            Form {
                if let link, let short = report.links?.shortURL(for: link) {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(short.absoluteString.replacingOccurrences(of: "https://", with: ""))
                                .font(.body.monospaced().weight(.medium))
                                .textSelection(.enabled)
                            Text("\((link.clicks ?? 0).formatted(.number)) clicks by \((link.visitors ?? 0).formatted(.number)) visitors, \(report.query.title.lowercased())")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            UIPasteboard.general.url = short
                            copied = true
                        } label: {
                            Label(copied ? "Copied" : "Copy Link", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        ShareLink(item: short) { Label("Share Link", systemImage: "square.and.arrow.up") }
                    }
                }
                if let link { LinkClicksSection(report: report, link: link) }
                if report.canEdit {
                    Section {
                        TextField("Destination, like https://example.com/sale", text: $input.url)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Name (optional)", text: $input.name)
                    }
                    Section {
                        HStack(spacing: 2) {
                            Text("/").foregroundStyle(.secondary)
                            TextField(link == nil ? "random" : "slug", text: $input.slug)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .font(.body.monospaced())
                        if let domains = report.links?.domains, !domains.isEmpty {
                            Picker("Domain", selection: $input.domain) {
                                Text(ownDomain).tag("")
                                ForEach(domains, id: \.self) { Text($0).tag($0) }
                            }
                        }
                    } footer: {
                        Text(input.slug.trimmingCharacters(in: .whitespaces).isEmpty
                             ? "Leave the slug empty and Runlight picks a short random one."
                             : "The short link will be \(preview).")
                    }
                    if let failure {
                        Section { ErrorText(failure.message) }
                    }
                    if let link {
                        Section {
                            Button("Delete Link", role: .destructive) { confirmingDelete = true }
                                .confirmationDialog("Delete /\(link.slug)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                                    Button("Delete Link", role: .destructive) { Task { await remove(link) } }
                                } message: {
                                    Text("Anyone who opens it afterwards gets a page that is not there.")
                                }
                        }
                    }
                } else if let link {
                    Section("Goes to") {
                        Text(link.url).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle(link == nil ? "New Link" : (link?.name.isEmpty == false ? link!.name : "Link"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(report.canEdit ? "Cancel" : "Done") { dismiss() } }
                if report.canEdit {
                    ToolbarItem(placement: .confirmationAction) {
                        if saving { ProgressView() } else { Button("Save") { Task { await save() } }.disabled(!ready) }
                    }
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private var ownDomain: String {
        URL(string: report.links?.prefix ?? "")?.host() ?? "This install"
    }

    private var preview: String {
        let slug = input.slug.trimmingCharacters(in: .whitespaces).isEmpty ? "random" : input.slug.trimmingCharacters(in: .whitespaces)
        if input.domain.isEmpty {
            return "\((report.links?.prefix ?? "").replacingOccurrences(of: "https://", with: ""))/\(slug)"
        }
        return "\(input.domain)/\(slug)"
    }

    private var ready: Bool {
        let url = input.url.trimmingCharacters(in: .whitespaces)
        return !url.isEmpty && (link == nil || input != LinkInput(link!))
    }

    private func save() async {
        saving = true
        failure = nil
        var sending = input
        let url = sending.url.trimmingCharacters(in: .whitespaces)
        if !url.contains("://") { sending.url = "https://\(url)" }
        do throws(RunlightError) {
            try await report.saveLink(id: link?.id, sending)
            dismiss()
        } catch {
            failure = error
        }
        saving = false
    }

    private func remove(_ link: ShortLink) async {
        saving = true
        do throws(RunlightError) {
            try await report.deleteLink(id: link.id)
            dismiss()
        } catch {
            failure = error
        }
        saving = false
    }
}
