import Foundation

enum DataSource: String, Codable, CaseIterable, Identifiable {
    case weather = "Weather"
    case appleHealth = "Apple Health"
    case oura = "Oura"
    /// The raw value is the stored key from when only Google was planned; keep it.
    case calendar = "Google Calendar"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .calendar: return "Calendar"
        default: return rawValue
        }
    }

    var symbol: String {
        switch self {
        case .weather: return "cloud.sun.fill"
        case .appleHealth: return "heart.fill"
        case .oura: return "circle.hexagongrid.fill"
        case .calendar: return "calendar"
        }
    }
}

/// One line of the agenda tile. The title is kept only when the user allows
/// titles; widget privacy projection removes it for discreet widgets.
struct AgendaItem: Codable, Hashable {
    let startsAt: Date
    let endsAt: Date
    let isAllDay: Bool
    let title: String?
    /// True for a reminder, whose start is when it is due. Optional so
    /// snapshots saved before reminders existed still decode.
    let isReminder: Bool?

    init(startsAt: Date, endsAt: Date, isAllDay: Bool, title: String?, isReminder: Bool? = nil) {
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.isAllDay = isAllDay
        self.title = title
        self.isReminder = isReminder
    }

    /// The title, or what kind of thing it is while titles are hidden.
    var displayTitle: String { title ?? (isReminder == true ? "Reminder" : "Busy") }
}

/// One hour of a value that moves through the day, for the small bar chart.
struct HourlyValue: Codable, Hashable {
    let startsAt: Date
    let value: Double
}

struct DashboardMetric: Codable, Identifiable, Hashable {
    let id: String
    let source: DataSource
    let title: String
    let value: String
    let detail: String
    let symbol: String
    let tint: String

    // Numeric metadata belongs to the source. Never infer a gauge from a
    // formatted value such as "7h 42m" or "8,420".
    let numericValue: Double?
    let targetValue: Double?
    let observedAt: Date?
    /// Calendar title kept only when the user explicitly enables titles.
    /// Widget privacy projection must remove it before rendering a discreet widget.
    let privateValue: String?
    /// End of a calendar event, used to show "Now" and to reload when it ends.
    let endsAt: Date?
    /// When the value stops describing the present: midnight for today's
    /// steps and forecast, the end time for an event. Cached metrics are
    /// dropped from this instant on, except daily Oura values, which turn to "—".
    let expiresAt: Date?
    /// The app or device behind the value, such as "Oura" or a watch name.
    /// App only: the widget privacy projection drops it.
    let origin: String?
    /// Upcoming events for the agenda tile, soonest first.
    let items: [AgendaItem]?
    /// The day's lowest and highest value, for a metric that moves within one.
    let rangeLow: Double?
    let rangeHigh: Double?
    /// Hour-by-hour values for tiles with room to draw them. Optional so
    /// snapshots saved before it existed still decode.
    let hourly: [HourlyValue]?

    var originLabel: String {
        origin ?? (source == .weather ? "Open-Meteo" : source.displayName)
    }

