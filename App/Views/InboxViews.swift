import SwiftUI
import ShipkeyKit

// What waits at one paired issuer, on the home screen.
struct InboxCard: View {
    let issuer: PairedIssuer
    @Environment(AppModel.self) private var model

    var body: some View {
        let inbox = model.inbox(issuer.api)
        Card {
            Button { model.path = [.issuer(issuer.api)] } label: {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.shield.fill").foregroundStyle(Theme.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issuer.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                        Text(issuer.host).font(.caption.monospaced()).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let inbox {
                if inbox.grants.isEmpty && inbox.deploys.isEmpty {
                    Text("Nothing is waiting.").font(.footnote).foregroundStyle(Theme.muted)
                } else {
                    WaitingList(issuer: issuer, inbox: inbox)
                }
            } else if let problem = model.inboxProblem(issuer.api) {
                Text(problem).font(.footnote).foregroundStyle(Theme.warn)
            } else {
                ProgressView()
            }
        }
    }
}

struct WaitingList: View {
    let issuer: PairedIssuer
    let inbox: Inbox
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            ForEach(inbox.deploys) { deploy in
                row(icon: "shippingbox", title: deploy.rule, detail: "\(deploy.repository) · \(String(deploy.sha.prefix(7)))", at: deploy.createdAt) {
                    if let link = model.link(for: deploy, at: issuer) { model.path = [.link(link)] }
                }
            }
            ForEach(inbox.grants) { grant in
                row(icon: "key.horizontal", title: grant.env, detail: grant.note ?? "", at: grant.createdAt) {
                    if let link = model.link(for: grant, at: issuer) { model.path = [.link(link)] }
                }
            }
        }
    }

    private func row(icon: String, title: String, detail: String, at: String?, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(Theme.warn).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.monospaced().weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                Spacer()
                if let date = Timestamp.date(at) {
                    Text(date.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Theme.muted)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                VStack(alignment: .leading, spacing: 14) {
                    IssuerHeader(name: issuer.name, host: issuer.host, known: true)
                    waiting(issuer)
                    environmentsCard(issuer)
                    Button { model.path.append(.vault(api)) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "lock.rectangle.stack").foregroundStyle(Theme.cyan).frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Password manager").font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
                                Text("Vault sync and key plans").font(.caption).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                        }
                        .padding(16)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
                    }
                    devices(issuer)
                    if let problem { Notice(text: problem) }
                }
                .padding(16)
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

    @ViewBuilder
    private func waiting(_ issuer: PairedIssuer) -> some View {
        Card {
            Text("Waiting").font(.headline).foregroundStyle(Theme.text)
            if let inbox = model.inbox(api) {
                if inbox.grants.isEmpty && inbox.deploys.isEmpty {
                    Text("Nothing is waiting.").font(.footnote).foregroundStyle(Theme.muted)
                } else {
                    WaitingList(issuer: issuer, inbox: inbox)
                }
                if inbox.pushConfigured == false {
                    Text("This issuer has no push key, so it sends no notifications. Pull down to refresh.")
                        .font(.caption).foregroundStyle(Theme.muted)
                } else if inbox.device.push != true {
                    Text("Notifications are off for this iPhone. Turn them on in Settings to be told when a request arrives.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            } else if let problem = model.inboxProblem(api) {
                Text(problem).font(.footnote).foregroundStyle(Theme.warn)
            } else {
                ProgressView()
            }
        }
    }

    @ViewBuilder
    private func environmentsCard(_ issuer: PairedIssuer) -> some View {
        Card {
            Text("Environments").font(.headline).foregroundStyle(Theme.text)
            if grants == nil {
                Text("The environments that hold credentials from this issuer. Listing them takes your signature.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                Button { Task { await list() } } label: {
                    if working { ProgressView() } else { Label("Show environments", systemImage: Biometry.symbol) }
                }
                .buttonStyle(QuietButtonStyle(color: Theme.green))
                .disabled(working)
            } else if environments.isEmpty {
                Text("No environment holds a live grant.").font(.footnote).foregroundStyle(Theme.muted)
            } else {
                ForEach(environments) { environment in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(environment.name).font(.callout.monospaced().weight(.semibold)).foregroundStyle(Theme.text)
                            Text("\(environment.live) live grants").font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button("Revoke") { revoking = environment }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                            .disabled(working)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func devices(_ issuer: PairedIssuer) -> some View {
        Card {
            Text("Paired devices").font(.headline).foregroundStyle(Theme.text)
            ForEach(model.inbox(api)?.devices ?? []) { device in
                HStack(spacing: 10) {
                    Image(systemName: "iphone").foregroundStyle(device.current == true ? Theme.green : Theme.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name.isEmpty ? device.id : device.name).font(.callout).foregroundStyle(Theme.text)
                        if device.current == true {
                            Text("This iPhone").font(.caption).foregroundStyle(Theme.muted)
                        } else if let seen = Timestamp.date(device.lastSeenAt) {
                            Text(seen.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer()
                    if device.current != true {
                        Button("Remove") { removing = device }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                            .disabled(working)
                    }
                }
            }
            Button("Unpair this iPhone", role: .destructive) { unpairing = true }
                .font(.subheadline.weight(.semibold))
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
