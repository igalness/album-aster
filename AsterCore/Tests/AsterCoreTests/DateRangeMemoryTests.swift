import Foundation
import Testing
@testable import AsterCore

/// M14-05: one range per source and one for All sources, kept between launches.
@Suite struct DateRangeMemoryTests {
    let defaults: UserDefaults
    let suite: String

    init() {
        suite = "DateRangeMemoryTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
    }

    private func month(_ key: String) -> Month { Month(key: key)! }

    @Test func eachSourceAndAllSourcesKeepTheirOwn() {
        let memory = DateRangeMemory(defaults: defaults)
        let a = DateRange(first: month("2019-03"), last: month("2021-08"))
        let b = DateRange(first: nil, last: month("2015-12"))
        let all = DateRange(first: month("2020-01"), last: nil)
        memory.save(a, for: 1)
        memory.save(b, for: 2)
        memory.save(all, for: nil)
        #expect(memory.range(for: 1) == a)
        #expect(memory.range(for: 2) == b)
        #expect(memory.range(for: nil) == all)
        #expect(memory.range(for: 3) == nil)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func keptAcrossLaunches() {
        DateRangeMemory(defaults: defaults).save(DateRange(first: month("2019-03"), last: nil), for: 7)
        let relaunched = DateRangeMemory(defaults: UserDefaults(suiteName: suite)!)
        // The open end is stored as open, so it still reaches the newest photo after a rescan.
        #expect(relaunched.range(for: 7) == DateRange(first: month("2019-03"), last: nil))
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func allTimeIsStoredAsNothing() {
        let memory = DateRangeMemory(defaults: defaults)
        memory.save(DateRange(first: month("2019-03"), last: nil), for: 1)
        memory.save(nil, for: 1)
        #expect(memory.range(for: 1) == nil)
        #expect(defaults.object(forKey: DateRangeMemory.key(for: 1)) == nil)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func removedSourcesAreForgotten() {
        let memory = DateRangeMemory(defaults: defaults)
        for id: Int64 in [1, 2, 3] { memory.save(DateRange(first: month("2019-03"), last: nil), for: id) }
        memory.save(DateRange(first: month("2020-03"), last: nil), for: nil)
        defaults.set("kept", forKey: "chartStyle.brands")
        memory.forgetAll(except: [2])
        #expect(memory.range(for: 1) == nil)
        #expect(memory.range(for: 2) != nil)
        #expect(memory.range(for: 3) == nil)
        // All sources and other settings stay.
        #expect(memory.range(for: nil) != nil)
        #expect(defaults.string(forKey: "chartStyle.brands") == "kept")
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func anUnreadableEntryIsAllTime() {
        defaults.set(Data("not json".utf8), forKey: DateRangeMemory.key(for: 4))
        #expect(DateRangeMemory(defaults: defaults).range(for: 4) == nil)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func resetForgetsThemAll() throws {
        let memory = DateRangeMemory(defaults: defaults)
        memory.save(DateRange(first: month("2019-03"), last: nil), for: 1)
        memory.save(DateRange(first: month("2019-03"), last: nil), for: nil)
        try AppReset.run(store: try MediaStore.inMemory(), defaults: defaults, domain: suite)
        let after = DateRangeMemory(defaults: UserDefaults(suiteName: suite)!)
        #expect(after.range(for: 1) == nil)
        #expect(after.range(for: nil) == nil)
    }
}
