import AppKit
import XCTest

extension XCTestCase {
    /// First in every launch (M36-06, M37: in all of them): after a copy was stopped mid-run, macOS
    /// asks whether to reopen its windows before the app shows any. The pair comes before
    /// `-isolated`: after it, YES would be taken for a file to open, and no window would show.
    /// Arguments are read in pairs: "-isolated -today 2026-12-07" would leave the date alone, macOS would
    /// take it for a file to open, and a clean launch then shows no window. So `-today` goes before `-isolated`.
    static let cleanLaunch = ["-ApplePersistenceIgnoreState", "YES"]
}

extension XCUIElement {
    /// A button by its title, whatever its case: tile buttons are drawn in capitals.
    @MainActor func button(_ title: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "label ==[c] %@", title)).firstMatch
    }
}

/// Drives the app as a user would: every source, every statistic, the pie and
/// bar switch and the accent. M34-04: on the isolated copy (a throwaway store and
/// settings, as every check since M33-00b), with the test fixture as the Lightroom
/// library, an invented folder and the sample; until 1.5.0 this class ran on whatever
/// the app had scanned on this Mac. Apple Photos, which needs the system's permission,
/// is not scanned there and is skipped.
/// M32-02: the statistics on the arrows' path, the strip's seven tabs, and the views of 04 Lenses.
private let lensViews = ["lenses", "focalRanges", "focalLengths", "apertures", "stopsDown"]
private let allStatistics = ["brands", "cameras", "phoneCameras", "lenses", "focalRanges", "focalLengths", "apertures", "stopsDown", "years", "countries"]
private let stripTabs = ["brands", "cameras", "phoneCameras", "lenses", "years", "countries", "gear"]

/// M32-02: shows a statistic as a hand does: its tab on the strip, then on 04 Lenses its view on
/// the row under the strip; waits until both are lit.
@MainActor func showStatistic(_ statistic: String, in app: XCUIApplication) {
    let tab = lensViews.contains(statistic) ? "lenses" : statistic
    let button = app.buttons["statistic.\(tab)"]
    XCTAssertTrue(button.waitForExistence(timeout: 10), "no \(tab) on the strip")
    if !button.isSelected { button.click() }
    let lit = NSPredicate(format: "isSelected == true")
    XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: lit, object: button)], timeout: 5), .completed,
                   "\(tab) is not the tab lit")
    guard tab == "lenses" else { return }
    let view = app.buttons["lensView.\(statistic)"]
    XCTAssertTrue(view.waitForExistence(timeout: 5), "no \(statistic) on the row of views")
    if !view.isSelected { view.click() }
    XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: lit, object: view)], timeout: 5), .completed,
                   "\(statistic) is not the view lit")
}

final class AlbumAsterUITests: XCTestCase {
    private var app: XCUIApplication!

    private static let statistics = allStatistics
    private static let tiles = ["tile.lightroom", "tile.applePhotos", "tile.folder.1", "tile.all"]

    override func setUp() async throws {
        continueAfterFailure = false
        #if !DEBUG
        // The invented sources it adds exist only in Debug builds.
        throw XCTSkip("These tests need the Debug configuration")
        #else
        app = await Self.launchedWithSources()
        #endif
    }

    /// The isolated copy with its sources scanned. The first scans run; the first to end may
    /// open its statistics: back to the grid until the fixture, the folder and All sources can
    /// each be opened.
    @MainActor private static func launchedWithSources() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-addFixtureLightroom", "-addInventedFolder", "-addSample"]
        app.launch()
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if app.buttons["back"].exists { app.buttons["back"].click() }
            let ready = ["tile.lightroom", "tile.folder.1", "tile.all"].allSatisfy { app.descendants(matching: .any)[$0].button("Open").exists }
            if ready, !app.buttons["back"].exists { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return app
    }

    override func tearDown() async throws {
        await app?.terminate()
    }

    @MainActor private var window: XCUIElement { app.windows.firstMatch }

    @MainActor private func tile(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }

    /// Opens a source's statistics from its tile; false when the source has none yet.
    @MainActor private func open(_ tileId: String) -> Bool {
        let tile = tile(tileId)
        guard tile.waitForExistence(timeout: 5) else { return false }
        let open = tile.button("Open")
        guard open.exists else { return false }
        open.click()
        XCTAssertTrue(app.staticTexts["statistics.source"].waitForExistence(timeout: 10), "statistics of \(tileId) did not open")
        return true
    }

    @MainActor private func back() {
        app.buttons["back"].click()
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 5))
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
                // The strip updates a moment after the click: `show` waits for it rather than read it at once.
                showStatistic(statistic, in: app)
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
        // Years is bar only: M24-00, a statistic with one chart kind shows no switch at all;
        // Share image stays.
        app.buttons["statistic.years"].click()
        XCTAssertTrue(app.buttons["statistics.shareImage"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chart.bar"].exists)
        XCTAssertFalse(app.buttons["chart.pie"].exists)
        XCTAssertFalse(app.buttons["chart.overTime"].exists)
        app.buttons["statistic.brands"].click()
        XCTAssertTrue(app.buttons["chart.pie"].waitForExistence(timeout: 5))
        // Leave the remembered choice as it was.
        (wasPie ? app.buttons["chart.pie"] : app.buttons["chart.bar"]).click()
        back()
    }

    @MainActor func testChangeAccent() {
        app.buttons["settings"].click()
        XCTAssertTrue(app.staticTexts["settings.title"].waitForExistence(timeout: 5))
        let presets = ["Cyan", "Safelight", "Crimson", "Garnet", "Marigold", "Aster"].map { app.buttons["accent.\($0)"] }.filter(\.exists)
        XCTAssertGreaterThan(presets.count, 1)
        let original = presets.first(where: \.isSelected)
        let other = presets.first { !$0.isSelected }!
        other.click()
        XCTAssertTrue(other.isSelected)
        if let original { original.click(); XCTAssertTrue(original.isSelected) }
        back()
    }
}

