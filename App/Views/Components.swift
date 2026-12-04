import SwiftUI
import SafariServices
import ShipkeyKit

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
    }
}

// A label over its value. Nothing is drawn for a value that is not there.
struct Field<Content: View>: View {
    let label: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(Theme.muted)
            content.font(.callout).foregroundStyle(Theme.text)
        }
    }
}

extension Field where Content == Text {
    init?(_ label: LocalizedStringKey, _ value: String?, mono: Bool = false) {
        guard let value, !value.isEmpty else { return nil }
        self.label = label
        self.content = Text(value).font(mono ? .callout.monospaced() : .callout)
    }
}

struct Badge: View {
    let text: LocalizedStringKey
    var color = Theme.green

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct Notice: View {
    let text: String
    var color = Theme.danger

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(color)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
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
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .foregroundStyle(Theme.text)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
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
            Image(systemName: known ? "checkmark.shield.fill" : "exclamationmark.shield")
                .foregroundStyle(known ? Theme.green : Theme.warn)
            VStack(alignment: .leading, spacing: 2) {
                if let name { Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text) }
                Text(host).font(.caption.monospaced()).foregroundStyle(Theme.muted)
            }
            Spacer()
            if !known { Badge(text: "First time", color: Theme.warn) }
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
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
    return date.formatted(.relative(presentation: .named)) + " · " + date.formatted(date: .abbreviated, time: .shortened)
}
