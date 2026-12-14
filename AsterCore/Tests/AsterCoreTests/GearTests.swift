import Foundation
import GRDB
import Testing
@testable import AsterCore

/// M28-03: My gear in the core. The marks (what the user still owns) and their memory, the one
/// new query (per camera and per lens: photos, first and last dated day), the gear list in its
/// two views, the "ago" wording and the pick for today, all with "today" as a parameter.
private func day(_ key: String) -> Day { Day(key: key)! }

// MARK: days and the wording

@Suite struct GearWordingTests {
    @Test func days() {
        #expect(Day(key: "2026-12-07") == Day(year: 2026, month: 12, day: 7))
        #expect(Day(key: "2026-12-07")?.key == "2026-12-07")
        #expect(Day(key: "2026-13-01") == nil && Day(key: "2026-02-30") == nil && Day(key: "26-12-07") == nil && Day(key: "") == nil)
        #expect(day("2026-12-07").days(since: day("2026-11-06")) == 31)
        #expect(day("2024-03-01").days(since: day("2024-02-28")) == 2)
        #expect(day("2025-03-01").days(since: day("2025-02-28")) == 1)
        #expect(day("2020-01-01") < day("2020-01-02") && day("2019-12-31") < day("2020-01-01"))
    }

    /// TODAY, YESTERDAY, N DAYS AGO (2 to 30), N MONTHS AGO (1 to 23), then the year; NO DATE.
    @Test(arguments: [
        ("2026-12-07", "Today"), ("2026-12-06", "Yesterday"), ("2026-12-05", "2 days ago"),
        ("2026-11-07", "30 days ago"), ("2026-11-06", "1 month ago"), ("2026-10-06", "2 months ago"),
        ("2025-01-07", "23 months ago"), ("2025-01-08", "22 months ago"), ("2024-12-07", "2024"), ("2024-12-08", "23 months ago"),
        ("2016-05-01", "2016"),
    ])
    func lastUsedWording(last: String, words: String) {
        let today = day("2026-12-07")
        #expect(LastUsed(day(last), today: today).text == words, "\(last)")
    }

    @Test func noDateAndFuture() {
        #expect(LastUsed(nil, today: day("2026-12-07")).text == "No date")
        #expect(LastUsed(nil, today: day("2026-12-07")) == .noDate)
        // A day after today never reaches the wording (the query leaves it out); if it did, it reads today.
        #expect(LastUsed(day("2027-01-01"), today: day("2026-12-07")) == .today)
    }

    /// M29-00f: the panel's line. A year reads "Last used in 2017", as VoiceOver says it; the
    /// list's column keeps the year alone. The other wordings are the list's.
    @Test(arguments: [
        ("2026-12-07", "Last used today"), ("2026-12-06", "Last used yesterday"), ("2026-12-05", "Last used 2 days ago"),
        ("2025-10-06", "Last used 14 months ago"), ("2017-03-01", "Last used in 2017"),
    ])
    func thePanelsLine(last: String, words: String) {
        let used = LastUsed(day(last), today: day("2026-12-07"))
        #expect(used.panelText == words, "\(last)")
        #expect(used.spoken == words.lowercased(), "\(last)")
    }

    @Test func thePanelsLineWithNoDate() {
        #expect(LastUsed.noDate.panelText == "No dated photo")
        #expect(LastUsed.year(2017).text == "2017")
    }

    @Test func monthsAtTheEndOfAMonth() {
        // 31 days back from the first of March lands in January: a whole month at least.
        #expect(LastUsed(day("2025-01-29"), today: day("2025-03-01")).text == "1 month ago")
        #expect(LastUsed(day("2025-01-31"), today: day("2025-03-31")).text == "2 months ago")
        #expect(LastUsed(day("2025-01-31"), today: day("2025-03-30")).text == "1 month ago")
    }
}

// MARK: the phone's own lens

@Suite struct DeviceLensTests {
    @Test(arguments: [
        ("iPhone 13 · main", true), ("iPhone 15 Pro · telephoto", true), ("iPad Pro (12.9-inch) · front", true),
        ("XF23mmF2 R WR", false), ("iPhone lens adapter", false), ("85.0 mm f/1.8", false), ("Pixel 7 · main", false),
    ])
    func isAPhonesOrTabletsOwnLens(name: String, own: Bool) {
        #expect(CleanUp.isDeviceLens(name) == own, "\(name)")
    }
}

// MARK: the marks and their memory