/// Tests that change data run on a throwaway store and settings (`-isolated`),
/// so they never touch what the app has scanned on this Mac.
final class AlbumAsterIsolatedUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        #if !DEBUG
        // `-isolated` only exists in Debug builds: anywhere else these tests would
        // change what the app keeps on this Mac.
        throw XCTSkip("Isolated tests need the Debug configuration")
        #else
        app = await Self.isolatedApp()
        await app.launch()
        #endif
    }

    @MainActor private static func isolatedApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = Self.cleanLaunch + ["-isolated"]
        return app
    }

    override func tearDown() async throws {
        await app?.terminate()
    }

    @MainActor private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }

    /// M6-03: an empty Mac shows the first run, with the sample on offer.
    @MainActor func testEmptyFirstRun() {
        XCTAssertTrue(element("tile.lightroom").waitForExistence(timeout: 5))
        XCTAssertTrue(element("tile.lightroom").button("Choose library").exists)
        XCTAssertTrue(element("tile.applePhotos").button("Allow access").exists || element("tile.applePhotos").button("Settings").exists)
        XCTAssertTrue(element("tile.addFolder").exists)
        XCTAssertTrue(element("tile.trySample").exists)
        XCTAssertFalse(element("tile.all").exists)
    }

    /// M40-03: a damaged store says so instead of crashing, and Start again opens an empty first run.
    @MainActor func testADamagedStoreSaysSoAndStartsAgain() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-damagedStore"]
        app.launch()
        XCTAssertTrue(element("storeProblem.title").waitForExistence(timeout: 5))
        app.button("Start again").click()
        XCTAssertTrue(element("tile.trySample").waitForExistence(timeout: 5))
    }

    /// M19-01: Rescan on a scanned Lightroom tile runs a scan and ends with Rescan and
    /// Open again. On an isolated store with the core's synthetic fixture
    /// (`-addFixtureLightroom`), never a real library; `-slowLightroom` makes each scan of
    /// its 13 photos take about four seconds, so the rescan can be seen running.
    /// M23-02: left alone on the grid, the rescan opens the statistics when it ends.
    @MainActor func testRescanLightroom() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-addFixtureLightroom", "-slowLightroom"]
        app.launch()
        let tile = rescannableLightroomTile()
        tile.button("Rescan").click()
        // While scanning the tile offers Cancel (and Open: a scan can be opened while it runs).
        XCTAssertTrue(tile.button("Cancel").waitForExistence(timeout: 5), "rescan did not start")
        // M23-02: nothing else was opened, so its statistics open by themselves when it ends.
        XCTAssertTrue(app.staticTexts["statistics.source"].waitForExistence(timeout: 30), "the statistics did not open after the rescan")
        XCTAssertTrue(app.staticTexts["statistics.photoCount"].waitForExistence(timeout: 5))
        app.buttons["back"].click()
        XCTAssertTrue(tile.button("Rescan").waitForExistence(timeout: 5))
        XCTAssertTrue(tile.button("Open").exists)
    }

    /// M23-02: a statistics screen opened while a tile's rescan runs (here the sample's,
    /// opened and left) keeps that rescan from opening its statistics, even though the
    /// grid is showing again when it ends.
    @MainActor func testRescanDoesNotOpenAfterAnotherStatisticsScreen() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-addFixtureLightroom", "-slowLightroom", "-addSample"]
        app.launch()
        let tile = rescannableLightroomTile()
        let sample = element("tile.sample")
        XCTAssertTrue(sample.button("Open").waitForExistence(timeout: 20), "the sample is not added")
        tile.button("Rescan").click()
        XCTAssertTrue(tile.button("Cancel").waitForExistence(timeout: 5), "rescan did not start")
        sample.button("Open").click()
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].waitForExistence(timeout: 10), "the sample's statistics did not open")
        app.buttons["back"].click()
        // The rescan ends: Rescan is back on the tile, and the grid stays.
        XCTAssertTrue(tile.button("Rescan").waitForExistence(timeout: 30), "rescan did not finish")
        XCTAssertFalse(app.staticTexts["statistics.source"].waitForExistence(timeout: 4), "the statistics opened after the rescan")
        XCTAssertTrue(app.buttons["settings"].exists)
    }

    /// The fixture's Lightroom tile, scanned, on the grid. Its first scan may open its
    /// statistics by itself (M11-01): back to the grid then.
    @MainActor private func rescannableLightroomTile() -> XCUIElement {
        let tile = element("tile.lightroom")
        let rescan = tile.button("Rescan")
        let back = app.buttons["back"]
        let deadline = Date.now.addingTimeInterval(30)
        while Date.now < deadline, !rescan.exists {
            if back.exists { back.click() }
            _ = rescan.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(rescan.exists, "the fixture's Lightroom tile is not scanned")
        return tile
    }

    /// M19-05: on the sample, Split by Lens on Cameras shows the legend and split bars;
    /// None brings the 1.1.0 chart back. On Brands with the pie, a split draws bars and
    /// None the pie again. Focal lengths has no Split by.
    @MainActor func testSplitByOnTheSample() {
        element("tile.trySample").click()
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].waitForExistence(timeout: 20), "the sample's statistics did not open")
        func labelled(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
        }
        // M20-00: SwiftUI text is in the label or the value, wherever macOS puts it.
        func shows(_ text: String) -> Bool {
            labelled(text).waitForExistence(timeout: 5)
                || app.staticTexts.matching(NSPredicate(format: "value CONTAINS[c] %@", text)).firstMatch.waitForExistence(timeout: 1)
        }
        func pick(_ option: String) {
            element("statistics.split").click()
            let item = app.descendants(matching: .any)["split.\(option)"]
            XCTAssertTrue(item.waitForExistence(timeout: 5), "the Split by list offers \(option)")
            item.click()
        }
        app.buttons["statistic.cameras"].click()
        XCTAssertTrue(element("statistics.split").waitForExistence(timeout: 5))
        XCTAssertFalse(element("statistics.legend").exists)
        pick("lensName")
        XCTAssertTrue(element("statistics.legend").waitForExistence(timeout: 5), "no legend with a split")
        // M20-00b: Cameras by Lens takes each bar's own, so the legend names ranks, then the leftovers.
        XCTAssertTrue(shows("Most used") && shows("Unknown lens"), "the legend names ranks and its leftovers")
        XCTAssertTrue(labelled("split by lens").waitForExistence(timeout: 5), "the bars are not split")
        XCTAssertFalse(app.buttons["chart.pie"].isEnabled, "Pie is enabled with a split")
        pick("none")
        XCTAssertTrue(element("statistics.legend").waitForNonExistence(timeout: 5), "the legend stays with None")
        XCTAssertFalse(labelled(", split by lens").exists, "the bars stay split with None")
        XCTAssertTrue(labelled("Bar chart of photos by camera").exists)

        app.buttons["statistic.brands"].click()
        let pie = app.buttons["chart.pie"], bar = app.buttons["chart.bar"]
        XCTAssertTrue(pie.waitForExistence(timeout: 5))
        if !pie.isSelected { pie.click() }
        XCTAssertTrue(labelled("Donut chart").waitForExistence(timeout: 5))
        pick("country")
        XCTAssertTrue(labelled("split by country").waitForExistence(timeout: 5), "a split on the pie does not draw bars")
        XCTAssertTrue(bar.isSelected)
        pick("none")
        XCTAssertTrue(labelled("Donut chart").waitForExistence(timeout: 5), "None does not bring the pie back")
        XCTAssertTrue(pie.isSelected)

        showStatistic("focalLengths", in: app)
        XCTAssertTrue(element("statistics.split").waitForNonExistence(timeout: 5), "Focal lengths has Split by")
        app.buttons["back"].click()
    }

    /// M20-07: a text anywhere in the window, in a label or a value, within `timeout`.
    @MainActor private func textShown(_ text: String, timeout: TimeInterval = 5) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch.waitForExistence(timeout: timeout)
            || app.staticTexts.matching(NSPredicate(format: "value CONTAINS[c] %@", text)).firstMatch.waitForExistence(timeout: 1)
    }

    /// M20-07: picks a split in the Split by list.
    @MainActor private func pickSplit(_ option: String) {
        element("statistics.split").click()
        let item = app.descendants(matching: .any)["split.\(option)"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the Split by list offers \(option)")
        item.click()
        // M22-00: the list's items lie over the chart, so the click leaves the pointer on the
        // first bar, and a hovered segment puts its numbers in place of its row's "mostly" line.
        // Move it off the chart, onto the back button, without clicking.
        app.buttons["back"].hover()
    }

    /// M20-07: opens the sample's statistics on a statistic.
    @MainActor private func openSample(_ statistic: String) {
        element("tile.trySample").click()
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].waitForExistence(timeout: 20), "the sample's statistics did not open")
        showStatistic(statistic, in: app)
        XCTAssertTrue(element("statistics.split").waitForExistence(timeout: 5))
    }

    /// M20-01: with a split on, each row's second line is its "mostly" line; None takes it
    /// away and the brand and device class line is back. (The strip is decoration, hidden
    /// from accessibility, so this test cannot see it; the core test of list segments and the
    /// renders cover it.)
    @MainActor func testMostlyLineComesAndGoesWithTheSplit() {
        openSample("cameras")
        XCTAssertFalse(textShown("Mostly ", timeout: 1), "a mostly line with no split")
        XCTAssertTrue(textShown("Fujifilm · mirrorless"), "the brand and device class line with no split")
        pickSplit("country")
        XCTAssertTrue(textShown("Mostly Portugal"), "no mostly line with a split")
        XCTAssertFalse(textShown("Fujifilm · mirrorless", timeout: 1), "the brand line stays with a split")
        // M21-00a: a phone lens on its own camera's row drops the camera's name.
        pickSplit("lensName")
        XCTAssertTrue(textShown("Mostly Main"), "the iPhone 13's mostly line names its camera")
        pickSplit("none")
        XCTAssertTrue(textShown("Fujifilm · mirrorless"), "None does not bring the brand line back")
        XCTAssertFalse(textShown("Mostly ", timeout: 1), "the mostly line stays with None")
        app.buttons["back"].click()
    }

    /// M20-03: View › Split By changes the chart. XCUI does not expose a menu item's tick
    /// (neither selected nor a value), so the tick is checked in the app by
    /// scripts/check-clicks-and-keys.sh, which reads the menu item's state.
    @MainActor func testSplitBySubmenu() {
        openSample("cameras")
        func choose(_ title: String) {
            app.menuBars.menuBarItems["View"].click()
            let submenu = app.menuBars.menuItems["Split By"]
            XCTAssertTrue(submenu.waitForExistence(timeout: 5), "no Split By in the View menu")
            submenu.hover()
            let item = submenu.menuItems[title]
            XCTAssertTrue(item.waitForExistence(timeout: 5), "Split By has no \(title)")
            item.click()
        }
        choose("Lens")
        XCTAssertTrue(element("statistics.legend").waitForExistence(timeout: 5), "View › Split By › Lens does not split the chart")
        XCTAssertTrue(textShown("split by lens"))
        choose("None")
        XCTAssertTrue(element("statistics.legend").waitForNonExistence(timeout: 5), "View › Split By › None leaves the split")
    }

    /// M20-04: a split is remembered for its statistic across a relaunch; another statistic
    /// stays plain; Reset forgets it.
    @MainActor func testSplitSurvivesRelaunchAndResetClearsIt() {
        openSample("cameras")
        pickSplit("lensName")
        XCTAssertTrue(element("statistics.legend").waitForExistence(timeout: 5))
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-keepIsolated"]
        app.launch()
        let open = element("tile.sample").button("Open")
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the sample is not kept")
        open.click()
        app.buttons["statistic.cameras"].click()
        XCTAssertTrue(element("statistics.legend").waitForExistence(timeout: 10), "the split was not kept across a relaunch")
        XCTAssertTrue(textShown("split by lens"))
        app.buttons["statistic.countries"].click()
        XCTAssertTrue(element("statistics.legend").waitForNonExistence(timeout: 5), "another statistic took the split")
        app.buttons["back"].click()
        app.buttons["settings"].click()
        XCTAssertTrue(app.staticTexts["settings.title"].waitForExistence(timeout: 5))
        app.buttons["reset"].click()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Reset'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no confirmation")
        confirm.click()
        XCTAssertTrue(element("tile.trySample").waitForExistence(timeout: 10), "not back on the first run")
        openSample("cameras")
        XCTAssertTrue(element("statistics.legend").waitForNonExistence(timeout: 5), "Reset did not forget the split")
        app.buttons["back"].click()
    }

    /// M23-06: Over time on Cameras draws the grid and its legend; Bars brings the 1.2.0
    /// chart back; Over time is kept across a relaunch; with a split on, Over time (and Pie)
    /// is disabled and the chart is bars, and None brings Over time back.
    @MainActor func testOverTimeOnCameras() {
        openSample("cameras")
        let overTime = app.buttons["chart.overTime"], bar = app.buttons["chart.bar"]
        XCTAssertTrue(overTime.waitForExistence(timeout: 5), "no Over time in the switch")
        overTime.click()
        offTheChart()
        XCTAssertTrue(element("statistics.overTime").waitForExistence(timeout: 5), "Over time draws no grid")
        XCTAssertTrue(element("statistics.overTimeLegend").exists, "Over time has no legend")
        XCTAssertTrue(textShown("Most: "), "the legend does not name the largest cell")
        XCTAssertTrue(overTime.isSelected)
        // Bars: the 1.2.0 chart, and no grid.
        bar.click()
        offTheChart()
        XCTAssertTrue(element("statistics.overTime").waitForNonExistence(timeout: 5), "the grid stays with Bars")
        XCTAssertTrue(bar.isSelected)
        XCTAssertFalse(element("statistics.overTimeLegend").exists)
        // Over time is remembered across a relaunch.
        overTime.click()
        offTheChart()
        XCTAssertTrue(element("statistics.overTime").waitForExistence(timeout: 5))
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-keepIsolated"]
        app.launch()
        let open = element("tile.sample").button("Open")
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the sample is not kept")
        open.click()
        app.buttons["statistic.cameras"].click()
        XCTAssertTrue(element("statistics.overTime").waitForExistence(timeout: 10), "Over time was not kept across a relaunch")
        XCTAssertTrue(app.buttons["chart.overTime"].isSelected)
        // A split: bars, with Pie and Over time disabled; None brings Over time back.
        pickSplit("lensName")
        XCTAssertTrue(element("statistics.legend").waitForExistence(timeout: 5), "no split")
        XCTAssertTrue(element("statistics.overTime").waitForNonExistence(timeout: 5), "the grid stays with a split")
        XCTAssertFalse(app.buttons["chart.overTime"].isEnabled, "Over time is enabled with a split")
        XCTAssertFalse(app.buttons["chart.pie"].isEnabled, "Pie is enabled with a split")
        XCTAssertTrue(app.buttons["chart.bar"].isSelected, "the chart is not bars with a split")
        pickSplit("none")
        XCTAssertTrue(element("statistics.overTime").waitForExistence(timeout: 5), "None does not bring Over time back")
        XCTAssertTrue(app.buttons["chart.overTime"].isEnabled)
        XCTAssertTrue(app.buttons["chart.overTime"].isSelected)
        app.buttons["back"].click()
    }

    /// M24-05: with Over time on Cameras each list row shows its span line; hovering a cell gives
    /// its row that cell's numbers and leaving puts the span back; Command-E (View › Next Chart
    /// Kind) steps Pie, Bars, Over time and round again; Years shows no switch; the share sheet
    /// opens on an Over time chart.
    @MainActor func testOverTimeListHoverAndKeys() {
        openSample("cameras")
        XCTAssertTrue(app.buttons["chart.overTime"].waitForExistence(timeout: 5), "no Over time in the switch")
        // Command-E: the next kind, round again. (This Mac's keyboard layout has no "e": the menu.)
        let kinds = ["chart.pie", "chart.bar", "chart.overTime"]
        let first = kinds.firstIndex { app.buttons[$0].isSelected } ?? 0
        for step in 1...3 {
            let next = kinds[(first + step) % kinds.count]
            chooseInViewMenu("Next Chart Kind")
            XCTAssertTrue(waitFor { self.app.buttons[next].isSelected }, "Command-E did not step to \(next) (step \(step))")
        }
        if !app.buttons["chart.overTime"].isSelected {
            app.buttons["chart.overTime"].click()
        }
        offTheChart()
        XCTAssertTrue(element("statistics.overTime").waitForExistence(timeout: 5), "Over time draws no grid")
        // Every row's second line is its span: the sample's four cameras.
        let spans = app.descendants(matching: .any).matching(identifier: "statistics.span")
        XCTAssertTrue(waitFor { spans.count == 4 }, "not every row has its span line (\(spans.count))")
        XCTAssertTrue(textShown("2019 – 2025 · most in 2022"), "X-T3's span line")
        XCTAssertTrue(textShown("2021 – 2025 · most in 2024"), "iPhone 13's span line")
        XCTAssertFalse(textShown("Fujifilm · mirrorless", timeout: 1), "the brand line stays with Over time")
        // Hover X-T3's cell in 2022 (its row is the second, 2022 the seventh column from 2016).
        let cell = element("overTime.cell.1.6")
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "the grid's cells are not elements")
        XCTAssertEqual(cell.label, "2022, 120 photos")
        cell.hover()
        XCTAssertTrue(textShown("2022 · 120 · 18%"), "hovering a cell did not give its row the cell's numbers")
        XCTAssertFalse(textShown("2019 – 2025 · most in 2022", timeout: 1), "the span line stays while its cell is hovered")
        offTheChart()
        XCTAssertTrue(textShown("2019 – 2025 · most in 2022"), "leaving the grid did not put the span line back")
        XCTAssertFalse(textShown("2022 · 120 · 18%", timeout: 1))
        // The share sheet opens on an Over time chart.
        app.buttons["statistics.shareImage"].click()
        XCTAssertTrue(app.buttons["share.copy"].waitForExistence(timeout: 10), "the share sheet did not open on Over time")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["share.copy"].waitForNonExistence(timeout: 5))
        // Years has one kind: no switch.
        app.buttons["statistic.years"].click()
        XCTAssertTrue(app.buttons["statistics.shareImage"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chart.bar"].exists, "Years shows a switch")
        XCTAssertFalse(app.buttons["chart.pie"].exists || app.buttons["chart.overTime"].exists)
        app.buttons["back"].click()
    }

    // MARK: saved views and the split by Focal range (M25-05)

    /// The Saved control's VoiceOver label: "Saved views, 3", or "Saved views, none".
    @MainActor private func savedLabel() -> String { element("statistics.saved").label }

    /// Opens the Saved list and waits for "Save this view…".
    @MainActor private func openSavedList() {
        element("statistics.saved").click()
        XCTAssertTrue(element("saved.save").waitForExistence(timeout: 5), "the Saved list did not open")
    }

    /// Opens the Saved list, then the sheet with "Save this view…", and saves under the suggested name.
    @MainActor private func saveThisView(expecting button: String = "Save") {
        openSavedList()
        element("saved.save").click()
        XCTAssertTrue(element("saveView.name").waitForExistence(timeout: 5), "the Save view sheet did not open")
        let save = element("saveView.save")
        XCTAssertTrue(waitFor(timeout: 3) { save.label.caseInsensitiveCompare(button) == .orderedSame }, "the button reads \(save.label), not \(button)")
        save.click()
        XCTAssertTrue(element("saveView.name").waitForNonExistence(timeout: 5), "the sheet did not close")
        offTheChart()
    }

    /// Drags the band's start handle a third of the way in: a range of its own.
    @MainActor private func setARange() -> String {
        let lower = element("range.lower"), upper = element("range.upper")
        XCTAssertTrue(lower.waitForExistence(timeout: 5) && upper.exists)
        let start = lower.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: (upper.frame.midX - lower.frame.midX) / 3, dy: 0)))
        XCTAssertTrue(app.buttons["range.reset"].waitForExistence(timeout: 5), "no range after dragging")
        sleep(1)
        offTheChart()
        return Self.text(app.staticTexts["range.label"])
    }

    /// M25-05: a view saved from Cameras split by Lens with a range opens again after the
    /// statistic, the split and the range have changed: the screen is back and its row is
    /// ticked ("current view"). Changing the split takes the tick away.
    @MainActor func testSavedViewOpensAndTicks() {
        openSample("cameras")
        pickSplit("lensName")
        let range = setARange()
        XCTAssertFalse(range.localizedCaseInsensitiveContains("All time"))
        XCTAssertEqual(savedLabel(), "Saved views, none")
        saveThisView()
        XCTAssertTrue(waitFor { self.savedLabel() == "Saved views, 1" }, "the count reads \(savedLabel())")
        // Change the split, the range and the statistic.
        pickSplit("country")
        app.buttons["range.reset"].click()
        XCTAssertTrue(waitFor { Self.text(self.app.staticTexts["range.label"]).localizedCaseInsensitiveContains("All time") })
        app.buttons["statistic.brands"].click()
        offTheChart()
        XCTAssertTrue(waitFor { self.app.buttons["statistic.brands"].isSelected })
        // Open the view.
        openSavedList()
        let row = element("saved.view.0")
        XCTAssertTrue(row.exists, "the view is not listed")
        XCTAssertNotEqual(row.value as? String, "current view", "the row is ticked on another screen")
        row.click()
        offTheChart()
        XCTAssertTrue(waitFor { self.app.buttons["statistic.cameras"].isSelected }, "the view did not open Cameras")
        XCTAssertTrue(textShown("split by lens"), "the view did not bring the split back")
        XCTAssertTrue(waitFor { Self.text(self.app.staticTexts["range.label"]) == range },
                      "the range reads \(Self.text(app.staticTexts["range.label"])), not \(range)")
        openSavedList()
        XCTAssertEqual(element("saved.view.0").value as? String, "current view", "the row is not ticked")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("saved.save").waitForNonExistence(timeout: 5), "Escape did not close the list")
        XCTAssertTrue(app.buttons["back"].exists, "Escape went back instead of closing the list")
        // Another split: no tick.
        pickSplit("country")
        openSavedList()
        XCTAssertNotEqual(element("saved.view.0").value as? String, "current view", "the tick stays after the split changed")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("saved.save").waitForNonExistence(timeout: 5))
        app.buttons["back"].click()
    }

    /// M25-05: a saved view is kept across a relaunch; removing it empties the list.
    @MainActor func testSavedViewSurvivesRelaunchAndIsRemoved() {
        openSample("cameras")
        saveThisView()
        XCTAssertTrue(waitFor { self.savedLabel() == "Saved views, 1" })
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-keepIsolated"]
        app.launch()
        let open = element("tile.sample").button("Open")
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the sample is not kept")
        open.click()
        XCTAssertTrue(element("statistics.saved").waitForExistence(timeout: 10))
        XCTAssertEqual(savedLabel(), "Saved views, 1", "the view was not kept across a relaunch")
        openSavedList()
        let row = element("saved.view.0")
        XCTAssertTrue(row.exists && row.label == "Cameras", "the row reads \(row.label)")
        // The remove control shows on hover; it is always there for VoiceOver.
        let remove = element("saved.remove.0")
        XCTAssertEqual(remove.label, "Remove Cameras")
        row.hover()
        remove.click()
        XCTAssertTrue(element("saved.empty").waitForExistence(timeout: 5), "the list is not empty after removing the view")
        XCTAssertFalse(element("saved.view.0").exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitFor { self.savedLabel() == "Saved views, none" }, "the count reads \(savedLabel())")
        app.buttons["back"].click()
    }

    /// M25-05: saving again under the same name reads "Replace" and the count stays at one.
    @MainActor func testSavingUnderTheSameNameReplaces() {
        openSample("cameras")
        saveThisView()
        XCTAssertTrue(waitFor { self.savedLabel() == "Saved views, 1" })
        saveThisView(expecting: "Replace")
        XCTAssertTrue(waitFor { self.savedLabel() == "Saved views, 1" }, "the count reads \(savedLabel()) after Replace")
        app.buttons["back"].click()
    }

    /// M25-05: View › Save View… opens the sheet; Escape closes it and saves nothing.
    @MainActor func testSaveViewFromTheViewMenuAndEscape() {
        openSample("cameras")
        chooseInViewMenu("Save View…")
        let field = element("saveView.name")
        XCTAssertTrue(field.waitForExistence(timeout: 5), "View › Save View… did not open the sheet")
        XCTAssertEqual(field.value as? String, "Cameras", "the field does not hold the suggested name")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Escape did not close the sheet")
        XCTAssertTrue(app.buttons["back"].exists, "Escape went back as well")
        XCTAssertEqual(savedLabel(), "Saved views, none", "Escape saved a view")
        app.buttons["back"].click()
    }

    /// M25-05: Cameras by Focal range: the legend lists the ranges in focal order, and the
    /// mostly line names a range.
    @MainActor func testSplitCamerasByFocalRange() {
        openSample("cameras")
        pickSplit("focalRange")
        let legend = element("statistics.legend")
        XCTAssertTrue(legend.waitForExistence(timeout: 5), "no legend")
        // Each range the legend names, found by its exact name, in reading order (line, then left to right).
        let order = ["Under 18 mm", "18–23 mm", "24–34 mm", "35–49 mm", "50–69 mm", "70–104 mm", "105–199 mm", "200–399 mm", "400 mm and over"]
        var found: [(name: String, frame: CGRect)] = []
        for range in order {
            // The legend's names are static texts, read as their values.
            let item = legend.staticTexts.matching(NSPredicate(format: "value ==[c] %@", range)).firstMatch
            if item.exists { found.append((range, item.frame)) }
        }
        let read = found.sorted { abs($0.frame.minY - $1.frame.minY) > 4 ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }.map(\.name)
        XCTAssertGreaterThanOrEqual(found.count, 3, "the legend lists \(found.map(\.name)): \(legend.debugDescription)")
        XCTAssertEqual(read, found.map(\.name), "the ranges are not in focal order")
        XCTAssertTrue(textShown("Mostly 24–34 mm"), "no mostly line names a range")
        app.buttons["back"].click()
    }

    /// M26-00a: the chart panel's controls never wrap or shrink. On Cameras split by Focal
    /// range (the longest split name) with a list row hovered, the switch's three choices and
    /// the other two controls are as wide at the minimum window as at a wide one, and each
    /// title is one line.
    @MainActor func testSwitchTitlesStayOnOneLineAtTheMinimumWindow() {
        openSample("cameras")
        pickSplit("focalRange")
        let window = app.windows.matching(NSPredicate(format: "title == 'Album Aster'")).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let before = window.frame
        func dragCorner(_ dx: CGFloat, _ dy: CGFloat) {
            let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
            corner.press(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: dx, dy: dy)))
        }
        let ids = ["statistics.split", "statistics.shareImage", "chart.pie", "chart.bar", "chart.overTime"]
        func hoverARowAndMeasure() -> [CGFloat] {
            // With a split on, each list row is one element named by its "mostly" line.
            let row = app.descendants(matching: .any).matching(identifier: "statistics.mostly").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "no list row")
            row.hover()
            _ = element("statistics.readoutCount").waitForExistence(timeout: 2)
            return ids.map { element($0).frame.width }
        }
        // Wider first, as far as the screen allows, then as small as the window goes.
        dragCorner(400, 0)
        let wide = hoverARowAndMeasure()
        XCTAssertTrue(element("statistics.readoutCount").exists, "at a wide window the hovered row's numbers are not drawn")
        dragCorner(-1400, -600)
        let small = window.frame
        defer { dragCorner(before.width - small.width, before.height - small.height) }
        XCTAssertEqual(small.width, 1240, accuracy: 2, "window did not shrink to its minimum width")
        let narrow = hoverARowAndMeasure()
        for (index, id) in ids.enumerated() {
            XCTAssertEqual(narrow[index], wide[index], accuracy: 1, "\(id) is \(narrow[index]) wide at the minimum window, \(wide[index]) at a wide one")
        }
        // Each title on one line: no taller than a line of its 12-point type.
        for id in ["chart.pie", "chart.bar", "chart.overTime"] {
            let button = app.buttons[id]
            XCTAssertLessThanOrEqual(button.frame.height, 46, "\(id) has grown taller")
            let title = button.staticTexts.firstMatch
            if title.exists { XCTAssertLessThan(title.frame.height, 24, "\(id)'s title takes more than one line") }
        }
        // M28-04: the strip's names and SAVED on one line at the minimum window, in order,
        // none wrapped, and SAVED inside the window. M32-02: seven names.
        let places = stripTabs
        let line = app.buttons["statistic.brands"].frame.midY
        var right = window.frame.minX
        for id in places {
            let place = app.buttons["statistic.\(id)"]
            XCTAssertTrue(place.exists, "no \(id) on the strip")
            XCTAssertEqual(place.frame.midY, line, accuracy: 1, "\(id) is not on the strip's line")
            XCTAssertGreaterThan(place.frame.minX, right, "\(id) overlaps the name before it")
            XCTAssertLessThanOrEqual(place.frame.height, 46, "\(id) has grown taller")
            for text in place.staticTexts.allElementsBoundByIndex { XCTAssertLessThan(text.frame.height, 34, "\(id)'s title takes more than one line") }
            right = place.frame.maxX
        }
        let saved = element("statistics.saved")
        XCTAssertGreaterThan(saved.frame.minX, right, "SAVED overlaps the last name")
        XCTAssertLessThanOrEqual(saved.frame.maxX, window.frame.maxX, "SAVED runs past the window")
        offTheChart()
        app.buttons["back"].click()
    }

    /// M23-06: after a click on the chart switch, the pointer leaves the chart (as `pickSplit`
    /// does), so no hover changes what the next check reads.
    @MainActor private func offTheChart() { app.buttons["back"].hover() }

    /// M20-05: a folder of invented photos has no places: split by Country, the note says
    /// so and Remove split takes the split away.
    @MainActor func testNothingToSplitNote() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-addInventedFolder"]
        app.launch()
        // M11-01: the folder's first scan opens its statistics by itself.
        XCTAssertTrue(app.buttons["back"].waitForExistence(timeout: 30), "the folder's statistics did not open")
        app.buttons["statistic.cameras"].click()
        XCTAssertTrue(element("statistics.split").waitForExistence(timeout: 5))
        pickSplit("country")
        XCTAssertTrue(element("statistics.nothingToSplit").waitForExistence(timeout: 5) || textShown("None of these photos has a country"),
                      "no note when nothing has a country")
        let remove = element("statistics.removeSplit")
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "no Remove split")
        remove.click()
        XCTAssertTrue(element("statistics.legend").waitForNonExistence(timeout: 5), "Remove split leaves the split")
        XCTAssertFalse(remove.exists)
    }

    /// M6-01, M6-02: the sample opens, is labelled, and every statistic shows.
    /// M11-01: its first scan opens the statistics by itself.
    @MainActor func testSampleShowsEightLabelledStatistics() {
        element("tile.trySample").click()
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].waitForExistence(timeout: 20), "the sample's statistics did not open by themselves")
        XCTAssertFalse(element("tile.trySample").exists, "Try the sample still offered")
        for statistic in allStatistics {
            showStatistic(statistic, in: app)
            XCTAssertTrue(app.staticTexts["statistics.headline"].waitForExistence(timeout: 10), statistic)
            XCTAssertTrue(app.staticTexts["statistics.sampleNote"].exists, statistic)
        }
        app.buttons["back"].click()
    }

    /// M10-01: a first scan can be opened while it runs; the statistics show
    /// its progress, fill in as it goes, read "so far", and settle when it ends.
    /// `-slowSample` makes the sample take about eight seconds.
    @MainActor func testFirstScanFillsInLive() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-slowSample"]
        app.launch()
        element("tile.trySample").click()
        let open = element("tile.sample").button("Open")
        XCTAssertTrue(open.waitForExistence(timeout: 20), "the scanning sample never offered Open")
        XCTAssertTrue(element("tile.sample").button("Cancel").exists, "Open came only after the scan ended")
        open.click()
        let status = app.staticTexts["statistics.scanStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5), "no scan progress on the statistics screen")
        XCTAssertTrue(app.buttons["statistics.stopScan"].exists)
        let count = app.staticTexts["statistics.photoCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertTrue(Self.text(count).localizedCaseInsensitiveContains("so far"), Self.text(count))
        let early = Self.number(Self.text(count))
        let grew = expectation(for: NSPredicate { _, _ in Self.number(Self.text(count)) > early }, evaluatedWith: nil)
        wait(for: [grew], timeout: 20)
        XCTAssertTrue(status.waitForNonExistence(timeout: 30), "the progress stayed after the scan")
        let settled = expectation(for: NSPredicate { _, _ in !Self.text(count).localizedCaseInsensitiveContains("so far") }, evaluatedWith: nil)
        wait(for: [settled], timeout: 10)
        XCTAssertGreaterThan(Self.number(Self.text(count)), early)
        app.buttons["back"].click()
    }

    /// M10-01: Cancel on the statistics screen stops a first scan; what it
    /// read is removed again, and the window goes back to the sources.
    @MainActor func testCancelFirstScanFromStatistics() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-slowSample"]
        app.launch()
        element("tile.trySample").click()
        let open = element("tile.sample").button("Open")
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.click()
        let stop = app.buttons["statistics.stopScan"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.click()
        XCTAssertTrue(element("tile.trySample").waitForExistence(timeout: 10), "not back on the first run")
        XCTAssertFalse(element("tile.sample").exists)
    }

    private static func number(_ label: String) -> Int { Int(label.filter(\.isNumber)) ?? 0 }

    /// A text's words, wherever macOS puts them (label or value).
    @MainActor private static func text(_ element: XCUIElement) -> String {
        element.label.isEmpty ? (element.value as? String ?? "") : element.label
    }

    /// M11-01: a first scan opens its statistics only from the sources grid.
    /// Here Settings is showing when the slow sample ends, so nothing opens;
    /// back on the grid the tile offers Open as usual. A later Open and Back
    /// opens nothing either: only the first scan's end does.
    @MainActor func testFirstScanOpensNothingWhileSettingsShow() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-slowSample"]
        app.launch()
        element("tile.trySample").click()
        XCTAssertTrue(element("tile.sample").button("Cancel").waitForExistence(timeout: 10))
        app.buttons["settings"].click()
        XCTAssertTrue(app.staticTexts["settings.title"].waitForExistence(timeout: 5))
        // The slow sample takes about eight seconds; wait well past its end.
        Thread.sleep(forTimeInterval: 15)
        XCTAssertTrue(app.staticTexts["settings.title"].exists, "statistics opened over Settings")
        XCTAssertFalse(app.staticTexts["statistics.source"].exists)
        app.buttons["back"].click()
        let open = element("tile.sample").button("Open")
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertFalse(element("tile.sample").button("Cancel").exists, "the sample was still scanning")
        open.click()
        XCTAssertTrue(app.staticTexts["statistics.source"].waitForExistence(timeout: 10))
        app.buttons["back"].click()
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(app.staticTexts["statistics.source"].exists, "statistics opened again")
    }

    /// M14-06: a date range on the sample library. Dragging a handle narrows the
    /// count; arrow keys move a focused handle; the range is kept across a
    /// relaunch; Reset returns to all time.
    @MainActor func testDateRangeOnSampleIsKeptAndResets() {
        element("tile.trySample").click()
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].waitForExistence(timeout: 20), "the sample's statistics did not open")
        let label = app.staticTexts["range.label"]
        XCTAssertTrue(label.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor { Self.text(label).localizedCaseInsensitiveContains("All time · 1,950 photos") }, "all time reads \(Self.text(label))")
        XCTAssertFalse(app.buttons["range.reset"].exists)

        // Drag the start handle half way towards the end handle.
        let lower = element("range.lower"), upper = element("range.upper")
        XCTAssertTrue(lower.waitForExistence(timeout: 5) && upper.exists)
        let span = upper.frame.midX - lower.frame.midX
        let start = lower.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: span / 2, dy: 0)))
        XCTAssertTrue(app.buttons["range.reset"].waitForExistence(timeout: 5), "no range after dragging")
        XCTAssertTrue(waitFor { !Self.text(label).localizedCaseInsensitiveContains("All time") }, "label still reads \(Self.text(label))")
        let dragged = Self.count(in: Self.text(label))
        XCTAssertTrue(dragged > 0 && dragged < 1_950, "count after dragging: \(Self.text(label))")

        // The handle has the focus now: Shift-Right moves it on a year, and the count drops again.
        lower.typeKey(.rightArrow, modifierFlags: .shift)
        XCTAssertTrue(waitFor { Self.count(in: Self.text(label)) < dragged }, "Shift-Right did not move the handle: \(Self.text(label))")
        // Let the last step settle and be remembered.
        sleep(1)
        let kept = Self.text(label)

        // Relaunch on the same throwaway store and settings.
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-keepIsolated"]
        app.launch()
        let open = element("tile.sample").button("Open")
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.click()
        let relaunched = app.staticTexts["range.label"]
        XCTAssertTrue(relaunched.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor { Self.text(relaunched) == kept }, "after a relaunch: \(Self.text(relaunched)), before: \(kept)")

        // Reset: back to all time.
        app.buttons["range.reset"].click()
        XCTAssertTrue(waitFor { Self.text(relaunched).localizedCaseInsensitiveContains("All time · 1,950 photos") }, "after Reset: \(Self.text(relaunched))")
        XCTAssertFalse(app.buttons["range.reset"].exists)
    }

    /// The photo count in the band's label: "MAR 2019 – AUG 2021 · 339 photos" → 339.
    private static func count(in label: String) -> Int {
        guard let part = label.components(separatedBy: " · ").last?.split(separator: " ").first else { return -1 }
        return Int(part.replacingOccurrences(of: ",", with: "")) ?? -1
    }

    /// Polls `condition` for up to `timeout` seconds.
    @MainActor private func waitFor(timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    /// M15-07: with the sample and a folder of invented photos, the folder's
    /// tile shows a stack of photos and the sample keeps its icon. Turning
    /// "Photos on library tiles" off in Settings brings the icon back and leaves
    /// no saved photo on disk; turning it on again brings a stack back.
    /// The tile photos an isolated run has saved, counted on disk (M17-01): the
    /// isolated run keeps them in its temporary folder, inside the app's sandbox
    /// container, one folder per source of numbered JPEGs. The runner is signed by
    /// the same team, so it may read the container. The runner is sandboxed itself (its
    /// home is its own container) with read access to any absolute path, so the path
    /// starts at the account's real home.
    private static func savedTilePhotos() -> Int {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        let root = URL(filePath: home, directoryHint: .isDirectory)
            .appending(path: "Library/Containers/com.igalness.albumaster/Data/tmp/isolated-tile-photos", directoryHint: .isDirectory)
        let sources = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { Int64($0) != nil }
        return sources.reduce(0) { count, source in
            count + ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: source).path)) ?? [])
                .filter { $0.hasSuffix(".jpg") }.count
        }
    }

    /// How many sources have saved tile photos, so a tile with photos (M19-01).
    private static func sourcesWithSavedTilePhotos() -> Int {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        let root = URL(filePath: home, directoryHint: .isDirectory)
            .appending(path: "Library/Containers/com.igalness.albumaster/Data/tmp/isolated-tile-photos", directoryHint: .isDirectory)
        return ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { source in
            Int64(source) != nil && (((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: source).path)) ?? []).contains { $0.hasSuffix(".jpg") })
        }.count
    }

    /// A switch's value: XCUI gives 1 or 0 for a SwiftUI toggle on macOS, not "On".
    @MainActor private static func isOn(_ toggle: XCUIElement) -> Bool {
        (toggle.value as? Int) == 1 || (toggle.value as? Bool) == true || (toggle.value as? String) == "On" || (toggle.value as? String) == "1"
    }

    @MainActor func testFolderTileShowsPhotosAndTheSwitchRemovesThem() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-addSample", "-addInventedFolder"]
        app.launch()
        // M11-01: the sample's first scan opens its statistics by itself once the folder's
        // scan is done (M16-00: the first real run failed here); go back to the grid.
        if app.buttons["back"].waitForExistence(timeout: 20) { app.buttons["back"].click() }
        let folder = element("tile.folder.1")
        XCTAssertTrue(folder.waitForExistence(timeout: 10), "no folder tile")
        // M19-01: the stack is decoration and hidden from accessibility, so what the tiles
        // show is read where the stacks are drawn from: the saved photos, one folder per source.
        XCTAssertTrue(waitFor(timeout: 20) { Self.savedTilePhotos() >= 2 }, "the folder tile shows no photos: \(Self.savedTilePhotos())")
        XCTAssertFalse(folder.descendants(matching: .any)["tilePhotos"].exists, "the photo stack is an accessibility element")
        XCTAssertTrue(element("tile.sample").waitForExistence(timeout: 10))
        XCTAssertEqual(Self.sourcesWithSavedTilePhotos(), 1, "the sample shows photos")

        app.buttons["settings"].click()
        let toggle = element("tilePhotos.switch")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(Self.isOn(toggle), "the switch is not on: \(String(describing: toggle.value))")
        toggle.click()
        XCTAssertTrue(waitFor { !Self.isOn(toggle) }, "the switch did not turn off")
        app.buttons["back"].click()
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        XCTAssertTrue(waitFor { Self.savedTilePhotos() == 0 }, "photos still on the folder tile, saved on disk: \(Self.savedTilePhotos())")

        // And on again: a new set is picked.
        app.buttons["settings"].click()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.click()
        app.buttons["back"].click()
        XCTAssertTrue(waitFor(timeout: 20) { Self.savedTilePhotos() >= 2 }, "no photos after turning the switch on")
    }

    /// M17-02: a click anywhere on a scanned tile opens its statistics; a click on its
    /// own button does only that; arrows move a selection and Return opens it.
    @MainActor func testTileBodyOpensAndArrowsSelect() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-addSample", "-addInventedFolder"]
        app.launch()
        if app.buttons["back"].waitForExistence(timeout: 20) { app.buttons["back"].click() }
        let folder = element("tile.folder.1")
        XCTAssertTrue(folder.waitForExistence(timeout: 10), "no folder tile")
        XCTAssertTrue(folder.button("Open").waitForExistence(timeout: 20), "the folder is not scanned")
        // M11-01: the folder's first scan may also open its statistics by itself; back to the grid.
        if app.buttons["back"].waitForExistence(timeout: 3) { app.buttons["back"].click() }
        XCTAssertTrue(waitFor { !self.app.buttons["back"].exists && folder.exists })
        // The tile's body, right of the status line: no button there.
        folder.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.68)).click()
        XCTAssertTrue(app.buttons["back"].waitForExistence(timeout: 5), "a click on the tile's body did not open it")
        app.buttons["back"].click()
        XCTAssertTrue(waitFor { !self.app.buttons["back"].exists && folder.button("Rescan").exists }, "not back on the grid")
        // Its own Rescan button rescans. M23-02: when that rescan completes, its statistics open
        // by themselves (a folder of invented photos rescans in well under a second); back to the grid.
        folder.button("Rescan").click()
        XCTAssertTrue(app.buttons["back"].waitForExistence(timeout: 20), "the rescan's statistics did not open when it completed")
        app.buttons["back"].click()
        XCTAssertTrue(folder.button("Open").waitForExistence(timeout: 20))
        // Arrows: the first selects Lightroom, two more reach the folder; Return opens it.
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(waitFor { self.element("tile.lightroom").isSelected }, "the first arrow selected nothing")
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(waitFor { folder.isSelected }, "the folder is not selected")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["back"].waitForExistence(timeout: 5), "Return did not open the selected tile")
    }

    // MARK: M28

    /// The list rows below `row`: as many as show under it in the list column (a row's share
    /// holds a "%"). A value is matched on static texts only: some elements' values are not
    /// strings, and a CONTAINS on one throws inside the app and ends it. The "%" is an argument:
    /// quoted in the format, '%%' would stay two characters and match nothing.
    @MainActor private func rowsBelow(_ row: XCUIElement) -> Int {
        let below = row.frame.maxY, left = row.frame.minX
        let labelled = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "%")).allElementsBoundByIndex
        let texts = app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@", "%")).allElementsBoundByIndex
        return (labelled + texts).filter { $0.frame.minY >= below - 1 && abs($0.frame.minX - left) < 4 && $0.frame.height < 120 }.count
    }

    /// M28-05: Smaller items on Cameras opens into more rows and closes again; open or closed
    /// is as left after a relaunch. On the large invented library (the sample folds no list).
    @MainActor func testSmallerItemsOpenCloseAndKeptAcrossRelaunch() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-addLargeInventedFolder"]
        app.launch()
        func openCameras() {
            let open = element("tile.folder.1").button("Open")
            XCTAssertTrue(open.waitForExistence(timeout: 180), "the invented library is not in")
            open.click()
            XCTAssertTrue(app.buttons["statistic.cameras"].waitForExistence(timeout: 20))
            app.buttons["statistic.cameras"].click()
        }
        openCameras()
        let smaller = element("statistics.smallerItems")
        XCTAssertTrue(smaller.waitForExistence(timeout: 30), "Cameras has no Smaller items")
        XCTAssertEqual(smaller.value as? String, "Closed")
        XCTAssertTrue(smaller.label.hasPrefix("Smaller items, 11 other cameras"), "the button reads \(smaller.label)")
        XCTAssertEqual(rowsBelow(smaller), 0, "rows under a closed Smaller items")
        smaller.click()
        app.buttons["back"].hover()
        XCTAssertTrue(waitFor { (smaller.value as? String) == "Open" }, "Smaller items did not open")
        // M29-00a: the row is the first in view, with the opened rows under it.
        XCTAssertTrue(waitFor { self.rowsBelow(smaller) > 0 }, "no rows under the open Smaller items")
        smaller.click()
        app.buttons["back"].hover()
        XCTAssertTrue(waitFor { (smaller.value as? String) == "Closed" }, "Smaller items did not close")
        XCTAssertTrue(waitFor { self.rowsBelow(smaller) == 0 }, "rows under Smaller items after closing")
        // View › Show Smaller Items opens it, and it is open after a relaunch.
        chooseInViewMenu("Show Smaller Items")
        XCTAssertTrue(waitFor { (smaller.value as? String) == "Open" }, "View › Show Smaller Items did not open it")
        app.terminate()
        app = XCUIApplication()
        // The invented folder has no saved bookmark, so a relaunch does not list it: it is added
        // again, as a new tile; the settings, with smallerOpen.cameras, are kept.
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-keepIsolated", "-addLargeInventedFolder"]
        app.launch()
        openCameras()
        // An open list starts at its top, and a lazy list makes only the rows in view: scroll
        // down to "Smaller items".
        let firstRow = app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@", "%")).firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 30), "no list rows after a relaunch")
        let reopened = element("statistics.smallerItems")
        for _ in 0..<6 where !reopened.exists {
            firstRow.scroll(byDeltaX: 0, deltaY: -400)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(reopened.waitForExistence(timeout: 5), "no Smaller items after a relaunch")
        XCTAssertTrue(waitFor { (reopened.value as? String) == "Open" }, "Smaller items is not open after a relaunch")
        app.buttons["back"].click()
    }

    // MARK: M29

    /// The window made as small as it goes (1240 × 720), as the width test does.
    @MainActor private func shrinkToTheMinimumWindow() {
        let window = app.windows.matching(NSPredicate(format: "title == 'Album Aster'")).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: -1400, dy: -600)))
        XCTAssertEqual(window.frame.width, 1240, accuracy: 2, "the window did not shrink to its minimum width")
    }

    /// The list's scroll view: the one in the column of `row` (XCUI does not list the rows as
    /// its descendants). `nil` when the list fits and does not scroll.
    @MainActor private func listScrollView(column: CGFloat) -> XCUIElement? {
        app.scrollViews.allElementsBoundByIndex.first { abs($0.frame.minX - column) < 4 }
    }

    /// The list's rows (a row's share holds a "%") in the column of `row` that lie wholly in the
    /// list's visible area. (XCUI calls rows hittable that have scrolled out above the list, so
    /// the area is the scroll view's frame.)
    @MainActor private func visibleRows(column left: CGFloat) -> [XCUIElement] {
        let area = listScrollView(column: left)?.frame ?? app.windows.firstMatch.frame
        // A lens's row is a button that says "15 percent" (M37-03); any other row is a text with its "%".
        let texts = app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@", "%")).allElementsBoundByIndex
        let lenses = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", " percent")).allElementsBoundByIndex
        return (texts + lenses)
            .filter { abs($0.frame.minX - left) < 4 && $0.frame.height < 120 && $0.frame.minY >= area.minY - 1 && $0.frame.maxY <= area.maxY + 1 }
    }

    /// Rows under `row` that can be hit as they are, without scrolling.
    @MainActor private func hittableRowsBelow(_ row: XCUIElement) -> Int {
        visibleRows(column: row.frame.minX).filter { $0.frame.minY >= row.frame.maxY - 1 }.count
    }

    /// M29-00a/b, at the minimum window, on Lenses of the large invented library: opening
    /// "Smaller items", by a click on the row and by View › Show Smaller Items, makes it the
    /// first row in view with at least one opened row under it that can be hit as it is; closing,
    /// by the row and by View › Hide Smaller Items while scrolled into the opened rows, leaves
    /// the list ending on the row, in view.
    @MainActor func testOpeningSmallerItemsShowsTheOpenedRowsAndClosingKeepsTheRow() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-addLargeInventedFolder"]
        app.launch()
        let open = element("tile.folder.1").button("Open")
        XCTAssertTrue(open.waitForExistence(timeout: 180), "the invented library is not in")
        open.click()
        XCTAssertTrue(app.buttons["statistic.lenses"].waitForExistence(timeout: 20))
        app.buttons["statistic.lenses"].click()
        shrinkToTheMinimumWindow()
        let smaller = element("statistics.smallerItems")
        XCTAssertTrue(smaller.waitForExistence(timeout: 30), "Lenses has no Smaller items")
        if (smaller.value as? String) == "Open" { chooseInViewMenu("Hide Smaller Items") }
        XCTAssertTrue(waitFor { (smaller.value as? String) == "Closed" })
        // In view: wholly inside the list's visible area. First in view: at its top.
        let column = smaller.frame.minX
        func area() -> CGRect { listScrollView(column: column)?.frame ?? app.windows.firstMatch.frame }
        func inView() -> Bool { smaller.exists && smaller.frame.minY >= area().minY - 1 && smaller.frame.maxY <= area().maxY + 1 }
        func firstInView() -> Bool { inView() && abs(smaller.frame.minY - area().minY) < 3 }
        func scrollList(_ deltaY: CGFloat) {
            listScrollView(column: column)?.scroll(byDeltaX: 0, deltaY: deltaY)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        func describe() -> String {
            "row \(smaller.exists ? "\(smaller.frame)" : "not made"), list \(area()), rows in view \(visibleRows(column: column).map { Int($0.frame.minY) })"
        }
        // A closed list ends on its "Smaller items": scrolled down to it if the rows do not fit.
        for _ in 0..<8 where !inView() { scrollList(-300) }
        XCTAssertTrue(inView(), "the closed Smaller items cannot be reached (\(describe()))")

        // By the row.
        smaller.click()
        app.buttons["back"].hover()
        XCTAssertTrue(waitFor { (smaller.value as? String) == "Open" }, "a click did not open Smaller items")
        XCTAssertTrue(waitFor(timeout: 5) { firstInView() }, "after a click Smaller items is not the first row in view (\(describe()))")
        XCTAssertGreaterThan(hittableRowsBelow(smaller), 0, "after a click no opened row can be hit without scrolling")
        smaller.click()
        app.buttons["back"].hover()
        XCTAssertTrue(waitFor { (smaller.value as? String) == "Closed" }, "a click did not close Smaller items")
        XCTAssertTrue(waitFor(timeout: 5) { inView() }, "after a click to close, Smaller items is out of view (\(describe()))")

        // By the View menu, from the top of the list.
        for _ in 0..<4 { scrollList(600) }
        chooseInViewMenu("Show Smaller Items")
        XCTAssertTrue(waitFor { (smaller.value as? String) == "Open" }, "View › Show Smaller Items did not open it")
        XCTAssertTrue(waitFor(timeout: 5) { firstInView() }, "after the menu Smaller items is not the first row in view (\(describe()))")
        XCTAssertGreaterThan(hittableRowsBelow(smaller), 0, "after the menu no opened row can be hit without scrolling")
        // Scrolled into the opened rows, the menu closes it: the list ends on the row.
        for _ in 0..<3 { scrollList(-500) }
        XCTAssertFalse(inView(), "the list did not scroll into the opened rows (\(describe()))")
        chooseInViewMenu("Hide Smaller Items")
        XCTAssertTrue(waitFor { (smaller.value as? String) == "Closed" }, "View › Hide Smaller Items did not close it")
        XCTAssertTrue(waitFor(timeout: 5) { inView() }, "after the menu closed it, Smaller items is out of view (\(describe()))")
        app.buttons["back"].click()
    }

    /// The gear rows whose words hold `name`.
    @MainActor private func gearRow(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "gear.row")
            .matching(NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", name, name)).firstMatch
    }

    @MainActor private func gearRows() -> Int { app.descendants(matching: .any).matching(identifier: "gear.row").count }

    /// M28-05, M29-00d: Command-9 (from the View menu, as this Mac's keyboard layout has it) shows
    /// My gear on Cameras with nothing ticked; the panel asks for ticks. Tick two cameras under
    /// Cameras and a lens under Lenses: Mine lists those three, the panel names a pick, and the
    /// ticks are there after a relaunch, which opens on Mine.
    @MainActor func testMyGearTicksMineAndThePick() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-today", "2026-12-07", "-isolated"]
        app.launch()
        openSample("cameras")
        chooseInViewMenu("My gear")
        XCTAssertTrue(waitFor { self.app.buttons["statistic.gear"].isSelected }, "My gear is not the place showing")
        XCTAssertTrue(element("gear.view.cameras").waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor { self.element("gear.view.cameras").isSelected }, "My gear did not open on Cameras")
        XCTAssertTrue(element("gear.view.mine").exists && element("gear.view.lenses").exists, "the switch does not offer Mine and Lenses")
        XCTAssertFalse(element("statistics.split").exists, "Split by on My gear")
        XCTAssertFalse(element("range.label").exists, "the date band on My gear")
        let message = element("gear.message")
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        XCTAssertTrue(Self.text(message).contains("Tick the cameras and lenses you still own"), "the panel reads \(Self.text(message))")
        XCTAssertEqual(gearRows(), 4, "Cameras lists \(gearRows()) rows, not the sample's 4 cameras")
        func tick(_ name: String) {
            let row = gearRow(name)
            XCTAssertTrue(row.exists, "no row for \(name)")
            row.click()
            app.buttons["back"].hover()
            XCTAssertTrue(waitFor { (self.gearRow(name).value as? String)?.contains("ticked") == true && (self.gearRow(name).value as? String)?.contains("not") == false },
                          "\(name) is not ticked")
        }
        for name in ["X-T3", "DSC-RX100M3"] { tick(name) }
        XCTAssertEqual(gearRows(), 4, "a tick moved or took away a row")
        // M30-00b: the RX100 III (last used 2019) ranks before the X-T3, so ticking it makes it
        // the pick, and Another starts over: "1 of 2".
        XCTAssertTrue(waitFor { Self.text(self.element("gear.pick")).contains("DSC-RX100M3") },
                      "after two ticks the pick reads \(Self.text(element("gear.pick")))")
        XCTAssertTrue(waitFor { self.element("gear.another").label.lowercased().hasPrefix("another, 1 of 2") },
                      "after two ticks Another reads \(element("gear.another").label)")
        element("gear.view.lenses").click()
        app.buttons["back"].hover()
        XCTAssertTrue(waitFor { self.element("gear.view.lenses").isSelected }, "Lenses is not showing")
        XCTAssertTrue(waitFor { self.gearRows() == 3 }, "Lenses lists \(gearRows()) rows, not 3 (no phone lens)")
        tick("XF23mmF2 R WR")
        // The pick: M30-00b, whenever the ticks change it is the first candidate again, the RX100 III.
        let pick = element("gear.pick")
        XCTAssertTrue(pick.waitForExistence(timeout: 5), "no pick")
        // The panel is one element, its words in its label.
        XCTAssertTrue(waitFor { Self.text(pick).contains("DSC-RX100M3") }, "the pick reads \(Self.text(pick))")
        XCTAssertTrue(waitFor { self.element("gear.another").label.lowercased().hasPrefix("another, 1 of 3") },
                      "after the lens tick Another reads \(element("gear.another").label)")
        element("gear.view.mine").click()
        app.buttons["back"].hover()
        XCTAssertTrue(waitFor { self.gearRows() == 3 }, "Mine lists \(gearRows()) rows")
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-keepIsolated", "-today", "2026-12-07"]
        app.launch()
        let open = element("tile.sample").button("Open")
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the sample is not kept")
        open.click()
        XCTAssertTrue(app.buttons["statistic.gear"].waitForExistence(timeout: 10))
        app.buttons["statistic.gear"].click()
        app.buttons["back"].hover()
        XCTAssertTrue(waitFor { self.element("gear.view.mine").isSelected }, "My gear did not open on Mine with ticks")
        XCTAssertTrue(waitFor { self.gearRows() == 3 }, "the ticks were not kept: Mine lists \(gearRows()) rows")
        // Opened again, the pick is the first: the RX100 III, last used in 2019.
        XCTAssertTrue(waitFor { Self.text(self.element("gear.pick")).contains("DSC-RX100M3") }, "after a relaunch the pick reads \(Self.text(element("gear.pick")))")
        app.buttons["back"].click()
    }

    /// M29-06: the pick's row is marked (it reads "today's pick"; drawn in the accent), the mark
    /// moves with Another, and the panel names "mostly" where the sample has one. Ticks only in
    /// this run's isolated settings.
    @MainActor func testThePickIsMarkedAndMovesWithAnother() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-today", "2026-12-07", "-isolated"]
        app.launch()
        openSample("cameras")
        chooseInViewMenu("My gear")
        XCTAssertTrue(element("gear.view.cameras").waitForExistence(timeout: 10))
        func tick(_ name: String) {
            gearRow(name).click()
            app.buttons["back"].hover()
            XCTAssertTrue(waitFor { (self.gearRow(name).value as? String)?.lowercased() == "ticked" }, "\(name) is not ticked")
        }
        // The RX100 III ranks first, so it is the pick whatever order the ticks come in (M30-00b).
        for name in ["DSC-RX100M3", "X-T3"] { tick(name) }
        element("gear.view.lenses").click()
        app.buttons["back"].hover()
        XCTAssertTrue(waitFor { self.element("gear.view.lenses").isSelected })
        tick("XF23mmF2 R WR")
        element("gear.view.mine").click()
        app.buttons["back"].hover()
        XCTAssertTrue(waitFor { self.gearRows() == 3 }, "Mine lists \(gearRows()) rows")
        let marked = app.descendants(matching: .any).matching(identifier: "gear.row").matching(NSPredicate(format: "label ENDSWITH %@", "today's pick"))
        let pick = element("gear.pick")
        XCTAssertTrue(waitFor { marked.count == 1 && Self.text(marked.firstMatch).contains("DSC-RX100M3") },
                      "the RX100 III's row is not the one marked (\(marked.allElementsBoundByIndex.map(\.label)))")
        XCTAssertTrue(Self.text(pick).contains("DSC-RX100M3"), "the panel reads \(Self.text(pick))")
        // Another: the mark moves to the pick now showing, the XF23, which is mostly on the X-T3.
        let another = element("gear.another")
        XCTAssertTrue(another.label.lowercased().hasPrefix("another, 1 of 3"), "Another reads \(another.label)")
        another.click()
        app.buttons["back"].hover()
        XCTAssertTrue(waitFor { Self.text(pick).contains("XF23mmF2 R WR") }, "Another did not step on: \(Self.text(pick))")
        XCTAssertTrue(waitFor { marked.count == 1 && Self.text(marked.firstMatch).contains("XF23mmF2 R WR") },
                      "the mark did not move with Another (\(marked.allElementsBoundByIndex.map(\.label)))")
        XCTAssertTrue(Self.text(pick).contains("mostly on Fujifilm X-T3"), "the panel does not name mostly: \(Self.text(pick))")
        XCTAssertTrue(another.label.lowercased().hasPrefix("another, 2 of 3"), "Another reads \(another.label)")
        app.buttons["back"].click()
    }

    /// M28-05: a range set on Cameras is still set after a visit to My gear, which has no band.
    @MainActor func testRangeIsKeptAcrossMyGear() {
        openSample("cameras")
        let range = setARange()
        XCTAssertFalse(range.localizedCaseInsensitiveContains("All time"))
        app.buttons["statistic.gear"].click()
        app.buttons["back"].hover()
        XCTAssertTrue(element("gear.view.cameras").waitForExistence(timeout: 10))
        XCTAssertFalse(element("range.label").exists, "the date band on My gear")
        app.buttons["statistic.cameras"].click()
        app.buttons["back"].hover()
        XCTAssertTrue(app.staticTexts["range.label"].waitForExistence(timeout: 5))
        XCTAssertEqual(Self.text(app.staticTexts["range.label"]), range, "the range changed over a visit to My gear")
        app.buttons["back"].click()
    }

    /// M36-04: the first lens row of the Lenses list, and the label it is found by.
    @MainActor private func lensRow() -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "XF23mmF2")).firstMatch
    }

    @MainActor private func pageOpens(_ why: String) {
        XCTAssertTrue(app.buttons["lensPage.back"].waitForExistence(timeout: 5), "\(why) did not open the lens's page")
        XCTAssertTrue(Self.text(element("lensPage.name")).localizedCaseInsensitiveContains("XF23mmF2"), "the page is \(Self.text(element("lensPage.name")))")
    }

    @MainActor private func listReturns(_ why: String) {
        XCTAssertTrue(app.buttons["lensPage.back"].waitForNonExistence(timeout: 5), "\(why) did not leave the page")
        XCTAssertTrue(lensRow().waitForExistence(timeout: 5), "\(why) did not bring the list back")
        XCTAssertTrue(app.buttons["statistic.lenses"].isSelected, "\(why) left the Lenses tab")
    }

    /// M36-04: a click on a lens's row opens its page; "All lenses", Escape and
    /// View › All Lenses each bring the list back, and only a page has something to go back from.
    @MainActor func testLensPageOpensAndGoesBack() {
        openSample("lenses")
        XCTAssertTrue(lensRow().waitForExistence(timeout: 5), "no lens row is a button")
        lensRow().click()
        pageOpens("a click")
        app.buttons["lensPage.back"].click()
        listReturns("All lenses")
        lensRow().click()
        pageOpens("a second click")
        app.typeKey(.escape, modifierFlags: [])
        listReturns("Escape")
        lensRow().click()
        pageOpens("a third click")
        chooseInViewMenu("All Lenses")
        listReturns("View › All Lenses")
        app.menuBars.menuBarItems["View"].click()
        XCTAssertFalse(app.menuBars.menuItems["All Lenses"].isEnabled, "All Lenses is enabled on the list")
        app.typeKey(.escape, modifierFlags: [])
    }

    /// M36-04: another view of the tab and another tab leave the page, and Lenses is its list again.
    @MainActor func testLeavingTheLensPageShowsTheList() {
        openSample("lenses")
        lensRow().click()
        pageOpens("a click")
        showStatistic("apertures", in: app)
        XCTAssertTrue(app.buttons["lensPage.back"].waitForNonExistence(timeout: 5), "Apertures shows the page")
        showStatistic("lenses", in: app)
        listReturns("Apertures and back")
        lensRow().click()
        pageOpens("a click")
        app.buttons["statistic.years"].click()
        XCTAssertTrue(waitFor { self.app.buttons["statistic.years"].isSelected }, "Years did not open")
        showStatistic("lenses", in: app)
        listReturns("Years and back")
    }

    /// M36-04: a drag of the range's handle that ends over a lens's row sets the range and opens nothing.
    @MainActor func testRangeDragEndingOverALensRowOpensNothing() {
        openSample("lenses")
        XCTAssertTrue(lensRow().waitForExistence(timeout: 5))
        let lower = element("range.lower")
        XCTAssertTrue(lower.waitForExistence(timeout: 5))
        let row = lensRow().frame
        XCTAssertTrue(row.midX > lower.frame.midX + 20 && row.midY > lower.frame.maxY, "the row is not below the band")
        let start = lower.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.2, thenDragTo: lensRow().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        XCTAssertTrue(app.buttons["range.reset"].waitForExistence(timeout: 5), "no range after dragging")
        XCTAssertFalse(app.buttons["lensPage.back"].waitForExistence(timeout: 2), "letting go of the handle over a row opened its page")
    }

    /// M37-03: the keys alone. Tab reaches the rows; Return and Space open the one the keyboard is
    /// on; Escape goes back, and the keyboard is on that row again: Return opens the same lens.
    @MainActor func testLensPageByKeysAlone() {
        openSample("lenses")
        XCTAssertTrue(lensRow().waitForExistence(timeout: 5))
        let back = app.buttons["lensPage.back"], name = element("lensPage.name")
        // The range handles come before the rows; Return does nothing on them.
        var tabs = 0
        while !back.exists, tabs < 12 {
            app.typeKey(.tab, modifierFlags: [])
            app.typeKey(.return, modifierFlags: [])
            tabs += 1
            _ = back.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(back.exists, "no row opened with Tab and Return")
        let first = Self.text(name)
        app.typeKey(.escape, modifierFlags: [])
        listReturns("Escape")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(back.waitForExistence(timeout: 5), "after Escape the keyboard is not on a row")
        XCTAssertEqual(Self.text(name), first, "after Escape the keyboard is on another row")
        app.typeKey(.escape, modifierFlags: [])
        listReturns("the second Escape")
        // The next row, with Space.
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(back.waitForExistence(timeout: 5), "Space did not open the next row")
        let second = Self.text(name)
        XCTAssertNotEqual(second, first, "Tab did not move to the next row")
        app.typeKey(.escape, modifierFlags: [])
        listReturns("Escape from the next row")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(back.waitForExistence(timeout: 5) && Self.text(name) == second, "after Escape the keyboard is not on the row opened last")
    }

    /// M37-03: a row opened with a click gets the keyboard back too, and says what it is.
    @MainActor func testALensRowOpenedWithAClickHasTheKeysAfterEscape() {
        openSample("lenses")
        XCTAssertTrue(lensRow().waitForExistence(timeout: 5))
        XCTAssertNotNil(lensRow().label.range(of: #", [0-9,.]+ photos?, (less than )?[0-9]+ percent$"#, options: .regularExpression), "the row reads \"\(lensRow().label)\"")
        lensRow().click()
        pageOpens("a click")
        app.typeKey(.escape, modifierFlags: [])
        listReturns("Escape")
        app.typeKey(.return, modifierFlags: [])
        pageOpens("Return after Escape")
    }

    /// M37-03: the row that has the keyboard goes when the statistic changes; the screen has the
    /// keyboard then, and Escape still goes back to the sources.
    @MainActor func testEscapeGoesToTheSourcesAfterTheRowWithTheKeysIsGone() {
        openSample("lenses")
        XCTAssertTrue(lensRow().waitForExistence(timeout: 5))
        lensRow().click()
        pageOpens("a click")
        app.typeKey(.escape, modifierFlags: [])
        listReturns("Escape")
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(lensRow().waitForNonExistence(timeout: 5), "still on Lenses")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("tile.sample").waitForExistence(timeout: 5), "Escape did nothing once the row was gone")
    }

    /// M37-03: opening "Smaller items" makes the rows again, the one with the keyboard too: Escape
    /// still goes back to the sources. On the large invented library (the sample folds no list).
    @MainActor func testEscapeGoesToTheSourcesAfterSmallerItemsOpen() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-addLargeInventedFolder"]
        app.launch()
        let tile = element("tile.folder.1"), open = tile.button("Open")
        XCTAssertTrue(open.waitForExistence(timeout: 180), "the invented library is not in")
        open.click()
        XCTAssertTrue(app.buttons["statistic.lenses"].waitForExistence(timeout: 20))
        app.buttons["statistic.lenses"].click()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", " percent")).firstMatch
        let page = app.buttons["lensPage.back"]
        XCTAssertTrue(row.waitForExistence(timeout: 20), "no lens row")
        row.click()
        XCTAssertTrue(page.waitForExistence(timeout: 5), "a click opened no page")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(page.waitForNonExistence(timeout: 5), "Escape did not leave the page")
        chooseInViewMenu("Show Smaller Items")
        let smaller = element("statistics.smallerItems")
        XCTAssertTrue(waitFor { (smaller.value as? String) == "Open" }, "Smaller items did not open")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "Escape did nothing after Smaller items opened")
    }

    /// M37-04: Share image on a lens's page, by its button and by the menu: the sheet, a
    /// 2400 × 1800 PNG, and Escape closes the sheet and not the page.
    @MainActor func testShareImageOnALensPage() {
        openSample("lenses")
        XCTAssertTrue(lensRow().waitForExistence(timeout: 5))
        lensRow().click()
        pageOpens("a click")
        let share = app.buttons["statistics.shareImage"], copy = app.buttons["share.copy"]
        XCTAssertTrue(waitFor { share.exists && share.isEnabled }, "no Share image on the page")
        share.click()
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "no sheet")
        XCTAssertTrue(element("share.preview").exists && app.buttons["share.share"].exists, "no preview or no Share")
        NSPasteboard.general.clearContents()
        copy.click()
        var size = CGSize.zero
        XCTAssertTrue(waitFor {
            guard let png = NSPasteboard.general.data(forType: .png), let image = NSBitmapImageRep(data: png) else { return false }
            size = CGSize(width: image.pixelsWide, height: image.pixelsHigh)
            return true
        }, "no PNG on the clipboard")
        XCTAssertEqual(size, CGSize(width: 2400, height: 1800))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5), "Escape did not close the sheet")
        XCTAssertTrue(app.buttons["lensPage.back"].exists, "Escape closed the page with the sheet")
        app.typeKey("s", modifierFlags: [.command, .shift])
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "Share Image… in the menu opened no sheet")
        app.buttons["share.done"].click()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5), "Done did not close the sheet")
    }

    @MainActor private func chooseInViewMenu(_ title: String) {
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems[title].click()
    }

    /// M17-03: the statistics shortcuts. Command-number and the arrows change statistic,
    /// stopping at the ends; a focused range handle takes the arrows and the first
    /// Escape; Command-E steps to the next chart kind (M24-02); Shift-Command-S opens the sheet and
    /// Escape closes it; Escape goes back.
    @MainActor func testStatisticsShortcuts() {
        element("tile.trySample").click()
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].waitForExistence(timeout: 20), "the sample's statistics did not open")
        func selected(_ id: String) -> Bool { app.buttons["statistic.\(id)"].isSelected }
        // M32-02: the strip has seven places; Countries is Command-6, My gear Command-7.
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(waitFor { selected("brands") })
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(selected("brands"), "Left at the first statistic moved")
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(waitFor { selected("cameras") }, "Right did not show the next statistic")
        app.typeKey("6", modifierFlags: .command)
        XCTAssertTrue(waitFor { selected("countries") })
        // M28-04: My gear is the last place: Right goes there, and stops there; Command-7 opens it.
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(waitFor { selected("gear") }, "Right at Countries did not show My gear")
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(selected("gear"), "Right at the last place moved")
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(waitFor { selected("countries") }, "Left at My gear did not show Countries")
        app.typeKey("7", modifierFlags: .command)
        XCTAssertTrue(waitFor { selected("gear") }, "Command-7 did not show My gear")
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(waitFor { selected("brands") })
        // Past the 0.2 s cross-fade, so the switch read is Brands' own.
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        // M24-02: Command-E steps to the next of the statistic's kinds: Pie, Bars, Over time.
        let kinds = ["chart.pie", "chart.bar", "chart.overTime"]
        let next = kinds[((kinds.firstIndex { self.app.buttons[$0].isSelected } ?? 0) + 1) % kinds.count]
        // XCUI types a letter through the current keyboard layout, and this Mac's (Hebrew)
        // has no key that types "e": Command-E and Shift-Command-S are chosen in the View
        // menu here. scripts/check-clicks-and-keys.sh presses their keys by key code.
        chooseInViewMenu("Next Chart Kind")
        XCTAssertTrue(waitFor { self.app.buttons[next].isSelected }, "Command-E did not step to \(next)")
        // A handle: press it (the upper one sits at the track's right end), then the arrows are its.
        app.typeKey("2", modifierFlags: .command)
        let label = element("range.label")
        let before = Self.text(label)
        element("range.upper").click()
        app.typeKey(.leftArrow, modifierFlags: .shift)
        XCTAssertTrue(waitFor { Self.text(label) != before }, "Shift-Left did not move the handle")
        XCTAssertTrue(selected("cameras"), "Left with a handle focused changed statistic")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["back"].exists, "the first Escape left the screen")
        app.typeKey("0", modifierFlags: .command)
        XCTAssertTrue(waitFor { Self.text(label).uppercased().hasPrefix("ALL TIME") }, "Command-0 did not reset")
        chooseInViewMenu("Share Image…")
        XCTAssertTrue(app.buttons["share.copy"].waitForExistence(timeout: 10), "Shift-Command-S did not open the sheet")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["share.copy"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["back"].exists, "Escape on the sheet also left the screen")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitFor { !self.app.buttons["back"].exists }, "Escape did not go back")
    }

    /// M17-04 (carried over from 1.0.0): on Focal lengths, picking a lens changes the
    /// axis to as-shot lengths and the counts to the lens's; All lenses brings them back.
    @MainActor func testLensPickerChangesAxisAndCounts() {
        element("tile.trySample").click()
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].waitForExistence(timeout: 20), "the sample's statistics did not open")
        showStatistic("focalLengths", in: app)
        func shows(_ text: String) -> Bool {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", text, text)).count > 0
        }
        let total = element("statistics.total")
        XCTAssertTrue(total.waitForExistence(timeout: 10))
        let allLenses = Self.text(total)
        XCTAssertTrue(shows("35mm-equivalent"), "no 35mm-equivalent caption with all lenses")
        let lens = "XF18-55mmF2.8-4 R LM OIS"
        app.buttons["lensPicker"].click()
        let option = app.popovers.buttons.matching(NSPredicate(format: "label CONTAINS %@", lens)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "the lens list has no \(lens)")
        option.click()
        XCTAssertTrue(waitFor { shows("as shot") }, "the axis did not change to as shot")
        XCTAssertTrue(waitFor { Self.text(total) != allLenses }, "the count did not change: \(Self.text(total))")
        XCTAssertTrue(Self.text(total).localizedCaseInsensitiveContains("with this lens"))
        XCTAssertTrue(app.popovers.count == 0 || app.popovers.firstMatch.waitForNonExistence(timeout: 3))
        app.buttons["lensPicker"].click()
        let all = app.popovers.buttons["All lenses"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.click()
        XCTAssertTrue(waitFor { Self.text(total) == allLenses }, "All lenses did not bring the count back: \(Self.text(total))")
        XCTAssertTrue(shows("35mm-equivalent"))
    }

    /// M32-02: 04 Lenses and its row of views. The row shows on tab 04 only, its four views on one
    /// line; each view is the statistic it was, its headline following it; Apertures has Bars and
    /// Over time and the lens picker; the tab opens on the view used last (Lenses on a first
    /// launch); the arrows walk the views as places; Command-4 opens the tab.
    @MainActor func testLensesTabAndItsViews() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated"]
        app.launch()
        openSample("cameras")
        XCTAssertFalse(app.buttons["lensView.lenses"].exists, "a row of views on Cameras")
        app.buttons["statistic.lenses"].click()
        XCTAssertTrue(waitFor { self.app.buttons["lensView.lenses"].isSelected }, "04 Lenses did not open on Lenses the first time")
        let line = app.buttons["lensView.lenses"].frame.midY
        var right = app.windows.firstMatch.frame.minX
        for id in lensViews {
            let view = app.buttons["lensView.\(id)"]
            XCTAssertTrue(view.exists, "no \(id) on the row")
            XCTAssertEqual(view.frame.midY, line, accuracy: 1, "\(id) is not on the row's line")
            XCTAssertGreaterThan(view.frame.minX, right, "\(id) overlaps the view before it")
            right = view.frame.maxX
        }
        XCTAssertTrue(app.buttons["statistic.lenses"].isSelected)
        app.buttons["lensView.apertures"].click()
        XCTAssertTrue(waitFor { self.app.buttons["lensView.apertures"].isSelected })
        XCTAssertTrue(waitFor { (self.app.staticTexts["statistics.headline"].label + (self.app.staticTexts["statistics.headline"].value as? String ?? ""))
            .localizedCaseInsensitiveContains("Aperture") }, "the headline does not follow the view")
        XCTAssertTrue(app.buttons["chart.overTime"].waitForExistence(timeout: 5), "Apertures has no Over time")
        XCTAssertFalse(app.buttons["chart.pie"].exists, "Apertures has a pie")
        XCTAssertFalse(element("statistics.split").exists, "Apertures has Split by")
        XCTAssertTrue(app.buttons["lensPicker"].exists, "Apertures has no lens picker")
        // The arrows (M33-03: eleven stops): Apertures, Stops down, then Years; back to Stops down,
        // Apertures, then Focal lengths.
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(waitFor { self.app.buttons["lensView.stopsDown"].isSelected }, "Right from Apertures did not show Stops down")
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(waitFor { self.app.buttons["statistic.years"].isSelected }, "Right from Stops down did not show Years")
        XCTAssertFalse(app.buttons["lensView.apertures"].exists, "the row stays on Years")
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(waitFor { self.app.buttons["lensView.stopsDown"].isSelected }, "Left from Years did not show Stops down")
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(waitFor { self.app.buttons["lensView.apertures"].isSelected }, "Left from Stops down did not show Apertures")
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(waitFor { self.app.buttons["lensView.focalLengths"].isSelected }, "Left from Apertures did not show Focal lengths")
        // The view used last: Brands, then 04 Lenses by its tab and by Command-4.
        app.buttons["statistic.brands"].click()
        XCTAssertTrue(waitFor { self.app.buttons["statistic.brands"].isSelected })
        app.buttons["statistic.lenses"].click()
        XCTAssertTrue(waitFor { self.app.buttons["lensView.focalLengths"].isSelected }, "04 Lenses did not open on the view used last")
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(waitFor { self.app.buttons["statistic.brands"].isSelected })
        app.typeKey("4", modifierFlags: .command)
        XCTAssertTrue(waitFor { self.app.buttons["lensView.focalLengths"].isSelected }, "Command-4 did not open the view used last")
    }

    /// M32-02: at the minimum window (1240 × 720) the row of views is on one line, the chart on
    /// tab 04 starts exactly the row's height lower than on Cameras, and the totals under the list
    /// stay inside the window: only the list scrolls.
    @MainActor func testLensesRowFitsAtTheMinimumWindow() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated"]
        app.launch()
        openSample("cameras")
        shrinkToTheMinimumWindow()
        let window = app.windows.matching(NSPredicate(format: "title == 'Album Aster'")).firstMatch
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let share = app.buttons["statistics.shareImage"]
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        let onCameras = share.frame.minY
        for id in lensViews {
            showStatistic(id, in: app)
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            let row = app.buttons["lensView.lenses"].frame
            for view in lensViews {
                let frame = app.buttons["lensView.\(view)"].frame
                XCTAssertEqual(frame.midY, row.midY, accuracy: 1, "on \(id), \(view) is not on the row's line")
                XCTAssertLessThanOrEqual(frame.height, 36.5, "on \(id), \(view) has grown taller")
                XCTAssertTrue(window.frame.contains(frame), "on \(id), \(view) is outside the window")
            }
            XCTAssertEqual(share.frame.minY - onCameras, 36, accuracy: 1, "on \(id) the chart gives up more than the row's height")
            let total = element("statistics.total")
            XCTAssertTrue(total.waitForExistence(timeout: 5) && window.frame.contains(total.frame), "on \(id) the totals are outside the window")
        }
    }

    /// M33-03, M33-04: Stops down, the fifth view: its line, the picked lens's maximum and where
    /// it came from, the lens kept from Apertures; and Lenses split by Stops down.
    @MainActor func testStopsDownLineMaximumAndSplit() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated"]
        app.launch()
        element("tile.trySample").click()
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].waitForExistence(timeout: 20), "the sample's statistics did not open")
        showStatistic("stopsDown", in: app)
        XCTAssertTrue(waitFor { (self.app.staticTexts["statistics.headline"].label + (self.app.staticTexts["statistics.headline"].value as? String ?? ""))
            .localizedCaseInsensitiveContains("Stops down") }, "the headline does not follow the view")
        XCTAssertTrue(element("statistics.onTheTable").waitForExistence(timeout: 10), "no stops left on the table line")
        XCTAssertTrue(app.buttons["chart.overTime"].exists && !app.buttons["chart.pie"].exists)
        // A lens picked on Apertures is still picked on Stops down, with its maximum.
        showStatistic("apertures", in: app)
        let lens = "XF23mmF2 R WR"
        app.buttons["lensPicker"].click()
        let option = app.popovers.buttons.matching(NSPredicate(format: "label CONTAINS %@", lens)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "the lens list has no \(lens)")
        option.click()
        showStatistic("stopsDown", in: app)
        XCTAssertTrue(waitFor { self.app.buttons["lensPicker"].label.contains(lens) }, "Stops down lost the lens")
        let maximum = element("statistics.lensMaximum")
        XCTAssertTrue(maximum.waitForExistence(timeout: 10), "no maximum line for the picked lens")
        XCTAssertTrue((maximum.label + (maximum.value as? String ?? "")).localizedCaseInsensitiveContains("f/2 · from its name"),
                      "the maximum line reads \(maximum.label)")
        // Lenses split by Stops down.
        showStatistic("lenses", in: app)
        pickSplit("stopsDownSplit")
        XCTAssertTrue(textShown("Wide open"), "the legend does not name Wide open")
        pickSplit("none")
    }

    /// M32-03: one picked lens, shared by Focal lengths and Apertures; any other view clears it.
    @MainActor func testLensIsSharedByFocalLengthsAndApertures() {
        app.terminate()
        app.launchArguments = Self.cleanLaunch + ["-isolated"]
        app.launch()
        element("tile.trySample").click()
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].waitForExistence(timeout: 20), "the sample's statistics did not open")
        showStatistic("focalLengths", in: app)
        let lens = "XF18-55mmF2.8-4 R LM OIS"
        app.buttons["lensPicker"].click()
        let option = app.popovers.buttons.matching(NSPredicate(format: "label CONTAINS %@", lens)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "the lens list has no \(lens)")
        option.click()
        let picker = app.buttons["lensPicker"]
        XCTAssertTrue(waitFor { picker.label.contains(lens) }, "the lens was not picked")
        app.buttons["lensView.apertures"].click()
        XCTAssertTrue(waitFor { self.app.buttons["lensView.apertures"].isSelected })
        XCTAssertTrue(waitFor { picker.label.contains(lens) }, "Apertures lost the lens: \(picker.label)")
        XCTAssertTrue(waitFor { Self.text(self.element("statistics.total")).localizedCaseInsensitiveContains("with this lens") })
        app.buttons["lensView.lenses"].click()
        XCTAssertTrue(waitFor { self.app.buttons["lensView.lenses"].isSelected })
        app.buttons["lensView.apertures"].click()
        XCTAssertTrue(waitFor { picker.exists && picker.label.contains("All lenses") }, "Lenses did not clear the lens: \(picker.label)")
    }

    /// M17-04 (carried over from 1.0.0): a custom accent set in the system colour panel
    /// is still the accent after a relaunch. Dropping a folder on the window is not a UI
    /// test: XCUI drags only between the app's own elements, never a file from the Finder;
    /// scripts/check-clicks-and-keys.sh drops one with a real drag instead.
    @MainActor func testCustomAccentSurvivesRelaunch() {
        app.buttons["settings"].click()
        let custom = element("accent.Custom")
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        XCTAssertFalse(custom.isSelected)
        custom.click()
        let well = app.popovers.colorWells.firstMatch
        XCTAssertTrue(well.waitForExistence(timeout: 5), "Custom shows no colour well")
        well.click()
        let panel = app.windows.matching(NSPredicate(format: "title IN {'Colors', 'Colours'}")).firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5), "no colour panel")
        // The RGB sliders' Hex field.
        let sliders = panel.toolbars.buttons["Color Sliders"]
        if sliders.exists { sliders.click() }
        let mode = panel.popUpButtons.firstMatch
        if mode.exists, !(mode.value as? String ?? "").contains("RGB") {
            mode.click()
            app.menuItems["RGB Sliders"].click()
        }
        let hex = panel.textFields.matching(NSPredicate(format: "label CONTAINS[c] 'hex' OR placeholderValue CONTAINS[c] 'hex' OR identifier CONTAINS[c] 'hex'")).firstMatch
        XCTAssertTrue(hex.waitForExistence(timeout: 5), "no Hex field in the colour panel")
        hex.doubleClick()
        hex.typeKey("a", modifierFlags: .command)
        hex.typeText("D4572A\r")
        XCTAssertTrue(waitFor { custom.isSelected }, "the custom colour is not the accent")
        panel.buttons[XCUIIdentifierCloseWindow].click()

        app.terminate()
        app = XCUIApplication()
        app.launchArguments = Self.cleanLaunch + ["-isolated", "-keepIsolated"]
        app.launch()
        app.buttons["settings"].click()
        XCTAssertTrue(element("accent.Custom").waitForExistence(timeout: 5))
        XCTAssertTrue(element("accent.Custom").isSelected, "after a relaunch the custom accent is gone")
    }

    /// M16-04: on the sample library, Share image opens a sheet with a preview; Copy
    /// puts a 2400 × 1800 PNG on the clipboard; Done closes it, and so does Escape.
    @MainActor func testShareImageCopiesA2400By1800PNG() {
        element("tile.trySample").click()
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].waitForExistence(timeout: 20), "the sample's statistics did not open")
        app.buttons["statistic.cameras"].click()
        let share = app.buttons["statistics.shareImage"]
        XCTAssertTrue(share.waitForExistence(timeout: 10), "no Share image button")
        XCTAssertTrue(waitFor { share.isEnabled }, "Share image is disabled")
        share.click()
        let copy = app.buttons["share.copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "no sheet")
        XCTAssertTrue(element("share.preview").exists, "no preview")
        XCTAssertTrue(app.buttons["share.share"].exists, "no Share")
        NSPasteboard.general.clearContents()
        copy.click()
        var size = CGSize.zero
        XCTAssertTrue(waitFor {
            guard let png = NSPasteboard.general.data(forType: .png), let image = NSBitmapImageRep(data: png) else { return false }
            size = CGSize(width: image.pixelsWide, height: image.pixelsHigh)
            return true
        }, "no PNG on the clipboard")
        XCTAssertEqual(size, CGSize(width: 2400, height: 1800))
        // Share opens the macOS share picker inside the sandbox; Escape closes the picker, not the sheet.
        // Its own entries, which this macOS draws as buttons in a popover (app.menuItems alone
        // would match the menu bar).
        let shareItem = app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH 'AirDrop' OR label == 'Mail' OR label == 'Messages' OR label BEGINSWITH 'Edit Extensions'")).firstMatch
        app.buttons["share.share"].click()
        XCTAssertTrue(shareItem.waitForExistence(timeout: 5), "no share picker")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(shareItem.waitForNonExistence(timeout: 5), "the share picker did not close")
        XCTAssertTrue(copy.exists, "closing the share picker closed the sheet")
        app.buttons["share.done"].click()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5), "Done did not close the sheet")
        // Escape closes it too, and leaves the statistics showing.
        share.click()
        XCTAssertTrue(copy.waitForExistence(timeout: 10))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5), "Escape did not close the sheet")
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].exists)
    }

    /// M6-04: add the sample, reset from Settings, land on the empty first run.
    @MainActor func testResetAfterSampleLandsOnEmptyFirstRun() {
        element("tile.trySample").click()
        // M11-01: the sample's statistics open by themselves; go back to the grid.
        XCTAssertTrue(app.staticTexts["statistics.sampleNote"].waitForExistence(timeout: 20))
        app.buttons["back"].click()
        XCTAssertTrue(element("tile.sample").button("Open").waitForExistence(timeout: 5))
        app.buttons["settings"].click()
        XCTAssertTrue(app.staticTexts["settings.title"].waitForExistence(timeout: 5))
        app.buttons["reset"].click()
        // The alert's button, wherever macOS puts it (sheet or dialog).
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Reset'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no confirmation")
        confirm.click()
        XCTAssertTrue(element("tile.trySample").waitForExistence(timeout: 10), "not back on the first run")
        XCTAssertFalse(element("tile.sample").exists)
        XCTAssertFalse(element("tile.all").exists)
        XCTAssertTrue(element("tile.lightroom").button("Choose library").exists)
    }

    /// M12-02: at the smallest window all four Settings sections show without
    /// scrolling, and Acknowledgements lists GRDB, Anton, Playfair Display and
    /// Natural Earth with their licence texts. The window goes back to its size after.
    @MainActor func testAboutFitsAtMinimumWindowAndShowsAcknowledgements() {
        // The main window by its title: the system Colors panel can be a window too.
        let window = app.windows.matching(NSPredicate(format: "title == 'Album Aster'")).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let before = window.frame
        // Drag the bottom-right corner far up and left; the window stops at its minimum size.
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: -600, dy: -400)))
        let small = window.frame
        defer {
            let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
            corner.press(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: before.width - small.width, dy: before.height - small.height)))
        }
        XCTAssertEqual(small.width, 1240, accuracy: 2, "window did not shrink to its minimum width")
        XCTAssertLessThanOrEqual(small.height, 720 + 40, "window did not shrink to its minimum height")

        app.buttons["settings"].click()
        XCTAssertTrue(app.staticTexts["settings.title"].waitForExistence(timeout: 5))
        for id in ["accent.Cyan", "reset", "acknowledgements.open"] {
            let element = app.buttons[id]
            XCTAssertTrue(element.exists, "\(id) missing")
            XCTAssertTrue(window.frame.contains(element.frame), "\(id) is outside the window")
        }
        for id in ["about.version", "about.privacy"] {
            let text = app.staticTexts[id]
            XCTAssertTrue(text.exists, "\(id) missing")
            XCTAssertTrue(window.frame.contains(text.frame), "\(id) is outside the window")
        }
        XCTAssertEqual(app.staticTexts["about.privacy"].value as? String, "Nothing leaves this Mac")
        XCTAssertTrue((app.staticTexts["about.version"].value as? String ?? "").hasPrefix("Album Aster · Version "))

        app.buttons["acknowledgements.open"].click()
        XCTAssertTrue(app.staticTexts["acknowledgements.title"].waitForExistence(timeout: 5))
        for name in ["GRDB", "Anton", "Playfair Display", "Natural Earth"] {
            XCTAssertTrue(app.staticTexts["acknowledgement.\(name)"].exists, "\(name) missing")
        }
        func texts(containing text: String) -> Int {
            app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@", text)).count
        }
        XCTAssertEqual(texts(containing: "Permission is hereby granted, free of charge"), 1, "GRDB's MIT notice")
        XCTAssertEqual(texts(containing: "SIL OPEN FONT LICENSE Version 1.1"), 2, "both fonts' OFL text")
        XCTAssertEqual(texts(containing: "public domain"), 1, "Natural Earth")
        app.buttons["acknowledgements.done"].click()
        XCTAssertTrue(app.staticTexts["acknowledgements.title"].waitForNonExistence(timeout: 5))
        app.buttons["back"].click()
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 5))
    }
}

