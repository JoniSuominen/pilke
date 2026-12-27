import Foundation

/// What the phone hands to the watch app: the latest shown values, never a
/// history. The watch fetches weather itself, so only its place is sent.
struct WatchSnapshot: Codable, Equatable {
    /// Key of the encoded snapshot in a WatchConnectivity message.
    static let messageKey = "snapshot"
    /// Key of the watch's request for a new snapshot.
    static let requestKey = "refresh"

    let sentAt: Date
    let connectedSources: [DataSource]
    let metrics: [DashboardMetric]
    let updatedAt: [String: Date]
    let errors: [String: String]
    let weatherLocation: WeatherLocation?
    let layout: TodayLayout
    let units: [String: String]

    private static let unitKeys = [UnitPreferences.temperatureKey, UnitPreferences.rainKey, UnitPreferences.windKey]

    /// The phone's current data.
    static func current(now: Date = .now) -> WatchSnapshot {
        let connected = DataSource.allCases.filter(DashboardStore.connectedSources.contains)
        let sent = connected.filter { $0 != .weather }
        func bySource<Value>(_ value: (DataSource) -> Value?) -> [String: Value] {
            Dictionary(uniqueKeysWithValues: sent.compactMap { source in value(source).map { (source.rawValue, $0) } })
        }
        return WatchSnapshot(
            sentAt: now,
            connectedSources: connected,
            metrics: DashboardStore.metrics.filter { sent.contains($0.source) },
            updatedAt: bySource(DashboardStore.updatedAt(for:)),
            errors: bySource(DashboardStore.error(for:)),
            weatherLocation: connected.contains(.weather) ? WeatherLocationStore.location : nil,
            layout: TodayLayoutStore.layout,
            units: Dictionary(uniqueKeysWithValues: unitKeys.compactMap { key in
                UnitPreferences.defaults.string(forKey: key).map { (key, $0) }
            })
        )
    }

    /// The same data, whenever it was sent.
    func hasSameContent(as other: WatchSnapshot) -> Bool {
        connectedSources == other.connectedSources && metrics == other.metrics && updatedAt == other.updatedAt
            && errors == other.errors && weatherLocation == other.weatherLocation && layout == other.layout && units == other.units
    }

    // MARK: Message

    var message: [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return [Self.messageKey: data]
    }

    init?(message: [String: Any]) {
        guard let data = message[Self.messageKey] as? Data,
              let snapshot = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else { return nil }
        self = snapshot
    }

    init(
        sentAt: Date, connectedSources: [DataSource], metrics: [DashboardMetric], updatedAt: [String: Date],
        errors: [String: String], weatherLocation: WeatherLocation?, layout: TodayLayout, units: [String: String]
    ) {
        self.sentAt = sentAt
        self.connectedSources = connectedSources
        self.metrics = metrics
        self.updatedAt = updatedAt
        self.errors = errors
        self.weatherLocation = weatherLocation
        self.layout = layout
        self.units = units
    }

    // MARK: On the watch

    private static let appliedKey = "watch.snapshotSentAt"

    /// When the phone last sent anything; nil before the first snapshot.
    static var appliedAt: Date? { UnitPreferences.defaults.object(forKey: appliedKey) as? Date }

    /// Replaces the watch's copy. Returns false for a snapshot older than the
    /// one shown: a reply and a background delivery can arrive out of order.
    @discardableResult
    func apply() -> Bool {
        if let appliedAt = Self.appliedAt, sentAt <= appliedAt { return false }
        let defaults = UnitPreferences.defaults
        defaults.set(sentAt, forKey: Self.appliedKey)

        let unitsChanged = Self.unitKeys.contains { defaults.string(forKey: $0) != units[$0] }
        for key in Self.unitKeys { defaults.set(units[key], forKey: key) }
        if TodayLayoutStore.layout != layout { TodayLayoutStore.layout = layout }

        // Weather values are stored formatted for one place and unit choice.
        if weatherLocation != WeatherLocationStore.location || unitsChanged || !connectedSources.contains(.weather) {
            DashboardStore.removeMetrics(for: .weather)
            WeatherForecastCache.clear()
        }
        if let weatherLocation { WeatherLocationStore.save(weatherLocation) } else { WeatherLocationStore.clear() }

        DashboardStore.connectedSources = Set(connectedSources)
        for source in DataSource.allCases where source != .weather {
            guard connectedSources.contains(source), let fetchedAt = updatedAt[source.rawValue] else {
                DashboardStore.removeMetrics(for: source)
                continue
            }
            DashboardStore.replaceMetrics(metrics, for: source, fetchedAt: fetchedAt)
            if let error = errors[source.rawValue] { DashboardStore.recordError(error, for: source) }
        }
        return true
    }
}
