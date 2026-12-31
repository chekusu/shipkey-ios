import SwiftUI

// What stands in for content that is still coming: the screen as it will be, with a block or a line for each thing not
// known yet, and the real view for all that is. Copied from the Sandbank Agent SDK (SandbankUICore `Skeleton`), like
// the glass in Theme.swift, so the app does not depend on the SDK. The app is dark only, so the blocks are white.
struct SkeletonBlock: View {
    var width: CGFloat?
    var height: CGFloat?
    var radius: CGFloat = 6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // One soft light passes over every block each 1.4 seconds: a band 260 points wide, 1200 from the next. Where it
    // is follows from the clock and the block's place on the screen, so blocks in different rows share it.
    private static let period = 1.4, spacing = 1200.0, band = 260.0
    private static let rest = Color.white.opacity(0.15), lit = Color.white.opacity(0.25)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if reduceMotion {
                shape.fill(Self.rest)
            } else {
                GeometryReader { geo in
                    TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                        let width = max(geo.size.width, 1)
                        let start = Self.start(at: timeline.date.timeIntervalSinceReferenceDate, x: geo.frame(in: .global).minX)
                        shape.fill(LinearGradient(
                            colors: [Self.rest, Self.lit, Self.rest],
                            startPoint: UnitPoint(x: start / width, y: 0.5),
                            endPoint: UnitPoint(x: (start + Self.band) / width, y: 0.5)
                        ))
                    }
                }
            }
        }
        .frame(width: width, height: height)
    }

    private static func start(at time: Double, x: Double) -> Double {
        let place = (time / period * spacing - x).truncatingRemainder(dividingBy: spacing)
        return (place < 0 ? place + spacing : place) - band
    }
}

// One line of text in `font`, as tall as the text it stands for at every text size. A title takes 0.6 of the width
// there is, the smaller line under it 0.4.
struct SkeletonLine: View {
    var font: Font = .body
    var share = 0.6

    init(_ font: Font = .body, share: Double = 0.6) {
        self.font = font
        self.share = share
    }

    var body: some View {
        Text(verbatim: " ").font(font).hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                GeometryReader { geo in
                    let height = geo.size.height * 0.6
                    SkeletonBlock(width: geo.size.width * share, height: height, radius: height / 2)
                        .frame(maxHeight: .infinity)
                }
            }
    }
}

// The value of a field whose label is known.
struct SkeletonField: View {
    let label: String
    var widths: [CGFloat] = [110]

    init(_ label: String, _ widths: CGFloat...) {
        self.label = label
        if !widths.isEmpty { self.widths = widths }
    }

    var body: some View {
        Field(label: label) {
            ForEach(Array(widths.enumerated()), id: \.offset) { _, width in
                SkeletonLine(.subheadline, share: 1).frame(width: width)
            }
        }
    }
}

// Permission tiles, `size` large, with the word under each.
struct SkeletonTiles: View {
    var count = 2
    var size: CGFloat
    var showSub = false

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(spacing: 4) {
                    SkeletonBlock(width: size, height: size, radius: size * 0.3)
                    SkeletonLine(.system(size: 10.5, weight: .medium), share: 1).frame(width: size * 0.9)
                }
                .frame(width: showSub ? 84 : max(52, size + 14))
            }
        }
    }
}

extension View {
    // A region that is still coming: nothing in it can be tapped, and VoiceOver hears one word for all of it.
    func skeleton() -> some View {
        allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Loading"))
            .accessibilityIdentifier("skeleton")
            .transition(.opacity)
    }

    // The content fades in over it when `loaded` changes.
    func skeletonFade(_ loaded: Bool) -> some View {
        animation(.easeOut(duration: 0.25), value: loaded)
    }
}
