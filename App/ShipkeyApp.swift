import SwiftUI

@main
struct ShipkeyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.green)
                // An approval link opened from a notice, a message or the camera app.
                .onOpenURL { model.open($0.absoluteString) }
                .task { await model.refresh() }
                .onChange(of: phase) { _, now in
                    if now == .active { Task { await model.refresh() } }
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { model.open(url.absoluteString) }
                }
        }
    }
}
