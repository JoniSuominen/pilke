import Combine
import Foundation
import WatchConnectivity
import WidgetKit

/// The watch app's data: what the phone last sent, plus weather fetched here.
@MainActor
final class WatchStore: NSObject, ObservableObject {
    static let shared = WatchStore()

    @Published private(set) var metrics = DashboardStore.metrics
    @Published private(set) var connectedSources = DashboardStore.connectedSources
    @Published private(set) var layout = TodayLayoutStore.layout
    @Published private(set) var forecast = WeatherForecastCache.entry
    @Published private(set) var hasHeardFromPhone = WatchSnapshot.appliedAt != nil
    @Published private(set) var isRefreshing = false

    func activate() {
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Metrics as they read at `date`, with the weather stepped to its hour.
    func metrics(at date: Date) -> [DashboardMetric] {
        WeatherForecastCache.stepping(metrics, to: date, using: forecast, weatherConnected: connectedSources.contains(.weather))
            .current(at: date)
    }

    /// Asks the phone for newer values, then fetches the weather.
    /// `userInitiated` refreshes weather even when it is recent.
    func refresh(userInitiated: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        #if DEBUG
        if Self.isDemo { return }
        #endif
        if let reply = await askPhone() { reply.apply() }
        reload()
        await WidgetDataRefresher.refresh(userInitiated: userInitiated)
        reload()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Nil when the phone is out of reach; the last values then stay.
    private func askPhone() async -> WatchSnapshot? {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return nil }
        return await withCheckedContinuation { continuation in
            session.sendMessage([WatchSnapshot.requestKey: true]) { reply in
                continuation.resume(returning: WatchSnapshot(message: reply))
            } errorHandler: { _ in
                continuation.resume(returning: nil)
            }
        }
    }

    private func reload() {
        metrics = DashboardStore.metrics
        connectedSources = DashboardStore.connectedSources
        layout = TodayLayoutStore.layout
        forecast = WeatherForecastCache.entry
        hasHeardFromPhone = WatchSnapshot.appliedAt != nil
    }

    private func receive(_ snapshot: WatchSnapshot?) {
        guard let snapshot, snapshot.apply() else { return }
        reload()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Keeps a background launch alive until what woke it has arrived.
    func receivePending() async {
        for _ in 0..<20 {
            if WCSession.default.activationState == .activated, !WCSession.default.hasContentPending { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    #if DEBUG
    /// Sample data for looking at the watch app in CI: launch with
    /// `-ReadoutScreenshotDemo YES`. Release builds contain none of this.
    nonisolated static var isDemo: Bool { UserDefaults.standard.bool(forKey: "ReadoutScreenshotDemo") }

    static func seedDemo() {
        DashboardStore.deleteLocalData()
        for source in DataSource.allCases {
            DashboardStore.replaceMetrics(DashboardMetric.defaults, for: source, fetchedAt: .now.addingTimeInterval(-2 * 60))
        }
        DashboardStore.connectedSources = Set(DataSource.allCases)
        // Screenshots cannot scroll, so this brings up what is below the weather.
        if UserDefaults.standard.bool(forKey: "ReadoutHideWeather") {
            var layout = TodayLayoutStore.layout
            for metric in MetricCatalog.all where metric.source == .weather { layout.setShown(metric.id, false) }
            TodayLayoutStore.layout = layout
        }
        shared.reload()
    }
    #endif
}

extension WatchStore: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let snapshot = WatchSnapshot(message: session.receivedApplicationContext)
        Task { @MainActor in
            self.receive(snapshot)
            await self.refresh(userInitiated: false)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let snapshot = WatchSnapshot(message: applicationContext)
        Task { @MainActor in self.receive(snapshot) }
    }

    #if os(iOS)
    // Only so the watch code can be type-checked against the iOS SDK.
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) {}
    #endif
}
