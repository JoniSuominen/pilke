import XCTest
@testable import Readout

/// Phone and watch use the same store code, so one store plays both here.
final class WatchSnapshotTests: XCTestCase {
    private let sentAt = Date(timeIntervalSince1970: 1_800_000_000)
    private let helsinki = WeatherLocation(name: "Helsinki", latitude: 60.17, longitude: 24.94, isCurrentLocation: false)

    override func setUp() {
        super.setUp()
        clear()
    }

    override func tearDown() {
        clear()
        super.tearDown()
    }

    private func clear() {
        DashboardStore.deleteLocalData()
        UnitPreferences.defaults.removeObject(forKey: "watch.snapshotSentAt")
    }

    private func metric(_ id: String, _ source: DataSource, _ value: String) -> DashboardMetric {
        DashboardMetric(id: id, source: source, title: id, value: value, detail: "", symbol: "circle", tint: "blue")
    }

    private func seedPhone() {
        DashboardStore.connectedSources = [.weather, .appleHealth, .oura]
        DashboardStore.replaceMetrics([metric("uv", .weather, "5")], for: .weather, fetchedAt: sentAt.addingTimeInterval(-60))
        DashboardStore.replaceMetrics([metric("steps", .appleHealth, "8,420")], for: .appleHealth, fetchedAt: sentAt.addingTimeInterval(-120))
        DashboardStore.replaceMetrics([metric("readiness", .oura, "86")], for: .oura, fetchedAt: sentAt.addingTimeInterval(-180))
        DashboardStore.recordError("Offline", for: .oura)
        WeatherLocationStore.save(helsinki)
        UnitPreferences.defaults.set("fahrenheit", forKey: UnitPreferences.temperatureKey)
        var layout = TodayLayoutStore.layout
        layout.setShown("steps", false)
        TodayLayoutStore.layout = layout
    }

    private func snapshot(at date: Date) -> WatchSnapshot { WatchSnapshot.current(now: date) }

    func testTheWatchShowsWhatThePhoneSentWithItsRealAge() throws {
        seedPhone()
        let received = try XCTUnwrap(WatchSnapshot(message: snapshot(at: sentAt).message))
        XCTAssertFalse(received.metrics.contains { $0.source == .weather }, "The watch fetches weather itself")

        clear()
        XCTAssertTrue(received.apply())
        XCTAssertEqual(DashboardStore.connectedSources, [.weather, .appleHealth, .oura])
        XCTAssertEqual(Set(DashboardStore.metrics.map(\.id)), ["steps", "readiness"])
        XCTAssertEqual(DashboardStore.updatedAt(for: .appleHealth), sentAt.addingTimeInterval(-120))
        XCTAssertEqual(DashboardStore.error(for: .oura), "Offline")
        XCTAssertNil(DashboardStore.updatedAt(for: .weather))
        XCTAssertEqual(WeatherLocationStore.location, helsinki)
        XCTAssertEqual(UnitPreferences.temperature, .fahrenheit)
        XCTAssertFalse(TodayLayoutStore.layout.isShown("steps"))
        XCTAssertEqual(WatchSnapshot.appliedAt, sentAt)
    }

    func testAnOlderSnapshotNeverReplacesANewerOne() {
        seedPhone()
        let old = snapshot(at: sentAt)
        DashboardStore.replaceMetrics([metric("steps", .appleHealth, "9,000")], for: .appleHealth)
        let new = snapshot(at: sentAt.addingTimeInterval(60))

        clear()
        XCTAssertTrue(new.apply())
        XCTAssertFalse(old.apply())
        XCTAssertFalse(new.apply(), "A second delivery of the same snapshot changes nothing")
        XCTAssertEqual(DashboardStore.metrics.first { $0.id == "steps" }?.value, "9,000")
    }

    func testDisconnectingOnThePhoneClearsTheWatch() {
        seedPhone()
        let full = snapshot(at: sentAt)
        DashboardStore.deleteLocalData()
        let empty = snapshot(at: sentAt.addingTimeInterval(60))

        clear()
        full.apply()
        DashboardStore.replaceMetrics([metric("uv", .weather, "5")], for: .weather)
        XCTAssertTrue(empty.apply())
        XCTAssertTrue(DashboardStore.connectedSources.isEmpty)
        XCTAssertTrue(DashboardStore.metrics.isEmpty)
        XCTAssertNil(WeatherLocationStore.location)
        XCTAssertNil(WeatherForecastCache.entry)
    }

    func testANewPlaceOrUnitDropsOldWeatherButNothingElseDoes() {
        seedPhone()
        let first = snapshot(at: sentAt)
        let same = snapshot(at: sentAt.addingTimeInterval(60))
        XCTAssertTrue(first.hasSameContent(as: same))
        UnitPreferences.defaults.set("celsius", forKey: UnitPreferences.temperatureKey)
        let celsius = snapshot(at: sentAt.addingTimeInterval(120))
        XCTAssertFalse(first.hasSameContent(as: celsius))

        clear()
        first.apply()
        DashboardStore.replaceMetrics([metric("uv", .weather, "5")], for: .weather)
        same.apply()
        XCTAssertTrue(DashboardStore.metrics.contains { $0.id == "uv" })
        celsius.apply()
        XCTAssertFalse(DashboardStore.metrics.contains { $0.id == "uv" })
    }

    func testAnythingElseInAMessageIsIgnored() {
        XCTAssertNil(WatchSnapshot(message: [:]))
        XCTAssertNil(WatchSnapshot(message: [WatchSnapshot.messageKey: Data("no".utf8)]))
        XCTAssertNil(WatchSnapshot(message: [WatchSnapshot.messageKey: "text"]))
    }
}
