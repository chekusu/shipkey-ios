import SwiftUI
import ShipkeyKit
import UIKit
import WebKit

// The password manager behind a gateway (docs/design.md, "Password manager to gateway"). The provisioner reads the
// owner's vault with a service account and writes what changed into the gateway. This screen connects the vault,
// keeps the mapping, and holds the plans for keys that are created and rotated for the owner. Every change is
// signed; a pasted token or key leaves the phone only sealed to the provisioner and is not kept here.
struct VaultView: View {
    let api: String                     // the paired issuer
    var kind: VaultKind?                // the password manager tapped on the keys tab, when it is not the one connected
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
    @State private var phase = SigningMark.Phase.still
    @Environment(\.dismiss) private var dismiss

    // Another password manager than the connected one was tapped: connecting it replaces that one.
    private var switching: Bool {
        guard let kind, let vault = state?.vault else { return false }
        return vault.kind != kind.rawValue
    }

    var body: some View {
        Group {
            if let page {
                InlineBrowser(url: page.url, title: Text("Sign in for the agent"), demo: model.demo) { self.page = nil }
            } else if let state, state.vault == nil || editing || switching {
                // One step at a time, in this sheet, with what moves it on at the bottom.
                VaultSetup(
                    state: state, kind: switching ? kind! : (state.vault.flatMap { VaultKind(rawValue: $0.kind) } ?? kind ?? .onePassword),
                    current: switching ? nil : state.vault, replacing: switching ? state.vault : nil,
                    working: working, phase: phase, demo: model.demo, outside: problem,
                    cancel: state.vault == nil || switching ? nil : { editing = false }
                ) { request in
                    Task { await connect(request) }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.gap) {
                        if let issuer = model.pairedIssuer(api) { IssuerHeader(name: issuer.name, host: issuer.host, known: true) }
                        if let state, let vault = state.vault {
                            connected(vault)
                            plans(state, vault)
                        } else if loaded {
                            Card {
                                Hero(icon: "lock.slash.fill", tint: Theme.muted, title: Text("No password manager here"))
                                Text("This issuer has no provisioner that syncs a vault into its gateway.")
                                    .font(.footnote).foregroundStyle(Theme.muted)
                            }
                        } else {
                            skeleton
                        }
                        if let problem { Notice(text: problem) }
                    }
                    .screen()
                }
                .refreshable { await load() }
                .skeletonFade(loaded)
            }
        }
        .background(Theme.background)
        .navigationTitle(page != nil ? "" : ((state != nil && state?.vault == nil) || switching ? String(localized: "Connect \((switching ? kind : nil)?.short ?? (kind ?? .onePassword).short)") : String(localized: "Password manager")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(page != nil ? .hidden : .visible, for: .navigationBar)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        .task { await load() }
        .sheet(isPresented: $planning) {
            if let state, let vault = state.vault {
                PlanSheet(state: state, vault: vault, working: working, demo: model.demo) { request in
                    Task { await plan(request) }
                }
            }
        }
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

    // The connected vault before it is here: which password manager it is, and what each line is about.
    private var skeleton: some View {
        Card {
            HStack(alignment: .center, spacing: 14) {
                IconTile(name: "lock.rectangle.stack.fill", color: Theme.muted, size: 46)
                VStack(alignment: .leading, spacing: 5) {
                    SkeletonLine(.title3.weight(.semibold))
                    Text(verbatim: " ").font(.caption.weight(.semibold)).padding(.vertical, 4).frame(width: 82)
                        .overlay { SkeletonBlock(radius: 12) }
                }
            }
            Rule()
            SkeletonField("Password manager")
            SkeletonField("Service account", 150)
        }
        .skeleton()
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
            if client == nil { client = try await model.provisioner(api) }
            state = try await model.loadVault(api)
        } catch {
            problem = describe(error)
        }
    }

    private func signed(_ options: () async throws -> AssertionOptions, then send: (AssertionCredential) async throws -> VaultState) async -> Bool {
        working = true
        problem = nil
        phase = .waiting
        defer { working = false }
        do {
            let asked = try await options()
            guard model.canSign(asked) else {
                problem = String(localized: "This build cannot sign for this issuer. Use the issuer's own page.")
                phase = .still
                return false
            }
            state = try await send(try await model.sign(asked, at: client?.api.host))
            model.setVault(api, state)
            phase = .done
            return true
        } catch SignError.cancelled {
            phase = .failed
        } catch SignError.unavailable(let reason) {
            problem = String(localized: "The system could not use a passkey here.") + " " + reason
            phase = .failed
        } catch {
            problem = describe(error)
            phase = .failed
        }
        return false
    }

    private func connect(_ request: VaultRequest) async {
        guard let client else { return }
        if await signed({ try await client.connectOptions(request) }, then: { try await client.connect(request, credential: $0) }) {
            editing = false
            // Connected: the sheet closes by itself once the mark has unlocked.
            try? await Task.sleep(for: .seconds(1.6))
            if state?.vault != nil { dismiss() }
        }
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

// Connecting a vault, or changing what is mapped. Connecting is a walk of one step to a screen, with what moves it on
// held at the bottom. The service account is made by the owner on the password manager's own page, in the system
// browser: the app cannot read that page, and no agent ever makes this account.
struct VaultSetup: View {
    let state: VaultState
    let kind: VaultKind
    let current: VaultConnection?
    var replacing: VaultConnection?     // the vault connected now, which connecting this one replaces
    let working: Bool
    var phase = SigningMark.Phase.still
    var demo = false
    var outside: String?                // what went wrong with the signature or at the provisioner
    let cancel: (() -> Void)?
    let send: (VaultRequest) -> Void

    enum Step: Int, CaseIterable { case account, token, vault, mapping }

    @State private var step = Step.account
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

    private var named: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }
    private var ready: Bool { named && (current != nil || !token.isEmpty) && !working }
    private var last: Bool { current != nil || step == .mapping }

    // Whether this step has what the next one needs.
    private var done: Bool {
        switch step {
        case .vault: named
        case .token: !token.isEmpty
        default: true
        }
    }

    var body: some View {
        if let page {
            // The password manager's page opens in this same sheet, not over it: the step stays named on top, and the
            // token copied there is pasted at the bottom, which takes the walk on to the next step.
            InlineBrowser(url: page.url, title: Text("Step \(Step.account.rawValue + 1) · Create a service account"), detail: Text(kind.short), demo: demo, paste: { pasted in
                token = pasted
                self.page = nil
                withAnimation(.easeOut(duration: 0.2)) { step = .vault }
            }) { self.page = nil }
        } else {
            steps
        }
    }

    private var steps: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let replacing {
                    Notice(text: String(localized: "Connecting \(kind.short) replaces \(VaultKind(rawValue: replacing.kind)?.short ?? replacing.kind) (\(replacing.name)) for this gateway."), color: Theme.warn)
                }
                if current == nil { StepBar(done: step.rawValue + 1, of: Step.allCases.count) }
                Card {
                    if current == nil { content(step) } else { change }
                }
                .id(step)
                .transition(.opacity)
                if let shown = problem ?? outside { Notice(text: shown) }
            }
            .screen()
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            ActionBar {
                HStack(spacing: 10) {
                    if current == nil, step != .account {
                        Button("Back") { move(-1) }
                            .buttonStyle(QuietButtonStyle())
                            .frame(maxWidth: 120)
                            .disabled(working)
                    } else if let cancel {
                        Button("Cancel", action: cancel)
                            .buttonStyle(QuietButtonStyle())
                            .frame(maxWidth: 120)
                            .disabled(working)
                    }
                    if last {
                        Button { submit() } label: {
                            if working { SigningMark(phase: phase, size: 24, ring: false) } else { Label(current == nil ? String(localized: "Connect with your signature") : String(localized: "Sign the new mapping"), systemImage: Biometry.symbol) }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!ready)
                    } else {
                        Button("Continue") { move(1) }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(!done)
                    }
                }
            }
        }
        .onAppear {
            guard let current else { return }
            name = current.name
            items = Dictionary(current.items.map { ($0.secret, $0.item) }, uniquingKeysWith: { first, _ in first })
            fields = Dictionary(current.items.filter { $0.field != "credential" }.map { ($0.secret, $0.field) }, uniquingKeysWith: { first, _ in first })
        }
        // The token is dropped once it is sealed and sent. When that did not connect the vault, it is asked for again.
        .onChange(of: working) {
            if !working, current == nil, token.isEmpty, step == .mapping { withAnimation(.easeOut(duration: 0.2)) { step = .token } }
        }
    }

    @ViewBuilder
    private func content(_ step: Step) -> some View {
        switch step {
        case .account:
            Hero(icon: "person.badge.key.fill", tint: Theme.cyan, title: Text("Create a service account"))
            Text("Provider keys stay in your vault. The provisioner reads them with a service account you create and writes them into the gateway; nothing else gets them.")
                .font(.footnote).foregroundStyle(Theme.muted)
            VStack(alignment: .leading, spacing: 9) {
                Bullet("Make a vault only for the gateway. A service account cannot be given your personal vault.")
                Bullet("Create a service account that can read it. Let it write too if keys should be created for you.")
                Bullet("Copy the token it shows once.")
            }
            Button { page = BrowserPage(url: kind.page) } label: { Label("Open \(kind.short)", systemImage: "safari") }
                .buttonStyle(QuietButtonStyle(color: Theme.green))
        case .vault:
            Hero(icon: "archivebox.fill", tint: Theme.cyan, title: Text("Name the vault"))
            TextField("Vault name", text: $name)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.continue)
                .onSubmit { if done { move(1) } }
                .inputField()
        case .token:
            Hero(icon: "key.horizontal.fill", tint: Theme.cyan, title: Text("Paste the token"))
            if token.isEmpty {
                SecretPaste(demo: demo) { token = $0 }
            } else {
                Pasted(text: "Token pasted") { token = "" }
            }
            Text("It is sealed to the provisioner before it leaves this iPhone and is not kept here.")
                .font(.caption).foregroundStyle(Theme.muted)
        case .mapping:
            Hero(icon: "arrow.left.arrow.right", tint: Theme.cyan, title: Text("Map items to the gateway"))
            mapping
        }
    }

    // Changing the mapping of a vault that is connected: its name stays.
    @ViewBuilder
    private var change: some View {
        Hero(icon: "lock.rectangle.stack.fill", tint: Theme.cyan, title: Text("Change the mapping")) {
            Text(name)
        }
        mapping
    }

    @ViewBuilder
    private var mapping: some View {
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

    private func move(_ by: Int) {
        guard let next = Step(rawValue: step.rawValue + by) else { return }
        problem = nil
        withAnimation(.easeOut(duration: 0.2)) { step = next }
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

// How far a walk of steps has come: one bar a step.
private struct StepBar: View {
    let done: Int
    let of: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<of, id: \.self) { index in
                Capsule().fill(index < done ? Theme.green : Theme.raised).frame(height: 4)
            }
        }
        .padding(.horizontal, 2).padding(.bottom, 4)
        .accessibilityElement()
        .accessibilityValue(Text(verbatim: "\(done)/\(of)"))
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
            .buttonBorderShape(.capsule)
        }
    }
}

