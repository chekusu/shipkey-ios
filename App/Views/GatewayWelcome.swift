import AVFoundation
import SwiftUI

/// First use and the state after disconnecting the last gateway share the same entry points.
struct GatewayWelcome: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 48

    private var canPairHere: Bool {
        !model.passkeyDomain.isEmpty && (model.passkeyDomain != "issuer.example.com" || model.demo)
    }

    private var playing: Bool {
        scenePhase == .active && model.tab == .issuer && model.path.isEmpty &&
            !model.scanning && model.presented == nil && !model.gatewayMenu && model.problem == nil
    }

    var body: some View {
        GeometryReader { space in
            let compact = space.size.height < 660
            ScrollView {
                VStack(spacing: 0) {
                    header
                        .padding(.horizontal, 24)
                        .padding(.top, 8)

                    WelcomeArtwork(playing: playing, reduceMotion: reduceMotion)
                        .frame(minHeight: compact ? 168 : 212)
                        .zIndex(-1)

                    VStack(spacing: compact ? 10 : 14) {
                        Text("Your keys\nstay yours.")
                            .font(.system(size: titleSize * (compact ? 0.83 : 1), weight: .bold))
                            .tracking(-1.5)
                            .foregroundStyle(.white)
                            .accessibilityAddTraits(.isHeader)
                        Text("Approve temporary access for AI agents without sharing your API keys.")
                            .font(.body)
                            .lineSpacing(3)
                            .foregroundStyle(Color(white: 0.69))
                            .frame(maxWidth: 324)
                    }
                    .padding(.top, 11)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)

                    actions
                        .padding(.horizontal, 24)
                        .padding(.top, compact ? 22 : 34)
                        .padding(.bottom, 12)
                }
                .frame(maxWidth: 480, minHeight: space.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                BrandIcon(name: "shipkey.mark", size: 32)
                Image("shipkey.wordmark")
                    .resizable().scaledToFit()
                    .foregroundStyle(.white)
                    .frame(width: 91)
            }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "Shipkey"))
            Spacer(minLength: 8)
            if canPairHere {
                headerButton("Scan a QR code", icon: "qrcode.viewfinder") { model.scanning = true }
            }
            headerButton("Keys", icon: "key.fill") { model.tab = .keys }
        }
    }

    private func headerButton(_ label: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 44, height: 44)
                .foregroundStyle(.white)
                .shipkeyGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if canPairHere {
                Button {
                    model.open("https://\(model.demo ? Demo.host : model.passkeyDomain)/pair")
                } label: {
                    Label("Pair this iPhone", systemImage: "link")
                }
                .buttonStyle(WelcomeButtonStyle(primary: true))
            } else {
                Button { model.scanning = true } label: {
                    Label("Scan a QR code", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(WelcomeButtonStyle(primary: true))
            }

            if !model.demo && !model.demoHost.isEmpty {
                Button { model.open("https://\(model.demoHost)/pair") } label: {
                    Label("Try the demo gateway", systemImage: "play.circle")
                }
                .buttonStyle(WelcomeButtonStyle())
                .accessibilityHint(Text("Explore sample requests without signing anything."))
            }
            if model.demo {
                Block(title: "Try it", spacing: 10) {
                    Button { model.open(Demo.grantLink) } label: {
                        Row(icon: "key.horizontal.fill", title: Text("An agent asks for credentials"), chevron: true)
                    }
                    Rule()
                    Button { model.open(Demo.deployLink) } label: {
                        Row(icon: "shippingbox.fill", title: Text("A deploy waits for a yes"), chevron: true)
                    }
                }
                .buttonStyle(RowButtonStyle())
            }
        }
    }
}

private struct WelcomeButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 29, style: .continuous)
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 58)
            .foregroundStyle(primary ? Color.black : .white)
            .background(primary ? Theme.green : Color(white: 0.085), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(primary ? 0 : 0.10)))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// The ray-traced key and its orbit share one local, silent loop. Finger tilt is independent of playback.
private struct WelcomeArtwork: View {
    let playing: Bool
    let reduceMotion: Bool
    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.6, bounce: 0.23)))
    private var tilt: CGSize = .zero

    var body: some View {
        GeometryReader { space in
            let side = min(space.size.width, space.size.height * 1.1)
            ZStack {
                Image("WelcomeKey").resizable()
                if !reduceMotion {
                    KeyLoop(playing: playing)
                }
            }
            .frame(width: side, height: side)
            .rotation3DEffect(.degrees(-tilt.height * 0.09), axis: (x: 1, y: 0, z: 0))
            .rotation3DEffect(.degrees(tilt.width * 0.14), axis: (x: 0, y: 1, z: 0))
            .offset(x: tilt.width * 0.08, y: tilt.height * 0.04)
            .position(x: space.size.width / 2, y: space.size.height / 2)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .updating($tilt) { drag, state, _ in
                    guard !reduceMotion, abs(drag.translation.width) > abs(drag.translation.height) else { return }
                    state.width = min(100, max(-100, drag.translation.width))
                    state.height = min(80, max(-80, drag.translation.height))
                }
        )
        .accessibilityHidden(true)
    }
}

private struct KeyLoop: UIViewRepresentable {
    let playing: Bool

    func makeUIView(context: Context) -> LoopView { LoopView(frame: .zero) }

    func updateUIView(_ view: LoopView, context: Context) {
        if playing {
            if view.player.rate == 0 { view.player.play() }
        } else {
            view.player.pause()
        }
    }

    final class LoopView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        let player = AVQueuePlayer()
        private var looper: AVPlayerLooper?

        override init(frame: CGRect) {
            super.init(frame: frame)
            guard let url = Bundle.main.url(forResource: "WelcomeKey", withExtension: "mp4") else { return }
            isUserInteractionEnabled = false
            player.isMuted = true
            player.allowsExternalPlayback = false
            player.preventsDisplaySleepDuringVideoPlayback = false
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            (layer as? AVPlayerLayer)?.player = player
        }

        required init?(coder: NSCoder) { nil }
    }
}
