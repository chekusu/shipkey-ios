import SwiftUI

// The shipkey mark (shipkey repository, brand/logo/shipkey, icon i4): a key passing through an infinity loop cut out of
// a circle. It is drawn from its own paths, not from an image, so the key can move on its own while a decision is
// being signed.
enum ShipkeyMark {
    // The circle with the loop cut out of it, and the loop alone (where the key shows), in a 1024 box.
    static let circle = "M 1024 512 C 1024 794.77 794.77 1024 512 1024 C 229.23 1024 0 794.77 0 512 C 0 229.23 229.23 0 512 0 C 794.77 0 1024 229.23 1024 512 Z"
    static let loop = "M 474.687 443.733 C 441.439 349.693 345.276 293.282 246.968 310.149 C 148.659 327.016 76.8 412.255 76.8 512 C 76.8 611.745 148.659 696.983 246.968 713.851 C 345.276 730.718 441.439 674.307 474.687 580.267 L 549.313 580.267 C 582.561 674.307 678.724 730.718 777.032 713.851 C 875.341 696.983 947.2 611.745 947.2 512 C 947.2 412.255 875.341 327.016 777.032 310.149 C 678.724 293.282 582.561 349.693 549.313 443.733 L 474.687 443.733 Z"
    static let key = "M 350.398 477.867 L 810.667 477.867 L 810.667 546.133 L 785.067 546.133 L 785.067 597.333 L 716.8 597.333 L 716.8 546.133 L 665.6 546.133 L 665.6 597.333 L 597.333 597.333 L 597.333 546.133 L 350.398 546.133 C 334.548 578.08 298.792 594.913 264.071 586.773 C 229.349 578.633 204.8 547.663 204.8 512 C 204.8 476.337 229.349 445.367 264.071 437.227 C 298.792 429.087 334.548 445.92 350.398 477.867 Z"
}

// A path written in the SVG path language, absolute M, L, C and Z only (what the mark uses), scaled to the rect.
struct SVGShape: Shape {
    let data: String
    var box: CGFloat = 1024

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let scale = min(rect.width, rect.height) / box
        let origin = CGPoint(x: rect.midX - box * scale / 2, y: rect.midY - box * scale / 2)
        var tokens = data.split(separator: " ").map(String.init)[...]
        func point() -> CGPoint {
            let x = CGFloat(Double(tokens.popFirst() ?? "0") ?? 0), y = CGFloat(Double(tokens.popFirst() ?? "0") ?? 0)
            return CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }
        while let command = tokens.popFirst() {
            switch command {
            case "M": path.move(to: point())
            case "L": path.addLine(to: point())
            case "C":
                let one = point(), two = point(), end = point()
                path.addCurve(to: end, control1: one, control2: two)
            case "Z": path.closeSubpath()
            default: break
            }
        }
        return path
    }
}

// The circle less its loop.
private struct MarkBody: Shape {
    func path(in rect: CGRect) -> Path {
        var path = SVGShape(data: ShipkeyMark.circle).path(in: rect)
        path.addPath(SVGShape(data: ShipkeyMark.loop).path(in: rect))
        return path
    }
}

// The mark, still or signing. `waiting` while a signature is asked for (Face ID, a passkey); `done` once the issuer
// took it; `failed` when it was cancelled or refused. Each state starts its own motion when it is set.
struct SigningMark: View {
    enum Phase: Equatable { case still, waiting, done, failed }

