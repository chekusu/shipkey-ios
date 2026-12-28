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
            case .setup(let code): NodeSetupView(link: link, code: code, model: model)
            }
        case .issuer(let api): AgentsView(api: api)
        case .vault(let api): VaultView(api: api)
        case .approverKey: ApproverKeyView()
        case .activity(let entry): ActivityView(entry: entry)
        }
    }

    // A tap on the Gateway tab while its chat shows goes to the newest: the chat reads downwards, so the system's own
    // answer to that tap, the top, is its oldest.
    private var tab: Binding<HomeTab> {
        Binding(get: { model.tab }, set: { chosen in
            if chosen == .issuer && model.tab == .issuer && model.path.isEmpty { model.jumpToLatest += 1 }
            model.tab = chosen
        })
    }

    var body: some View {
        @Bindable var model = model
        TabView(selection: tab) {
            NavigationStack(path: $model.path) {
                GatewayTab()
                    .navigationDestination(for: Route.self) { route in
                        // The id makes a link opened over another one a new screen: without it the stack keeps the
                        // screen of the request before, with what it loaded.
                        destination(route).id(route)
                    }
            }
            .tabItem { Label("Gateway", systemImage: "checkmark.shield.fill") }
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
        // The gateway menu opens from the header on both tabs, so it hangs here, not on one tab: a sheet on a tab
        // that is not showing waits until that tab is shown again.
        .sheet(isPresented: $model.gatewayMenu) { GatewayMenu() }
        // A request, from a notification, a link or the chat: most of the screen, over the chat, not a page of its own.
        .sheet(item: $model.presented) { route in
            NavigationStack { destination(route) }
                .presentationDetents([.fraction(0.78), .large])
                .presentationCornerRadius(38)
                .presentationBackground(Color(white: 0.06))
                .preferredColorScheme(.dark)
        }
        // While the scan sheet is up it says what went wrong itself: an alert under a sheet is not seen.
        .alert("Shipkey", isPresented: Binding(get: { model.problem != nil && !model.scanning && model.presented == nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.problem ?? "")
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
