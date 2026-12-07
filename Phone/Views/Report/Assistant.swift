import SwiftUI

/// The AI assistant: questions about the site's numbers, answered from its reports, and changes the assistant
/// drafts (goals, funnels, email reports, share links, and invites) that only happen once confirmed here.
struct AssistantSheet: View {
    let report: SiteReport
    let siteName: String
    let openSettings: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var setup: AssistantState?
    @State private var setupFailure: RunlightError?
    @State private var turns: [Turn] = []
    @State private var question = ""
    @State private var asking = false
    @State private var notice: String?
    @FocusState private var focused: Bool

    /// One message, and the change drafted with it, if any.
    struct Turn: Identifiable {
        let id = UUID()
        let message: ChatMessage
        var draft: AssistantDraft?
        var status: Status = .pending
        var failed: String?

        enum Status { case pending, saving, done, cancelled }
    }

    private static let starters = [
        "How did this week compare with last week?",
        "Where do my visitors come from?",
        "Which pages keep people reading?",
        "What should I look at first?",
    ]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let setup, !setup.configured {
                            notSetUp
                        } else if let setupFailure {
                            if setupFailure.code == "assistant_dashboard" {
                                Text("The assistant answers people signed in to Runlight, not tokens. Connect this install with Sign in with Runlight, under Connections, to ask it questions here.")
                                    .foregroundStyle(Dash.muted)
                            } else {
                                ErrorText(setupFailure.message)
                            }
                        } else {
                            if turns.isEmpty { intro }
                            ForEach($turns) { $turn in
                                TurnView(turn: $turn, confirm: { await confirm(turn.id) })
                                    .id(turn.id)
                            }
                            if asking {
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text("Reading your numbers").font(.subheadline).foregroundStyle(Dash.muted)
                                }
                                .id("thinking")
                            }
                            if let notice {
                                Text(notice).font(.footnote).foregroundStyle(Dash.faint)
                            }
                        }
                    }
                    .padding()
                }
                .background(Dash.page)
                .onChange(of: turns.count) { _, _ in withAnimation { proxy.scrollTo(turns.last?.id, anchor: .bottom) } }
                .onChange(of: asking) { _, now in if now { withAnimation { proxy.scrollTo("thinking", anchor: .bottom) } } }
            }
            .safeAreaInset(edge: .bottom) {
                if setup?.configured == true { composer }
            }
            .navigationTitle("AI Assistant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !turns.isEmpty {
                        Button { turns = []; notice = nil } label: { Label("New chat", systemImage: "square.and.pencil") }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task {
                do throws(RunlightError) { setup = try await report.client.assistant() } catch { setupFailure = error }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Answers from \(siteName)'s latest stats.").font(.headline).foregroundStyle(Dash.ink)
            Text("Ask about your stats, or create goals, funnels, email reports, share links, and member invitations. Review and confirm each change in the chat.")
                .font(.subheadline)
                .foregroundStyle(Dash.muted)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Self.starters, id: \.self) { starter in
                    Button {
                        question = starter
                        Task { await ask() }
                    } label: {
                        Text(starter).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.dash)
                }
            }
        }
    }

    private var notSetUp: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(report.canEdit
                 ? "The assistant needs an AI service to answer with. Add a key for Anthropic, OpenAI, or Gemini, or point it at a model on your own machine."
                 : "The assistant is not set up yet. The owner or an admin can add an AI service in Settings, AI Assistant.")
                .foregroundStyle(Dash.muted)
            if report.canEdit {
                Button {
                    dismiss()
                    openSettings()
                } label: {
                    Label("Set up the assistant", systemImage: "sparkles")
                }
                .buttonStyle(.dash)
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask a question", text: $question, axis: .vertical)
                .lineLimit(1...5)
                .focused($focused)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Dash.card))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Dash.line))
                .onSubmit { Task { await ask() } }
            Button {
                Task { await ask() }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || asking ? Dash.faint : Dash.s1))
            }
            .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || asking)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func ask() async {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !asking else { return }
        question = ""
        turns.append(Turn(message: ChatMessage(role: "user", content: text)))
        asking = true
        notice = nil
        let messages = turns.suffix(20).map(\.message)
        do throws(RunlightError) {
            let answer = try await report.client.ask(site: report.key.site, messages: Array(messages), view: viewWords)
            let draft = AssistantDraft(answer.action, typed: AssistantDraft.typedEmails(turns.map(\.message)))
            let reply = answer.reply.trimmingCharacters(in: .whitespacesAndNewlines)
            turns.append(Turn(message: ChatMessage(role: "assistant", content: reply.isEmpty ? "The assistant had nothing to say." : reply), draft: draft))
            notice = answer.notice
        } catch {
            turns.append(Turn(message: ChatMessage(role: "assistant", content: error.message)))
        }
        asking = false
    }

    /// What the screen shows, in words, as the dashboard tells the assistant.
    private var viewWords: String {
        var words = report.query.title.lowercased()
        if !words.hasPrefix("this") && !words.hasPrefix("last") && words != "today" && words != "yesterday" && words != "all time" { words = "from \(words)" }
        if words.hasPrefix("last ") && !words.hasPrefix("last month") { words = "the \(words)" }
        let filters = report.query.filters.map { "\(DimensionText.title($0.dimension)) \($0.op == "not" ? "is not" : $0.op) \($0.value)" }
        return filters.isEmpty ? words : "\(words), filtered to \(filters.joined(separator: " and "))"
    }

    private func confirm(_ id: UUID) async {
        guard let index = turns.firstIndex(where: { $0.id == id }), let draft = turns[index].draft else { return }
        turns[index].status = .saving
        turns[index].failed = nil
        let site = report.key.site
        do throws(RunlightError) {
            switch draft {
            case .goal(let input): try await report.saveGoal(id: nil, input)
            case .funnel(let input): try await report.saveFunnel(id: nil, input)
            case .share(let name): try await report.client.addShare(site: site, name: name)
            case .report(let email, let frequency, let lang): try await report.client.addReport(site: site, email: email, frequency: frequency, lang: lang)
            case .invite(let email, let role): _ = try await report.client.invite(email: email, role: role, site: site)
            }
            if let index = turns.firstIndex(where: { $0.id == id }) { turns[index].status = .done }
        } catch {
            if let index = turns.firstIndex(where: { $0.id == id }) {
                turns[index].status = .pending
                turns[index].failed = error.message
            }
        }
    }
}

