import Foundation
import XCTest
@testable import Readout

final class LockScreenLinesTests: XCTestCase {
    private let metrics = [
        metric("uv", .weather, value: "5"),
        metric("readiness", .oura, value: "86"),
        metric("nextEvent", .calendar, value: "Busy")
    ]

    func testAutomaticSecondLineIsTheNextEvent() {
        XCTAssertEqual(lines(WidgetInstanceConfiguration()), ["uv", "nextEvent"])
    }

    func testChosenSecondMetricWins() {
        XCTAssertEqual(lines(WidgetInstanceConfiguration(secondaryMetricID: "readiness")), ["uv", "readiness"])
    }

    func testChoosingTheSameMetricTwiceFallsBackToTheEvent() {
        let configuration = WidgetInstanceConfiguration(primaryMetricID: "uv", secondaryMetricID: "uv")
        XCTAssertEqual(lines(configuration), ["uv", "nextEvent"])
    }

    func testChosenMetricWithoutDataFallsBackToTheEvent() {
        XCTAssertEqual(lines(WidgetInstanceConfiguration(secondaryMetricID: "sleep")), ["uv", "nextEvent"])
    }

    func testEventHiddenOnTodayIsLeftOut() {
        XCTAssertEqual(lines(WidgetInstanceConfiguration(), hidden: "nextEvent"), ["uv"])
    }

    func testHiddenMetricShowsAsSecondButNeverAsAutomaticFirst() {
        let configuration = WidgetInstanceConfiguration(secondaryMetricID: "readiness")
        let health = [Self.metric("readiness", .oura, value: "86"), Self.metric("steps", .appleHealth, value: "8,420")]
        XCTAssertEqual(configuration.lockScreenMetrics(health) { $0 != "readiness" }.map(\.id), ["steps", "readiness"])
        // With nothing to put first, the chosen metric stands alone.
        XCTAssertEqual(configuration.lockScreenMetrics([health[0]]) { $0 != "readiness" }.map(\.id), ["readiness"])
    }

    func testDiscreetHidesAHealthValueOnTheSecondLine() throws {
        let configuration = WidgetInstanceConfiguration(secondaryMetricID: "readiness")
        let shown = configuration.lockScreenMetrics(configuration.renderedMetrics(metrics)) { _ in true }
        let second = try XCTUnwrap(shown.last)
        XCTAssertEqual(shown.count, 2)
        XCTAssertEqual(second.title, "Readiness")
        XCTAssertEqual(second.value, "Hidden")
        XCTAssertEqual(second.symbol, "lock.fill")
        XCTAssertFalse(second.detail.contains("86"))
    }

    func testSecondLineIsAutomaticUntilChosen() {
        XCTAssertEqual(LockWidgetIntent().instanceConfiguration, .lockDefault)
        XCTAssertEqual(LockWidgetIntent().instanceConfiguration.secondaryMetricID, "")

        var intent = LockWidgetIntent()
        intent.secondaryMetric = .readiness
        XCTAssertEqual(intent.instanceConfiguration, WidgetInstanceConfiguration(secondaryMetricID: "readiness"))
    }

    private func lines(_ configuration: WidgetInstanceConfiguration, hidden: String? = nil) -> [String] {
        configuration.lockScreenMetrics(metrics) { $0 != hidden }.map(\.id)
    }

    private static func metric(_ id: String, _ source: DataSource, value: String) -> DashboardMetric {
        DashboardMetric(id: id, source: source, title: id, value: value, detail: "Today", symbol: "circle", tint: "blue")
    }
}