    var phase: Phase = .still
    var size: CGFloat = 60
    var ring = true                  // the arc around it while waiting, and the wave when done
    @State private var since = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: phase == .still || reduceMotion)) { context in
            let t = reduceMotion ? 10 : context.date.timeIntervalSince(since)
            let look = look(at: t)
            ZStack {
                if ring && phase == .waiting {
                    Circle()
                        .trim(from: 0, to: 0.18)
                        .stroke(Theme.text.opacity(0.85), style: StrokeStyle(lineWidth: max(1.5, size * 0.025), lineCap: .round))
                        .rotationEffect(.degrees(t / 1.4 * 360))
                        .frame(width: size * 1.3, height: size * 1.3)
                }
                if ring && phase == .done {
                    Circle()
                        .stroke(Theme.green.opacity(look.wave.opacity), lineWidth: max(1.5, size * 0.03))
                        .frame(width: size * 1.3, height: size * 1.3)
                        .scaleEffect(look.wave.scale)
                }
                ZStack {
                    MarkBody().fill(look.color, style: FillStyle(eoFill: true))
                    SVGShape(data: ShipkeyMark.key)
                        .fill(look.color)
                        .opacity(look.keyShade)
                        .scaleEffect(x: 1, y: look.keyTurn)
                        .offset(x: look.keyX * size / 1024)
                        .clipShape(SVGShape(data: ShipkeyMark.loop))
                }
                .frame(width: size, height: size)
                .scaleEffect(look.scale)
                .offset(x: look.shake * size / 140)
            }
            .frame(width: size * 1.3, height: size * 1.3)
        }
        .onChange(of: phase) { since = .now }
        .accessibilityHidden(true)
    }

    private struct Look {
        var keyX: CGFloat = 0
        var keyTurn: CGFloat = 1          // the key's height as it turns: 1 flat, 0 edge-on, -1 turned over
        var keyShade: Double = 1
        var scale: CGFloat = 1
        var shake: CGFloat = 0
        var color = Theme.text
        var wave = (scale: CGFloat(0.7), opacity: 0.0)
    }

    // Where everything is `t` seconds into the phase. The numbers match the preview in the design thread
    // (signing-animation.mp4): the key probes the loop, then is pushed home and turned, or will not turn.
    private func look(at t: Double) -> Look {
        var look = Look()
        func ease(_ x: Double) -> CGFloat { CGFloat(x < 0 ? 0 : x > 1 ? 1 : (1 - cos(x * .pi)) / 2) }
        switch phase {
        case .still:
            break
        case .waiting:
            look.keyX = -170 * (1 - CGFloat((1 + cos(t / 1.6 * 2 * .pi)) / 2))
            look.scale = 1 - 0.03 * CGFloat((1 - cos(t / 1.6 * 2 * .pi)) / 2)
        case .done:
            // Pushed home, then turned half a turn the way a key is turned in a lock (its teeth go from below to above,
            // passing edge-on), past it a little and back as it clicks; then it is green and the ring goes out.
            look.keyX = 70 * ease(t / 0.3)
            let turn = t < 0.3 ? 0 : t < 0.95 ? 192 * ease((t - 0.3) / 0.65) : t < 1.15 ? 192 - 12 * ease((t - 0.95) / 0.2) : 180
            look.keyTurn = CGFloat(cos(turn * .pi / 180))
            look.keyShade = 1 - 0.35 * abs(sin(turn * .pi / 180))
            if t > 1.0 && t < 1.05 { look.scale = 1 - 0.04 * ease((t - 1.0) / 0.05) }
            else if t >= 1.05 && t < 1.4 { look.scale = 0.96 + 0.12 * CGFloat(sin((t - 1.05) / 0.35 * .pi)) + 0.04 * ease((t - 1.05) / 0.35) }
            look.color = t > 1.02 ? Theme.green : Theme.text
            if t > 1.05 && t < 1.85 {
                let w = (t - 1.05) / 0.8
                look.wave = (0.7 + 0.65 * CGFloat(w), 0.7 * (1 - w))
            }
        case .failed:
            // The key will not turn: it jiggles, the mark shakes and goes red for a moment, and the key comes back.
            look.keyX = t < 0.3 ? 70 * ease(t / 0.15) - 70 * ease((t - 0.15) / 0.15) : -170 * ease((t - 0.5) / 0.3)
            if t > 0.15 && t < 0.45 { look.keyTurn = CGFloat(cos(18 * sin((t - 0.15) / 0.3 * .pi * 2) * .pi / 180)) }
            if t > 0.15 && t < 0.6 { look.shake = 6 * CGFloat(sin((t - 0.15) / 0.1 * .pi)) * CGFloat(1 - (t - 0.15) / 0.45) }
            look.color = t > 0.2 && t < 0.75 ? Theme.danger : Theme.text
            if t > 1.4 { look.keyX = 0 }
        }
        return look
    }
}

// A brand's own shape from the asset catalog (Assets.xcassets/Brands), tinted with our colours.
struct BrandIcon: View {
    let name: String            // an asset name, or an SF Symbol when `symbol`
    var symbol = false
    var size: CGFloat = 18
    var color = Theme.green

    var body: some View {
        Group {
            if symbol {
                Image(systemName: name).font(.system(size: size * 0.9, weight: .semibold))
            } else {
                Image(name).renderingMode(.template).resizable().scaledToFit()
            }
        }
        .foregroundStyle(color)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
