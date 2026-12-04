import SwiftUI
import ShipkeyKit

// What waits at one paired issuer, on the home screen.
struct InboxCard: View {
    let issuer: PairedIssuer
    @Environment(AppModel.self) private var model

    var body: some View {
        let inbox = model.inbox(issuer.api)
        let waiting = (inbox?.grants.count ?? 0) + (inbox?.deploys.count ?? 0)
        Card(spacing: 12) {
            Button { model.path = [.issuer(issuer.api)] } label: {
                Row(icon: "checkmark.shield.fill", title: Text(issuer.name), detail: Text(issuer.host).font(.caption.monospaced()), chevron: true) {
                    if waiting > 0 {
                        Text(verbatim: "\(waiting)")
                            .font(.footnote.monospacedDigit().weight(.bold))
                            .foregroundStyle(.black)
                            .frame(minWidth: 22, minHeight: 22)
                            .padding(.horizontal, 2)
                            .background(Theme.warn, in: Capsule())
                    }
                }
            }
            .buttonStyle(RowButtonStyle())
            Rule()
            if let inbox {
                if waiting == 0 {
                    Quiet(text: "Nothing is waiting.")
                } else {
                    WaitingList(issuer: issuer, inbox: inbox)
                }
            } else if let problem = model.inboxProblem(issuer.api) {
                Text(problem).font(.footnote).foregroundStyle(Theme.warn)
            } else {
                ProgressView().tint(Theme.muted).frame(maxWidth: .infinity)
            }
        }
    }
}

// The line a list shows when it has nothing in it.
struct Quiet: View {
    let text: LocalizedStringKey

    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "checkmark.circle") }
            .font(.footnote).foregroundStyle(Theme.muted)
    }
}