@Suite struct OwnedGearMemoryTests {
    private func defaults() -> (UserDefaults, String) {
        let domain = "OwnedGearMemoryTests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: domain)!, domain)
    }

    @Test func roundTrip() {
        let (defaults, domain) = defaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        let memory = OwnedGearMemory(defaults: defaults)
        #expect(memory.load().marks.isEmpty)
        var owned = OwnedGear()
        owned.set(GearMark(kind: .camera, name: "Fujifilm · X-T5"), owned: true)
        owned.set(GearMark(kind: .lens, name: "XF23mmF2 R WR"), owned: true)
        owned.set(GearMark(kind: .camera, name: "Nikon · D610"), owned: true)
        owned.set(GearMark(kind: .camera, name: "Nikon · D610"), owned: false)
        memory.save(owned)
        #expect(OwnedGearMemory.key == "ownedGear")
        let read = OwnedGearMemory(defaults: defaults).load()
        #expect(read == owned)
        #expect(read.marks == [GearMark(kind: .camera, name: "Fujifilm · X-T5"), GearMark(kind: .lens, name: "XF23mmF2 R WR")])
        #expect(read.contains(GearMark(kind: .lens, name: "XF23mmF2 R WR")))
        #expect(!read.contains(GearMark(kind: .camera, name: "XF23mmF2 R WR")))
        // Nothing ticked: nothing stored.
        memory.save(OwnedGear())
        #expect(defaults.object(forKey: OwnedGearMemory.key) == nil)
    }

    /// Fields and kinds this version does not know are not lost: a mark is read with them, and
    /// written back with them; an entry it cannot read at all is written back as it was.
    @Test func nothingLostOnUnknownFields() throws {
        let (defaults, domain) = defaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        let stored: [[String: Any]] = [
            ["kind": "camera", "name": "Fujifilm · X-T5", "since": "2019-04"],
            ["kind": "flash", "name": "EF-60"],
            ["kind": "lens", "name": "XF23mmF2 R WR"],
            ["note": "no kind"],
        ]
        defaults.set(try JSONSerialization.data(withJSONObject: stored), forKey: OwnedGearMemory.key)
        let memory = OwnedGearMemory(defaults: defaults)
        var owned = memory.load()
        #expect(owned.marks == [GearMark(kind: .camera, name: "Fujifilm · X-T5"), GearMark(kind: .lens, name: "XF23mmF2 R WR")])
        owned.set(GearMark(kind: .camera, name: "Nikon · Z f"), owned: true)
        memory.save(owned)
        let data = try #require(defaults.data(forKey: OwnedGearMemory.key))
        let written = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(written.contains { $0["kind"] as? String == "camera" && $0["name"] as? String == "Fujifilm · X-T5" && $0["since"] as? String == "2019-04" })
        #expect(written.contains { $0["kind"] as? String == "flash" && $0["name"] as? String == "EF-60" })
        #expect(written.contains { $0["note"] as? String == "no kind" })
        #expect(written.contains { $0["kind"] as? String == "camera" && $0["name"] as? String == "Nikon · Z f" })
        #expect(written.count == 5)
        // Unticking a mark drops it with its own fields; the rest stay.
        owned.set(GearMark(kind: .camera, name: "Fujifilm · X-T5"), owned: false)
        memory.save(owned)
        let again = try #require(try JSONSerialization.jsonObject(with: defaults.data(forKey: OwnedGearMemory.key)!) as? [[String: Any]])
        #expect(again.count == 4 && !again.contains { $0["name"] as? String == "Fujifilm · X-T5" })
    }

    @Test func unreadableDataIsNoMarks() {
        let (defaults, domain) = defaults()
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(Data("not json".utf8), forKey: OwnedGearMemory.key)
        #expect(OwnedGearMemory(defaults: defaults).load().marks.isEmpty)
        defaults.set("a string", forKey: OwnedGearMemory.key)
        #expect(OwnedGearMemory(defaults: defaults).load().marks.isEmpty)
    }

    @Test func resetForgetsTheMarks() throws {
        let store = try MediaStore.inMemory()
        let (defaults, domain) = defaults()
        var owned = OwnedGear()
        owned.set(GearMark(kind: .camera, name: "Fujifilm · X-T5"), owned: true)
        OwnedGearMemory(defaults: defaults).save(owned)
        defaults.set(true, forKey: "smallerOpen.cameras")
        try AppReset.run(store: store, defaults: defaults, domain: domain)
        #expect(defaults.object(forKey: OwnedGearMemory.key) == nil)
        #expect(defaults.object(forKey: "smallerOpen.cameras") == nil)
        #expect(OwnedGearMemory(defaults: UserDefaults(suiteName: domain)!).load().marks.isEmpty)
    }
}

