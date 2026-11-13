import XCTest

/// Drives the app as a user would: every source, every statistic, the pie and
/// bar switch, the accent and a Lightroom rescan. Runs against whatever the
/// app has scanned on this Mac; a source that is not scanned is skipped.
/// The rescan only reads the library, like every scan.
final class AlbumAsterUITests: XCTestCase {
    private var app: XCUIApplication!

    private static let statistics = ["brands", "cameras", "phoneCameras", "lenses", "focalRanges", "focalLengths", "years", "countries"]
    private static let tiles = ["tile.lightroom", "tile.applePhotos", "tile.folder.1", "tile.all"]

    override func setUp() async throws {
        continueAfterFailure = false
        app = await XCUIApplication()
        await app.launch()
    }

    override func tearDown() async throws {
        await app.terminate()
    }

    @MainActor private var window: XCUIElement { app.windows.firstMatch }

    @MainActor private func tile(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }

    /// Opens a source's statistics from its tile; false when the source has none yet.
    @MainActor private func open(_ tileId: String) -> Bool {
        let tile = tile(tileId)
        guard tile.waitForExistence(timeout: 5) else { return false }
        let open = tile.buttons["Open"]
        guard open.exists else { return false }
        open.click()
        XCTAssertTrue(app.staticTexts["statistics.source"].waitForExistence(timeout: 10), "statistics of \(tileId) did not open")
        return true
    }

    @MainActor private func back() {
        app.buttons["back"].click()
        XCTAssertTrue(app.buttons["appearance"].waitForExistence(timeout: 5))
    }

    /// M5-01: the header and strip sit at the top of the window, whatever the statistic.
    @MainActor private func assertHeaderAtTop(_ context: String) {
        let back = app.buttons["back"]
        XCTAssertTrue(back.isHittable, "back button hidden on \(context)")
        XCTAssertLessThan(back.frame.minY - window.frame.minY, 90, "header scrolled away on \(context)")
        XCTAssertTrue(app.buttons["statistic.brands"].isHittable, "statistic strip hidden on \(context)")
    }

    @MainActor func testEverySourceShowsAllEightStatistics() {
        var opened = 0
        for tileId in Self.tiles {
            guard open(tileId) else { continue }
            opened += 1
            for statistic in Self.statistics {
                app.buttons["statistic.\(statistic)"].click()
                XCTAssertTrue(app.buttons["statistic.\(statistic)"].isSelected, "\(statistic) not selected on \(tileId)")
                XCTAssertTrue(app.staticTexts["statistics.headline"].waitForExistence(timeout: 10), "\(statistic) on \(tileId) shows no headline")
                assertHeaderAtTop("\(statistic) on \(tileId)")
            }
            back()
        }
        XCTAssertGreaterThan(opened, 0, "no scanned source to open")
    }

    @MainActor func testPieAndBarSwitch() throws {
        guard open("tile.lightroom") || open("tile.applePhotos") else { throw XCTSkip("no scanned source") }
        app.buttons["statistic.brands"].click()
        let pie = app.buttons["chart.pie"], bar = app.buttons["chart.bar"]
        let wasPie = pie.isSelected
        bar.click()
        XCTAssertTrue(bar.isSelected)
        XCTAssertFalse(pie.isSelected)
        pie.click()
        XCTAssertTrue(pie.isSelected)
        // Years is bar only: its pie option is disabled.
        app.buttons["statistic.years"].click()
        XCTAssertFalse(app.buttons["chart.pie"].isEnabled)
        app.buttons["statistic.brands"].click()
        // Leave the remembered choice as it was.
        (wasPie ? app.buttons["chart.pie"] : app.buttons["chart.bar"]).click()
        back()
    }

    @MainActor func testChangeAccent() {
        app.buttons["appearance"].click()
        let presets = ["Cyan", "Safelight", "Crimson", "Garnet", "Marigold", "Aster"].map { app.buttons["accent.\($0)"] }.filter(\.exists)
        XCTAssertGreaterThan(presets.count, 1)
        let original = presets.first(where: \.isSelected)
        let other = presets.first { !$0.isSelected }!
        other.click()
        XCTAssertTrue(other.isSelected)
        if let original { original.click(); XCTAssertTrue(original.isSelected) }
        back()
    }

    @MainActor func testRescanLightroom() throws {
        let tile = tile("tile.lightroom")
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        let rescan = tile.buttons["Rescan"]
        guard rescan.exists else { throw XCTSkip("Lightroom is not scanned on this Mac") }
        rescan.click()
        // While scanning the tile offers Cancel; when done, Rescan and Open again.
        XCTAssertTrue(tile.buttons["Cancel"].waitForExistence(timeout: 5), "rescan did not start")
        XCTAssertTrue(tile.buttons["Open"].waitForExistence(timeout: 120), "rescan did not finish within two minutes")
        XCTAssertTrue(open("tile.lightroom"))
        assertHeaderAtTop("Lightroom after rescan")
        back()
    }
}