    func isExpired(at date: Date) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt <= date
    }

    /// The metric without its outdated value: "—" until the next fetch has a
    /// record for the current day.
    private var awaitingToday: DashboardMetric {
        DashboardMetric(id: id, source: source, title: title, value: "—", detail: "No data yet today",
                        symbol: symbol, tint: tint, origin: origin)
    }

    /// The metric as it reads at `date`; nil once it no longer applies. A daily
    /// Oura value stays as "—", because the ring may sync hours into the day.
    func current(at date: Date) -> DashboardMetric? {
        guard isExpired(at: date) else { return self }
        guard source == .oura else { return nil }
        // Discreet widgets already conceal the value and drop its date.
        return observedAt == nil ? self : awaitingToday
    }

    var displayValue: String { privateValue ?? value }

    init(
        id: String,
        source: DataSource,
        title: String,
        value: String,
        detail: String,
        symbol: String,
        tint: String,
        numericValue: Double? = nil,
        targetValue: Double? = nil,
        observedAt: Date? = nil,
        privateValue: String? = nil,
        endsAt: Date? = nil,
        expiresAt: Date? = nil,
        origin: String? = nil,
        items: [AgendaItem]? = nil,
        rangeLow: Double? = nil,
        rangeHigh: Double? = nil,
        hourly: [HourlyValue]? = nil
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.value = value
        self.detail = detail
        self.symbol = symbol
        self.tint = tint
        self.numericValue = numericValue
        self.targetValue = targetValue
        self.observedAt = observedAt
        self.privateValue = privateValue
        self.endsAt = endsAt
        self.expiresAt = expiresAt
        self.origin = origin
        self.items = items
        self.rangeLow = rangeLow
        self.rangeHigh = rangeHigh
        self.hourly = hourly
    }

    /// Agenda lines without the event already shown as next.
    func agendaItems(besides next: DashboardMetric?) -> [AgendaItem] {
        var items = self.items ?? []
        if let start = next?.observedAt,
           let index = items.firstIndex(where: { !$0.isAllDay && $0.isReminder != true && $0.startsAt == start && $0.endsAt == next?.endsAt }) {
            items.remove(at: index)
        }
        return items
    }

    /// A normalized, finite goal or score. Metrics without a meaningful target
    /// (sleep duration, heart rate, events) use a text presentation instead.
    var gaugeProgress: Double? {
        guard let numericValue, let targetValue,
              numericValue.isFinite, targetValue.isFinite,
              numericValue >= 0, targetValue > 0 else { return nil }
        return min(numericValue / targetValue, 1)
    }

    /// A sample day around the current hour, so previews show past and coming bars.
    private static var sampleUVHours: [HourlyValue] {
        let thisHour = (Date.now.timeIntervalSince1970 / 3600).rounded(.down) * 3600
        return [0.5, 1, 2, 3, 4, 4.6, 5, 6, 5, 4, 3, 2, 1, 0.5].enumerated().map { index, value in
            HourlyValue(startsAt: Date(timeIntervalSince1970: thisHour + Double(index - 6) * 3600), value: value)
        }
    }

    /// Illustrative data for WidgetKit placeholders and previews only. Details
    /// read exactly like live ones, so previews promise nothing the app lacks.
    /// One moment for all samples, so the next event matches its agenda line.
    private static let sampleNow = Date.now

    static let defaults: [DashboardMetric] = [
        .init(id: "temperature", source: .weather, title: "Now", value: "14°", detail: "Partly cloudy · 17° / 9°", symbol: "cloud.sun.fill", tint: "orange", numericValue: 14, rangeLow: 9, rangeHigh: 17),
        .init(id: "uv", source: .weather, title: "UV index", value: "5", detail: "Moderate · peak 6 at 13:00", symbol: "sun.max.fill", tint: "yellow", numericValue: 5, targetValue: 11, hourly: sampleUVHours),
        .init(id: "uvHours", source: .weather, title: "UV 3+ hours", value: "9–17", detail: "Peak 6 · 13:00", symbol: "sun.max", tint: "orange"),
        .init(id: "rain", source: .weather, title: "Rain today", value: "2.4 mm", detail: "60% · most likely 15:00", symbol: "drop.fill", tint: "blue", numericValue: 2.4),
        .init(id: "tomorrow", source: .weather, title: "Tomorrow", value: "12°", detail: "Rain · 15° / 8°", symbol: "cloud.rain.fill", tint: "teal", numericValue: 12),
        .init(id: "feelsLike", source: .weather, title: "Feels like", value: "12°", detail: "Actual 14°", symbol: "thermometer.medium", tint: "orange", numericValue: 12),
        .init(id: "wind", source: .weather, title: "Wind", value: "5 m/s", detail: "from NW · gusts 9 m/s", symbol: "wind", tint: "teal", numericValue: 5),
        .init(id: "humidity", source: .weather, title: "Humidity", value: "62%", detail: "Relative humidity", symbol: "humidity.fill", tint: "blue", numericValue: 62, targetValue: 100),
        .init(id: "sun", source: .weather, title: "Sunset", value: "21:48", detail: "Sunrise 05:12", symbol: "sunset.fill", tint: "yellow"),
        .init(id: "airQuality", source: .weather, title: "Air quality", value: "18", detail: "Good · PM2.5 4", symbol: "aqi.medium", tint: "green", numericValue: 18, targetValue: 100),
        .init(id: "readiness", source: .oura, title: "Readiness", value: "86", detail: "Today", symbol: "bolt.heart.fill", tint: "violet", numericValue: 86, targetValue: 100),
        .init(id: "sleep", source: .oura, title: "Sleep", value: "7h 42m", detail: "Score 91 · Today", symbol: "moon.stars.fill", tint: "indigo"),
        .init(id: "steps", source: .appleHealth, title: "Steps", value: "8,420", detail: HealthFormat.stepsDetail(goal: 10_000), symbol: "figure.walk", tint: "mint", numericValue: 8420, targetValue: 10000),
        .init(id: "heart", source: .appleHealth, title: "Resting heart rate", value: "62", detail: "bpm · 07:12", symbol: "heart.fill", tint: "pink"),
        .init(id: "heartRate", source: .appleHealth, title: "Heart rate", value: "71", detail: "bpm · 14:05", symbol: "heart.fill", tint: "pink"),
        .init(id: "hrv", source: .appleHealth, title: "HRV", value: "48", detail: "ms · 07:12", symbol: "heart.fill", tint: "pink"),
        .init(id: "walkingHeartRate", source: .appleHealth, title: "Walking heart rate", value: "98", detail: "bpm · 31 Oct", symbol: "heart.fill", tint: "pink"),
        .init(id: "activeEnergy", source: .appleHealth, title: "Active energy", value: "420", detail: "kcal today", symbol: "flame.fill", tint: "red", numericValue: 420),
        .init(id: "exercise", source: .appleHealth, title: "Exercise", value: "24", detail: HealthFormat.exerciseDetail(goal: 30), symbol: "figure.run", tint: "green", numericValue: 24, targetValue: 30),
        .init(id: "distance", source: .appleHealth, title: "Distance", value: "5.2 km", detail: "Walking and running today", symbol: "figure.walk.motion", tint: "mint", numericValue: 5200),
        .init(id: "workout", source: .appleHealth, title: "Last workout", value: "45m", detail: "Running · 07:30", symbol: "dumbbell.fill", tint: "green", numericValue: 2700),
        .init(id: "nextEvent", source: .calendar, title: "Up next", value: "Busy", detail: "", symbol: "calendar", tint: "blue",
              observedAt: sampleNow.addingTimeInterval(24 * 60), privateValue: "Design sync", endsAt: sampleNow.addingTimeInterval(54 * 60)),
        .init(id: "agenda", source: .calendar, title: "Agenda", value: "Busy", detail: "", symbol: "list.bullet", tint: "blue",
              observedAt: sampleNow.addingTimeInterval(24 * 60), items: [
                AgendaItem(startsAt: sampleNow.addingTimeInterval(24 * 60), endsAt: sampleNow.addingTimeInterval(54 * 60), isAllDay: false, title: "Design sync"),
                AgendaItem(startsAt: sampleNow.addingTimeInterval(150 * 60), endsAt: sampleNow.addingTimeInterval(210 * 60), isAllDay: false, title: "Lunch"),
                AgendaItem(startsAt: sampleNow.addingTimeInterval(300 * 60), endsAt: sampleNow.addingTimeInterval(330 * 60), isAllDay: false, title: "Water the plants", isReminder: true)
              ])
    ]
}

