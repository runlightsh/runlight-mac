import SwiftUI

/// Every site of every connected install, grouped by install.
struct SitesView: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        List {
            ForEach(model.connections) { state in
                Section {
                    if !state.status.isOK && state.status != .checking {
                        ConnectionProblem(state: state)
                    }
                    if state.sites.isEmpty && state.status.isOK {
                        Text("This install has no sites yet.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(state.sites) { site in
                        SiteRow(site: site)
                    }
                } header: {
                    Text(state.connection.name)
                }
            }
        }
        .refreshable { await model.checkAll() }
        .navigationTitle("Sites")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    ConnectionsView()
                } label: {
                    Label("Connections", systemImage: "server.rack")
                }
            }
        }
        .task { await model.checkAll() }
    }
}

/// One site: its name and the address it's counted on.
struct SiteRow: View {
    let site: Site

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(site.name)
                .font(.body.weight(.medium))
            if let host = site.hostnames.first {
                Text(host)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Why an install's numbers can't be fetched, and where to fix it.
struct ConnectionProblem: View {
    let state: ConnectionState

    var body: some View {
        NavigationLink {
            ConnectionDetailView(id: state.id)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.status.label)
                        .font(.body.weight(.medium))
                    Text(state.status.needsToken ? "Replace its token to see this install's sites." : "The sites below may be out of date.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.down)
            }
        }
    }
}
