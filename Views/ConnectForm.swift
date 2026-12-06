import AppKit
import SwiftUI

/// The Add Connection sheet in Settings: an address, then Sign in with Runlight, or a token pasted in.
/// Return signs in, or connects with the token once one is pasted.
struct ConnectForm: View {
    var onConnected: (ConnectionState) -> Void = { _ in }
    var onCancel: (() -> Void)?

    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var address = ""
    @State private var token = ""
    @State private var step: ConnectStep?
    /// Whether the step under way belongs to signing in, so the right button shows it.
    @State private var signingIn = false
    @State private var error: ConnectError?
    @State private var shake: CGFloat = 0
    @FocusState private var addressFocused: Bool
    @FocusState private var tokenFocused: Bool

    static let tokenHelp = URL(string: "https://runlight.sh/docs/api/")!

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            RunlightField(
                label: "Address",
                placeholder: "analytics.example.com",
                text: $address,
                error: error?.field == .address ? error?.message : nil,
                focused: $addressFocused,
                onSubmit: { if token.isEmpty { signIn() } else { tokenFocused = true } }
            )
            Button(action: signIn) {
                HStack(spacing: 6) {
                    if signingIn && step != nil {
                        Spinner()
                            .transition(.opacity.combined(with: .scale))
                    } else {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                    }
                    Text(signingIn ? step?.label ?? "Sign In with Runlight" : "Sign In with Runlight")
                        .contentTransition(.opacity)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(LampButtonStyle())
            .keyboardShortcut(token.isEmpty ? .defaultAction : nil)
            .disabled(step != nil)
            .help("Opens your Runlight in your browser to sign in and allow this app.")

            HStack(spacing: Theme.Space.s) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                Text("or paste a token")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
            .accessibilityHidden(true)

            RunlightField(
                label: "Token",
                placeholder: "rl_…",
                text: $token,
                secure: true,
                error: error?.field == .token ? error?.message : nil,
                focused: $tokenFocused,
                onSubmit: connect
            )

            SheetFooter {
                Button {
                    openURL(Self.tokenHelp)
                } label: {
                    Label("Making a read-only token", systemImage: "arrow.up.right")
                        .labelStyle(TrailingIconLabelStyle())
                }
                .buttonStyle(LinkButtonStyle())
                Spacer()
                if let onCancel {
                    Button("Cancel", action: onCancel)
                        .buttonStyle(QuietButtonStyle(compact: true))
                        .keyboardShortcut(.cancelAction)
                        .disabled(step != nil)
                }
                Button(action: connect) {
                    HStack(spacing: 6) {
                        if step != nil && !signingIn {
                            Spinner()
                                .transition(.opacity.combined(with: .scale))
                        }
                        Text(signingIn ? "Connect" : step?.label ?? "Connect")
                            .contentTransition(.opacity)
                    }
                    .frame(minWidth: 84)
                }
                .buttonStyle(QuietButtonStyle(compact: true))
                .keyboardShortcut(token.isEmpty ? nil : .defaultAction)
                .disabled(step != nil || token.isEmpty)
            }
            .animation(Theme.Motion.push, value: step)
        }
        .modifier(Shake(animatableData: shake))
        .animation(Theme.Motion.push, value: error)
        .onAppear { addressFocused = true }
        .onChange(of: address) { if error?.field == .address { error = nil } }
        .onChange(of: token) { if error?.field == .token { error = nil } }
    }

    private func signIn() {
        guard step == nil else { return }
        error = nil
        signingIn = true
        Task { @MainActor in
            do throws(ConnectError) {
                let state = try await model.signIn(address: address, anchor: NSApp.keyWindow ?? NSWindow()) { step in
                    withAnimation(Theme.Motion.push) { self.step = step }
                }
                step = nil
                signingIn = false
                onConnected(state)
            } catch {
                step = nil
                signingIn = false
                // Closing the browser's sheet is a change of mind, not something to explain.
                guard error != .signInCancelled else { return }
                withAnimation(Theme.Motion.push) { self.error = error }
                if !reduceMotion {
                    shake = 0
                    withAnimation(.easeOut(duration: 0.38)) { shake = 1 }
                }
                addressFocused = true
            }
        }
    }

    private func connect() {
        guard step == nil else { return }
        error = nil
        Task { @MainActor in
            do throws(ConnectError) {
                let state = try await model.connect(address: address, token: token) { step in
                    withAnimation(Theme.Motion.push) { self.step = step }
                }
                step = nil
                onConnected(state)
            } catch {
                step = nil
                withAnimation(Theme.Motion.push) { self.error = error }
                if !reduceMotion {
                    shake = 0
                    withAnimation(.easeOut(duration: 0.38)) { shake = 1 }
                }
                if error.field == .address { addressFocused = true } else { tokenFocused = true }
            }
        }
    }
}

/// Text that reads as a link: secondary until hovered, then the lamp colour, underlined.
struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hovering { hovering in
            configuration.label
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hovering ? AnyShapeStyle(Theme.lamp) : AnyShapeStyle(.secondary))
                .opacity(configuration.isPressed ? 0.7 : 1)
        }
    }
}

/// A label with its icon after the text, for links that leave the app.
struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.title
            configuration.icon.font(.system(size: 8, weight: .bold))
        }
    }
}

/// Tracks the pointer over its content and hands the state to it, animated.
struct Hovering<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @State private var hovering = false

    var body: some View {
        content(hovering)
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(Theme.Motion.hover) { hovering = inside } }
    }
}
