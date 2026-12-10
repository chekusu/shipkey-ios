import SwiftUI
import ShipkeyKit
import UIKit

// A self-hosted node's setup link (`shipkey-node invite`): this iPhone's Secure Enclave key becomes an approver of
// the node, and the phone pairs with it, in one step. The node is in the owner's tailnet, so this phone must be on it
// too; the one-time code in the link is what lets the key in.
struct NodeSetupView: View {
    let link: ApprovalLink
    let code: String
    let model: AppModel
    @State private var deployment: DeploymentInfo?
    @State private var loaded = false
    @State private var working = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                IssuerHeader(name: deployment?.name, host: link.host, known: model.isKnown(link))
                Card {
                    Hero(icon: "network.badge.shield.half.filled", title: Text("Set up this iPhone for your node"))
                    Text("Your node runs on your own machine, inside your Tailscale network. This iPhone becomes one of its approvers with a key made in its Secure Enclave, and is told when a request waits. Each approval still takes Face ID.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    Rule()
                    Field("Name", UIDevice.current.name)
                    if let key = model.approverKey { Field("Key fingerprint", PublicKeyFormat.fingerprint(spki: key.spki), mono: true, oneLine: true) }
                }
                if loaded, deployment?.isNode != true {
                    Notice(text: String(localized: "This address does not say it is a shipkey node."))
                }
                if let problem { Notice(text: problem) }
            }
            .screen()
        }
        .background(Theme.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ActionBar {
                Button { Task { await setUp() } } label: {
                    if working { ProgressView().tint(.black) } else { Label(String(localized: "Set up with this iPhone's key"), systemImage: Biometry.symbol) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(working || !loaded || deployment?.isNode != true)
            }
        }
        .navigationTitle("Node setup")
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard !loaded else { return }
        do {
            deployment = try await IssuerClient.deployment(origin: link.origin, transport: model.transport)
            loaded = true
        } catch {
            problem = String(localized: "The node cannot be reached. Is this iPhone connected to your Tailscale network?") + " " + describe(error)
        }
    }

    private func setUp() async {
        working = true
        problem = nil
        defer { working = false }
        do {
            try await model.setUpNode(link, code: code, deployment: deployment)
            dismiss()
        } catch SignError.cancelled {
        } catch SignError.unavailable(let reason) {
            problem = reason
        } catch IssuerError.api(_, let code, _) where code == "invite_invalid" {
            problem = String(localized: "This setup link was used already or has expired. Run shipkey-node invite on the node for a new one.")
        } catch {
            problem = describe(error)
        }
    }
}
