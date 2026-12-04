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
            VStack(alignment: .leading, spacing: Theme.gap) {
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
                        Hero(icon: "lock.slash.fill", tint: Theme.muted, title: Text("No password manager here"))
                        Text("This issuer has no provisioner that syncs a vault into its gateway.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                } else {
                    Loading()
                }
                if let problem { Notice(text: problem) }
            }
            .screen()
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
            Hero(icon: "lock.rectangle.stack.fill", tint: Theme.cyan, title: Text(vault.name)) {
                Badge(text: "Connected")
            }
            Rule()
            Field("Password manager", VaultKind(rawValue: vault.kind)?.title ?? vault.kind)
            Field("Service account", vault.canWrite == true ? String(localized: "Reads and writes this vault") : String(localized: "Reads this vault"))
            if let sync = vault.lastSync {
                Field("Last sync", when(sync.at))
                if !sync.changed.isEmpty {
                    Stacked(label: Text("Written to the gateway")) { Chips(items: sync.changed) }
                }
                ForEach(sync.failed, id: \.secret) { failure in
                    Notice(text: "\(failure.secret): \(failure.reason)", color: Theme.warn)
                }
            } else {
                Text("Not synced yet. The first sync runs within minutes.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        Block(title: "Mapping", footer: "Each item's field in the vault is one secret of the gateway. A changed value syncs by itself; a changed mapping takes your signature.", spacing: 12) {
            ForEach(vault.items) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.field == "credential" ? item.item : "\(item.item) · \(item.field)").font(.subheadline).foregroundStyle(Theme.text)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.muted).accessibilityHidden(true)
                    Spacer(minLength: 0)
                    Text(item.secret).font(.subheadline.monospaced()).foregroundStyle(Theme.text)
                }
                Rule()
            }
            HStack(spacing: 10) {
                Button("Change the mapping") { editing = true }
                    .buttonStyle(PillButtonStyle())
                Spacer(minLength: 0)
                Button("Disconnect the vault", role: .destructive) { disconnecting = true }
                    .buttonStyle(PillButtonStyle(color: Theme.danger))
            }
            .disabled(working)
        }
    }

    @ViewBuilder
    private func plans(_ state: VaultState, _ vault: VaultConnection) -> some View {
        Block(title: "Key plans", footer: "A plan creates a provider's key, keeps it in your vault and rotates it. Agents only ever get short-lived gateway tokens.", spacing: 12) {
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
                    HStack(spacing: 10) {
                        if plan.status == "waiting", let handoff = plan.handoff.flatMap(URL.init(string:)), handoff.scheme == "https" {
                            Button("Sign in for the agent") { page = BrowserPage(url: handoff) }
                                .buttonStyle(PillButtonStyle())
                        }
                        Spacer(minLength: 0)
                        Button("Remove") { removing = plan }
                            .buttonStyle(PillButtonStyle(color: Theme.danger))
                    }
                    .disabled(working)
                    .padding(.top, 4)
                }
                Rule()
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
    var short: String { self == .onePassword ? "1Password" : "Bitwarden" }      // where the full name does not fit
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
            Hero(icon: "lock.rectangle.stack.fill", tint: Theme.cyan, title: Text(current == nil ? String(localized: "Connect your password manager") : String(localized: "Change the mapping")))
            Text("Provider keys stay in your vault. The provisioner reads them with a service account you create and writes them into the gateway; nothing else gets them.")
                .font(.footnote).foregroundStyle(Theme.muted)
            if current == nil {
                Picker("Password manager", selection: $kind) {
                    ForEach(VaultKind.allCases) { Text($0.short).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
        if current == nil {
            Card {
                StepTitle(number: 1, title: "Create a service account")
                VStack(alignment: .leading, spacing: 9) {
                    Step("Make a vault only for the gateway. A service account cannot be given your personal vault.")
                    Step("Create a service account that can read it. Let it write too if keys should be created for you.")
                    Step("Copy the token it shows once.")
                }
                Button { page = BrowserPage(url: kind.page) } label: { Label("Open \(kind.title)", systemImage: "safari") }
                    .buttonStyle(QuietButtonStyle(color: Theme.green))
            }
        }
        Card {
            StepTitle(number: current == nil ? 2 : nil, title: current == nil ? "Name the vault" : "Vault")
            TextField("Vault name", text: $name)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .inputField()
                .disabled(current != nil)
                .opacity(current == nil ? 1 : 0.6)
        }
        if current == nil {
            Card {
                StepTitle(number: 3, title: "Paste the token")
                if token.isEmpty {
                    SecretPaste(demo: demo) { token = $0 }
                } else {
                    Pasted(text: "Token pasted") { token = "" }
                }
                Text("It is sealed to the provisioner before it leaves this iPhone and is not kept here.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
        Card {
            StepTitle(number: current == nil ? 4 : nil, title: current == nil ? "Map items to the gateway" : "Mapping")
            Text("Write the vault item that holds each key, and its field when that is not “credential” (section/field for a field in a section). Leave the ones you do not use empty.")
                .font(.footnote).foregroundStyle(Theme.muted)
            ForEach(state.providers) { provider in
                VStack(alignment: .leading, spacing: 6) {
                    Text(provider.secret).font(.caption.monospaced()).foregroundStyle(Theme.muted)
                    HStack(spacing: 8) {
                        TextField(provider.name, text: Binding(get: { items[provider.secret] ?? "" }, set: { items[provider.secret] = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .inputField()
                        TextField("credential", text: Binding(get: { fields[provider.secret] ?? "" }, set: { fields[provider.secret] = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .inputField()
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
        .padding(.top, 6)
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
                .buttonStyle(PillButtonStyle())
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
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(Theme.muted).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
            Text(text).font(.footnote).foregroundStyle(Theme.text)
        }
    }
}

// The heading of one step of the setup: its number in a ring, then what to do.
private struct StepTitle: View {
    let number: Int?
    let title: LocalizedStringKey

    var body: some View {
        HStack(spacing: 10) {
            if let number {
                Text(verbatim: "\(number)")
                    .font(.footnote.monospacedDigit().weight(.bold))
                    .foregroundStyle(Theme.green)
                    .frame(width: 24, height: 24)
                    .background(Theme.green.opacity(0.13), in: Circle())
            }
            Text(title).font(.headline).foregroundStyle(Theme.text)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// A secret that was pasted: said, never shown.
private struct Pasted: View {
    let text: LocalizedStringKey
    let clear: () -> Void

    var body: some View {
        HStack {
            Label(text, systemImage: "checkmark.seal.fill").font(.callout.weight(.semibold)).foregroundStyle(Theme.green)
            Spacer()
            Button("Clear", action: clear).buttonStyle(PillButtonStyle(color: Theme.muted))
        }
        .padding(.leading, 14).padding(.trailing, 8)
        .frame(minHeight: 46)
        .background(Theme.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                VStack(alignment: .leading, spacing: Theme.gap) {
                    Card {
                        HStack {
                            Text("Provider").font(.headline).foregroundStyle(Theme.text)
                            Spacer()
                            Picker("Provider", selection: $providerId) {
                                ForEach(state.providers) { Text($0.name).tag($0.id) }
                            }
                            .pickerStyle(.menu).tint(Theme.green)
                        }
                        if let provider {
                            Rule()
                            Field("Gateway secret", provider.secret, mono: true)
                            if let permissions = provider.permissions, !permissions.isEmpty {
                                Stacked(label: Text("The key may")) { Chips(items: permissions) }
                            }
                        }
                    }
                    Block(title: "Who creates the key") {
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
                                Pasted(text: "Key pasted") { value = "" }
                            }
                        }
                    }
                    Block(title: "Key name at the provider", footer: agent ? "Rotations under this plan need no new signature. Each one is reported." : nil) {
                        TextField("Key name", text: $keyName)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .font(.callout.monospaced())
                            .inputField()
                        if agent {
                            Rule()
                            HStack {
                                Text("Rotation").font(.subheadline).foregroundStyle(Theme.muted)
                                Spacer()
                                Picker("Rotation", selection: $rotateDays) {
                                    Text("Never rotated").tag(0)
                                    Text("Every 30 days").tag(30)
                                    Text("Every 90 days").tag(90)
                                }
                                .pickerStyle(.menu).tint(Theme.green)
                            }
                        }
                    }
                    if let problem { Notice(text: problem) }
                    Button { submit() } label: { Label("Sign this plan", systemImage: Biometry.symbol) }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(working || provider == nil || keyName.trimmingCharacters(in: .whitespaces).isEmpty || (!agent && value.isEmpty))
                        .padding(.top, 6)
                }
                .screen()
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
