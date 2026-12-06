import SwiftUI

/// The connected installs: how each is doing, and adding another.
struct ConnectionsView: View {
    @Environment(PhoneModel.self) private var model
    @State private var adding = false

    var body: some View {
        List {
            Section {
                ForEach(model.connections) { state in
                    NavigationLink {
                        ConnectionDetailView(id: state.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(state.connection.name)
                                Text("Runlight \(state.connection.version), \(state.sites.count == 1 ? "1 site" : "\(state.sites.count) sites")")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            StatusBadge(status: state.status)
                        }
                    }
                }
            } footer: {
                Text("Tokens are kept in this iPhone's Keychain and are only ever sent to their own install.")
            }
        }
        .navigationTitle("Connections")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    adding = true
                } label: {
                    Label("Add Connection", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $adding) { ConnectView() }
    }
}

/// One install: its details, checking it again, a new token, and removing it.
struct ConnectionDetailView: View {
    let id: UUID

    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var replacing = false
    @State private var confirmingRemove = false

    var body: some View {
        if let state = model.connections.first(where: { $0.id == id }) {
            List {
                Section {
                    LabeledContent("Address", value: state.connection.baseURL.absoluteString)
                    LabeledContent("Runlight", value: state.connection.version)
                    LabeledContent("Sites", value: state.sites.count.formatted())
                    LabeledContent("Status") { StatusBadge(status: state.status) }
                    if let checked = state.lastChecked {
                        LabeledContent("Last checked", value: checked.formatted(.relative(presentation: .named)))
                    }
                } footer: {
                    if case .problem(let message) = state.status { ErrorText(message) }
                }
                Section {
                    Button {
                        Task { await model.check(id) }
                    } label: {
                        Label("Check Now", systemImage: "arrow.clockwise")
                    }
                    .disabled(state.status == .checking)
                    Button {
                        replacing = true
                    } label: {
                        Label("Replace Token", systemImage: "key")
                    }
                }
                Section {
                    Button(role: .destructive) {
                        confirmingRemove = true
                    } label: {
                        Label("Remove Connection", systemImage: "trash")
                    }
                }
            }
            .navigationTitle(state.connection.name)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $replacing) { ReplaceTokenView(id: id) }
            .confirmationDialog("Remove \(state.connection.name)?", isPresented: $confirmingRemove, titleVisibility: .visible) {
                Button("Remove Connection", role: .destructive) {
                    dismiss()
                    model.remove(id)
                }
            } message: {
                Text("Its sites leave this iPhone. The token keeps working on the install until you delete it there.")
            }
        }
    }
}

/// A new token for an existing connection, checked before it replaces the old one.
struct ReplaceTokenView: View {
    let id: UUID

    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var working = false
    @State private var error: ConnectError?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("rl_…", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($focused)
                        .onSubmit(save)
                } header: {
                    Text("Read-only token")
                } footer: {
                    if let error { ErrorText(error.message) }
                }
            }
            .navigationTitle("Replace Token")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else { Button("Save", action: save) }
                }
            }
            .onAppear { focused = true }
            .onChange(of: token) { error = nil }
        }
        .interactiveDismissDisabled(working)
    }

    private func save() {
        guard !working else { return }
        working = true
        Task { @MainActor in
            do throws(ConnectError) {
                try await model.replaceToken(id, with: token)
                working = false
                dismiss()
            } catch {
                working = false
                self.error = error
            }
        }
    }
}

/// Connected, checking, or what's wrong, in the words the Mac app uses.
struct StatusBadge: View {
    let status: ConnectionStatus

    var body: some View {
        HStack(spacing: 6) {
            if status == .checking {
                ProgressView().controlSize(.mini)
            } else {
                Circle().fill(tint).frame(width: 7, height: 7)
            }
            Text(status.label)
        }
        .font(.subheadline)
        .foregroundStyle(status == .checking ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint))
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch status {
        case .ok: Palette.up
        case .checking, .offline: .secondary
        case .tokenRejected, .tokenMissing, .problem: Palette.down
        }
    }
}

extension ConnectionStatus {
    var label: String {
        switch self {
        case .ok: "Connected"
        case .checking: "Checking"
        case .tokenRejected: "Token rejected"
        case .tokenMissing: "Token missing"
        case .offline: "Offline"
        case .problem: "Unreachable"
        }
    }
}
