import SwiftUI
import ShipkeyKit

// What a request costs and where, before anything else about it: the amount large, the services it names as icons, and
// whose word the amount is. An amount nobody gave is said as loudly as one that was.
struct SpendLine: View {
    enum Basis { case declared, reason, price }

    let usd: Double?
    var currency = "USD"
    var expected: Double? = nil
    let places: [Permission]
    let basis: Basis
    var large = false

    init(_ spending: RequestSummary.Spending, large: Bool = false) {
        usd = spending.usd
        expected = spending.expectedUsd
        // Several routes of one service ("fal", "fal-queue") are one place.
        places = spending.services.map(Permissions.provider).reduce(into: []) { list, item in
            if !list.contains(where: { $0.label == item.label }) { list.append(item) }
        }
        basis = spending.source == .declared ? .declared : .reason
        self.large = large
    }

    // A price the approval itself pays, such as a domain's.
    init(price: Double, currency: String, place: Permission) {
        usd = price
        self.currency = currency
        places = [place]
        basis = .price
    }

    var body: some View {
        VStack(alignment: .leading, spacing: large ? 10 : 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                amount
                if let expected {
                    Text("Expects \(money(expected))").font(large ? .subheadline : .caption).foregroundStyle(Theme.muted)
                }
            }
            if places.isEmpty {
                Label("Service not named", systemImage: "questionmark.circle")
                    .font(large ? .subheadline : .caption).foregroundStyle(Theme.warn).labelStyle(TightLabel())
            } else {
                Flow(spacing: 10) {
                    ForEach(places) { place in
                        HStack(spacing: 5) {
                            BrandIcon(name: place.icon, symbol: place.symbol, size: large ? 18 : 14)
                            Text(place.label).font(large ? .callout.weight(.semibold) : .footnote.weight(.semibold)).foregroundStyle(Theme.text)
                        }
                    }
                }
            }
            if usd != nil {
                Group {
                    switch basis {
                    case .declared: Text("The agent's own limit, not enforced")
                    case .reason: Text("Highest amount in its reason, not enforced")
                    case .price: Text("Paid when you approve")
                    }
                }
                .font(large ? .footnote : .caption2).foregroundStyle(Theme.muted)
            }
        }
        .padding(.horizontal, large ? 16 : 12).padding(.vertical, large ? 14 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warn.opacity(0.1), in: RoundedRectangle(cornerRadius: large ? 16 : 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var amount: some View {
        if let usd {
            (basis == .price ? Text(verbatim: money(usd)) : Text("Up to \(money(usd))"))
                .font((large ? Font.title : .title3).weight(.bold)).foregroundStyle(Theme.warn)
        } else {
            Label("No dollar amount given", systemImage: "exclamationmark.triangle.fill")
                .font((large ? Font.title3 : .callout).weight(.bold)).foregroundStyle(Theme.danger).labelStyle(TightLabel())
        }
    }

    private func money(_ value: Double) -> String {
        value.formatted(.currency(code: currency).precision(.fractionLength(value == value.rounded() ? 0...0 : 2...4)))
    }
}
