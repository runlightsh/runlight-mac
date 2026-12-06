import SwiftUI

/// The address and token form. Return moves from the address to the token and then connects.
struct ConnectView: View {
    /// What the form starts with: empty, or the public demo filled in.
    enum Start: String, Identifiable {
        case blank, demo
        var id: String { rawValue }
    }

    var start: Start = .blank

    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var token = ""
    @State private var step: ConnectStep?
    @State private var error: ConnectError?
    @FocusState private var focus: ConnectError.Field?

    static let tokenHelp = URL(string: "https://runlight.sh/docs/api/")!

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("analytics.example.com", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focus, equals: .address)
                        .onSubmit { focus = .token }
                } header: {
                    Text("Address")
                } footer: {
                    if let error, error.field == .address { ErrorText(error.message) }
                }
                Section {
                    SecureField("rl_…", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($focus, equals: .token)
                        .onSubmit(connect)
                } header: {
                    Text("Read-only token")
                } footer: {
                    if let error, error.field == .token {
                        ErrorText(error.message)
                    } else if start == .demo {
                        Text("The demo at try.runlight.sh has a year of made-up visits to one site, and its token, demo, can only read.")
                    } else {
                        Link("Make one in your dashboard under Settings, MCP & API.", destination: Self.tokenHelp)
                    }
                }
                Section {
                    Button(action: connect) {
                        HStack(spacing: 8) {
                            if step != nil { ProgressView() }
                            Text(step?.label ?? "Connect")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(step != nil)
                }
            }
            .navigationTitle(start == .demo ? "Try the Demo" : "Connect an Install")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(step != nil)
                }
            }
            .animation(.default, value: error)
            .animation(.default, value: step)
            .onChange(of: address) { if error?.field == .address { error = nil } }
            .onChange(of: token) { if error?.field == .token { error = nil } }
            .onAppear {
                if start == .demo {
                    address = "try.runlight.sh"
                    token = "demo"
                } else {
                    focus = .address
                }
            }
        }
        .interactiveDismissDisabled(step != nil)
    }

    private func connect() {
        guard step == nil else { return }
        error = nil
        focus = nil
        Task { @MainActor in
            do throws(ConnectError) {
                try await model.connect(address: address, token: token) { self.step = $0 }
                step = nil
                dismiss()
            } catch {
                step = nil
                self.error = error
                focus = error.field
            }
        }
    }
}

/// A form error, in the colour for something wrong.
struct ErrorText: View {
    let message: String
    init(_ message: String) { self.message = message }

    var body: some View {
        Label(message, systemImage: "exclamationmark.circle")
            .foregroundStyle(Palette.down)
    }
}