extension Array where Element == DashboardMetric {
    /// Drops or blanks values that no longer describe `date`.
    func current(at date: Date) -> [DashboardMetric] { compactMap { $0.current(at: date) } }
}

enum DashboardStore {
    static let appGroupID = "group.com.jonisuominen.readout"
    private static let metricsKey = "dashboard.metrics"
    private static let sourcesKey = "dashboard.sources"
    private static let updatedAtKey = "dashboard.updatedAt"
    private static let sourceUpdatesKey = "dashboard.sourceUpdates"
    private static let sourceErrorsKey = "dashboard.sourceErrors"
    private static let privacyVersionKey = "dashboard.privacyVersion"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static var metrics: [DashboardMetric] {
        get {
            migratePrivacyIfNeeded()
            guard let data = defaults.data(forKey: metricsKey),
                  let metrics = try? JSONDecoder().decode([DashboardMetric].self, from: data) else {
                return []
            }
            return metrics.current(at: .now)
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: metricsKey)
        }
    }

    static var connectedSources: Set<DataSource> {
        get {
            let values = defaults.stringArray(forKey: sourcesKey) ?? []
            return Set(values.compactMap(DataSource.init(rawValue:)))
        }
        set { defaults.set(newValue.map(\.rawValue), forKey: sourcesKey) }
    }

    static var updatedAt: Date? {
        get { defaults.object(forKey: updatedAtKey) as? Date }
        set { defaults.set(newValue, forKey: updatedAtKey) }
    }

    static func updatedAt(for source: DataSource) -> Date? {
        let updates = defaults.dictionary(forKey: sourceUpdatesKey) ?? [:]
        return updates[source.rawValue] as? Date
    }

    static func error(for source: DataSource) -> String? {
        let errors = defaults.dictionary(forKey: sourceErrorsKey) ?? [:]
        return errors[source.rawValue] as? String
    }

    static func recordError(_ message: String, for source: DataSource) {
        var errors = defaults.dictionary(forKey: sourceErrorsKey) ?? [:]
        errors[source.rawValue] = message
        defaults.set(errors, forKey: sourceErrorsKey)
    }

    static func replaceMetrics(_ newMetrics: [DashboardMetric], for source: DataSource, fetchedAt: Date = .now) {
        var current = metrics
        current.removeAll { $0.source == source }
        current.append(contentsOf: newMetrics.filter { $0.source == source })
        let order = MetricCatalog.all.map(\.id)
        current.sort {
            (order.firstIndex(of: $0.id) ?? order.count) <
                (order.firstIndex(of: $1.id) ?? order.count)
        }
        metrics = current
        var updates = defaults.dictionary(forKey: sourceUpdatesKey) ?? [:]
        updates[source.rawValue] = fetchedAt
        defaults.set(updates, forKey: sourceUpdatesKey)
        clearError(for: source)
        updatedAt = fetchedAt
    }

    static func removeMetrics(for source: DataSource) {
        metrics = metrics.filter { $0.source != source }
        var updates = defaults.dictionary(forKey: sourceUpdatesKey) ?? [:]
        updates.removeValue(forKey: source.rawValue)
        defaults.set(updates, forKey: sourceUpdatesKey)
        clearError(for: source)
        // Removing a source is not a data fetch.
        updatedAt = DataSource.allCases.compactMap { updatedAt(for: $0) }.max()
    }

    static func deleteLocalData() {
        defaults.removeObject(forKey: metricsKey)
        defaults.removeObject(forKey: sourcesKey)
        defaults.removeObject(forKey: updatedAtKey)
        defaults.removeObject(forKey: sourceUpdatesKey)
        defaults.removeObject(forKey: sourceErrorsKey)
        CalendarPreferences.reset()
        UnitPreferences.reset()
        StepGoal.reset()
        WidgetDesignStore.reset()
        WeatherLocationStore.clear()
        WeatherForecastCache.clear()
        TodayLayoutStore.reset()
        defaults.set(1, forKey: privacyVersionKey)
    }

    /// An older snapshot can contain event titles copied before calendar privacy
    /// controls existed. Discard that source before the app or widget can display it.
    static func migratePrivacyIfNeeded() {
        guard defaults.integer(forKey: privacyVersionKey) < 1 else { return }
        if let data = defaults.data(forKey: metricsKey),
           let oldMetrics = try? JSONDecoder().decode([DashboardMetric].self, from: data) {
            let safeMetrics = oldMetrics.filter { $0.source != .calendar }
            defaults.set(try? JSONEncoder().encode(safeMetrics), forKey: metricsKey)
        }
        var updates = defaults.dictionary(forKey: sourceUpdatesKey) ?? [:]
        updates.removeValue(forKey: DataSource.calendar.rawValue)
        defaults.set(updates, forKey: sourceUpdatesKey)
        var errors = defaults.dictionary(forKey: sourceErrorsKey) ?? [:]
        errors.removeValue(forKey: DataSource.calendar.rawValue)
        defaults.set(errors, forKey: sourceErrorsKey)
        let remainingDates = updates.values.compactMap { $0 as? Date }
        if let latest = remainingDates.max() { defaults.set(latest, forKey: updatedAtKey) }
        else { defaults.removeObject(forKey: updatedAtKey) }
        // App and widget can migrate concurrently. Publish completion only once
        // the legacy private calendar snapshot and metadata have been removed.
        defaults.set(1, forKey: privacyVersionKey)
    }

    private static func clearError(for source: DataSource) {
        var errors = defaults.dictionary(forKey: sourceErrorsKey) ?? [:]
        errors.removeValue(forKey: source.rawValue)
        defaults.set(errors, forKey: sourceErrorsKey)
    }
}

