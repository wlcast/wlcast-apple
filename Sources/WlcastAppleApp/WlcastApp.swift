import SwiftUI
import WlcastAppleKit

@main
struct WlcastApp: App {
    @StateObject private var store = WlcastSessionStore()

    var body: some Scene {
        WindowGroup("wlcast") {
            WlcastRootView(store: store)
                .frame(minWidth: 720, minHeight: 480)
        }
    }
}
