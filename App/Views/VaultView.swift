import SwiftUI
import ShipkeyKit
import UIKit

// The password manager behind a gateway (docs/design.md, "Password manager to gateway"). The provisioner reads the
// owner's vault with a service account and writes what changed into the gateway. This screen connects the vault,
// keeps the mapping, and holds the plans for keys that are created and rotated for the owner. Every change is
// signed; a pasted token or key leaves the phone only sealed to the provisioner and is not kept here.
struct VaultView: View {
    let api: String                     // the paired issuer
    @Environment(AppModel.self) private var model
    @State private var client: DeviceClient?
    @State private var state: VaultState?
    @State private var loaded = false
    @State private var working = false
    @State private var problem: String?
    @State private var editing = false
    @State private var planning = false
    @State private var disconnecting = false
    @State private var removing: KeyPlan?
    @State private var page: BrowserPage?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let issuer = model.pairedIssuer(api) { IssuerHeader(name: issuer.name, host: issuer.host, known: true) }
                if let state {
                    if let vault = state.vault, !editing {
                        connected(vault)
                        plans(state, vault)
                    } else {
                        VaultSetup(state: state, current: state.vault, working: working, demo: model.demo, cancel: state.vault == nil ? nil : { editing = false }) { request in
                            Task { await connect(request) }
                        }
                    }
                } else if loaded {
                    Card {
                        Text("No password manager here").font(.headline).foregroundStyle(Theme.text)
                        Text("This issuer has no provisioner that syncs a vault into its gateway.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                }
                if let problem { Notice(text: problem) }
            }
            .padding(16)
        }
        .background(Theme.background)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load() }
        .navigationTitle("Password manager")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $planning) {
            if let state, let vault = state.vault {
                PlanSheet(state: state, vault: vault, working: working, demo: model.demo) { request in
                    Task { await plan(request) }
                }
            }
        }
        .sheet(item: $page) { SafariView(url: $0.url).ignoresSafeArea() }
        .alert("Disconnect the vault?", isPresented: $disconnecting) {
            Button("Disconnect", role: .destructive) { Task { await disconnect() } }
        } message: {
            Text("The provisioner forgets the service account token and stops syncing. Keys already in the gateway stay until you change them.")
        }
        .alert("Remove this plan?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { plan in
            Button("Remove", role: .destructive) { Task { await remove(plan) } }
        } message: { _ in
            Text("The key stays in your vault and in the gateway. It is no longer rotated.")
        }
    }

    @ViewBuilder
    private func connected(_ vault: VaultConnection) -> some View {
        Card {
            HStack {
                Text(vault.name).font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
                Spacer()
                Badge(text: "Connected")
            }
            Field("Password manager", VaultKind(rawValue: vault.kind)?.title ?? vault.kind)
            Field("Service account", vault.canWrite == true ? String(localized: "Reads and writes this vault") : String(localized: "Reads this vault"))
            if let sync = vault.lastSync {
                Field("Last sync", when(sync.at))
                if !sync.changed.isEmpty {
                    Field(label: "Written to the gateway") { Chips(items: sync.changed) }
                }
                ForEach(sync.failed, id: \.secret) { failure in
                    Notice(text: "\(failure.secret): \(failure.reason)", color: Theme.warn)
                }
            } else {
                Text("Not synced yet. The first sync runs within minutes.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        Card {
            Text("Mapping").font(.headline).foregroundStyle(Theme.text)
            Text("Each item's field in the vault is one secret of the gateway. A changed value syncs by itself; a changed mapping takes your signature.")
                .font(.footnote).foregroundStyle(Theme.muted)
            ForEach(vault.items) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.field == "credential" ? item.item : "\(item.item) · \(item.field)").font(.callout).foregroundStyle(Theme.text)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.muted)
                    Text(item.secret).font(.callout.monospaced()).foregroundStyle(Theme.text)
                }
            }
            Button("Change the mapping") { editing = true }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.green)
            Button("Disconnect the vault", role: .destructive) { disconnecting = true }
                .font(.subheadline.weight(.semibold))
        }
    }

    @ViewBuilder
    private func plans(_ state: VaultState, _ vault: VaultConnection) -> some View {
        Card {
            Text("Key plans").font(.headline).foregroundStyle(Theme.text)
            Text("A plan creates a provider's key, keeps it in your vault and rotates it. Agents only ever get short-lived gateway tokens.")
                .font(.footnote).foregroundStyle(Theme.muted)
            ForEach(state.plans) { plan in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(state.providers.first { $0.id == plan.provider }?.name ?? plan.provider)
                            .font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
                        Spacer()
                        PlanBadge(status: plan.status)
                    }
                    Text(plan.secret).font(.caption.monospaced()).foregroundStyle(Theme.muted)
                    if let days = plan.rotateDays {
                        Text("Rotated every \(days) days").font(.caption).foregroundStyle(Theme.muted)
                    }
                    if let next = when(plan.nextRotationAt) {
                        Text("Next rotation \(next)").font(.caption).foregroundStyle(Theme.muted)
                    }
                    if let detail = plan.detail, !detail.isEmpty {
                        Text(detail).font(.caption).foregroundStyle(plan.status == "failed" ? Theme.danger : Theme.muted)
                    }
                    HStack(spacing: 18) {
                        if plan.status == "waiting", let handoff = plan.handoff.flatMap(URL.init(string:)), handoff.scheme == "https" {
                            Button("Sign in for the agent") { page = BrowserPage(url: handoff) }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.green)
                        }
                        Button("Remove") { removing = plan }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                    }
                    .disabled(working)
                }
                .padding(.vertical, 2)
            }
            if vault.canWrite == true {
                Button { planning = true } label: { Label("Add a provider key", systemImage: "plus") }
                    .buttonStyle(QuietButtonStyle(color: Theme.green))
                    .disabled(working)
            } else {
                Text("This service account only reads the vault, so nothing can store a new key there. Put keys into the vault yourself and the mapping syncs them; for plans, connect a service account that may write.")
                    .font(.footnote).foregroundStyle(Theme.warn)
            }
        }
    }

    private func load() async {
        problem = nil
        defer { loaded = true }
        do {
            if client == nil {
                guard let issuer = model.pairedIssuer(api), let origin = URL(string: issuer.origin) else { return }
                guard let address = try await IssuerClient.deployment(origin: origin, transport: model.transport)?.provisioner,
                      let url = URL(string: address), url.scheme == "https", url.host == origin.host else { return }
                client = try model.deviceClient(api: url)
            }
            state = try await client?.vault()
        } catch {
            problem = describe(error)
        }
    }

    private func signed(_ options: () async throws -> AssertionOptions, then send: (AssertionCredential) async throws -> VaultState) async -> Bool {
        working = true
        problem = nil
        defer { working = false }
        do {
            let asked = try await options()
            guard model.canSign(asked) else {
                problem = String(localized: "This build cannot sign for this issuer. Use the issuer's own page.")
                return false
            }
            state = try await send(try await model.sign(asked, at: client?.api.host))
            return true
        } catch SignError.cancelled {
        } catch SignError.unavailable(let reason) {
            problem = String(localized: "The system could not use a passkey here.") + " " + reason
        } catch {
            problem = describe(error)
        }
        return false
    }

    private func connect(_ request: VaultRequest) async {
        guard let client else { return }
        if await signed({ try await client.connectOptions(request) }, then: { try await client.connect(request, credential: $0) }) { editing = false }
    }

    private func disconnect() async {
        guard let client else { return }
        _ = await signed({ try await client.disconnectOptions() }, then: { try await client.disconnect(credential: $0) })
    }

    private func plan(_ request: KeyPlanRequest) async {
        guard let client else { return }
        planning = false
        _ = await signed({ try await client.planOptions(request) }, then: { try await client.plan(request, credential: $0) })
    }

    private func remove(_ plan: KeyPlan) async {
        guard let client else { return }
        _ = await signed({ try await client.removePlanOptions(plan.id) }, then: { try await client.removePlan(plan.id, credential: $0) })
    }
}