/// One message: the person's on the right, the assistant's on the left with its formatting, and a drafted change
/// under it to confirm or cancel.
private struct TurnView: View {
    @Binding var turn: AssistantSheet.Turn
    let confirm: () async -> Void

    var body: some View {
        let mine = turn.message.role == "user"
        VStack(alignment: mine ? .trailing : .leading, spacing: 8) {
            Text(formatted)
                .font(.body)
                .foregroundStyle(mine ? .white : Dash.ink)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(mine ? Dash.s1 : Dash.card))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(mine ? .clear : Dash.line))
                .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
            if let draft = turn.draft { DraftCard(draft: draft, turn: $turn, confirm: confirm) }
        }
    }

    private var formatted: AttributedString {
        (try? AttributedString(markdown: turn.message.content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(turn.message.content)
    }
}

private struct DraftCard: View {
    let draft: AssistantDraft
    @Binding var turn: AssistantSheet.Turn
    let confirm: () async -> Void

    var body: some View {
        Card(title: title) {
            Text(detail).font(.subheadline).foregroundStyle(Dash.muted)
            if let failed = turn.failed { ErrorText(failed) }
            switch turn.status {
            case .done:
                Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(Dash.good)
            case .cancelled:
                Text("Cancelled").foregroundStyle(Dash.faint)
            case .saving:
                ProgressView()
            case .pending:
                HStack {
                    Button { Task { await confirm() } } label: { Label("Confirm", systemImage: "checkmark") }
                        .buttonStyle(.borderedProminent)
                        .tint(Dash.s1)
                    Button("Cancel") { turn.status = .cancelled }
                        .buttonStyle(.dash)
                }
            }
        }
    }

    private var title: String {
        switch draft {
        case .goal: "Create this goal?"
        case .funnel: "Create this funnel?"
        case .share: "Make this share link?"
        case .report: "Send this email report?"
        case .invite: "Invite this person?"
        }
    }

    private var detail: String {
        switch draft {
        case .goal(let goal):
            let what = goal.kind == "page" ? "visits to \(goal.match)" : goal.kind == "click" ? "clicks on \(goal.match)" : "the \(goal.match) event"
            let worth = goal.valueMode == "fixed" ? ", worth \(Money.text(goal.value ?? 0, currency: goal.currency)) each" : goal.valueMode == "prop" ? ", worth its \(goal.valueProp ?? "") property" : ""
            return "\(goal.name): counts \(what)\(worth)."
        case .funnel(let funnel):
            return "\(funnel.name): \(funnel.steps.map(\.match).joined(separator: " then "))."
        case .share(let name):
            return "A read-only dashboard link called \(name)."
        case .report(let email, let frequency, _):
            return "\(email) gets this site's numbers \(frequency == "monthly" ? "every month" : "every week")."
        case .invite(let email, let role):
            return "\(email) joins as a \(role) of this site."
        }
    }
}
