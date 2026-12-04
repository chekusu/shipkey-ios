import SwiftUI
import ShipkeyKit

struct RootView: View {
    @Environment(AppModel.self) private var model

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .link(let link):
            switch link.kind {
            case .grant(let code): GrantView(link: link, code: code, model: model)
            case .deploy(let id): DeployView(link: link, id: id, model: model)
            case .pair: PairView(link: link, model: model)
            }
        case .issuer(let api): IssuerView(api: api)
        case .vault(let api): VaultView(api: api)
        case .approverKey: ApproverKeyView()
        }
    }

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            NavigationStack(path: $model.path) {
                IssuerTab()
                    .navigationDestination(for: Route.self) { route in
                        // The id makes a link opened over another one a new screen: without it the stack keeps the
                        // screen of the request before, with what it loaded.
                        destination(route).id(route)
                    }
            }
            .tabItem { Label("Issuer", systemImage: "checkmark.shield.fill") }
            .badge(model.waiting)
            .tag(HomeTab.issuer)

            NavigationStack(path: $model.keysPath) {
                KeysTab()
                    .navigationDestination(for: Route.self) { route in destination(route).id(route) }
            }
            .tabItem { Label("Keys", systemImage: "key.fill") }
            .tag(HomeTab.keys)
        }
        .sheet(isPresented: $model.scanning) { ScanSheet() }
        // While the scan sheet is up it says what went wrong itself: an alert under a sheet is not seen.
        .alert("Shipkey", isPresented: Binding(get: { model.problem != nil && !model.scanning }, set: { if !$0 { model.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.problem ?? "")
        }
    }
}

// The first tab: the issuer this iPhone is paired with. What waits comes first; an iPhone that is not paired yet is
// led to pairing instead of being shown empty lists.
struct IssuerTab: View {
    @Environment(AppModel.self) private var model

    private var canPairHere: Bool {
        !model.passkeyDomain.isEmpty && (model.passkeyDomain != "issuer.example.com" || model.demo)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if model.paired.isEmpty {
                    welcome
                } else if model.paired.count == 1, let issuer = model.paired.first {
                    IssuerContent(api: issuer.api)
                } else {
                    ForEach(model.paired) { issuer in
                        InboxCard(issuer: issuer)
                    }
                }

                let unpaired = model.issuers.filter { known in !model.paired.contains { $0.api == known.api } }
                if !unpaired.isEmpty {
                    Block(title: "Your issuers", spacing: 10) {
                        ForEach(unpaired) { issuer in
                            if issuer.id != unpaired.first?.id { Rule() }
                            Row(icon: "checkmark.shield.fill", title: Text(issuer.name), detail: Text(issuer.host).font(.caption.monospaced())) {
                                Button("Pair") { model.open("\(issuer.api)/pair") }
                                    .buttonStyle(PillButtonStyle())
                            }
                            .contextMenu {
                                Button("Forget this issuer", role: .destructive) { model.forget(issuer) }
                            }
                        }
                    }
                }

                if model.demo {
                    Block(title: "Try it", spacing: 10) {
                        Button { model.open(Demo.grantLink) } label: {
                            Row(icon: "key.horizontal.fill", title: Text("An environment asks for credentials"), chevron: true)
                        }
                        Rule()
                        Button { model.open(Demo.deployLink) } label: {
                            Row(icon: "shippingbox.fill", title: Text("A deploy waits for a yes"), chevron: true)
                        }
                    }
                    .buttonStyle(RowButtonStyle())
                }

                Text("Shipkey is open source. It keeps no account and no keys: a decision is signed by your passkey and checked by your own issuer.")
                    .font(.caption).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
            }
            .screen()
        }
        .background(Theme.background)
        .refreshable { await model.refresh() }
        .navigationTitle("Issuer")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ScanButton() }
        }
    }

    // Not paired yet: one thing to do, and the two ways to do it.
    private var welcome: some View {
        Card {
            Hero(icon: "bell.badge.fill", title: Text("Get told when something waits"))
            Text("Pair this iPhone with your issuer: it lists what is waiting and sends a notification. Approving still takes your passkey.")
                .font(.footnote).foregroundStyle(Theme.muted)
            if canPairHere {
                Button { model.open("https://\(model.demo ? Demo.host : model.passkeyDomain)/pair") } label: {
                    Label("Pair this iPhone", systemImage: "link")
                }
                .buttonStyle(PrimaryButtonStyle())
                Button { model.scanning = true } label: { Label("Scan a QR code", systemImage: "qrcode.viewfinder") }
                    .buttonStyle(QuietButtonStyle())
            } else {
                Button { model.scanning = true } label: { Label("Scan a QR code", systemImage: "qrcode.viewfinder") }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
    }
}

// The second tab: the keys. This iPhone's own, which approves; and the password manager, which holds the
// provider keys behind the gateway.
struct KeysTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                Block(title: "This iPhone's key") {
                    if model.approverKey == nil {
                        Hero(icon: "key.viewfinder", title: Text("Approve without a password manager"))
                        Text("A key made inside this iPhone's Secure Enclave. It never leaves the phone, is never synced, and signs only after Face ID or Touch ID. An issuer that lists it accepts its signature like a passkey's, on any domain.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        Button { model.createApproverKey() } label: { Label("Make a key on this iPhone", systemImage: Biometry.symbol) }
                            .buttonStyle(QuietButtonStyle(color: Theme.green))
                    } else {
                        Button { model.keysPath = [.approverKey] } label: {
                            Row(icon: "key.viewfinder", title: Text("This iPhone's key"), detail: Text("Ready to approve where an issuer lists it"), chevron: true) {
                                Badge(text: "Active")
                            }
                        }
                        .buttonStyle(RowButtonStyle())
                    }
                }

                Block(title: "Password manager", spacing: 10) {
                    if model.paired.isEmpty {
                        Hero(icon: "lock.rectangle.stack.fill", tint: Theme.cyan, title: Text("Vault sync and key plans"))
                        Text("Provider keys stay in your vault. The provisioner reads them with a service account you create and writes them into the gateway; nothing else gets them.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        Notice(text: String(localized: "Pair this iPhone with your issuer first."), color: Theme.warn)
                    } else {
                        ForEach(model.paired) { issuer in
                            if issuer.id != model.paired.first?.id { Rule() }
                            Button { model.keysPath = [.vault(issuer.api)] } label: {
                                Row(
                                    icon: "lock.rectangle.stack.fill", tint: Theme.cyan,
                                    title: Text(model.paired.count == 1 ? String(localized: "Password manager") : issuer.name),
                                    detail: Text("Vault sync and key plans"), chevron: true
                                )
                            }
                            .buttonStyle(RowButtonStyle())
                        }
                    }
                }
            }
            .screen()
        }
        .background(Theme.background)
        .navigationTitle("Keys")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ScanButton() }
        }
    }
}

// The way to a request from anywhere: the system's own bar button, top right.
struct ScanButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.scanning = true } label: { Image(systemName: "qrcode.viewfinder") }
            .accessibilityLabel(Text("Scan a QR code"))
    }
}