// MARK: the query and the list, on invented stores with chosen dates

@Suite struct GearListTests {
    private func photo(_ id: String, _ date: String?, make: String = "FUJIFILM", model: String, lens: String? = nil,
                       kind: MediaKind = .photo) -> MediaItem {
        var item = MediaItem(sourceItemId: id, kind: kind)
        item.captureDate = date
        item.makeRaw = make
        item.modelRaw = model
        item.lens = lens
        return item
    }

    private func store(_ items: [MediaItem]) throws -> (MediaStore, FilterSet) {
        let store = try MediaStore.inMemory()
        let id = try store.importSource(ListSource(location: "/invented", items: items)).sourceId
        return (store, FilterSet(sourceIds: [id]))
    }

    let today = day("2026-12-07")

    /// Per camera and per lens: photos, first and last dated day. Undated photos and days after
    /// today count as photos, not towards the days; videos are not counted; a date range is ignored.
    @Test func theQuery() throws {
        let (store, filters) = try store([
            photo("1", "2019-04-02T10:00:00", model: "X-T5", lens: "XF23mmF2 R WR"),
            photo("2", "2024-11-30T23:59:59", model: "X-T5", lens: "XF23mmF2 R WR"),
            photo("3", nil, model: "X-T5", lens: "XF35mmF1.4 R"),
            photo("4", "2027-02-01T08:00:00", model: "X-T5", lens: "XF35mmF1.4 R"),
            photo("5", "2026-12-07T07:00:00", make: "Apple", model: "iPhone 13", lens: "iPhone 13 back camera 5.1mm f/1.6"),
            photo("6", "2026-12-08T07:00:00", make: "Apple", model: "iPhone 13", lens: "iPhone 13 front camera 2.71mm f/2.2"),
            photo("7", "2020-01-01T00:00:00", model: "X-T5", lens: "XF23mmF2 R WR", kind: .video),
            photo("8", "1974-05-05T00:00:00", model: "X100V"),
            photo("9", "2021", model: "X100V"),
        ])
        var ranged = filters
        ranged.dateRange = DateRange(first: Month(key: "2026-01")!, last: Month(key: "2026-12")!)
        let uses = try Statistics(store: store).gearUse(filters: ranged, today: today)
        let byName = Dictionary(uniqueKeysWithValues: uses.map { ("\($0.kind.rawValue) \($0.name)", $0) })
        #expect(byName["camera Fujifilm · X-T5"]?.photos == 4)
        #expect(byName["camera Fujifilm · X-T5"]?.first == day("2019-04-02"))
        #expect(byName["camera Fujifilm · X-T5"]?.last == day("2024-11-30"))
        #expect(byName["camera Apple · iPhone 13"]?.photos == 2)
        #expect(byName["camera Apple · iPhone 13"]?.last == day("2026-12-07"))
        #expect(byName["camera Fujifilm · X100V"]?.photos == 2)
        #expect(byName["camera Fujifilm · X100V"]?.first == nil && byName["camera Fujifilm · X100V"]?.last == nil)
        #expect(byName["lens XF23mmF2 R WR"]?.photos == 2)
        #expect(byName["lens XF35mmF1.4 R"]?.photos == 2)
        #expect(byName["lens XF35mmF1.4 R"]?.last == nil)
        #expect(byName["lens iPhone 13 · main"]?.photos == 1)
        #expect(uses.count == 7)
    }

