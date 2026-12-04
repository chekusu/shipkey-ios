import CoreImage
import PhotosUI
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
        NavigationStack(path: $model.path) {
            HomeView()
                .navigationDestination(for: Route.self) { route in
                    // The id makes a link opened over another one a new screen: without it the stack keeps the
                    // screen of the request before, with what it loaded.
                    destination(route).id(route)
                }
        }
        .alert("Shipkey", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.problem ?? "")
        }
    }
}

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var scanning = false
    @State private var typed = ""
    @State private var photo: PhotosPickerItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(verbatim: "›_").font(.title.monospaced().weight(.bold)).foregroundStyle(Theme.green)
                        Text(verbatim: "shipkey").font(.title.monospaced().weight(.bold)).foregroundStyle(Theme.text)
                        if model.demo { Badge(text: "Demo", color: Theme.cyan) }
                    }
                    Text("Approve what your agents and deploys ask for, with your passkey.")
                        .font(.callout).foregroundStyle(Theme.muted)
                }
                .padding(.top, 8)

                Button { scanning = true } label: { Label("Scan a QR code", systemImage: "qrcode.viewfinder") }
                    .buttonStyle(PrimaryButtonStyle())

                // A QR code in a screenshot or a saved picture. The system picker hands over only the chosen photo:
                // the app never asks for the library.
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Read a QR code from a photo", systemImage: "photo")
                }
                .buttonStyle(QuietButtonStyle())
                .onChange(of: photo) { _, item in
                    guard let item else { return }
                    photo = nil
                    Task { await read(item) }
                }

                Card {
                    Text("Or enter it").font(.headline).foregroundStyle(Theme.text)
                    TextField("Approval link or check code", text: $typed)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit(submit)
                        .padding(12)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    HStack(spacing: 10) {
                        PasteButton(payloadType: String.self) { strings in
                            if let first = strings.first { Task { @MainActor in model.open(first) } }
                        }
                        .labelStyle(.titleAndIcon)
                        .buttonBorderShape(.capsule)
                        Spacer()
                        Button("Open", action: submit)
                            .font(.headline)
                            .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                if model.demo {
                    Card {
                        Text("Try it").font(.headline).foregroundStyle(Theme.text)
                        Button { model.open(Demo.grantLink) } label: { row("key.horizontal", "An environment asks for credentials") }
                        Divider().overlay(Theme.line)
                        Button { model.open(Demo.deployLink) } label: { row("shippingbox", "A deploy waits for a yes") }
                    }
                }

                ForEach(model.paired) { issuer in
                    InboxCard(issuer: issuer)
                }

                if model.paired.isEmpty, !model.passkeyDomain.isEmpty, model.passkeyDomain != "issuer.example.com" || model.demo {
                    Card {
                        Text("Get told when something waits").font(.headline).foregroundStyle(Theme.text)
                        Text("Pair this iPhone with your issuer: it lists what is waiting and sends a notification. Approving still takes your passkey.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        Button { model.open("https://\(model.demo ? Demo.host : model.passkeyDomain)/pair") } label: {
                            Label("Pair this iPhone", systemImage: "link")
                        }
                        .buttonStyle(QuietButtonStyle(color: Theme.green))
                    }
                }

                let unpaired = model.issuers.filter { known in !model.paired.contains { $0.api == known.api } }
                if !unpaired.isEmpty {
                    Card {
                        Text("Your issuers").font(.headline).foregroundStyle(Theme.text)
                        ForEach(unpaired) { issuer in
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.shield.fill").foregroundStyle(Theme.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(issuer.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                                    Text(issuer.host).font(.caption.monospaced()).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Button("Pair") { model.open("\(issuer.api)/pair") }
                                    .font(.subheadline.weight(.semibold))
                            }
                            .contextMenu {
                                Button("Forget this issuer", role: .destructive) { model.forget(issuer) }
                            }
                        }
                        Text("A check code typed above is looked up on the issuer used last.")
                            .font(.caption).foregroundStyle(Theme.muted)
                    }
                }

                Button { model.path = [.approverKey] } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "key.viewfinder").foregroundStyle(Theme.green).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("This iPhone's key").font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
                            Text(model.approverKey == nil ? String(localized: "Approve without a password manager") : String(localized: "Ready to approve where an issuer lists it"))
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
                    }
                    .padding(16)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
                }
                .buttonStyle(.plain)

                Text("Shipkey is open source. It keeps no account and no keys: a decision is signed by your passkey and checked by your own issuer.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(16)
        }
        .background(Theme.background)
        .refreshable { await model.refresh() }
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $scanning) {
            ScannerView { text in
                scanning = false
                if let text { model.open(text) }
            }
        }
    }

    private func read(_ item: PhotosPickerItem) async {
        let texts: [String] = await {
            guard let data = try? await item.loadTransferable(type: Data.self), let image = CIImage(data: data) else { return [] }
            let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
            return (detector?.features(in: image) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        }()
        if let link = texts.first(where: { ApprovalLink($0) != nil }) {
            model.open(link)
        } else {
            model.problem = String(localized: "No Shipkey approval link was found in that photo.")
        }
    }

    private func submit() {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.open(text)
        if model.problem == nil { typed = "" }
    }

    private func row(_ icon: String, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Theme.green).frame(width: 24)
            Text(title).font(.callout).foregroundStyle(Theme.text)
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
        }
        .contentShape(Rectangle())
    }
}
