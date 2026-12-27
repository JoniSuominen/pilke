import Foundation
import UserNotifications

/// The UV level that sends an alert. Levels are WHO category starts, compared
/// after rounding, like the values shown in tiles.
enum UVAlertLevel: Int, CaseIterable, Identifiable {
    case moderate = 3
    case high = 6
    case veryHigh = 8

    var id: Int { rawValue }
    /// The lowest index that rounds to this level.
    var threshold: Double { Double(rawValue) - 0.5 }
    var displayName: String { "\(rawValue)+ · \(UVLevel(index: Double(rawValue)).label)" }
}

/// One day's alert, sent before UV reaches the chosen level.
struct UVAlert: Equatable {
    /// "2026-06-21" at the forecast's place, which keeps it to one a day.
    let day: String
    let firesAt: Date
    let title: String
    let body: String
}

enum UVAlertPlanner {
    static let lead: TimeInterval = 30 * 60

    /// Alerts for the forecast's remaining days, except days in `sentDays`.
    /// A day whose alert time has passed gets none: a late one says nothing new.
    static func alerts(from forecast: OpenMeteoForecast, level: UVAlertLevel, now: Date, sentDays: Set<String> = []) -> [UVAlert] {
        guard let hourly = forecast.hourly, let uv = hourly.uvIndex else { return [] }
        let hours = zip(hourly.time, uv).compactMap { time, value in
            value.map { (start: Date(timeIntervalSince1970: time), uv: $0) }
        }
        return forecast.daily.time.enumerated().compactMap { index, time in
            let dayStart = Date(timeIntervalSince1970: time)
            let dayEnd = index + 1 < forecast.daily.time.count
                ? Date(timeIntervalSince1970: forecast.daily.time[index + 1])
                : dayStart.addingTimeInterval(24 * 60 * 60)
            let today = hours.filter { $0.start >= dayStart && $0.start < dayEnd }
            let strong = today.filter { $0.uv >= level.threshold }
            guard let first = strong.first, let last = strong.last,
                  let peak = strong.max(by: { $0.uv < $1.uv }) else { return nil }
            let day = dayName(dayStart.addingTimeInterval(12 * 60 * 60))
            let firesAt = first.start.addingTimeInterval(-lead)
            guard firesAt > now, !sentDays.contains(day) else { return nil }
            func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
            return UVAlert(
                day: day,
                firesAt: firesAt,
                title: "UV \(level.rawValue)+ from \(clock(first.start)) to \(clock(last.start.addingTimeInterval(60 * 60)))",
                body: "Peak \(Int(peak.uv.rounded())) at \(clock(peak.start))."
            )
        }
    }

    /// Named from the day's noon, so a phone still set to a nearby time zone
    /// gets the same name.
    private static func dayName(_ noon: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: noon)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// The user's choice and what was planned, in the app group with the forecast.
enum UVAlertSettings {
    static let isOnKey = "uvAlerts.isOn"
    static let levelKey = "uvAlerts.level"
    private static let plannedKey = "uvAlerts.planned"

    private static var defaults: UserDefaults { UnitPreferences.defaults }

    static var isOn: Bool {
        get { defaults.bool(forKey: isOnKey) }
        set { defaults.set(newValue, forKey: isOnKey) }
    }

    static var level: UVAlertLevel { UVAlertLevel(rawValue: defaults.integer(forKey: levelKey)) ?? .moderate }

    /// When each day's alert was set to go off. iOS sends it without waking
    /// the app, so a planned time that has passed is the only sign it was sent.
    static var planned: [String: Date] {
        get { defaults.dictionary(forKey: plannedKey) as? [String: Date] ?? [:] }
        set { defaults.set(newValue, forKey: plannedKey) }
    }

    /// Days whose alert has already gone off.
    static func sentDays(now: Date) -> Set<String> {
        Set(planned.filter { $0.value <= now }.keys)
    }

    /// Replaces the coming alerts and remembers the sent ones for a few days.
    static func record(_ alerts: [UVAlert], now: Date) {
        let sent = planned.filter { $0.value <= now && $0.value > now.addingTimeInterval(-3 * 24 * 60 * 60) }
        planned = sent.merging(alerts.map { ($0.day, $0.firesAt) }) { sent, _ in sent }
    }

    static func reset() {
        [isOnKey, levelKey, plannedKey].forEach { defaults.removeObject(forKey: $0) }
    }
}

/// Sets local notifications from the saved forecast. Nothing leaves the phone
/// and nothing runs at the alert time: iOS shows what was planned last.
@MainActor
enum UVAlerts {
    private static let prefix = "uv-alert-"
    private static var work: Task<Void, Never>?

    /// Asks iOS once; later calls return the saved answer.
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func isAllowed() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional || status == .ephemeral
    }

    /// Plans again from the newest forecast. Call whenever weather or a
    /// setting changes. Plans run one after another, so two never mix.
    static func update() {
        let previous = work
        work = Task {
            await previous?.value
            await plan(now: .now)
        }
    }

    /// Waits for the last plan, for background work that is about to end.
    static func finishUpdating() async { await work?.value }

    private static func plan(now: Date) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        var alerts: [UVAlert] = []
        if UVAlertSettings.isOn, DashboardStore.connectedSources.contains(.weather),
           let forecast = WeatherForecastCache.entry?.forecast {
            alerts = UVAlertPlanner.alerts(from: forecast, level: UVAlertSettings.level, now: now,
                                           sentDays: UVAlertSettings.sentDays(now: now))
        }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        UVAlertSettings.record(alerts, now: now)
        for alert in alerts {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = .default
            // An interval, not a clock time: a new time zone must not move it.
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, alert.firesAt.timeIntervalSinceNow), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: prefix + alert.day, content: content, trigger: trigger))
        }
    }
}