    /// All found: cameras, then lenses, most photos first, ties by name; no phone's own lens.
    /// Mine: ticked only, longest unused first, undated last.
    @Test func theTwoViews() throws {
        let (store, filters) = try store(
            (0..<5).map { photo("a\($0)", "2025-06-0\($0 + 1)T10:00:00", model: "X-T5", lens: "XF23mmF2 R WR") }
            + (0..<3).map { photo("b\($0)", "2019-01-0\($0 + 1)T10:00:00", make: "NIKON CORPORATION", model: "NIKON D610", lens: "85.0 mm f/1.8") }
            + (0..<3).map { photo("c\($0)", "2026-11-0\($0 + 1)T10:00:00", make: "Apple", model: "iPhone 13", lens: "iPhone 13 back camera 5.1mm f/1.6") }
            + [photo("d", nil, model: "X100V")]
        )
        let uses = try Statistics(store: store).gearUse(filters: filters, today: today)
        var owned = OwnedGear()
        for mark in [GearMark(kind: .camera, name: "Fujifilm · X-T5"), GearMark(kind: .camera, name: "Fujifilm · X100V"),
                     GearMark(kind: .lens, name: "85.0 mm f/1.8"), GearMark(kind: .camera, name: "Canon · EOS R5")] {
            owned.set(mark, owned: true)
        }
        let list = GearList(uses: uses, owned: owned)
        // Equal photos by the name shown: D610 before iPhone 13.
        #expect(list.cameras.map(\.label) == ["X-T5", "D610", "iPhone 13", "X100V"])
        #expect(list.lenses.map(\.name) == ["XF23mmF2 R WR", "85.0 mm f/1.8"])
        #expect(list.cameras.first { $0.name == "Apple · iPhone 13" }?.isPhoneOrTablet == true)
        #expect(list.cameras.first { $0.name == "Nikon · D610" }?.isPhoneOrTablet == false)
        #expect(list.cameras.first { $0.name == "Fujifilm · X-T5" }?.secondLine == "Fujifilm · mirrorless")
        // M29-00f: the same line on the panel; a lens's from the brand of the cameras it is used on.
        #expect(list.cameras.first { $0.name == "Fujifilm · X-T5" }?.secondLine(lensBrand: "Nikon") == "Fujifilm · mirrorless")
        #expect(list.lenses.first { $0.name == "85.0 mm f/1.8" }?.secondLine(lensBrand: "Nikon") == "On Nikon cameras")
        #expect(list.lenses.first { $0.name == "85.0 mm f/1.8" }?.secondLine(lensBrand: nil) == nil)
        #expect(list.cameras.filter(\.ticked).map(\.name).sorted() == ["Fujifilm · X-T5", "Fujifilm · X100V"])
        // Mine: the D610's lens (2019), the X-T5 (2025), the X100V (no date) last; the R5 is not in this source.
        #expect(list.mine.map(\.name) == ["85.0 mm f/1.8", "Fujifilm · X-T5", "Fujifilm · X100V"])
        #expect(list.mine.allSatisfy { $0.ticked })
        #expect(list.row(GearMark(kind: .lens, name: "85.0 mm f/1.8"))?.kind == .lens)
        #expect(list.opensOnMine && !GearList(uses: uses, owned: OwnedGear()).opensOnMine)
    }

    /// The pick: ticked, found, dated, last used 30 days ago or more, not a phone or tablet;
    /// oldest last use first, then fewer photos, then name. Another steps through and comes round.
    @Test func thePick() throws {
        let (store, filters) = try store(
            (0..<4).map { photo("a\($0)", "2025-06-01T10:00:00", model: "X-T5", lens: "XF23mmF2 R WR") }
            + (0..<2).map { photo("b\($0)", "2025-06-01T12:00:00", model: "X100V") }
            + [photo("c", "2019-01-01T10:00:00", make: "NIKON CORPORATION", model: "NIKON D610", lens: "85.0 mm f/1.8")]
            + [photo("d", "2026-11-07T10:00:00", model: "X-E4")]
            + [photo("e", "2026-11-08T10:00:00", model: "X-S10")]
            + [photo("f", "2015-01-01T10:00:00", make: "Apple", model: "iPhone 6")]
            + [photo("g", nil, model: "X-Pro3")]
        )
        let uses = try Statistics(store: store).gearUse(filters: filters, today: today)
        var owned = OwnedGear()
        for name in ["Fujifilm · X-T5", "Fujifilm · X100V", "Nikon · D610", "Fujifilm · X-E4", "Fujifilm · X-S10", "Apple · iPhone 6", "Fujifilm · X-Pro3"] {
            owned.set(GearMark(kind: .camera, name: name), owned: true)
        }
        owned.set(GearMark(kind: .lens, name: "XF23mmF2 R WR"), owned: true)
        let list = GearList(uses: uses, owned: owned)
        guard case .pick(let pick) = list.takeOut(today: today) else {
            Issue.record("a pick")
            return
        }
        // D610 (2019); then 1 June 2025: X100V (2 photos) before X-T5 and the XF23 (4 each, by name);
        // the X-E4 exactly 30 days ago; not the X-S10 (29 days), the iPhone 6 or the undated X-Pro3.
        let names = ["Nikon · D610", "Fujifilm · X100V", "Fujifilm · X-T5", "XF23mmF2 R WR", "Fujifilm · X-E4"]
        #expect(pick.candidates.map(\.name) == names)
        #expect(pick.today.name == "Nikon · D610")
        #expect(pick.today.firstYear == 2019 && pick.today.lastUsed(today: today).text == "2019")
        #expect((0..<7).map { pick.candidate(at: $0).name } == names + names.prefix(2))
        #expect(pick.position(at: 0) == "1 of 5" && pick.position(at: 1) == "2 of 5" && pick.position(at: 5) == "1 of 5")
        #expect(pick.next(after: 4) == 0 && pick.next(after: 1) == 2)
        // Another day, the same pick: it changes only when the gear is used or the ticks change.
        guard case .pick(let tomorrow) = list.takeOut(today: day("2026-12-08")) else {
            Issue.record("a pick tomorrow")
            return
        }
        #expect(tomorrow.today.name == "Nikon · D610")
        #expect(tomorrow.candidates.contains { $0.name == "Fujifilm · X-S10" })
    }

