import XCTest
@testable import Readout

final class UVDayTests: XCTestCase {
    private let today = 1_799_971_200.0
    private let locale = Locale(identifier: "en_GB")

    /// Protection from 10:00 to 16:00, with a dip at noon that stays inside.
    private let sunnyDay: [Int: Double] = [8: 0.6, 9: 2, 10: 3, 11: 4, 12: 2, 13: 6, 14: 4, 15: 3, 16: 2, 17: 1, 18: 0.4]
    private let dullDay: [Int: Double] = [10: 1, 11: 2, 12: 2.4, 13: 2, 14: 1]
    private let nextDay: [Int: Double] = [11: 3, 12: 4, 13: 4, 14: 3]

    private func date(_ hour: Double) -> Date { Date(timeIntervalSince1970: today + hour * 3600) }
    private func span(_ start: Double, _ end: Double) -> String {
        WeatherFormat.hourSpan(date(start), date(end), locale: locale)
    }
    private func clock(_ hour: Double) -> String { date(hour).formatted(date: .omitted, time: .shortened) }

    /// Two days of hourly UV, fetched at 07:00. Nil leaves the hourly UV out.
    private func forecast(_ first: [Int: Double]?, _ second: [Int: Double] = [:]) throws -> OpenMeteoForecast {
        let hours = (0..<48).map { String(Int(today) + $0 * 3600) }
        var hourly = "\"time\":[\(hours.joined(separator: ","))]"
        if let first {
            let uv = (0..<48).map { String($0 < 24 ? first[$0] ?? 0 : second[$0 - 24] ?? 0) }
            hourly += ",\"uv_index\":[\(uv.joined(separator: ","))]"
        }
        let json = """
        {"current":{"time":\(Int(today) + 7 * 3600),"uv_index":0.2},
         "hourly":{\(hourly)},
         "daily":{"time":[\(Int(today)),\(Int(today) + 86_400)]}}
        """
        return try JSONDecoder().decode(OpenMeteoForecast.self, from: Data(json.utf8))
    }

    private func metrics(_ forecast: OpenMeteoForecast, at hour: Double) -> [String: DashboardMetric] {
        let built = WeatherSnapshotBuilder.metrics(from: forecast, now: date(hour), locale: locale)
        return Dictionary(uniqueKeysWithValues: built.map { ($0.id, $0) })
    }

    func testSpanReadsTheSameBeforeAndDuringIt() throws {
        let day = try forecast(sunnyDay)
        for hour in [9.0, 13.5] {
            let protection = try XCTUnwrap(metrics(day, at: hour)["uvHours"])
            XCTAssertEqual(protection.value, span(10, 16))
            XCTAssertEqual(protection.detail, "Peak 6 at \(clock(13))")
            XCTAssertEqual(protection.tint, "orange")
            XCTAssertNil(protection.numericValue)
            XCTAssertEqual(protection.expiresAt, date(24))
        }
    }

    func testSpanThatHasEndedSaysSoAndNamesTomorrow() throws {
        let protection = try XCTUnwrap(metrics(try forecast(sunnyDay), at: 16)["uvHours"])
        XCTAssertEqual(protection.value, "None")
        XCTAssertEqual(protection.detail, "Below 3 rest of today")
        XCTAssertEqual(protection.tint, "green")

        let later = metrics(try forecast(sunnyDay, nextDay), at: 16)["uvHours"]
        XCTAssertEqual(later?.detail, "Below 3 rest of today · tomorrow \(span(11, 15))")
    }

    func testDayWithoutProtectionHours() throws {
        let alone = try XCTUnwrap(metrics(try forecast(dullDay), at: 9)["uvHours"])
        XCTAssertEqual(alone.value, "None")
        XCTAssertEqual(alone.detail, "Below 3 today")
        XCTAssertEqual(alone.tint, "green")

        let followed = metrics(try forecast(dullDay, nextDay), at: 9)["uvHours"]
        XCTAssertEqual(followed?.detail, "Below 3 today · tomorrow \(span(11, 15))")
    }

    func testBarsCoverTheDaylightUntilItIsOver() throws {
        let day = try forecast(sunnyDay)
        let bars = try XCTUnwrap(metrics(day, at: 9)["uv"]?.hourly)
        XCTAssertEqual(bars.first?.startsAt, date(8))
        XCTAssertEqual(bars.last?.startsAt, date(17))
        XCTAssertEqual(bars.count, 10)
        XCTAssertNil(metrics(day, at: 18)["uv"]?.hourly)
        XCTAssertNil(metrics(try forecast([12: 1, 13: 1]), at: 9)["uv"]?.hourly, "Two bars show no shape")
    }

    func testNoHourlyUVMeansNoProtectionTile() throws {
        let built = metrics(try forecast(nil), at: 9)
        XCTAssertNil(built["uvHours"])
        XCTAssertNotNil(built["uv"])
        XCTAssertNil(built["uv"]?.hourly)
    }

    func testSteppingPastMidnightMovesToTheNextDay() throws {
        let entry = WeatherForecastCache.Entry(forecast: try forecast(sunnyDay, nextDay), airQuality: nil)
        let stepped = try XCTUnwrap(entry.metrics(at: date(24.25), locale: locale))
        let protection = try XCTUnwrap(stepped.first { $0.id == "uvHours" })
        XCTAssertEqual(protection.value, span(35, 39))
        XCTAssertEqual(protection.detail, "Peak 4 at \(clock(36))")
        XCTAssertEqual(stepped.first { $0.id == "uv" }?.hourly?.first?.startsAt, date(35))
    }

    func testHourSpanFollowsTheClockStyle() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        XCTAssertEqual(WeatherFormat.hourSpan(date(10), date(16), locale: locale, calendar: calendar), "10–16")
        XCTAssertEqual(
            WeatherFormat.hourSpan(date(10), date(16), locale: Locale(identifier: "en_US"), calendar: calendar),
            "10–4 PM"
        )
    }

    func testSnapshotsSavedBeforeHourlyValuesStillDecode() throws {
        let json = """
        {"id":"uv","source":"Weather","title":"UV index","value":"5","detail":"Moderate","symbol":"sun.max.fill","tint":"yellow"}
        """
        let metric = try JSONDecoder().decode(DashboardMetric.self, from: Data(json.utf8))
        XCTAssertNil(metric.hourly)
    }

    func testOnlyWeatherKeepsHourlyValues() {
        let hourly = [HourlyValue(startsAt: date(12), value: 5)]
        func metric(_ id: String, _ source: DataSource) -> DashboardMetric {
            DashboardMetric(id: id, source: source, title: id, value: "5", detail: "", symbol: "circle", tint: "blue", hourly: hourly)
        }
        for mode in WidgetPrivacyMode.allCases {
            let rendered = WidgetPrivacy.render([metric("uv", .weather), metric("steps", .appleHealth)], mode: mode)
            XCTAssertEqual(rendered[0].hourly, hourly)
            XCTAssertNil(rendered[1].hourly)
        }
    }
}
