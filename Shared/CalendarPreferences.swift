import Foundation
import WidgetKit

/// Calendar identifiers form an explicit whitelist. Account and calendar names
/// remain in EventKit; only the selected identifiers are persisted.
enum CalendarPreferences {
    private static let selectedIDsKey = "calendar.selectedCalendarIDs"
    private static let reminderListIDsKey = "calendar.selectedReminderListIDs"
    private static let titlesKey = "calendar.showEventTitles"
    private static let revisionKey = "calendar.preferencesRevision"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: DashboardStore.appGroupID) ?? .standard
    }

    static var selectedCalendarIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: selectedIDsKey) ?? []) }
        set {
            guard newValue != selectedCalendarIDs else { return }
            defaults.set(newValue.sorted(), forKey: selectedIDsKey)
            incrementRevision()
            invalidateSnapshot()
        }
    }

    /// Reminder lists whose due reminders join the agenda. Like calendars,
    /// none are picked until the user picks them.
    static var selectedReminderListIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: reminderListIDsKey) ?? []) }
        set {
            guard newValue != selectedReminderListIDs else { return }
            defaults.set(newValue.sorted(), forKey: reminderListIDsKey)
            incrementRevision()
            invalidateSnapshot()
        }
    }

    /// Titles of events and reminders are private unless the user explicitly allows them. The public
    /// metric value remains "Busy" even after opting in.
    static var showEventTitles: Bool {
        get { defaults.bool(forKey: titlesKey) }
        set {
            guard newValue != showEventTitles else { return }
            defaults.set(newValue, forKey: titlesKey)
            incrementRevision()
            invalidateSnapshot()
        }
    }

    static func reset() {
        defaults.removeObject(forKey: selectedIDsKey)
        defaults.removeObject(forKey: reminderListIDsKey)
        defaults.removeObject(forKey: titlesKey)
        incrementRevision()
        invalidateSnapshot()
    }

    /// A completed fetch may only publish data captured under this revision.
    static var revision: Int { defaults.integer(forKey: revisionKey) }

    private static func incrementRevision() {
        defaults.set(revision + 1, forKey: revisionKey)
    }

    /// Clear private data before refreshing or waiting on a permission prompt.
    static func invalidateSnapshot() {
        DashboardStore.removeMetrics(for: .calendar)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// The minimum event data used while building a snapshot. This is never stored.
struct CalendarEventSummary: Equatable {
    let calendarID: String
    let title: String?
    let startsAt: Date
    let endsAt: Date
    let isAllDay: Bool
}

/// The minimum reminder data used while building a snapshot. This is never stored.
struct ReminderSummary: Equatable, Sendable {
    let listID: String
    let title: String?
    let dueAt: Date
    /// False when only a day is set.
    let hasTime: Bool
}

enum CalendarSnapshotBuilder {
    static func selectedIDs(availableIDs: [String], selection: Set<String>) -> Set<String> {
        selection.intersection(availableIDs)
    }

    static func nextEvent(
        in events: [CalendarEventSummary],
        selectedCalendarIDs: Set<String>,
        now: Date
    ) -> CalendarEventSummary? {
        let horizon = Calendar.current.date(byAdding: .day, value: 7, to: now) ?? now
        return events
            .filter {
                selectedCalendarIDs.contains($0.calendarID) && !$0.isAllDay &&
                $0.endsAt > now && $0.startsAt < horizon
            }
            .min { $0.startsAt < $1.startsAt }
    }

    static let agendaLimit = 5
    /// Late reminders never push the coming day off the agenda.
    static let lateReminderLimit = 2

    /// Late reminders come first, then what lasts all day today, then the
    /// rest by time. Titles are kept only when the user allows them.
    static func agenda(
        in events: [CalendarEventSummary],
        reminders: [ReminderSummary] = [],
        selectedCalendarIDs: Set<String>,
        selectedReminderListIDs: Set<String> = [],
        now: Date,
        showEventTitles: Bool
    ) -> [AgendaItem] {
        func shownTitle(_ title: String?) -> String? {
            let title = title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return showEventTitles && title?.isEmpty == false ? title : nil
        }
        let horizon = Calendar.current.date(byAdding: .day, value: 7, to: now) ?? now
        let upcoming = events.filter {
            selectedCalendarIDs.contains($0.calendarID) && $0.endsAt > now && $0.startsAt < horizon
        }
        func item(_ event: CalendarEventSummary) -> AgendaItem {
            AgendaItem(startsAt: event.startsAt, endsAt: event.endsAt, isAllDay: event.isAllDay, title: shownTitle(event.title))
        }
        let allDay = upcoming.filter { $0.isAllDay && $0.startsAt <= now }.sorted { $0.endsAt < $1.endsAt }.map(item)
        let timed = upcoming.filter { !$0.isAllDay }.map(item)

        let due = reminders
            .filter { selectedReminderListIDs.contains($0.listID) && $0.dueAt < horizon }
            .map { AgendaItem(startsAt: $0.dueAt, endsAt: $0.dueAt, isAllDay: !$0.hasTime, title: shownTitle($0.title), isReminder: true) }
            .sorted { $0.startsAt < $1.startsAt }
        let late = due.filter { EventTiming.isLate($0, now: now) }
        let coming = due.filter { !EventTiming.isLate($0, now: now) }
        let dueToday = coming.filter { $0.isAllDay && $0.startsAt <= now }
        let dueLater = coming.filter { !$0.isAllDay || $0.startsAt > now }

        let ordered = Array(late.suffix(lateReminderLimit)) + allDay + dueToday
            + (timed + dueLater).sorted { $0.startsAt < $1.startsAt }
        return Array(ordered.prefix(agendaLimit))
    }

    static func agendaMetric(for items: [AgendaItem], emptyDetail: String = "Next 7 days") -> DashboardMetric {
        DashboardMetric(
            id: "agenda",
            source: .calendar,
            title: "Agenda",
            value: items.isEmpty ? "No upcoming events" : "Busy",
            detail: items.isEmpty ? emptyDetail : "",
            symbol: "list.bullet",
            tint: "blue",
            observedAt: items.first { !$0.isAllDay && $0.isReminder != true }?.startsAt,
            // Refetch as soon as any listed event ends. A reminder stays until
            // it is done, so its due time must not empty the tile.
            expiresAt: items.filter { $0.isReminder != true }.map(\.endsAt).min(),
            items: items
        )
    }

    static func metric(
        for event: CalendarEventSummary?,
        showEventTitles: Bool,
        emptyDetail: String = "Next 7 days"
    ) -> DashboardMetric {
        let eventTitle = event?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let privateTitle = showEventTitles && eventTitle?.isEmpty == false ? eventTitle : nil
        let detail: String
        if let event {
            // Countdowns are computed when drawn; a stored "in 24 min" would go stale.
            detail = EventTiming.startText(event.startsAt, now: .now)
        } else {
            detail = emptyDetail
        }
        return DashboardMetric(
            id: "nextEvent",
            source: .calendar,
            title: "Up next",
            value: event == nil ? "No upcoming events" : "Busy",
            detail: detail,
            symbol: "calendar",
            tint: "blue",
            observedAt: event?.startsAt,
            privateValue: privateTitle,
            endsAt: event?.endsAt,
            expiresAt: event?.endsAt
        )
    }
}
