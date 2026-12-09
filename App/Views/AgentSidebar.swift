import SwiftUI
import ShipkeyKit

// The agents of the gateway on screen, from the left of its chat (the button at the top left). The agents it has
// approved come first, then the ones it has not (yet), then the deploy rules. A tap shows only that one's requests and
// decisions in the chat; "Everything" shows them all again. At the bottom, what holds live credentials now, to revoke.
struct AgentSidebar: View {
    @Environment(AppModel.self) private var model
    @GestureState private var drag: CGFloat = 0

    struct Row: Identifiable {
        var id: String { who }
        let who: String
        let deploy: Bool
        let approved: Int
        let waiting: Int
        let last: Date
    }

    private func rows(_ api: String) -> [Row] {
        Dictionary(grouping: FeedItem.all(model, at: api), by: \.who).map { who, items in
            Row(who: who, deploy: items.contains(where: \.isDeploy), approved: items.filter(\.approved).count,
                waiting: items.filter(\.waits).count, last: items.map(\.date).max() ?? .distantPast)
        }
        .sorted { $0.last > $1.last }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = min(330, geometry.size.width * 0.84)
            ZStack(alignment: .leading) {
                if model.agentsOpen {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture { close() }
                        .transition(.opacity)
                    panel(width: width)
                        .offset(x: min(0, drag))
                        .gesture(DragGesture().updating($drag) { value, state, _ in state = value.translation.width }
                            .onEnded { value in if value.translation.width < -width / 4 { close() } })
                        .transition(.move(edge: .leading))
                }
            }
        }
        .animation(.snappy(duration: 0.3), value: model.agentsOpen)
    }

    private func close() {
        withAnimation(.snappy(duration: 0.3)) { model.agentsOpen = false }
    }

    private func choose(_ who: String?) {
        withAnimation(.snappy(duration: 0.3)) {
            model.agentFilter = who
            model.agentsOpen = false
        }
    }

    @ViewBuilder
    private func panel(width: CGFloat) -> some View {
        if let gateway = model.gateway {
            let rows = rows(gateway.api)
            let agents = rows.filter { !$0.deploy }
            let approved = agents.filter { $0.approved > 0 }
            let others = agents.filter { $0.approved == 0 }
            let deploys = rows.filter(\.deploy)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    SigningMark(size: 26, ring: false).frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(gateway.name).font(.headline).foregroundStyle(Theme.text).lineLimit(1)
                        Text(gateway.host).font(.caption2.monospaced()).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        everything(count: rows.reduce(0) { $0 + $1.approved + $1.waiting })
                        if !approved.isEmpty { section("Approved", approved) }
                        if !others.isEmpty { section("Not approved", others) }
                        if !deploys.isEmpty { section("Deploys", deploys) }
                        if rows.isEmpty {
                            Text("No agent has asked this gateway for anything yet.")
                                .font(.footnote).foregroundStyle(Theme.muted).padding(.horizontal, 12).padding(.top, 12)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
                Rule().padding(.horizontal, 18)
                Button { model.agentsOpen = false; model.path = [.issuer(gateway.api)] } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "key.horizontal.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.green)
                            .frame(width: 32, height: 32).background(Theme.raised, in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Live credentials").font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
                            Text("See and revoke what agents hold now").font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(width: width)
            .frame(maxHeight: .infinity, alignment: .top)
            .background {
                UnevenRoundedRectangle(bottomTrailingRadius: 28, topTrailingRadius: 28, style: .continuous)
                    .fill(Color(white: 0.09))
                    .overlay(UnevenRoundedRectangle(bottomTrailingRadius: 28, topTrailingRadius: 28, style: .continuous).stroke(Theme.line))
                    .ignoresSafeArea()
            }
        }
    }

    private func everything(count: Int) -> some View {
        Button { choose(nil) } label: {
            HStack(spacing: 12) {
                Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    .frame(width: 36, height: 36).background(Color(white: 0.16), in: Circle())
                Text("Everything").font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(model.agentFilter == nil ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ rows: [Row]) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted).textCase(.uppercase)
            .padding(.horizontal, 12).padding(.top, 16).padding(.bottom, 4)
        ForEach(rows) { row in
            Button { choose(row.who) } label: {
                HStack(spacing: 12) {
                    AgentAvatar(name: row.who, size: 36, deploy: row.deploy)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.who).font(.callout.monospaced().weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(row.last.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if row.waiting > 0 {
                        Text("\(row.waiting)").font(.caption.weight(.bold)).foregroundStyle(.black)
                            .frame(minWidth: 20, minHeight: 20).padding(.horizontal, 2)
                            .background(Theme.warn, in: Capsule())
                            .accessibilityLabel(Text("\(row.waiting) waiting"))
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(model.agentFilter == row.who ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// Under the header while the chat shows one agent: whose, and an x to show everything again.
struct FilterChip: View {
    let who: String
    let clear: () -> Void

    var body: some View {
        Button(action: clear) {
            HStack(spacing: 7) {
                AgentAvatar(name: who, size: 20)
                Text(who).font(.caption.monospaced().weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
            }
            .padding(.leading, 4).padding(.trailing, 10).padding(.vertical, 4)
            .shipkeyGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Showing \(who) only"))
        .accessibilityHint(Text("Shows everything again"))
    }
}
