import SwiftUI

/// The first screen: what the app does, and the way in.
struct WelcomeView: View {
    @State private var connecting: ConnectView.Start?

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            RunlightMark(size: 72, glowing: true)
                .padding(.bottom, 28)
            Text("Connect your Runlight")
                .font(.title2.weight(.semibold))
                .padding(.bottom, 10)
            Text("Add an install's address and a read-only token to see today's numbers for every site.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Spacer()
            VStack(spacing: 12) {
                Button {
                    connecting = .blank
                } label: {
                    Label("Connect an Install", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    connecting = .demo
                } label: {
                    Label("Try the Demo", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .frame(maxWidth: 420)
            Link(destination: ConnectView.tokenHelp) {
                Label("Making a read-only token", systemImage: "arrow.up.right")
                    .font(.footnote)
            }
            .padding(.top, 20)
            .padding(.bottom, 8)
        }
        .padding(.horizontal, 24)
        .sheet(item: $connecting) { start in
            ConnectView(start: start)
        }
        #if DEBUG
        // `-OpenConnect blank` or `-OpenConnect demo` opens the form on launch, for the Simulator.
        .onAppear { connecting = UserDefaults.standard.string(forKey: "OpenConnect").flatMap(ConnectView.Start.init(rawValue:)) }
        #endif
    }
}