struct WaitingList: View {
    let issuer: PairedIssuer
    let inbox: Inbox
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 10) {
            ForEach(inbox.deploys) { deploy in
                if deploy.id != inbox.deploys.first?.id { Rule() }
                row(icon: "shippingbox.fill", title: deploy.rule, detail: "\(deploy.repository) · \(String(deploy.sha.prefix(7)))", at: deploy.createdAt) {
                    if let link = model.link(for: deploy, at: issuer) { model.path = [.link(link)] }
                }
            }
            ForEach(inbox.grants) { grant in
                if !inbox.deploys.isEmpty || grant.id != inbox.grants.first?.id { Rule() }
                row(icon: "key.horizontal.fill", title: grant.env, detail: grant.note ?? "", at: grant.createdAt) {
                    if let link = model.link(for: grant, at: issuer) { model.path = [.link(link)] }
                }
            }
        }
    }

    private func row(icon: String, title: String, detail: String, at: String?, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            Row(icon: icon, tint: Theme.warn, title: Text(title), detail: detail.isEmpty ? nil : Text(detail), mono: true, chevron: true) {
                if let date = Timestamp.date(at) {
                    Text(date.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
        .buttonStyle(RowButtonStyle())
    }
}

// One paired issuer: what waits, the environments it has granted to (behind a signature) and the paired devices.
struct IssuerView: View {
    let api: String
    @Environment(AppModel.self) private var model
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var grants: [GrantRequest]?
    @State private var working = false
    @State private var problem: String?
    @State private var revoking: EnvironmentRow?
    @State private var removing: DeviceInfo?
    @State private var unpairing = false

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
        ScrollView {
            if let issuer = model.pairedIssuer(api) {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    IssuerHeader(name: issuer.name, host: issuer.host, known: true)
                    waiting(issuer)
                    environmentsCard(issuer)
                    Button { model.path.append(.vault(api)) } label: {
                        Card {
                            Row(icon: "lock.rectangle.stack.fill", tint: Theme.cyan, title: Text("Password manager"), detail: Text("Vault sync and key plans"), chevron: true)
                        }
                    }
                    .buttonStyle(RowButtonStyle())
                    .padding(.top, 6)
                    devices(issuer)
                    if let problem { Notice(text: problem) }
                    Button("Unpair this iPhone", role: .destructive) { unpairing = true }
                        .buttonStyle(QuietButtonStyle(color: Theme.danger))
                        .disabled(working)
                        .padding(.top, 6)
                }
                .screen()
            }
        }
        .background(Theme.background)
        .refreshable { await model.refresh() }
        .navigationTitle("Issuer")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Revoke this environment?", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }), presenting: revoking) { environment in
            Button("Revoke \(environment.name)", role: .destructive) { Task { await revoke(environment) } }
        } message: { _ in
            Text("Every grant of this environment ends now and it must be approved again before it gets new credentials.")
        }
        .alert("Remove this device?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { device in
            Button("Remove \(device.name)", role: .destructive) { Task { await remove(device) } }
        }
        .alert("Unpair this iPhone?", isPresented: $unpairing) {
            Button("Unpair", role: .destructive) { Task { await unpair() } }
        } message: {
            Text("It will no longer list what waits here or get notifications. Approval links keep working.")
        }
    }

    // Why no notification comes, when none does.
    private var pushNote: LocalizedStringKey? {
        guard let inbox = model.inbox(api) else { return nil }
        if inbox.pushConfigured == false { return "This issuer has no push key, so it sends no notifications. Pull down to refresh." }
        if inbox.device.push != true { return "Notifications are off for this iPhone. Turn them on in Settings to be told when a request arrives." }
        return nil
    }

    @ViewBuilder
    private func waiting(_ issuer: PairedIssuer) -> some View {
        Block(title: "Waiting", footer: pushNote) {
            if let inbox = model.inbox(api) {
                if inbox.grants.isEmpty && inbox.deploys.isEmpty {
                    Quiet(text: "Nothing is waiting.")
                } else {
                    WaitingList(issuer: issuer, inbox: inbox)
                }
            } else if let problem = model.inboxProblem(api) {
                Text(problem).font(.footnote).foregroundStyle(Theme.warn)
            } else {
                ProgressView().tint(Theme.muted).frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func environmentsCard(_ issuer: PairedIssuer) -> some View {
        Block(title: "Environments", spacing: 10) {
            if grants == nil {
                Text("The environments that hold credentials from this issuer. Listing them takes your signature.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                Button { Task { await list() } } label: {
                    if working { ProgressView().tint(Theme.green) } else { Label("Show environments", systemImage: Biometry.symbol) }
                }
                .buttonStyle(QuietButtonStyle(color: Theme.green))
                .disabled(working)
                .padding(.top, 4)
            } else if environments.isEmpty {
                Quiet(text: "No environment holds a live grant.")
            } else {
                ForEach(environments) { environment in
                    if environment.id != environments.first?.id { Rule() }
                    Row(icon: "terminal.fill", title: Text(environment.name), detail: Text("\(environment.live) live grants"), mono: true) {
                        Button("Revoke") { revoking = environment }
                            .buttonStyle(PillButtonStyle(color: Theme.danger))
                            .disabled(working)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func devices(_ issuer: PairedIssuer) -> some View {
        let devices = model.inbox(api)?.devices ?? []
        if !devices.isEmpty {
            Block(title: "Paired devices", spacing: 10) {
                ForEach(devices) { device in
                    if device.id != devices.first?.id { Rule() }
                    Row(
                        icon: "iphone", tint: device.current == true ? Theme.green : Theme.muted,
                        title: Text(device.name.isEmpty ? device.id : device.name),
                        detail: device.current == true ? Text("This iPhone") : Timestamp.date(device.lastSeenAt).map { Text($0.formatted(.relative(presentation: .named))) }
                    ) {
                        if device.current != true {
                            Button("Remove") { removing = device }
                                .buttonStyle(PillButtonStyle(color: Theme.danger))
                                .disabled(working)
                        }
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

    private func remove(_ device: DeviceInfo) async {
        guard let url = URL(string: api), let client = try? model.deviceClient(api: url) else { return }
        await signed({ try await client.removeOptions(device: device.id) }) { credential in
            try await client.remove(device: device.id, credential: credential)
            await model.refresh()
        }
    }

    private func unpair() async {
        guard let url = URL(string: api), let client = try? model.deviceClient(api: url) else { return }
        working = true
        problem = nil
        defer { working = false }
        do {
            try await client.unpair()
        } catch IssuerError.api(_, let code, _) where code == "device_unauthorized" {
            // Already removed on the issuer's side.
        } catch {
            // The issuer still has this device and would keep notifying it: stay paired so it can be tried again.
            problem = describe(error)
            return
        }
        model.didUnpair(api)
        dismiss()
    }
}