/// M13-02: Settings › About names the distribution. Run it in each configuration:
/// Debug and Release are the App Store build, Direct is the direct download
/// (`scripts/test-distribution.sh` does both). The test target is built with the
/// same compilation condition as the app, so it knows which line to expect.
/// Read-only: it opens Settings and goes back. Outside Debug `-isolated` is ignored
/// and the app shows what it has scanned on this Mac.
final class AlbumAsterDistributionUITests: XCTestCase {
    #if DISTRIBUTION_DIRECT
    private static let expectedSuffix = " · Direct download"
    /// M23-03: Check for Updates… exists in the Direct build only.
    private static let checksForUpdates = true
    #else
    private static let expectedSuffix = ""
    private static let checksForUpdates = false
    #endif

    @MainActor func testAboutNamesTheDistribution() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = Self.cleanLaunch + ["-isolated"]
        app.launch()
        defer { app.terminate() }

        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 10))
        app.buttons["settings"].click()
        let version = app.staticTexts["about.version"]
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        let line = try XCTUnwrap(version.value as? String)
        let pattern = "^Album Aster · Version [0-9.]+ \\([0-9]+\\)" + NSRegularExpression.escapedPattern(for: Self.expectedSuffix) + "$"
        XCTAssertNotNil(line.range(of: pattern, options: .regularExpression), "About reads \"\(line)\"")
        // M23-03: the link beside the version, in the Direct build only. Not pressed.
        XCTAssertEqual(app.descendants(matching: .any)["about.checkForUpdates"].exists, Self.checksForUpdates,
                       "Check for updates in About")
        app.buttons["back"].click()
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 5))
        // M23-03: Album Aster › Check for Updates…, in the Direct build only. The menu is
        // opened to look and closed with Escape; the item is never pressed.
        let appMenu = app.menuBars.menuBarItems["Album Aster"]
        XCTAssertTrue(appMenu.waitForExistence(timeout: 5))
        appMenu.click()
        XCTAssertTrue(appMenu.menuItems["About Album Aster"].waitForExistence(timeout: 5), "the app menu did not open")
        XCTAssertEqual(appMenu.menuItems["Check for Updates…"].exists, Self.checksForUpdates, "Check for Updates… in the app menu")
        app.typeKey(.escape, modifierFlags: [])
    }
}
