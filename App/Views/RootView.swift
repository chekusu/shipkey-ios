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
            VStack(alignment: .leading, spacing: Theme.gap) {
                header

                // What waits comes first: it is what the app is opened for.
                ForEach(model.paired) { issuer in
                    InboxCard(issuer: issuer)
                }

                openers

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

                if model.paired.isEmpty, !model.passkeyDomain.isEmpty, model.passkeyDomain != "issuer.example.com" || model.demo {
                    Card {
                        Hero(icon: "bell.badge.fill", title: Text("Get told when something waits"))
                        Text("Pair this iPhone with your issuer: it lists what is waiting and sends a notification. Approving still takes your passkey.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        Button { model.open("https://\(model.demo ? Demo.host : model.passkeyDomain)/pair") } label: {
                            Label("Pair this iPhone", systemImage: "link")
                        }
                        .buttonStyle(QuietButtonStyle(color: Theme.green))
                    }
                    .padding(.top, 6)
                }

                let unpaired = model.issuers.filter { known in !model.paired.contains { $0.api == known.api } }
                if !unpaired.isEmpty {
                    Block(title: "Your issuers", footer: "A check code typed above is looked up on the issuer used last.", spacing: 10) {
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

                Button { model.path = [.approverKey] } label: {
                    Card {
                        Row(
                            icon: "key.viewfinder", title: Text("This iPhone's key"),
                            detail: Text(model.approverKey == nil ? String(localized: "Approve without a password manager") : String(localized: "Ready to approve where an issuer lists it")),
                            chevron: true
                        )
                    }
                }
                .buttonStyle(RowButtonStyle())
                .padding(.top, 6)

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
        .scrollDismissesKeyboard(.interactively)
        // Nothing scrolls under the clock: this screen has no navigation bar to cover it.
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 0).frame(maxWidth: .infinity).background(Theme.background)
        }
        .refreshable { await model.refresh() }
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $scanning) {
            ScannerView { text in
                scanning = false
                if let text { model.open(text) }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: "›_").font(.title.monospaced().weight(.bold)).foregroundStyle(Theme.green)
                Text(verbatim: "shipkey").font(.title.monospaced().weight(.bold)).foregroundStyle(Theme.text)
                if model.demo { Badge(text: "Demo", color: Theme.cyan) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text("Approve what your agents and deploys ask for, with your passkey.")
                .font(.subheadline).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 6)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    // The three ways to open a request: the camera, a picture, or its link or code.
    private var openers: some View {
        VStack(spacing: 10) {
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

            HStack(spacing: 8) {
                TextField("Approval link or check code", text: $typed)
                    .font(.callout.monospaced())
                    .foregroundStyle(Theme.text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit(submit)
                if typed.trimmingCharacters(in: .whitespaces).isEmpty {
                    // The system's paste button: the clipboard is read only when it is tapped.
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { Task { @MainActor in model.open(first) } }
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                } else {
                    Button(action: submit) {
                        Image(systemName: "arrow.right.circle.fill").font(.title2).foregroundStyle(Theme.green)
                    }
                    .accessibilityLabel(Text("Open"))
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .frame(minHeight: 52)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).stroke(Theme.line))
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
}