    /// The four cases with no pick, and the source with no camera details at all.
    @Test func noPick() throws {
        let (store, filters) = try store([
            photo("1", "2026-12-01T10:00:00", model: "X-T5", lens: "XF23mmF2 R WR"),
            photo("2", "2016-12-01T10:00:00", make: "Apple", model: "iPhone 13", lens: "iPhone 13 back camera 5.1mm f/1.6"),
            photo("3", "2016-12-01T10:00:00", make: "Apple", model: "iPad Pro"),
        ])
        let uses = try Statistics(store: store).gearUse(filters: filters, today: today)
        func takeOut(_ marks: [GearMark]) -> TakeOut {
            var owned = OwnedGear()
            for mark in marks { owned.set(mark, owned: true) }
            return GearList(uses: uses, owned: owned).takeOut(today: today)
        }
        #expect(takeOut([]) == .nothingTicked)
        #expect(takeOut([GearMark(kind: .camera, name: "Fujifilm · X-T5"), GearMark(kind: .lens, name: "XF23mmF2 R WR")]) == .allUsedRecently)
        #expect(takeOut([GearMark(kind: .camera, name: "Apple · iPhone 13"), GearMark(kind: .camera, name: "Apple · iPad Pro")]) == .onlyPhonesAndTablets)
        #expect(takeOut([GearMark(kind: .camera, name: "Nikon · D610")]) == .noneFound)
        // A phone and a camera used this week: everything was used, the phone is never picked.
        #expect(takeOut([GearMark(kind: .camera, name: "Apple · iPhone 13"), GearMark(kind: .camera, name: "Fujifilm · X-T5")]) == .allUsedRecently)
        #expect(TakeOut.nothingTicked.message == "Tick the cameras and lenses you still own. A pick for today appears here.")
        #expect(TakeOut.allUsedRecently.message == "Nothing is gathering dust. Everything you own was used in the last 30 days.")
        #expect(TakeOut.onlyPhonesAndTablets.message == "Phones and tablets are never picked. Tick a camera or a lens.")
        #expect(TakeOut.noneFound.message == "None of your gear has photos in this source.")

        let (empty, none) = try self.store([photo("1", "2020-01-01T10:00:00", make: "", model: "")])
        let nothing = GearList(uses: try Statistics(store: empty).gearUse(filters: none, today: today), owned: OwnedGear())
        #expect(nothing.isEmpty && nothing.takeOut(today: today) == .noCameraDetails)
    }

    /// A mark for gear the source does not have changes nothing in its list.
    @Test func aMarkForGearNotHereChangesNothing() throws {
        let (store, filters) = try store([photo("1", "2020-01-01T10:00:00", model: "X-T5", lens: "XF23mmF2 R WR")])
        let uses = try Statistics(store: store).gearUse(filters: filters, today: today)
        var owned = OwnedGear()
        owned.set(GearMark(kind: .camera, name: "Nikon · D610"), owned: true)
        let marked = GearList(uses: uses, owned: owned), plain = GearList(uses: uses, owned: OwnedGear())
        #expect(marked.cameras == plain.cameras && marked.lenses == plain.lenses)
        #expect(marked.mine.isEmpty)
    }

    /// Up to 500 rows a group, then how many more.
    @Test func fiveHundredAGroup() throws {
        let (store, filters) = try store((0..<503).map { photo("\($0)", "2020-01-01T10:00:00", model: "Model \($0)") })
        let list = GearList(uses: try Statistics(store: store).gearUse(filters: filters, today: today), owned: OwnedGear())
        #expect(list.cameras.count == GearList.groupLimit && list.camerasBeyond == 3 && list.lensesBeyond == 0)
    }
}