private struct Bullet: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(Theme.muted).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
            Text(text).font(.footnote).foregroundStyle(Theme.text)
        }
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
                }
                .screen()
            }
            .background(Theme.background)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                ActionBar {
                    Button { submit() } label: { Label("Sign this plan", systemImage: Biometry.symbol) }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(working || provider == nil || keyName.trimmingCharacters(in: .whitespaces).isEmpty || (!agent && value.isEmpty))
                }
            }
            .navigationTitle("Key plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { if providerId.isEmpty { providerId = state.providers.first?.id ?? "" } }
            // A key pasted for one provider is not another provider's.
            .onChange(of: providerId) { value = "" }
            // The console opens in this sheet, with the paste at its bottom: no second sheet over this one.
            .overlay {
                if let page {
                    InlineBrowser(url: page.url, title: Text("Create the key"), detail: Text(provider?.name ?? ""), demo: demo, paste: { pasted in
                        value = pasted
                        self.page = nil
                    }) { self.page = nil }
                    .toolbar(.hidden, for: .navigationBar)
                }
            }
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

// A web page inside the sheet that asked for it, never a second sheet over it: what to do there is named on top, with
// a way back, and when something is to be copied from the page the system's paste button waits at the bottom. It
// reads the clipboard only when tapped, so no permission prompt comes up. A page that needs the system's own browser
// (a passkey sign-in, say) opens there from the button at the top right.
struct InlineBrowser: View {
    let url: URL
    let title: Text
    var detail: Text?
    var demo = false
    var paste: ((String) -> Void)?
    let close: () -> Void
    @State private var safari = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button(action: close) {
                    Image(systemName: "chevron.left").font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                        .frame(width: 34, height: 34).background(Theme.raised, in: Circle())
                }
                .accessibilityLabel(Text("Back to the steps"))
                VStack(spacing: 1) {
                    title.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill").font(.system(size: 9))
                        Text(verbatim: url.host ?? "")
                        if let detail { Text(verbatim: "·"); detail }
                    }
                    .font(.caption2).foregroundStyle(Theme.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                Button { safari = true } label: {
                    Image(systemName: "safari").font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                        .frame(width: 34, height: 34).background(Theme.raised, in: Circle())
                }
                .accessibilityLabel(Text("Open in Safari"))
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 12).padding(.bottom, 10)
            WebPage(url: url)
            if let paste {
                VStack(spacing: 8) {
                    Label("Copy it on the page, then paste it here", systemImage: "doc.on.clipboard")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    SecretPaste(demo: demo, take: paste)
                        .controlSize(.large)
                }
                .padding(.horizontal, Theme.margin).padding(.top, 12).padding(.bottom, 10)
                .frame(maxWidth: .infinity)
                .background(alignment: .top) { Rule() }
                .background(.bar)
            }
        }
        .background(Theme.background)
        .fullScreenCover(isPresented: $safari) { SafariView(url: url).ignoresSafeArea() }
    }
}

// The page itself. It keeps its sign-in between visits like a browser; the app does not script it or read it.
private struct WebPage: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.allowsBackForwardNavigationGestures = true
        view.isOpaque = false
        view.backgroundColor = .black
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
