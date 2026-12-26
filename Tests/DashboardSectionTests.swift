import XCTest
@testable import Readout

final class DashboardSectionTests: XCTestCase {
    private func metric(_ id: String, _ source: DataSource, origin: String? = nil) -> DashboardMetric {
        DashboardMetric(id: id, source: source, title: id, value: "1", detail: "", symbol: "circle", tint: "blue", origin: origin)
    }

    func testEveryCatalogMetricBelongsToExactlyOneCategory() {
        let assigned = DashboardCategory.allCases.flatMap(\.metricIDs)
        XCTAssertEqual(assigned.count, Set(assigned).count, "A metric is listed in two categories")
        XCTAssertEqual(Set(assigned), Set(MetricCatalog.all.map(\.id)))
    }

    func testSectionsGroupByTypeAndOrderRelatedTilesTogether() {
        let sections = DashboardSection.sections(for: [
            metric("temperature", .weather), metric("uv", .weather), metric("tomorrow", .weather),
            metric("feelsLike", .weather), metric("sleep", .oura), metric("steps", .appleHealth),
            metric("hrv", .appleHealth), metric("nextEvent", .calendar)
        ])
        XCTAssertEqual(sections.map(\.id), ["calendar", "weather", "recovery", "activity", "heart"])
        XCTAssertEqual(sections[1].metrics.map(\.id), ["temperature", "feelsLike", "uv", "tomorrow"])
    }

    func testLeadIsTheFirstShownTileInLayoutOrder() {
        let metrics = [metric("temperature", .weather), metric("rain", .weather), metric("uv", .weather)]
        var layout = TodayLayout.standard
        XCTAssertEqual(DashboardSection.sections(for: metrics, layout: layout)[0].lead?.id, "temperature")

        layout.setShown("temperature", false)
        let section = DashboardSection.sections(for: metrics, layout: layout)[0]
        XCTAssertEqual(section.lead?.id, "rain")
        XCTAssertEqual(section.supporting.map(\.id), ["uv"])
    }

    func testUnknownMetricFallsBackToItsSourceAfterKnownTiles() {
        let sections = DashboardSection.sections(for: [metric("pollen", .weather), metric("rain", .weather)])
        XCTAssertEqual(sections.map(\.id), ["weather"])
        XCTAssertEqual(sections[0].metrics.map(\.id), ["rain", "pollen"])
    }

    func testOriginIsNamedOnceUnlessTheSectionMixesOrigins() {
        let weather = DashboardSection.sections(for: [metric("temperature", .weather), metric("uv", .weather)])[0]
        XCTAssertEqual(weather.headerOrigin, "Open-Meteo")
        XCTAssertFalse(weather.showsOriginOnTiles)

        let heart = DashboardSection.sections(for: [
            metric("heart", .appleHealth, origin: "Watch"), metric("hrv", .appleHealth, origin: "Oura")
        ])[0]
        XCTAssertNil(heart.headerOrigin)
        XCTAssertTrue(heart.showsOriginOnTiles)

        // "Calendar" under a Calendar heading would only repeat the title.
        let calendar = DashboardSection.sections(for: [metric("nextEvent", .calendar)])[0]
        XCTAssertNil(calendar.headerOrigin)
        XCTAssertFalse(calendar.showsOriginOnTiles)
        XCTAssertEqual(calendar.sources, [.calendar])
    }
    // MARK: Today layout

    func testStandardLayoutHidesOnlyDuplicateOuraActivity() {
        let layout = TodayLayout.standard
        XCTAssertFalse(layout.isShown("ouraSteps"))
        XCTAssertFalse(layout.isShown("ouraActiveCalories"))
        XCTAssertTrue(layout.isShown("uv"))
        XCTAssertTrue(layout.isShown("ouraSpO2"))
        let sections = DashboardSection.sections(for: [metric("steps", .appleHealth), metric("ouraSteps", .oura)])
        XCTAssertEqual(sections.flatMap(\.metrics).map(\.id), ["steps"])
    }

    func testHiddenTilesAndEmptyGroupsAreLeftOut() {
        var layout = TodayLayout.standard
        layout.setShown("uv", false)
        layout.setShown("ouraSteps", true)
        let sections = DashboardSection.sections(for: [
            metric("uv", .weather), metric("rain", .weather), metric("ouraSteps", .oura)
        ], layout: layout)
        XCTAssertEqual(sections.map(\.id), ["weather", "activity"])
        XCTAssertEqual(sections[0].metrics.map(\.id), ["rain"])
        // Choosing a catalog default again stores nothing.
        layout.setShown("uv", true)
        XCTAssertNil(layout.visibility["uv"])
    }

    func testGroupsAndTilesFollowTheLayoutOrder() {
        var layout = TodayLayout.standard
        let weather = layout.groups.firstIndex { $0.id == "weather" }!
        layout.moveGroups(from: IndexSet(integer: weather), to: layout.groups.count)
        layout.moveMetric("uv", toGroup: "recovery")
        let rainIndex = layout.groups.first { $0.id == "weather" }!.metricIDs.firstIndex(of: "rain")!
        layout.moveMetrics(inGroup: "weather", from: IndexSet(integer: rainIndex), to: 0)
        let sections = DashboardSection.sections(for: [
            metric("temperature", .weather), metric("rain", .weather), metric("uv", .weather), metric("sleep", .oura)
        ], layout: layout)
        XCTAssertEqual(sections.map(\.id), ["recovery", "weather"])
        XCTAssertEqual(sections[0].metrics.map(\.id), ["sleep", "uv"])
        XCTAssertEqual(sections[1].metrics.map(\.id), ["rain", "temperature"])
    }

