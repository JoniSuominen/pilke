import EventKit
import Foundation

final class CalendarConnector: DashboardConnector {
    let source: DataSource = .calendar

    private let eventStore: EKEventStore

    init(eventStore: EKEventStore = EKEventStore()) {
        self.eventStore = eventStore
    }

    func authorize() async throws {
        let granted = try await eventStore.requestFullAccessToEvents()
        guard granted else {
            CalendarPreferences.invalidateSnapshot()
            throw ConnectorError.authorizationDenied("Calendar access was not granted.")
        }
    }

    @discardableResult
    func clearSnapshotIfAccessUnavailable() -> Bool {
        guard EKEventStore.authorizationStatus(for: .event) != .fullAccess else { return false }
        guard DashboardStore.metrics.contains(where: { $0.source == .calendar }) else { return false }
        CalendarPreferences.invalidateSnapshot()
        return true
    }

    func refresh() async throws -> [DashboardMetric] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            CalendarPreferences.invalidateSnapshot()
            throw ConnectorError.authorizationDenied("Allow full calendar access in Settings to refresh events.")
        }

        let selectedIDs = CalendarPreferences.selectedCalendarIDs
        let reminderListIDs = Self.canReadReminders ? CalendarPreferences.selectedReminderListIDs : []
        guard !selectedIDs.isEmpty || !reminderListIDs.isEmpty else {
            return Self.emptyMetrics("Choose calendars in Sources")
        }
        let availableCalendars = eventStore.calendars(for: .event)
        let availableSelectedIDs = CalendarSnapshotBuilder.selectedIDs(
            availableIDs: availableCalendars.map(\.calendarIdentifier),
            selection: selectedIDs
        )
        let calendars = availableCalendars.filter { availableSelectedIDs.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty || !reminderListIDs.isEmpty else {
            return Self.emptyMetrics("Selected calendars are unavailable")
        }

        let now = Date.now
        let end = Calendar.current.date(byAdding: .day, value: 7, to: now) ?? now
        let reminders = await Self.dueReminders(before: end, listIDs: reminderListIDs)
        // Never pass nil or no calendars: EventKit reads that as every calendar.
        let found = calendars.isEmpty ? [] : eventStore.events(
            matching: eventStore.predicateForEvents(withStart: now, end: end, calendars: calendars)
        )
        let events = found.map {
            CalendarEventSummary(
                calendarID: $0.calendar.calendarIdentifier,
                title: $0.title,
                startsAt: $0.startDate,
                endsAt: $0.endDate,
                isAllDay: $0.isAllDay
            )
        }
        let nextEvent = CalendarSnapshotBuilder.nextEvent(
            in: events,
            selectedCalendarIDs: selectedIDs,
            now: now
        )
        let agenda = CalendarSnapshotBuilder.agenda(
            in: events,
            reminders: reminders,
            selectedCalendarIDs: selectedIDs,
            selectedReminderListIDs: reminderListIDs,
            now: now,
            showEventTitles: CalendarPreferences.showEventTitles
        )
        return [
            CalendarSnapshotBuilder.metric(for: nextEvent, showEventTitles: CalendarPreferences.showEventTitles),
            CalendarSnapshotBuilder.agendaMetric(for: agenda)
        ]
    }

    static var canReadReminders: Bool {
        EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    /// Open reminders with a due date, late ones included. Read only.
    private static func dueReminders(before end: Date, listIDs: Set<String>) async -> [ReminderSummary] {
        guard !listIDs.isEmpty else { return [] }
        // A store made before access was granted keeps answering with nothing.
        let store = EKEventStore()
        let lists = store.calendars(for: .reminder).filter { listIDs.contains($0.calendarIdentifier) }
        // As with events, no lists would mean every list.
        guard !lists.isEmpty else { return [] }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: lists)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                // Also keeps the store alive until it has answered.
                withExtendedLifetime(store) {
                    continuation.resume(returning: (reminders ?? []).compactMap(ReminderSummary.init))
                }
            }
        }
    }

    private static func emptyMetrics(_ detail: String) -> [DashboardMetric] {
        [
            CalendarSnapshotBuilder.metric(for: nil, showEventTitles: false, emptyDetail: detail),
            CalendarSnapshotBuilder.agendaMetric(for: [], emptyDetail: detail)
        ]
    }

    func disconnect() async -> DisconnectResult {
        // EventKit has no per-app revocation API. Users revoke access in Settings.
        return .localOnly
    }
}

extension ReminderSummary {
    /// Nil without a due date, since it has no place in time.
    init?(_ reminder: EKReminder) {
        guard let due = reminder.dueDateComponents,
              let date = (due.calendar ?? .current).date(from: due) else { return nil }
        self.init(listID: reminder.calendar?.calendarIdentifier ?? "", title: reminder.title, dueAt: date, hasTime: due.hour != nil)
    }
}