/// Freshness describes the last successful source fetch, not a widget timeline
/// read or the date of the underlying measurement. One stale source makes the
/// displayed group stale even when another source fetched successfully.
struct DashboardFreshness {
    let oldestFetchAt: Date?
    let hasError: Bool
    let hasMissingFetch: Bool
    let hasMetrics: Bool

    init(
        metrics: [DashboardMetric],
        updatedAtBySource: [DataSource: Date],
        errorsBySource: [DataSource: String]
    ) {
        let sources = Set(metrics.map(\.source))
        let dates = sources.compactMap { updatedAtBySource[$0] }
        oldestFetchAt = dates.min()
        hasError = sources.contains { errorsBySource[$0] != nil }
        hasMissingFetch = dates.count < sources.count
        hasMetrics = !metrics.isEmpty
    }

    static func stored(for metrics: [DashboardMetric]) -> DashboardFreshness {
        var updates: [DataSource: Date] = [:]
        var errors: [DataSource: String] = [:]
        for source in Set(metrics.map(\.source)) {
            updates[source] = DashboardStore.updatedAt(for: source)
            errors[source] = DashboardStore.error(for: source)
        }
        return DashboardFreshness(metrics: metrics, updatedAtBySource: updates, errorsBySource: errors)
    }

    func isStale(at date: Date = .now) -> Bool {
        guard hasMetrics else { return false }
        guard !hasError, !hasMissingFetch, let oldestFetchAt else { return true }
        return date.timeIntervalSince(oldestFetchAt) >= WidgetReloadSchedule.staleInterval(at: date)
    }
}