enum VaultKind: String, CaseIterable, Identifiable {
    case onePassword = "1password"
    case bitwarden

    var id: String { rawValue }
    var title: String { self == .onePassword ? "1Password" : "Bitwarden Secrets Manager" }
    // Where its owner creates the account the provisioner reads with. Only the owner can: there is no API for it.
    var page: URL {
        URL(string: self == .onePassword ? "https://start.1password.com/developer-tools/infrastructure-secrets/serviceaccount/" : "https://vault.bitwarden.com/#/sm")!
    }
}

struct PlanBadge: View {
    let status: String

    var body: some View {
        switch status {
        case "active": Badge(text: "Active")
        case "waiting": Badge(text: "Needs you", color: Theme.warn)
        case "creating": Badge(text: "Working", color: Theme.cyan)
        case "failed": Badge(text: "Failed", color: Theme.danger)
        default: Badge(text: LocalizedStringKey(status), color: Theme.muted)
        }
    }
}

// Connecting a vault, or changing what is mapped. The service account is made by the owner on the password manager's
// own page, in the system browser: the app cannot read that page, and no agent ever makes this account.
struct VaultSetup: View {
    let state: VaultState
    let current: VaultConnection?
    let working: Bool
    var demo = false
    let cancel: (() -> Void)?
    let send: (VaultRequest) -> Void

