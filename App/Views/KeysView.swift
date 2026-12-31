import SwiftUI
import ShipkeyKit

// The second tab: every place a key can live, side by side. This iPhone's own key, and each password manager the
// provisioner can sync from; a tap connects that one, in a sheet from the bottom, one step at a time. Nothing has to
// be chosen first.
struct KeysTab: View {
    @Environment(AppModel.self) private var model
    @State private var sheet: KeySheet?
    @State private var problem: String?
    @State private var answered: String?        // the gateway that was asked for its vault, once it answered or failed

    enum KeySheet: Identifiable {
        case device
        case vault(VaultKind)
        var id: String {
            switch self {
            case .device: "device"
            case .vault(let kind): kind.rawValue
            }
        }
    }

    private var vault: VaultState? { model.gatewayAPI.flatMap { model.vaults[$0] } }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    Color.clear.frame(height: 104)
                    Text("Where your keys live, side by side. Tap one to connect it.")
                        .font(.footnote).foregroundStyle(Theme.muted).padding(.horizontal, 4)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        Button { sheet = .device } label: {
                            KeyTile(icon: "cpu", symbol: true, title: Text("This iPhone"), detail: Text("Secure Enclave"),
                                    state: model.approverKey != nil ? .connected(String(localized: "Made")) : .connect)
                        }
                        ForEach(VaultKind.allCases) { kind in
                            Button { open(kind) } label: {
                                KeyTile(icon: kind.asset, title: Text(kind.short), detail: detail(kind), state: state(kind))
                            }
                        }
                        KeyTile(icon: "plus", symbol: true, title: Text("More vaults"), detail: Text("Appear here once supported"), state: nil, dashed: true)
                    }
                    .buttonStyle(RowButtonStyle())
                    if let vault = vault?.vault, let plans = self.vault?.plans, !plans.isEmpty {
                        Block(title: "Key plans", spacing: 10) {
                            ForEach(plans) { plan in
                                if plan.id != plans.first?.id { Rule() }
                                Button { open(VaultKind(rawValue: vault.kind) ?? .onePassword) } label: {
                                    HStack(spacing: 12) {
                                        PermissionTile(permission: Permissions.provider(plan.provider), size: 32)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(self.vault?.providers.first { $0.id == plan.provider }?.name ?? plan.provider)
                                                .font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
                                            Text(plan.secret).font(.caption.monospaced()).foregroundStyle(Theme.muted)
                                        }
                                        Spacer(minLength: 8)
                                        PlanBadge(status: plan.status)
                                    }
                                }
                            }
                        }
                        .buttonStyle(RowButtonStyle())
                    }
                    if let problem { Notice(text: problem, color: Theme.warn) }
                }
                .screen()
            }
            .skeletonFade(!loading)
            .refreshable { await load() }
            .underHeader()
            GatewayHeader()
        }
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: model.gatewayAPI) { await load() }
        .sheet(item: $sheet, onDismiss: { Task { await load() } }) { sheet in
            NavigationStack {
                switch sheet {
                case .device: ApproverKeyView().toolbar { CloseButton() }
                case .vault(let kind):
                    if let api = model.gatewayAPI { VaultView(api: api, kind: kind) }
                }
            }
            .presentationDetents([.fraction(0.75), .large])
            .presentationCornerRadius(32)
            .preferredColorScheme(.dark)
        }
    }

    private func open(_ kind: VaultKind) {
        guard model.gatewayAPI != nil else {
            problem = String(localized: "Pair this iPhone with your gateway first.")
            return
        }
        guard !model.isMember(model.gatewayAPI) else {
            problem = String(localized: "The gateway's keys are managed by its owners.")
            return
        }
        sheet = .vault(kind)
    }

    private func detail(_ kind: VaultKind) -> Text {
        if let connected = vault?.vault, connected.kind == kind.rawValue { return Text(connected.name) }
        return Text(kind == .onePassword ? "Service account" : "Secrets Manager")
    }

    private func state(_ kind: VaultKind) -> KeyTile.State {
        if let connected = vault?.vault, connected.kind == kind.rawValue { return .connected(String(localized: "Connected")) }
        return loading ? .loading : .connect
    }

    // Whether a vault is connected is not known before the gateway has said so once.
    private var loading: Bool {
        guard let api = model.gatewayAPI, !model.isMember(api) else { return false }
        return vault == nil && answered != api
    }

    private func load() async {
        // A member's phone is not answered by the provisioner: there is nothing to ask it.
        guard let api = model.gatewayAPI, !model.isMember(api) else { return }
        defer { if !Task.isCancelled { answered = api } }
        do {
            problem = nil
            _ = try await model.loadVault(api)
        } catch {
            problem = describe(error)
        }
    }
}

private struct CloseButton: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
    }
}

// One place a key can live: its icon, its name, and whether it is connected.
struct KeyTile: View {
    enum State { case connected(String), connect, loading }

    let icon: String
    var symbol = false
    let title: Text
    let detail: Text
    let state: State?
    var dashed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !dashed {
                BrandIcon(name: icon, symbol: symbol, size: 22)
                    .frame(width: 42, height: 42)
                    .background(Color(white: 0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.12)))
            }
            Spacer(minLength: 10)
            title.font(.callout.weight(.semibold)).foregroundStyle(dashed ? Theme.muted : Theme.text)
            if case .loading = state {
                SkeletonLine(.caption).padding(.top, 2)
            } else {
                detail.font(.caption).foregroundStyle(Theme.muted).lineLimit(1).padding(.top, 2)
            }
            switch state {
            case .connected(let text):
                Label(text, systemImage: "circle.fill").labelStyle(DotLabel())
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.green)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.green.opacity(0.12), in: Capsule()).padding(.top, 7)
            case .connect:
                Text("Connect ›").font(.caption.weight(.semibold)).foregroundStyle(Theme.text)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.raised, in: Capsule()).padding(.top, 7)
            case .loading:
                Text(verbatim: " ").font(.caption.weight(.semibold)).padding(.vertical, 3).frame(width: 72)
                    .overlay { SkeletonBlock(radius: 11) }.padding(.top, 7)
                    .accessibilityElement(children: .ignore).accessibilityLabel(Text("Loading"))
            case nil:
                EmptyView()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
        .background(dashed ? Color.clear : Theme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(dashed ? Color.white.opacity(0.15) : Theme.line, style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 4] : []))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DotLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 6))
            configuration.title
        }
    }
}

extension VaultKind {
    var asset: String { self == .onePassword ? "vault.1password" : "vault.bitwarden" }
}
