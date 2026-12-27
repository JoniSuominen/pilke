import SwiftUI

@main
struct ReadoutWatchApp: App {
    @StateObject private var store = WatchStore.shared

    init() {
        #if DEBUG
        if WatchStore.isDemo {
            WatchStore.seedDemo()
            return
        }
        #endif
        // Before the first scene: a new snapshot can start the app in the background.
        WatchStore.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            WatchTodayView().environmentObject(store)
        }
        .backgroundTask(.watchConnectivity) {
            await WatchStore.shared.receivePending()
        }
    }
}
