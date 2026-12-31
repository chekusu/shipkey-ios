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
        ApprovalScaffold(session: session, title: "Deploy approval", deciding: (loading || deploy?.isPending == true) && session.nativePasskey) {
            if let deploy {
                details(deploy)
            } else if loading {
                skeleton
            }
        } actions: {
            if let deploy {
                DecisionButtons(working: session.working, canApprove: deploy.ruleCurrent ?? false) { decision in
                    Task { await decide(decision) }
                }
            } else {
                DecisionButtons.waiting
            }
        }
        .skeletonFade(!loading)
        .task { await load() }
    }

    // Neither the deploy nor why there is none is here yet.
    private var loading: Bool { deploy == nil && session.problem == nil }

    // The deploy before it is here, in the layout of `details`: what each line is about is known, its value is not.
    private var skeleton: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Card {
                HStack(alignment: .center, spacing: 14) {
                    IconTile(name: "shippingbox.fill", color: Theme.muted, size: 46)
                    VStack(alignment: .leading, spacing: 5) {
                        SkeletonLine(.title3.monospaced().weight(.semibold))
                        // As tall as the badge that comes.
                        Text(verbatim: " ").font(.caption.weight(.semibold)).padding(.vertical, 4).frame(width: 68)
                            .overlay { SkeletonBlock(radius: 12) }
                    }
                }
                Rule()
                SkeletonField("Repository")
                SkeletonField("Branch", 130)
                SkeletonField("Commit", 110, 120)
                SkeletonField("Changes", 180, 110)
                SkeletonField("Workflow", 150, 90)
                SkeletonField("Run", 70)
                SkeletonField("Started by", 60)
                SkeletonField("Asked", 170)
            }
            Block(title: "What its token may do") {
                VStack(alignment: .leading, spacing: 7) {
                    SkeletonLine(.caption, share: 0.4)
                    SkeletonTiles(count: 1, size: 40)
                }
            }
        }
        .skeleton()
    }

    private func load() async {
        guard deploy == nil else { return }
        async let deployment: Void = session.loadDeployment()
        do { deploy = try await session.client.deploy(id: id) } catch { session.fail(error) }
        await deployment
    }

    private func decide(_ decision: Decision) async {
        let answer = await session.decide(
            decision,
            options: { try await session.client.options(deploy: id, decision) },
            send: { try await session.client.decide(deploy: id, decision, credential: $0) }
        )
        if let answer {
            deploy = answer
            session.record(answer)
        }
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
        let state = state(deploy.status)
        Card {
            Hero(icon: "shippingbox.fill", tint: state.1, title: Text(deploy.rule), mono: true) {
                Badge(text: state.0, color: state.1)
            }
            Rule()
            Field("Repository", deploy.repository, mono: true)
            Field("Branch", deploy.ref, mono: true)
            Field(label: "Commit") {
                Text(deploy.sha.prefix(12)).font(.subheadline.monospaced())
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
        Block(title: "What its token may do") {
            if let policies = deploy.cloudflare {
                ForEach(policies, id: \.self) { policy in
                    Stacked(label: Text(verbatim: "Cloudflare · " + policy.scopeText)) { PermissionTiles(items: Permissions.of([policy]), size: 40) }
                }
                if let minutes = deploy.minutes {
                    Rule()
                    Label {
                        Text("The token lasts \(Int(minutes)) minutes.")
                    } icon: {
                        Image(systemName: "clock")
                    }
                    .font(.footnote).foregroundStyle(Theme.muted)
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