// MARK: on the fixture and the sample library

@Suite struct GearAgainstTheStatisticsTests {
    let store: MediaStore
    let sources: [(name: String, filters: FilterSet)]
    let today = day("2026-12-07")

    init() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        store = try MediaStore.inMemory()
        let fixture = try store.importSource(LightroomSource(library: Fixture.library, workingDirectory: temp.url)).sourceId
        let sample = try store.importSource(SampleSource()).sourceId
        sources = [("fixture", FilterSet(sourceIds: [fixture])), ("sample", FilterSet(sourceIds: [sample])),
                   ("both", FilterSet(sourceIds: [fixture, sample]))]
    }

    /// Each row's count is the Cameras or Lenses statistic's at all time, for the same source; its
    /// first and last day are a direct count; no phone's own lens is listed, every other lens is.
    @Test func countsAndDaysAgreeWithTheStatistics() throws {
        let statistics = Statistics(store: store)
        for source in sources {
            let uses = try statistics.gearUse(filters: source.filters, today: today)
            let list = GearList(uses: uses, owned: OwnedGear())
            let cameras = try statistics.groupedCounts(.camera, filters: source.filters).filter { !$0.isUnknown }
            let lenses = try statistics.groupedCounts(.lensName, filters: source.filters).filter { !$0.isUnknown }
            #expect(Set(list.cameras.map(\.name)) == Set(cameras.map(\.key)), "\(source.name)")
            #expect(Set(list.lenses.map(\.name)) == Set(lenses.map(\.key).filter { !CleanUp.isDeviceLens($0) }), "\(source.name)")
            for row in list.cameras + list.lenses {
                let groups = row.kind == .camera ? cameras : lenses
                #expect(row.photos == groups.first { $0.key == row.name }.map { Int($0.value) }, "\(source.name) \(row.name)")
                let (first, last) = try direct(row, filters: source.filters)
                #expect(row.first == first && row.last == last, "\(source.name) \(row.name)")
            }
            #expect(!list.cameras.isEmpty && !list.lenses.isEmpty, "\(source.name)")
        }
    }

    /// The oldest and newest day of a camera's or lens's photos, with SQL written here.
    private func direct(_ row: GearList.Row, filters: FilterSet) throws -> (Day?, Day?) {
        let key = row.kind == .camera ? Dimension.camera.keyExpression : Dimension.lensName.keyExpression
        let ids = filters.sourceIds!.sorted()
        let sql = """
            SELECT substr(m.capture_date, 1, 10) AS d FROM media_item m
            WHERE m.media_kind = 'photo' AND m.source_id IN (\(ids.map { _ in "?" }.joined(separator: ","))) AND \(key) = ?
            """
        let days = try store.writer.read { db in
            try String?.fetchAll(db, sql: sql, arguments: StatementArguments(ids.map { $0 as any DatabaseValueConvertible } + [row.name]))
        }.compactMap { $0.flatMap(Day.init(key:)) }.filter { $0 <= today && $0.year >= 1975 }
        return (days.min(), days.max())
    }

    /// Ticks change nothing on statistics 01 to 08: they live in the settings, and no query reads them.
    @Test func ticksChangeNoStatistic() throws {
        let statistics = Statistics(store: store)
        func everything() throws -> [StatisticSummary] {
            try sources.flatMap { source in
                try Statistic.standard.flatMap { statistic in
                    try statistic.charts.map { chart in
                        StatisticSummary(groups: try statistics.groupedCounts(statistic.dimension(lens: nil), filters: source.filters),
                                         statistic: statistic, chart: chart)
                    }
                }
            }
        }
        let before = try everything()
        let domain = "GearAgainstTheStatisticsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        var owned = OwnedGear()
        for row in GearList(uses: try statistics.gearUse(filters: sources[2].filters, today: today), owned: owned).cameras {
            owned.set(GearMark(kind: row.kind, name: row.name), owned: true)
        }
        OwnedGearMemory(defaults: defaults).save(owned)
        #expect(try everything() == before)
        // And the gear list itself: a tick changes only the ticks.
        let plain = GearList(uses: try statistics.gearUse(filters: sources[2].filters, today: today), owned: OwnedGear())
        let ticked = GearList(uses: try statistics.gearUse(filters: sources[2].filters, today: today), owned: owned)
        #expect(plain.cameras.map(\.name) == ticked.cameras.map(\.name) && ticked.cameras.allSatisfy { $0.ticked })
    }
}
