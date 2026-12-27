import EventKit
import XCTest
@testable import Readout

final class ReminderTests: XCTestCase {
    private let calendar = Calendar.current
    /// 14:00 on a day in the device's own time zone.
    private lazy var now: Date = {
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_799_971_200))
        return calendar.date(bySettingHour: 14, minute: 0, second: 0, of: day)!
    }()

    override func setUp() {
        super.setUp()
        DashboardStore.deleteLocalData()
    }

    override func tearDown() {
        DashboardStore.deleteLocalData()
        super.tearDown()
    }

    private func at(_ hour: Int, day: Int = 0) -> Date {
        let start = calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: now))!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: start)!
    }

    private func reminder(_ title: String, _ due: Date, hasTime: Bool = true, list: String = "home") -> ReminderSummary {
        ReminderSummary(listID: list, title: title, dueAt: due, hasTime: hasTime)
    }

    private func agenda(_ reminders: [ReminderSummary], events: [CalendarEventSummary] = [], titles: Bool = true) -> [AgendaItem] {
        CalendarSnapshotBuilder.agenda(in: events, reminders: reminders, selectedCalendarIDs: ["personal"],
                                       selectedReminderListIDs: ["home"], now: now, showEventTitles: titles)
    }

    private func event(_ title: String, _ start: Date, hours: Double = 1, isAllDay: Bool = false) -> CalendarEventSummary {
        CalendarEventSummary(calendarID: "personal", title: title, startsAt: start,
                             endsAt: start.addingTimeInterval(hours * 3600), isAllDay: isAllDay)
    }

    func testRemindersJoinEventsByTimeWithLateOnesFirst() {
        let items = agenda([
            reminder("Call", at(16)),
            reminder("Rent", at(9, day: -1)),
            reminder("Plants", at(0), hasTime: false),
            reminder("Not picked", at(15), list: "work"),
            reminder("Far away", at(9, day: 9))
        ], events: [event("Sync", at(15)), event("Holiday", at(0), hours: 24, isAllDay: true)])
        XCTAssertEqual(items.map(\.title), ["Rent", "Holiday", "Plants", "Sync", "Call"])
        XCTAssertEqual(items.map { $0.isReminder == true }, [true, false, true, false, true])
        XCTAssertEqual(items.map { EventTiming.agendaText($0, now: now) }.prefix(3), ["Late", "All day", "Today"])
    }

    func testOnlyTheTwoNewestLateRemindersShow() {
        let late = (1...6).map { reminder("Late \($0)", at(9, day: -$0)) }
        let items = agenda(late + [reminder("Call", at(16))])
        XCTAssertEqual(items.map(\.title), ["Late 2", "Late 1", "Call"])
    }

    func testAReminderWithoutATimeIsLateOnlyTheDayAfter() {
        let today = AgendaItem(startsAt: at(0), endsAt: at(0), isAllDay: true, title: nil, isReminder: true)
        XCTAssertEqual(EventTiming.agendaText(today, now: at(23)), "Today")
        XCTAssertEqual(EventTiming.agendaText(today, now: at(1, day: 1)), "Late")
        XCTAssertEqual(EventTiming.agendaText(today, now: at(12, day: -1)), "Tomorrow")
    }

    func testAReminderTurnsLateWhenItsTimePasses() {
        let call = AgendaItem(startsAt: at(16), endsAt: at(16), isAllDay: false, title: nil, isReminder: true)
        XCTAssertEqual(EventTiming.agendaText(call, now: at(16).addingTimeInterval(-600)), "in 10m")
        XCTAssertEqual(EventTiming.agendaText(call, now: at(16).addingTimeInterval(60)), "Late")
    }

    func testHiddenTitlesStayOutOfTheSnapshot() throws {
        let secret = "Confidential errand"
        let hidden = agenda([reminder(secret, at(16))], titles: false)
        XCTAssertEqual(hidden.first?.displayTitle, "Reminder")
        let encoded = String(decoding: try JSONEncoder().encode(hidden), as: UTF8.self)
        XCTAssertFalse(encoded.contains(secret))

        let metric = CalendarSnapshotBuilder.agendaMetric(for: agenda([reminder(secret, at(16))]))
        let discreet = try XCTUnwrap(WidgetPrivacy.render([metric], mode: .discreet).first)
        XCTAssertNil(discreet.items?.first?.title)
        XCTAssertEqual(discreet.items?.first?.isReminder, true, "Still reads as a reminder, not as Busy")
    }

    func testAReminderNeverEmptiesTheTileOrMovesTheCalendarLink() {
        let late = agenda([reminder("Rent", at(9, day: -1))])
        XCTAssertNil(CalendarSnapshotBuilder.agendaMetric(for: late).expiresAt)
        XCTAssertNil(CalendarSnapshotBuilder.agendaMetric(for: late).observedAt)

        let mixed = CalendarSnapshotBuilder.agendaMetric(for: agenda([reminder("Rent", at(9, day: -1))], events: [event("Sync", at(15))]))
        XCTAssertEqual(mixed.expiresAt, at(16))
        XCTAssertEqual(mixed.observedAt, at(15))
    }

    func testAgendasSavedBeforeRemindersStillDecode() throws {
        let json = #"{"startsAt":0,"endsAt":60,"isAllDay":false,"title":"Sync"}"#
        let item = try JSONDecoder().decode(AgendaItem.self, from: Data(json.utf8))
        XCTAssertNil(item.isReminder)
        XCTAssertEqual(item.displayTitle, "Sync")
    }

    func testNoListIsPickedForTheUserAndChangingListsDropsTheSnapshot() {
        XCTAssertTrue(CalendarPreferences.selectedReminderListIDs.isEmpty)
        let revision = CalendarPreferences.revision
        DashboardStore.replaceMetrics([CalendarSnapshotBuilder.agendaMetric(for: agenda([reminder("Call", at(16))]))], for: .calendar)
        CalendarPreferences.selectedReminderListIDs = ["home"]
        XCTAssertGreaterThan(CalendarPreferences.revision, revision)
        XCTAssertFalse(DashboardStore.metrics.contains { $0.source == .calendar })
        CalendarPreferences.reset()
        XCTAssertTrue(CalendarPreferences.selectedReminderListIDs.isEmpty)
    }

    @MainActor
    func testListsAreNotReadWithoutAccess() {
        for status in [EKAuthorizationStatus.notDetermined, .denied, .restricted, .writeOnly] {
            var reads = 0
            let store = ReminderListStore(authorizationStatus: { status }, readLists: { reads += 1; return [] })
            store.load()
            XCTAssertEqual(reads, 0)
            XCTAssertEqual(store.status, status)
        }
    }

    func testReminderDueDates() throws {
        let store = EKEventStore()
        let item = EKReminder(eventStore: store)
        XCTAssertNil(ReminderSummary(item), "Without a due date it has no place in the agenda")
        item.dueDateComponents = DateComponents(year: 2027, month: 1, day: 5)
        XCTAssertEqual(ReminderSummary(item)?.hasTime, false)
        item.dueDateComponents = DateComponents(year: 2027, month: 1, day: 5, hour: 9, minute: 30)
        let timed = try XCTUnwrap(ReminderSummary(item))
        XCTAssertTrue(timed.hasTime)
        XCTAssertEqual(calendar.component(.hour, from: timed.dueAt), 9)
    }
}
