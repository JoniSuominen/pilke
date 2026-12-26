import XCTest
@testable import Readout

final class WidgetTemplateTests: XCTestCase {
    override func setUp() {
        super.setUp()
        DashboardStore.deleteLocalData()
    }

    override func tearDown() {
        DashboardStore.deleteLocalData()
        super.tearDown()
    }

    /// Every template on every size it is offered for.
    private var offered: [(template: WidgetTemplate, canvas: WidgetCanvas, design: WidgetDesign)] {
        WidgetCanvas.allCases.flatMap { canvas in
            WidgetTemplate.options(for: canvas).map { ($0, canvas, $0.design(for: canvas)) }
        }
    }

    func testExtraLargeOffersOnlyBalancedAndEmpty() {
        XCTAssertEqual(WidgetTemplate.options(for: .extraLarge), [.balanced, .empty])
        for canvas in [WidgetCanvas.small, .medium, .large] {
            XCTAssertEqual(WidgetTemplate.options(for: canvas), WidgetTemplate.allCases)
        }
    }

    func testEveryTemplateFitsItsSizeWithoutOverlaps() {
        for (template, canvas, design) in offered {
            XCTAssertEqual(design.canvas, canvas)
            XCTAssertEqual(design.tiles.isEmpty, template == .empty, "\(template) \(canvas)")
            for tile in design.tiles {
                XCTAssertTrue(design.canPlace(tile), "\(template) \(canvas) \(tile.metricID) does not fit")
            }
        }
    }

    func testTemplateMetricsExistAppearOnceAndComeWithRefresh() {
        for (template, canvas, design) in offered {
            for tile in design.tiles {
                XCTAssertTrue(tile.isSync || MetricCatalog.descriptor(for: tile.metricID) != nil,
                              "\(template) \(canvas) \(tile.metricID) is unknown")
            }
            XCTAssertEqual(Set(design.tiles.map(\.metricID)).count, design.tiles.count, "\(template) \(canvas)")
            if template != .empty {
                XCTAssertTrue(design.tiles.contains { $0.isSync }, "\(template) \(canvas) needs a refresh tile")
            }
        }
    }

    func testNewTemplateLayoutsAreNumberedWithinTheirSizeAndGetNewTileIDs() {
        let first = WidgetDesignStore.newDesign(for: .medium, from: .sun)
        XCTAssertEqual(first.name, "Sun and air")
        WidgetDesignStore.save(first)
        let second = WidgetDesignStore.newDesign(for: .medium, from: .sun)
        XCTAssertEqual(second.name, "Sun and air 2")
        WidgetDesignStore.save(second)
        XCTAssertEqual(WidgetDesignStore.newDesign(for: .medium, from: .sun).name, "Sun and air 3")
        XCTAssertEqual(WidgetDesignStore.newDesign(for: .small, from: .sun).name, "Sun and air")

        XCTAssertNotEqual(first.id, second.id)
        XCTAssertTrue(Set(first.tiles.map(\.id)).isDisjoint(with: second.tiles.map(\.id)))
        XCTAssertEqual(first.tiles.map(\.metricID), second.tiles.map(\.metricID))
    }

    func testNewLayoutWithoutATemplateStillCopiesTheStarter() {
        let starter = WidgetDesign.starter(for: .medium)
        let design = WidgetDesignStore.newDesign(for: .medium)
        XCTAssertEqual(design.name, "Medium 2")
        XCTAssertNotEqual(design.id, starter.id)
        XCTAssertEqual(design.tiles.map(\.metricID), starter.tiles.map(\.metricID))
        XCTAssertTrue(Set(design.tiles.map(\.id)).isDisjoint(with: starter.tiles.map(\.id)))

        WidgetDesignStore.delete(id: starter.id)
        XCTAssertEqual(WidgetDesignStore.newDesign(for: .medium).name, "Medium")
    }

    func testSourcesFollowTheTilesInAppOrder() {
        for canvas in [WidgetCanvas.small, .medium, .large] {
            XCTAssertEqual(WidgetTemplate.sun.sources(for: canvas), [.weather])
        }
        XCTAssertEqual(WidgetTemplate.day.sources(for: .small), [.weather, .calendar])
        XCTAssertEqual(WidgetTemplate.day.sources(for: .medium), [.weather, .calendar])
        XCTAssertEqual(WidgetTemplate.day.sources(for: .large), [.weather, .appleHealth, .oura, .calendar])
        XCTAssertEqual(WidgetTemplate.empty.sources(for: .medium), [])
    }
}
