import SwiftUI
import ShipkeyKit

// A decision already made, read again from the chat: the same sheet as when it was asked, without the buttons.
// It is drawn from what this iPhone kept when it decided, so it opens at once and without the network.
struct ActivityView: View {
    let entry: Activity
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack(alignment: .center, spacing: 14) {
                    AgentAvatar(name: entry.who, size: 56, deploy: entry.kind == .deploy)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.who).font(.title2.monospaced().weight(.semibold)).foregroundStyle(Theme.text)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Text(entry.subtitle ?? (entry.kind == .deploy ? String(localized: "Deploy") : String(localized: "Credentials")))
                            .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                Label {
                    Text(entry.approved
                         ? "You approved · \(entry.at.formatted(date: .abbreviated, time: .shortened))"
                         : "You rejected · \(entry.at.formatted(date: .abbreviated, time: .shortened))")
                } icon: {
                    Image(systemName: entry.approved ? "checkmark.circle.fill" : "xmark.circle.fill")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(entry.approved ? Theme.green : Theme.danger)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background((entry.approved ? Theme.green : Theme.danger).opacity(0.12), in: Capsule())
                if let why = entry.why, !why.isEmpty {
                    Text("“\(why)”")
                        .font(.body).foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .textSelection(.enabled)
                }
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
                if entry.isCapability {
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
                } else if !entry.isCapability {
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
            .padding(.top, 18)
            .screen()
        }
        .background(Theme.background)
        .navigationTitle(entry.kind == .deploy ? Text("Deploy") : Text("Credentials"))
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
