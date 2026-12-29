import Combine
import EventKit
import Foundation

/// A calendar or a reminder list.
struct SelectableCalendar: Identifiable, Equatable {
    let id: String
    let title: String
    let accountName: String
}

@MainActor
final class CalendarSelectionStore: ObservableObject {
    @Published private(set) var calendars: [SelectableCalendar] = []
    @Published private(set) var errorMessage: String?

    private let authorizationStatus: () -> EKAuthorizationStatus
    private let readCalendars: () -> [SelectableCalendar]

    init(eventStore: EKEventStore = EKEventStore()) {
        authorizationStatus = { EKEventStore.authorizationStatus(for: .event) }
        readCalendars = {
            eventStore.calendars(for: .event).map {
                SelectableCalendar(
                    id: $0.calendarIdentifier,
                    title: $0.title,
                    accountName: $0.source.title
                )
            }
        }
    }

    /// Injectable reads keep permission-denied behavior testable without
    /// requesting actual access to the test device's calendars.
    init(
        authorizationStatus: @escaping () -> EKAuthorizationStatus,
        readCalendars: @escaping () -> [SelectableCalendar]
    ) {
        self.authorizationStatus = authorizationStatus
        self.readCalendars = readCalendars
    }

    /// The Connect action owns the permission primer and system prompt. Merely
    /// opening the selector must not request access or read calendars without it.
    func load() async {
        calendars = []
        guard authorizationStatus() == .fullAccess else {
            CalendarPreferences.invalidateSnapshot()
            errorMessage = "Connect Calendar and allow full access before choosing calendars. You can change access in Settings."
            return
        }
        calendars = readCalendars().sortedByAccount()
        errorMessage = nil
    }
}

private extension [SelectableCalendar] {
    func sortedByAccount() -> [SelectableCalendar] {
        sorted {
            let accountOrder = $0.accountName.localizedStandardCompare($1.accountName)
            if accountOrder != .orderedSame { return accountOrder == .orderedAscending }
            let titleOrder = $0.title.localizedStandardCompare($1.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return $0.id < $1.id
        }
    }
}

/// The reminder lists on this iPhone. Reading them needs its own permission,
/// asked for only when the user turns reminders on.
@MainActor
final class ReminderListStore: ObservableObject {
    @Published private(set) var lists: [SelectableCalendar] = []
    @Published private(set) var status: EKAuthorizationStatus

    private let authorizationStatus: () -> EKAuthorizationStatus
    private let readLists: () -> [SelectableCalendar]

    init(
        authorizationStatus: @escaping () -> EKAuthorizationStatus = { EKEventStore.authorizationStatus(for: .reminder) },
        // A new store each time: one made before access was granted stays empty.
        readLists: @escaping () -> [SelectableCalendar] = {
            EKEventStore().calendars(for: .reminder).map {
                SelectableCalendar(id: $0.calendarIdentifier, title: $0.title, accountName: $0.source?.title ?? "")
            }
        }
    ) {
        self.authorizationStatus = authorizationStatus
        self.readLists = readLists
        status = authorizationStatus()
    }

    func load() {
        status = authorizationStatus()
        lists = status == .fullAccess ? readLists().sortedByAccount() : []
    }

    func requestAccess() async {
        _ = try? await EKEventStore().requestFullAccessToReminders()
        load()
    }
}
