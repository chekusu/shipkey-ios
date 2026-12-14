import SwiftUI
import SafariServices
import ShipkeyKit

struct Card<Content: View>: View {
    var spacing: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(Theme.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).stroke(Theme.line))
    }
}

// A card under a small title, with an optional line of explanation under it: the title says what the card is, so
// the card holds only its content.
struct Block<Content: View>: View {
    let title: LocalizedStringKey
    var footer: LocalizedStringKey?
    var spacing: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)
            Card(spacing: spacing) { content }
            if let footer {
                Text(footer).font(.caption).foregroundStyle(Theme.muted).padding(.horizontal, 6)
            }
        }
        .padding(.top, 6)
    }
}

// The hairline between the rows of a card.
struct Rule: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

// A symbol on a tinted square: what a row or a screen is about.
struct IconTile: View {
    let name: String
    var color = Theme.green
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size * 0.47, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

// One line of a list: a symbol, a title over a detail, and what stands at its end.
struct Row<Trailing: View>: View {
    let icon: String
    var tint = Theme.green
    let title: Text
    var detail: Text?
    var mono = false
    var chevron = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            IconTile(name: icon, color: tint)
            VStack(alignment: .leading, spacing: 2) {
                title.font(mono ? .callout.monospaced().weight(.semibold) : .callout.weight(.semibold)).foregroundStyle(Theme.text)
                    .lineLimit(mono ? 1 : 2).multilineTextAlignment(.leading)
                if let detail { detail.font(.caption).foregroundStyle(Theme.muted).lineLimit(2) }
            }
            Spacer(minLength: 8)
            trailing
            if chevron { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted.opacity(0.7)) }
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}

extension Row where Trailing == EmptyView {
    init(icon: String, tint: Color = Theme.green, title: Text, detail: Text? = nil, mono: Bool = false, chevron: Bool = false) {
        self.init(icon: icon, tint: tint, title: title, detail: detail, mono: mono, chevron: chevron) { EmptyView() }
    }
}

// A label and its value on one line. Nothing is drawn for a value that is not there.
// Each label has its icon on the left, from one set, so a row reads at a glance (as in the approval email).
struct Field<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    static var icons: [String: String] {
        [
            "Repository": "folder", "Branch": "arrow.triangle.branch", "Commit": "smallcircle.filled.circle",
            "Changes": "plusminus", "Workflow": "gearshape.2", "Run": "play.circle", "Started by": "person",
            "Asked": "clock", "Account": "person.crop.circle", "Asked as": "person.text.rectangle",
            "Profile": "slider.horizontal.3", "Capability": "bolt.shield", "Note": "note.text", "From": "mappin.and.ellipse",
            "Renews": "arrow.clockwise", "Key fingerprint": "touchid", "Key name": "key", "Name": "tag",
            "Password manager": "lock.shield", "Service account": "person.badge.key", "Vault name": "archivebox",
            "Last sync": "arrow.triangle.2.circlepath", "Gateway secret": "key.horizontal",
            "Approval link or check code": "link", "credential": "key",
        ]
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Label {
                Text(LocalizedStringKey(label))
            } icon: {
                Image(systemName: Self.icons[label] ?? "circle.fill")
                    .frame(width: 20)
                    .opacity(Self.icons[label] == nil ? 0 : 1)
            }
            .labelStyle(TightLabel())
            .font(.subheadline).foregroundStyle(Theme.muted).fixedSize()
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) { content }
                .font(.subheadline).foregroundStyle(Theme.text)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

extension Field where Content == FieldValue {
    init?(_ label: String, _ value: String?, mono: Bool = false, oneLine: Bool = false) {
        guard let value, !value.isEmpty else { return nil }
        self.label = label
        self.content = FieldValue(text: value, mono: mono, oneLine: oneLine)
    }
}

// A value as it was given. One that must be read in one piece (a fingerprint) shrinks before it wraps.
struct FieldValue: View {
    let text: String
    let mono: Bool
    let oneLine: Bool

    var body: some View {
        Text(text)
            .font(mono ? .subheadline.monospaced() : .subheadline)
            .lineLimit(oneLine ? 1 : nil)
            .minimumScaleFactor(oneLine ? 0.7 : 1)
    }
}

// A label over what it names, for values too wide for one line: chips, a block of text.
struct Stacked<Content: View>: View {
    let label: Text
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            label.font(.caption).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
            content
        }
    }
}