    func testCustomGroupsCanBeRenamedAndDeletedWithoutLosingTiles() {
        var layout = TodayLayout.standard
        let mine = layout.addGroup(title: "  Morning  ")
        XCTAssertEqual(mine.title, "Morning")
        layout.moveMetric("uv", toGroup: mine.id)
        layout.moveMetric("readiness", toGroup: mine.id)
        layout.renameGroup(mine.id, to: "Before work")
        let sections = DashboardSection.sections(for: [metric("uv", .weather), metric("readiness", .oura)], layout: layout)
        XCTAssertEqual(sections.map(\.title), ["Before work"])
        XCTAssertEqual(sections[0].metrics.map(\.id), ["uv", "readiness"])

        layout.deleteGroup(mine.id)
        XCTAssertNil(layout.groups.first { $0.id == mine.id })
        XCTAssertEqual(layout.group(containing: "uv")?.id, "weather")
        XCTAssertEqual(layout.group(containing: "readiness")?.id, "recovery")
    }

    func testNormalizeAddsNewMetricsOnceAndKeepsAtLeastOneGroup() {
        var layout = TodayLayout(groups: [TodayGroup(id: "mine", title: "Mine", symbol: "star", metricIDs: ["uv", "uv"])],
                                 visibility: [:])
        layout = layout.normalized()
        let all = layout.groups.flatMap(\.metricIDs)
        XCTAssertEqual(all.count, Set(all).count)
        XCTAssertEqual(Set(all), Set(MetricCatalog.all.map(\.id)))
        layout.deleteGroup("mine")
        XCTAssertEqual(layout.groups.count, 1, "The last group stays")
    }

    func testALayoutSavedInTheOldDefaultOrderMovesTheCalendarFirstOnce() throws {
        let defaults = UserDefaults(suiteName: DashboardStore.appGroupID) ?? .standard
        TodayLayoutStore.reset()
        defer { TodayLayoutStore.reset() }
        let oldOrder = ["weather", "recovery", "activity", "heart", "calendar"]
        var old = TodayLayout.standard
        old.groups = oldOrder.compactMap { id in old.groups.first { $0.id == id } }
        old.setShown("uv", false)
        defaults.set(try JSONEncoder().encode(old), forKey: "today.layout")
        XCTAssertEqual(TodayLayoutStore.layout.groups.first?.id, "calendar")
        XCTAssertFalse(TodayLayoutStore.layout.isShown("uv"))

        // Saved again in that order, it is a choice and stays.
        TodayLayoutStore.layout = old
        XCTAssertEqual(TodayLayoutStore.layout.groups.map(\.id), oldOrder)
    }

    // MARK: Marks

    func testMarksDrawOnlyRealScales() {
        func value(_ id: String, _ number: Double?, target: Double? = nil, low: Double? = nil, high: Double? = nil) -> MetricMark? {
            DashboardMetric(id: id, source: .weather, title: id, value: "", detail: "", symbol: "circle", tint: "blue",
                            numericValue: number, targetValue: target, rangeLow: low, rangeHigh: high).mark
        }
        XCTAssertEqual(value("uv", 5.4, target: 11), .segments(filled: 5, total: 11))
        XCTAssertEqual(value("uv", 14, target: 11), .segments(filled: 11, total: 11))
        XCTAssertEqual(value("steps", 2_500, target: 10_000), .bar(0.25))
        XCTAssertNil(value("exercise", 24), "No goal, no bar")
        XCTAssertNil(value("heart", 62), "A heart rate has no scale")
        guard case .range(let position, _, _)? = value("temperature", 13, low: 9, high: 17) else { return XCTFail("No range") }
        XCTAssertEqual(position, 0.5, accuracy: 0.001)
        guard case .range(let above, _, _)? = value("temperature", 20, low: 9, high: 17) else { return XCTFail("No range") }
        XCTAssertEqual(above, 1, "A reading past the forecast stays on the scale")
        XCTAssertNil(value("temperature", 9, low: 9, high: 9))
    }

    func testAgendaLeavesOutTheEventAlreadyShownAsNext() {
        let start = Date(timeIntervalSince1970: 10_000)
        func item(_ offset: TimeInterval, allDay: Bool = false) -> AgendaItem {
            AgendaItem(startsAt: start + offset, endsAt: start + offset + 60, isAllDay: allDay, title: nil)
        }
        let agenda = DashboardMetric(id: "agenda", source: .calendar, title: "Agenda", value: "Busy", detail: "", symbol: "list.bullet",
                                     tint: "blue", items: [item(0, allDay: true), item(0), item(0), item(600)])
        let next = DashboardMetric(id: "nextEvent", source: .calendar, title: "Up next", value: "Busy", detail: "", symbol: "calendar",
                                   tint: "blue", observedAt: start, endsAt: start + 60)
        XCTAssertEqual(agenda.agendaItems(besides: next), [item(0, allDay: true), item(0), item(600)])
        XCTAssertEqual(agenda.agendaItems(besides: nil).count, 4)
    }

    func testLayoutRoundTripsThroughJSON() throws {
        var layout = TodayLayout.standard
        layout.setShown("humidity", false)
        _ = layout.addGroup(title: "Extra")
        let decoded = try JSONDecoder().decode(TodayLayout.self, from: JSONEncoder().encode(layout))
        XCTAssertEqual(decoded, layout)
    }
}
