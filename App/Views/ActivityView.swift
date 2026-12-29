import SwiftUI
import ShipkeyKit

// A decision already made, read again from the chat: the same sheet as when it was asked, without the buttons.
// It is drawn from what this iPhone kept when it decided, or was told how it ended, so it opens at once and without the network.
struct ActivityView: View {
    let entry: Activity
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                ActivityDetails(entry: entry)
            }
            .padding(.top, 18)
            .screen()
        }
        .background(Theme.background)
        .navigationTitle(entry.kind == .product ? Text("Product token request") : entry.kind == .deploy ? Text("Deploy") : Text("Credentials"))
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                    .frame(width: 30, height: 30).background(Theme.raised, in: Circle())
            }
            .accessibilityLabel(Text("Close"))
            .padding(.trailing, Theme.margin).padding(.top, 12)
        }
    }
}

// What a decision showed, as the approval sheet had it: who asked, what was decided and when, and what it gave.
// Shown when a decision is read again from the chat, and when a link to a request already decided here is opened.
struct ActivityDetails: View {
    let entry: Activity

    var body: some View {
        let summary = entry.summary
        HStack(alignment: .center, spacing: 14) {
            AgentAvatar(name: entry.who, size: 56, deploy: entry.kind == .deploy)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.who).font(.title2.monospaced().weight(.semibold)).foregroundStyle(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(entry.subtitle ?? (entry.kind == .deploy ? String(localized: "Deploy") : String(localized: "Credentials")))
                    .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                if let session = summary.session { SessionTag(session: session) }
            }
            Spacer(minLength: 0)
        }
        if let task = entry.task, !task.isEmpty {
            Text(verbatim: task).font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
        }
        Label {
            Text(entry.ending(.abbreviated))
        } icon: {
            Image(systemName: entry.endingSymbol)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(entry.endingColor)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(entry.endingColor.opacity(0.12), in: Capsule())
        if let failure = entry.failure, !failure.isEmpty {
            Text(verbatim: failure).font(.footnote).foregroundStyle(Theme.danger).textSelection(.enabled)
        }
        if summary.purpose != nil, let why = entry.why, !why.isEmpty {
            Text("“\(why)”")
                .font(.body).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .textSelection(.enabled)
        }
        if let spending = summary.spending { SpendLine(spending, large: true) }
        // One line of where, how long and which code, as the sheet had it.
        HStack(spacing: 16) {
            if let from = entry.from?.split(separator: ",").first {
                Label(String(from), systemImage: entry.kind == .deploy ? "arrow.triangle.branch" : "mappin.and.ellipse")
            }
            if let lasts = entry.lasts { Label(lasts, systemImage: "clock") }
            if let code = entry.code { Text(code).font(.subheadline.monospaced()) }
        }
        .font(.subheadline).foregroundStyle(Theme.muted)
        .labelStyle(TightLabel())
        if let product = entry.product {
            ProductPlan(request: product)
        } else if entry.isCapability {
            CapabilityEffect(effect: entry.title, worst: entry.worst, tier: entry.tier)
        }
        if let groups = entry.groups, !groups.isEmpty {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                VStack(alignment: .leading, spacing: 10) {
                    Label(group.title, systemImage: group.symbol)
                        .font(.subheadline).foregroundStyle(Theme.muted).labelStyle(TightLabel())
                        .lineLimit(1).truncationMode(.middle)
                    PermissionTiles(items: group.items, size: 48, showSub: true).padding(.leading, 4)
                }
            }
        } else if !entry.isCapability, entry.product == nil {
            Text(entry.headline).font(.headline).foregroundStyle(Theme.text)
            if !entry.permissions.isEmpty {
                PermissionTiles(items: entry.permissions, size: 48, showSub: true).padding(.leading, 4)
            }
        }
        if let fields = entry.fields, !fields.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(fields, id: \.self) { line in
                    Field(label: line.label) {
                        if let link = line.link.flatMap(URL.init(string:)) {
                            Link(line.value, destination: link).font(line.mono ? .subheadline.monospaced() : .subheadline)
                        } else {
                            FieldValue(text: line.value, mono: line.mono, oneLine: false)
                        }
                    }
                }
            }
            .padding(16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        } else {
            Text("This was decided before the app kept every detail. Newer decisions keep all of what the request showed.")
                .font(.footnote).foregroundStyle(Theme.muted)
        }
    }
}
