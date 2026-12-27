import Foundation
import WatchConnectivity

/// Sends the latest values to the watch app when they change, and answers
/// when the watch asks for newer ones. Data goes straight to the paired watch.
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()

    @MainActor private var lastSent: WatchSnapshot?

    /// Call at launch: a request from the watch can start the app in the background.
    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Each send replaces one the watch has not picked up yet.
    @MainActor
    func send() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let snapshot = WatchSnapshot.current()
        if let lastSent, snapshot.hasSameContent(as: lastSent) { return }
        do {
            try session.updateApplicationContext(snapshot.message)
            lastSent = snapshot
        } catch { /* The next change, or the watch's next request, tries again. */ }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.send() }
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            // A watch app installed just now, or again, has nothing yet.
            self.lastSent = nil
            self.send()
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Another watch was paired; connect to that one.
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message[WatchSnapshot.requestKey] != nil else { return replyHandler([:]) }
        Task { @MainActor in
            // Silent on failure: with the phone locked, Health cannot be read
            // and the watch keeps showing the last values with their age.
            await WidgetDataRefresher.refresh(Set(DataSource.allCases).subtracting([.weather]), olderThan: 2 * 60)
            ConnectorManager.shared.reloadFromStore()
            replyHandler(WatchSnapshot.current().message)
        }
    }
}