struct Badge: View {
    let text: LocalizedStringKey
    var color = Theme.green

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .foregroundStyle(color)
            .background(color.opacity(0.13), in: Capsule())
            .fixedSize()
    }
}

struct Notice: View {
    let text: String
    var color = Theme.danger
    var icon: String? = nil     // what it is about; by default what its color says: done, a caution, or a problem

    private var symbol: String {
        if let icon { return icon }
        if color == Theme.green { return "checkmark.circle.fill" }
        if color == Theme.warn { return "exclamationmark.circle.fill" }
        return "exclamationmark.triangle.fill"
    }

    // Large and centred, led by its symbol in a tile, as the app's other states are: not a line of small print.
    var body: some View {
        VStack(spacing: 14) {
            IconTile(name: symbol, color: color, size: 64)
            Text(text)
                .font(.callout).foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20).padding(.vertical, 26)
        .frame(maxWidth: .infinity)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(color.opacity(0.18)))
        .accessibilityElement(children: .combine)
    }
}

// The start of a screen: what it is about, large, with one line under it (a word of explanation, or a badge).
struct Hero<Below: View>: View {
    let icon: String
    var tint = Theme.green
    let title: Text
    var mono = false
    @ViewBuilder var below: Below

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            IconTile(name: icon, color: tint, size: 46)
            VStack(alignment: .leading, spacing: 5) {
                title.font(mono ? .title3.monospaced().weight(.semibold) : .title3.weight(.semibold)).foregroundStyle(Theme.text)
                    .lineLimit(2).minimumScaleFactor(0.8)
                below.font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
    }
}

extension Hero where Below == EmptyView {
    init(icon: String, tint: Color = Theme.green, title: Text, mono: Bool = false) {
        self.init(icon: icon, tint: tint, title: title, mono: mono) { EmptyView() }
    }
}

// How something ended: one large mark, what happened, and what it means.
struct Outcome: View {
    let icon: String
    var mark = false            // the shipkey mark, unlocked, instead of the icon
    var color = Theme.green
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 10) {
            if mark {
                SigningMark(phase: .done, size: 64).padding(.bottom, 2)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 76, height: 76)
                    .background(color.opacity(0.13), in: Circle())
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
            }
            Text(title).font(.title2.weight(.semibold)).foregroundStyle(Theme.text)
            Text(detail).font(.callout).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, Theme.margin)
    }
}

// What is pinned to the bottom of a screen: the decision.
struct ActionBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 10) { content }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    // A place to type, on a card.
    func inputField() -> some View {
        self.padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .foregroundStyle(Theme.text)
    }

    // The frame every screen shares: the dark background, and the same margins.
    func screen() -> some View {
        self.padding(.horizontal, Theme.margin)
            .padding(.top, 8)
            .padding(.bottom, 24)
    }
}

// Names of what a grant gives, wrapped like words.
struct Chips: View {
    let items: [String]

    var body: some View {
        Flow(spacing: 6) {
            ForEach(items, id: \.self) { item in
                Text(item)
                    .font(.caption.monospaced())
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .foregroundStyle(Theme.text)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
    }
}

struct Flow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews)
        for (index, point) in rows.points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, widest, y + rowHeight)
    }
}

// The issuer a request came from: always on screen, because the link chose it.
struct IssuerHeader: View {
    let name: String?
    let host: String
    let known: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: known ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.title3)
                .foregroundStyle(known ? Theme.green : Theme.warn)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                if let name { Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1) }
                Text(host).font(.caption.monospaced()).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if !known { Badge(text: "First time", color: Theme.warn) }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

// The issuer's own approval page, in the system's in-app browser: the way to approve on an issuer whose domain this
// build is not associated with. The page runs in Safari's process; the app sees nothing of it.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(Theme.green)
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

func when(_ iso: String?) -> String? {
    guard let date = Timestamp.date(iso) else { return nil }
    // The year is said only when it is not this one.
    let thisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
    let day = thisYear ? date.formatted(.dateTime.month(.abbreviated).day().hour().minute()) : date.formatted(date: .abbreviated, time: .shortened)
    return date.formatted(.relative(presentation: .named)) + " · " + day
}

// An icon and its words, closer together than the system's own label.
struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            configuration.title
        }
    }
}
