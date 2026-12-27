import XCTest
@testable import Readout

final class UVAlertTests: XCTestCase {
    /// Midnight UTC, the start of the forecast's first day.
    private let today = 1_799_971_200.0

    override func setUp() {
        super.setUp()
        UVAlertSettings.reset()
    }

    override func tearDown() {
        UVAlertSettings.reset()
        super.tearDown()
    }

    private func date(_ hour: Double) -> Date { Date(timeIntervalSince1970: today + hour * 3600) }
    private func clock(_ hour: Double) -> String { date(hour).formatted(date: .omitted, time: .shortened) }

    private func forecast(_ uv: [Int: Double], days: Int = 3) throws -> OpenMeteoForecast {
        let hours = (0..<(days * 24)).map { String(Int(today) + $0 * 3600) }
        let values = (0..<(days * 24)).map { String(uv[$0] ?? 0) }
        let starts = (0..<days).map { String(Int(today) + $0 * 86_400) }
        let json = """
        {"current":{"time":\(Int(today))},
         "hourly":{"time":[\(hours.joined(separator: ","))],"uv_index":[\(values.joined(separator: ","))]},
         "daily":{"time":[\(starts.joined(separator: ","))]}}
        """
        return try JSONDecoder().decode(OpenMeteoForecast.self, from: Data(json.utf8))
    }

    /// 2.5 rounds to 3, so protection starts at 11 and ends at 16.
    private let sunny: [Int: Double] = [10: 2.4, 11: 2.5, 12: 4, 13: 6.2, 14: 5, 15: 3, 16: 2.4]

    func testAlertComesHalfAnHourBeforeTheLevelIsReached() throws {
        let alerts = UVAlertPlanner.alerts(from: try forecast(sunny), level: .moderate, now: date(7))
        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(alerts.first?.firesAt, date(10.5))
        XCTAssertEqual(alerts.first?.title, "UV 3+ from \(clock(11)) to \(clock(16))")
        XCTAssertEqual(alerts.first?.body, "Peak 6 at \(clock(13)).")
    }

    func testHigherLevelsAlertLaterOrNotAtAll() throws {
        let day = try forecast(sunny)
        XCTAssertEqual(UVAlertPlanner.alerts(from: day, level: .high, now: date(7)).first?.firesAt, date(12.5))
        XCTAssertTrue(UVAlertPlanner.alerts(from: day, level: .veryHigh, now: date(7)).isEmpty)
    }

    func testComingDaysArePlannedFromTheSameForecast() throws {
        let alerts = UVAlertPlanner.alerts(from: try forecast([12: 4, 36: 5, 61: 7]), level: .moderate, now: date(7))
        XCTAssertEqual(alerts.map(\.firesAt), [date(11.5), date(35.5), date(60.5)])
        XCTAssertEqual(Set(alerts.map(\.day)).count, 3)
    }

    func testAPassedTimeSendsNothing() throws {
        XCTAssertTrue(UVAlertPlanner.alerts(from: try forecast(sunny), level: .moderate, now: date(10.5)).isEmpty)
        XCTAssertTrue(UVAlertPlanner.alerts(from: try forecast(sunny), level: .moderate, now: date(13)).isEmpty)
    }

    func testANewForecastDoesNotSendASecondAlertTheSameDay() throws {
        UVAlertSettings.record(UVAlertPlanner.alerts(from: try forecast(sunny), level: .moderate, now: date(7)), now: date(7))
        XCTAssertTrue(UVAlertSettings.sentDays(now: date(10)).isEmpty, "Not sent yet, so it may still move")

        // Sent at 10:30. The next forecast says the sun arrives later.
        let sent = UVAlertSettings.sentDays(now: date(10.7))
        let later = UVAlertPlanner.alerts(from: try forecast([13: 5, 37: 5]), level: .moderate, now: date(10.7), sentDays: sent)
        XCTAssertEqual(later.map(\.firesAt), [date(36.5)])

        // Planning again must not forget that today's was sent.
        UVAlertSettings.record(later, now: date(10.7))
        XCTAssertEqual(UVAlertSettings.sentDays(now: date(11)), sent)
    }

    func testAlertsAreOffAndModerateUntilChosenAndDeletedWithLocalData() {
        XCTAssertFalse(UVAlertSettings.isOn)
        XCTAssertEqual(UVAlertSettings.level, .moderate)
        UVAlertSettings.isOn = true
        UnitPreferences.defaults.set(8, forKey: UVAlertSettings.levelKey)
        XCTAssertEqual(UVAlertSettings.level, .veryHigh)
        UVAlertSettings.reset()
        XCTAssertFalse(UVAlertSettings.isOn)
        XCTAssertEqual(UVAlertSettings.level, .moderate)
    }
}