    @State private var kind = VaultKind.onePassword
    @State private var name = ""
    @State private var token = ""
    @State private var items: [String: String] = [:]        // gateway secret -> item in the vault
    @State private var fields: [String: String] = [:]       // gateway secret -> field of that item ("credential" when empty)
    @State private var page: BrowserPage?
    @State private var problem: String?

    private var mapped: [VaultItem] {
        state.providers.compactMap { provider in
            let item = (items[provider.secret] ?? "").trimmingCharacters(in: .whitespaces)
            let field = (fields[provider.secret] ?? "").trimmingCharacters(in: .whitespaces)
            return item.isEmpty ? nil : VaultItem(item: item, field: field.isEmpty ? "credential" : field, secret: provider.secret)
        }
    }

    private var ready: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && (current != nil || !token.isEmpty) && !working
    }

    var body: some View {
        Card {
            Text(current == nil ? String(localized: "Connect your password manager") : String(localized: "Change the mapping")).font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
            Text("Provider keys stay in your vault. The provisioner reads them with a service account you create and writes them into the gateway; nothing else gets them.")
                .font(.footnote).foregroundStyle(Theme.muted)
            if current == nil {
                Picker("Password manager", selection: $kind) {
                    ForEach(VaultKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
        if current == nil {
            Card {
                Text("1. Create a service account").font(.headline).foregroundStyle(Theme.text)
                VStack(alignment: .leading, spacing: 8) {
                    Step("Make a vault only for the gateway. A service account cannot be given your personal vault.")
                    Step("Create a service account that can read it. Let it write too if keys should be created for you.")
                    Step("Copy the token it shows once.")
                }
                Button { page = BrowserPage(url: kind.page) } label: { Label("Open \(kind.title)", systemImage: "safari") }
                    .buttonStyle(QuietButtonStyle(color: Theme.green))
            }
        }
        Card {
            Text(current == nil ? String(localized: "2. Name the vault") : String(localized: "Vault")).font(.headline).foregroundStyle(Theme.text)
            TextField("Vault name", text: $name)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(12).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(Theme.text)
                .disabled(current != nil)
            if current == nil {
                Text("3. Paste the token").font(.headline).foregroundStyle(Theme.text)
                if token.isEmpty {
                    SecretPaste(demo: demo) { token = $0 }
                } else {
                    HStack {
                        Label("Token pasted", systemImage: "checkmark.seal.fill").font(.callout).foregroundStyle(Theme.green)
                        Spacer()
                        Button("Clear") { token = "" }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                }
                Text("It is sealed to the provisioner before it leaves this iPhone and is not kept here.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
        Card {
            Text(current == nil ? String(localized: "4. Map items to the gateway") : String(localized: "Mapping")).font(.headline).foregroundStyle(Theme.text)
            Text("Write the vault item that holds each key, and its field when that is not “credential” (section/field for a field in a section). Leave the ones you do not use empty.")
                .font(.footnote).foregroundStyle(Theme.muted)
            ForEach(state.providers) { provider in
                VStack(alignment: .leading, spacing: 4) {
                    Text(provider.secret).font(.caption.monospaced()).foregroundStyle(Theme.muted)
                    HStack(spacing: 8) {
                        TextField(provider.name, text: Binding(get: { items[provider.secret] ?? "" }, set: { items[provider.secret] = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(12).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(Theme.text)
                        TextField("credential", text: Binding(get: { fields[provider.secret] ?? "" }, set: { fields[provider.secret] = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(12).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(Theme.text)
                            .accessibilityLabel(Text("Field"))
                    }
                }
            }
        }
        if let problem { Notice(text: problem) }
        Button { submit() } label: {
            if working { ProgressView().tint(.black) } else { Label(current == nil ? String(localized: "Connect with your signature") : String(localized: "Sign the new mapping"), systemImage: Biometry.symbol) }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!ready)
            .onAppear {
                guard let current else { return }
                kind = VaultKind(rawValue: current.kind) ?? .onePassword
                name = current.name
                items = Dictionary(current.items.map { ($0.secret, $0.item) }, uniquingKeysWith: { first, _ in first })
                fields = Dictionary(current.items.filter { $0.field != "credential" }.map { ($0.secret, $0.field) }, uniquingKeysWith: { first, _ in first })
            }
            .sheet(item: $page) { SafariView(url: $0.url).ignoresSafeArea() }
        if let cancel {
            Button("Cancel", action: cancel).buttonStyle(QuietButtonStyle())
        }
    }

    private func submit() {
        problem = nil
        do {
            let sealed = token.isEmpty ? nil : try Sealed.seal(token, name: DeviceClient.vaultTokenName, to: state.configKey)
            send(VaultRequest(kind: kind.rawValue, name: name.trimmingCharacters(in: .whitespaces), items: mapped, token: sealed))
            token = ""
        } catch {
            problem = String(localized: "This provisioner's key cannot be used to seal the token.")
        }
    }
}

// The system's paste button: the app reads the clipboard only when the owner taps it. The demo has nothing real to
// paste, so it offers a made-up value instead.
private struct SecretPaste: View {
    let demo: Bool
    let take: (String) -> Void

    var body: some View {
        if demo {
            Button("Use a made-up value") { take("demo-value") }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.green)
        } else {
            PasteButton(payloadType: String.self) { strings in
                let pasted = (strings.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                Task { @MainActor in take(pasted) }
            }
            .tint(Theme.green)
        }
    }
}

private struct Step: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "circle").font(.caption2).foregroundStyle(Theme.muted)
            Text(text).font(.footnote).foregroundStyle(Theme.text)
        }
    }
}

// A new key plan: which provider, who creates the key, how often it is replaced. What is shown here is what the
// signature covers.
struct PlanSheet: View {
    let state: VaultState
    let vault: VaultConnection
    let working: Bool
    var demo = false
    let send: (KeyPlanRequest) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var providerId = ""
    @State private var byAgent = true
    @State private var keyName = "shipkey-gateway"
    @State private var rotateDays = 90
    @State private var value = ""
    @State private var page: BrowserPage?
    @State private var problem: String?

    private var provider: ProviderInfo? { state.providers.first { $0.id == providerId } ?? state.providers.first }
    private var agentCan: Bool { provider?.automated == true }
    private var agent: Bool { byAgent && agentCan }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Card {
                        Text("Provider").font(.headline).foregroundStyle(Theme.text)
                        Picker("Provider", selection: $providerId) {
                            ForEach(state.providers) { Text($0.name).tag($0.id) }
                        }
                        .pickerStyle(.menu).tint(Theme.green)
                        if let provider {
                            Field("Gateway secret", provider.secret, mono: true)
                            if let permissions = provider.permissions, !permissions.isEmpty {
                                Field(label: "The key may") { Chips(items: permissions) }
                            }
                        }
                    }
                    Card {
                        Text("Who creates the key").font(.headline).foregroundStyle(Theme.text)
                        Picker("Who creates the key", selection: $byAgent) {
                            Text("An agent").tag(true)
                            Text("I do").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .disabled(!agentCan)
                        if agent {
                            Text("A browser agent opens the provider's console in your own account, creates the key and stores it in your vault. Sign-in, two-factor codes and CAPTCHAs are handed to you. The agent is not shown the key.")
                                .font(.footnote).foregroundStyle(Theme.muted)
                        } else {
                            if !agentCan {
                                Text("No agent can create this provider's key yet.").font(.footnote).foregroundStyle(Theme.warn)
                            }
                            Text("Create the key in the provider's console, then paste it. It is sealed to the provisioner, stored in your vault and synced like any other item.")
                                .font(.footnote).foregroundStyle(Theme.muted)
                            if let console = provider?.console.flatMap(URL.init(string:)), console.scheme == "https" {
                                Button { page = BrowserPage(url: console) } label: { Label("Open the console", systemImage: "safari") }
                                    .buttonStyle(QuietButtonStyle(color: Theme.green))
                            }
                            if value.isEmpty {
                                SecretPaste(demo: demo) { value = $0 }
                            } else {
                                HStack {
                                    Label("Key pasted", systemImage: "checkmark.seal.fill").font(.callout).foregroundStyle(Theme.green)
                                    Spacer()
                                    Button("Clear") { value = "" }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                    }
                    Card {
                        Text("Key name at the provider").font(.headline).foregroundStyle(Theme.text)
                        TextField("Key name", text: $keyName)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(12).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(Theme.text)
                        if agent {
                            Picker("Rotation", selection: $rotateDays) {
                                Text("Never rotated").tag(0)
                                Text("Every 30 days").tag(30)
                                Text("Every 90 days").tag(90)
                            }
                            .pickerStyle(.menu).tint(Theme.green)
                            Text("Rotations under this plan need no new signature. Each one is reported.")
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    if let problem { Notice(text: problem) }
                    Button { submit() } label: { Label("Sign this plan", systemImage: Biometry.symbol) }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(working || provider == nil || keyName.trimmingCharacters(in: .whitespaces).isEmpty || (!agent && value.isEmpty))
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle("Key plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { if providerId.isEmpty { providerId = state.providers.first?.id ?? "" } }
            // A key pasted for one provider is not another provider's.
            .onChange(of: providerId) { value = "" }
            .sheet(item: $page) { SafariView(url: $0.url).ignoresSafeArea() }
        }
        .preferredColorScheme(.dark)
    }

    private func submit() {
        guard let provider else { return }
        problem = nil
        do {
            let sealed = agent ? nil : try Sealed.seal(value, name: DeviceClient.keyValueName, to: state.configKey)
            let item = vault.items.first { $0.secret == provider.secret }?.item ?? provider.name
            send(KeyPlanRequest(
                provider: provider.id, keyName: keyName.trimmingCharacters(in: .whitespaces), item: item,
                rotateDays: agent && rotateDays > 0 ? rotateDays : nil, mode: agent ? "agent" : "manual", value: sealed
            ))
            value = ""
        } catch {
            problem = String(localized: "This provisioner's key cannot be used to seal the key.")
        }
    }
}
