import SwiftUI
import ShipkeyKit

// A deploy waiting for a yes: which commit of which repository, and what its token may do.
struct DeployView: View {
    let id: String
    @State private var session: ApprovalSession
    @State private var deploy: DeployApproval?

    init(link: ApprovalLink, id: String, model: AppModel) {
        self.id = id
        _session = State(initialValue: ApprovalSession(link: link, model: model))
    }

    var body: some View {
        ApprovalScaffold(session: session, title: "Deploy approval", deciding: deploy?.isPending == true && session.nativePasskey) {
            if let deploy {
                details(deploy)
            } else if session.problem == nil {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            }
        } actions: {
            if let deploy {
                DecisionButtons(working: session.working, canApprove: deploy.ruleCurrent ?? false) { decision in
                    Task { await decide(decision) }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard deploy == nil else { return }
        async let deployment: Void = session.loadDeployment()
        do { deploy = try await session.client.deploy(id: id) } catch { session.problem = describe(error) }
        await deployment
    }

    private func decide(_ decision: Decision) async {
        let answer = await session.decide(
            options: { try await session.client.options(deploy: id, decision) },
            send: { try await session.client.decide(deploy: id, decision, credential: $0) }
        )
        if let answer { deploy = answer }
    }

    private func state(_ status: String) -> (LocalizedStringKey, Color) {
        switch status {
        case "pending": return ("Waiting", Theme.warn)
        case "approved": return ("Approved", Theme.green)
        case "used": return ("Deployed", Theme.green)
        case "rejected": return ("Rejected", Theme.danger)
        default: return ("Lapsed", Theme.muted)
        }
    }

    @ViewBuilder
    private func details(_ deploy: DeployApproval) -> some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                Text(deploy.rule).font(.title2.weight(.semibold).monospaced()).foregroundStyle(Theme.text)
                Spacer()
                Badge(text: state(deploy.status).0, color: state(deploy.status).1)
            }
            Field("Repository", deploy.repository, mono: true)
            Field("Branch", deploy.ref, mono: true)
            Field(label: "Commit") {
                Text(deploy.sha.prefix(12)).font(.callout.monospaced())
                if let url = deploy.commitURL { Link("See the commit", destination: url) }
            }
            Field(label: "Changes") {
                if let url = deploy.compareURL, let previous = deploy.previousSha {
                    Link("Compare with \(String(previous.prefix(7))), deployed now", destination: url)
                } else {
                    Text("First deploy of this rule").foregroundStyle(Theme.muted)
                }
            }
            Field("Workflow", deploy.workflow, mono: true)
            if let url = deploy.runURL {
                Field(label: "Run") { Link("See the run", destination: url) }
            } else {
                Field("Run", deploy.runId, mono: true)
            }
            Field("Started by", deploy.actor)
            Field("Asked", when(deploy.createdAt))
        }
        Card {
            Text("What its token may do").font(.headline).foregroundStyle(Theme.text)
            if let policies = deploy.cloudflare {
                ForEach(policies, id: \.self) { policy in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(policy.scopeText).font(.caption).foregroundStyle(Theme.muted)
                        Chips(items: policy.permissions)
                    }
                }
                if let minutes = deploy.minutes {
                    Text("The token lasts \(Int(minutes)) minutes.").font(.callout).foregroundStyle(Theme.muted)
                }
            } else {
                Text("The rule changed after this was asked.").font(.callout).foregroundStyle(Theme.muted)
            }
        }
        if deploy.isPending, deploy.ruleCurrent != true {
            Notice(text: String(localized: "The rule changed after this was asked. The deploy has to be run again before it can be approved."), color: Theme.warn)
        }
    }
}
