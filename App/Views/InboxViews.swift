import SwiftUI
import ShipkeyKit

// The line a list shows when it has nothing in it.
struct Quiet: View {
    let text: LocalizedStringKey

    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "checkmark.circle") }
            .font(.footnote).foregroundStyle(Theme.muted)
    }
}

// The agents (environments) that hold credentials from a gateway, from the gateway menu. Listing them takes a signature.
struct AgentsView: View {
    let api: String
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            IssuerContent(api: api).screen()
        }
        .background(Theme.background)
        .refreshable { await model.refresh() }
        .navigationTitle("Agents")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// The environments a gateway has granted to, which the app calls agents, behind a signature; each can be revoked.
struct IssuerContent: View {
    let api: String
    @Environment(AppModel.self) private var model
    @State private var grants: [GrantRequest]?
    @State private var working = false
    @State private var problem: String?
    @State private var revoking: EnvironmentRow?

    struct EnvironmentRow: Identifiable, Hashable {
        var id: String { name }
        let name: String
        let grant: String           // a grant of it: revoking is asked through one
        let live: Int
        let until: String?
    }

    private var environments: [EnvironmentRow] {
        let live = (grants ?? []).filter { $0.status == "issued" || $0.status == "approved" }
        return Dictionary(grouping: live, by: \.env).map { name, items in
            EnvironmentRow(name: name, grant: items[0].id, live: items.count, until: items.compactMap(\.expiresAt).max())
        }.sorted { $0.name < $1.name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            if let issuer = model.pairedIssuer(api) {
                IssuerHeader(name: issuer.name, host: issuer.host, known: true)
                environmentsCard(issuer)
                if let problem { Notice(text: problem) }
            }
        }
        .alert("Revoke this agent?", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }), presenting: revoking) { environment in
            Button("Revoke \(environment.name)", role: .destructive) { Task { await revoke(environment) } }
        } message: { _ in
            Text("Every grant of this agent ends now and it must be approved again before it gets new credentials.")
        }
    }

    @ViewBuilder
    private func environmentsCard(_ issuer: PairedIssuer) -> some View {
        Block(title: "Agents", spacing: 10) {
            if grants == nil {
                Text("The agents that hold credentials from this gateway. Listing them takes your signature.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                Button { Task { await list() } } label: {
                    if working { ProgressView().tint(Theme.green) } else { Label("Show agents", systemImage: Biometry.symbol) }
                }
                .buttonStyle(QuietButtonStyle(color: Theme.green))
                .disabled(working)
                .padding(.top, 4)
            } else if environments.isEmpty {
                Quiet(text: "No agent holds a live grant.")
            } else {
                ForEach(environments) { environment in
                    if environment.id != environments.first?.id { Rule() }
                    HStack(spacing: 12) {
                        AgentAvatar(name: environment.name, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(environment.name).font(.callout.monospaced().weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            Text("\(environment.live) live grants").font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 8)
                        Button("Revoke") { revoking = environment }
                            .buttonStyle(PillButtonStyle(color: Theme.danger))
                            .disabled(working)
                    }
                }
            }
        }
    }

    private var issuerClient: IssuerClient? {
        URL(string: api).map { IssuerClient(api: $0, transport: model.transport) }
    }

    // One signed action. An issuer whose passkeys this build may not use sends the owner to its own page.
    private func signed(_ options: () async throws -> AssertionOptions, then send: (AssertionCredential) async throws -> Void) async {
        working = true
        problem = nil
        defer { working = false }
        do {
            let asked = try await options()
            guard model.canSign(asked) else {
                problem = String(localized: "This build cannot sign for this issuer. Use the issuer's own page.")
                return
            }
            try await send(try await model.sign(asked, at: URL(string: api)?.host))
        } catch SignError.cancelled {
        } catch SignError.unavailable(let reason) {
            problem = String(localized: "The system could not use a passkey here.") + " " + reason
        } catch {
            problem = describe(error)
        }
    }

    private func list() async {
        guard let client = issuerClient else { return }
        await signed({ try await client.listOptions() }) { grants = try await client.list(credential: $0).grants }
    }

    private func revoke(_ environment: EnvironmentRow) async {
        guard let client = issuerClient else { return }
        await signed({ try await client.revokeOptions(grant: environment.grant) }) { credential in
            try await client.revoke(grant: environment.grant, credential: credential)
            grants = grants?.filter { $0.env != environment.name }
        }
    }
}
