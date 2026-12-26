#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

extension AppDelegate {
    /// Launch options for checking the app from the command line. Debug builds
    /// only: a Release build ignores them.
    @MainActor func runDebugLaunchOptions() {
        guard let library else { return }
        let arguments = CommandLine.arguments
        // The M3-04 Apple Photos measurement. Asks for access, measures, prints, quits.
        if arguments.contains("-measurePhotos") {
            Task.detached {
                let access = await PhotoKitLibrary.requestAccess()
                FileHandle.standardError.write(Data("Album Aster: Photos access \(access)\n".utf8))
                if access == .full || access == .limited {
                    FileHandle.standardError.write(Data("Album Aster: measurement\n\(PhotoKitMeasurement.run())\nAlbum Aster: measurement done\n".utf8))
                }
                exit(0)
            }
            return
        }
        // The M11-02 iCloud estimate on this Mac's photo library, as a first scan would run it. Prints, quits.
        if arguments.contains("-measureICloudEstimate") {
            Task.detached {
                let access = await PhotoKitLibrary.requestAccess()
                FileHandle.standardError.write(Data("Album Aster: Photos access \(access)\n".utf8))
                guard access == .full else { exit(1) }
                let ids = PhotoKitLibrary.fetchAssets().filter { $0.kind == .photo }.map(\.id)
                let start = ContinuousClock.now
                let estimate = ICloudEstimate.run(ids: ids)
                let line = "Album Aster: iCloud estimate over \(ids.count) photos in \(ContinuousClock.now - start): local \(estimate.local), iCloud only \(estimate.notLocal), unreadable \(estimate.failed), share \(estimate.notLocalShare), sheet \(ICloudSheet.shows(estimate: estimate, readsDatabase: true, isLinked: false, declined: false))\n"
                FileHandle.standardError.write(Data(line.utf8))
                exit(0)
            }
            return
        }
        // Add the sample library at launch.
        if arguments.contains("-addSample") { library.addSample() }
        // M15-07: add a folder of invented photos at launch (isolated runs only).
        if arguments.contains("-addInventedFolder"), LaunchEnvironment.isolated { library.addInventedFolder() }
        // M19-01: a scanned Lightroom tile from the core's synthetic fixture (isolated runs only).
        if arguments.contains("-addFixtureLightroom"), LaunchEnvironment.isolated { library.addFixtureLightroom() }
        // M28-05: the large invented library as a folder, for the Smaller items UI test.
        if arguments.contains("-addLargeInventedFolder"), LaunchEnvironment.isolated { library.addLargeInventedFolder() }
        // Scan Apple Photos at launch (pass one, then pass two).
        if arguments.contains("-scanApplePhotos") { library.scanApplePhotos() }
        // Show an error state without causing it, e.g. -simulate photos-denied.
        if let index = arguments.firstIndex(of: "-simulate"), index + 1 < arguments.count {
            library.simulate(arguments[index + 1])
        }
        // Time loading the statistics of every source, then quit.
        if arguments.contains("-timeStatistics") {
            Task { @MainActor [library] in
                for (id, name) in [(nil, "All sources")] + library.scannedSources.map({ ($0.record?.id, $0.name) }) {
                    let model = StatisticsModel(store: library.store, sourceId: id, sourceName: name)
                    let start = ContinuousClock.now
                    let watch = Task { @MainActor in
                        while model.summary(for: model.selected) == nil { try? await Task.sleep(for: .milliseconds(5)) }
                        return ContinuousClock.now - start
                    }
                    await model.load()
                    let all = ContinuousClock.now - start
                    FileHandle.standardError.write(Data("Album Aster: statistics \(name): first \(await watch.value), all \(all)\n".utf8))
                }
                exit(0)
            }
            return
        }
        // M14-03: time a re-count while a range handle moves, for All sources and each source, then quit.
        if arguments.contains("-timeRange") {
            Task.detached { [store = library.store] in
                let ids: [Int64?] = [nil] + ((try? store.sources()) ?? []).map(\.id)
                for id in ids {
                    let name = id.map { id in (try? store.sources())?.first { $0.id == id }?.name ?? "\(id)" } ?? "All sources"
                    FileHandle.standardError.write(Data("Album Aster: re-count \(name)\n\(StatisticsModel.timeRecounts(store: store, sourceId: id))\n".utf8))
                }
                exit(0)
            }
            return
        }
        // M19-01: the same re-count timing on an invented store the size of a large real one
        // (about 88,000 photos over three sources), never anyone's own photos. Isolated runs only;
        // with -keepIsolated the invented store is made once and reused.
        // M28-02: one range tick with "Smaller items" open on the large invented store.
        if arguments.contains("-timeSmallerOpen"), LaunchEnvironment.isolated {
            Task { @MainActor [store = library.store] in
                FileHandle.standardError.write(Data("Album Aster: range tick with Smaller items\n\(await SmallerItemsTiming.run(store: store))\n".utf8))
                exit(0)
            }
            return
        }
        // M29-05: My gear's speed on the large invented store.
        if arguments.contains("-timeGear"), LaunchEnvironment.isolated {
            Task { @MainActor [store = library.store] in
                FileHandle.standardError.write(Data("Album Aster: My gear\n\(await GearTiming.run(store: store))\n".utf8))
                exit(0)
            }
            return
        }
        // M29-00g: one range tick cut into its steps, and the count on its own.
        if arguments.contains("-timeTickParts"), LaunchEnvironment.isolated {
            Task { @MainActor [store = library.store] in
                FileHandle.standardError.write(Data("Album Aster: range tick parts\n\(await RangeTickTiming.run(store: store))\n".utf8))
                exit(0)
            }
            return
        }
        if arguments.contains("-timeLargeStore"), LaunchEnvironment.isolated {
            Task.detached { [store = library.store] in
                let start = ContinuousClock.now
                try? LargeInventedSource.addAll(to: store)
                let photos = ((try? store.sources()) ?? []).reduce(0) { $0 + ((try? store.itemCount(inSource: $1.id, kind: .photo)) ?? 0) }
                FileHandle.standardError.write(Data("Album Aster: invented store, \(photos) photos, ready in \(ContinuousClock.now - start)\n".utf8))
                // M21-01: only the ticks of a drag on a split chart, every pair, for repeated runs.
                // M23-05: only the ticks of a drag on an Over time chart, for repeated runs.
                if arguments.contains("-onlyOverTimeRecounts") {
                    FileHandle.standardError.write(Data("Album Aster: over time re-count All sources\n\(StatisticsModel.timeOverTimeRecounts(store: store, sourceId: nil))\n".utf8))
                    if let sample = try? store.importSource(SampleSource()).sourceId {
                        FileHandle.standardError.write(Data("Album Aster: over time re-count sample\n\(StatisticsModel.timeOverTimeRecounts(store: store, sourceId: sample))\n".utf8))
                    }
                    exit(0)
                }
                // M32-05: only the plain ticks of a drag, every statistic (Apertures against Focal lengths).
                if arguments.contains("-onlyRecounts") {
                    FileHandle.standardError.write(Data("Album Aster: re-count All sources\n\(StatisticsModel.timeRecounts(store: store, sourceId: nil, runs: 21))\n".utf8))
                    exit(0)
                }
                if arguments.contains("-onlySplitRecounts") {
                    FileHandle.standardError.write(Data("Album Aster: split re-count All sources\n\(StatisticsModel.timeSplitRecounts(store: store, sourceId: nil))\n".utf8))
                    exit(0)
                }
                // M21-00b: counting a statistic's splits ahead: what it costs the plain chart, what it gives.
                if arguments.contains("-onlyCountAhead") {
                    let ahead = await StatisticsModel.timeCountAhead(store: store, sourceId: nil)
                    FileHandle.standardError.write(Data("Album Aster: counting ahead, All sources\n\(ahead)\n".utf8))
                    exit(0)
                }
                if arguments.contains("-onlySplitChoice") {
                    let choice = await StatisticsModel.timeSplitChoice(store: store, sourceId: nil)
                    FileHandle.standardError.write(Data("Album Aster: choose a split and release, All sources\n\(choice)\n".utf8))
                    exit(0)
                }
                FileHandle.standardError.write(Data("Album Aster: re-count All sources\n\(StatisticsModel.timeRecounts(store: store, sourceId: nil))\n".utf8))
                // M19-04: split re-counts, on the invented store and on the sample library.
                FileHandle.standardError.write(Data("Album Aster: split re-count All sources\n\(StatisticsModel.timeSplitRecounts(store: store, sourceId: nil))\n".utf8))
                // M20-00: choosing a split, and letting go of a handle on a split chart, on the screen's model.
                let choice = await StatisticsModel.timeSplitChoice(store: store, sourceId: nil)
                FileHandle.standardError.write(Data("Album Aster: choose a split and release, All sources\n\(choice)\n".utf8))
                if let sample = try? store.importSource(SampleSource()).sourceId {
                    FileHandle.standardError.write(Data("Album Aster: split re-count sample\n\(StatisticsModel.timeSplitRecounts(store: store, sourceId: sample))\n".utf8))
                }
                exit(0)
            }
            return
        }
        // M15-07: the UI test's flow without the UI (isolated runs only): the sample and a folder
        // of invented photos; the folder gets a stack and the sample none; the switch off leaves
        // nothing on disk; on again picks a new set. Prints PASS or FAIL, then quits.
        if arguments.contains("-checkTilePhotos"), LaunchEnvironment.isolated {
            Task { @MainActor [library] in
                var failures: [String] = []
                func check(_ ok: Bool, _ what: String) {
                    FileHandle.standardError.write(Data("  \(ok ? "ok  " : "FAIL") \(what)\n".utf8))
                    if !ok { failures.append(what) }
                }
                library.addSample()
                library.addInventedFolder()
                await library.waitForScans()
                await library.tilePhotos.waitForPicks()
                let tiles = library.tilePhotos
                let folder = library.folders.first?.record?.id
                check(folder.flatMap { tiles.stack(for: $0) }?.images.count == 3, "the folder tile has a stack of three")
                check(folder.map { tiles.files.saved(for: $0).count } == 3, "three photos saved for the folder")
                check(tiles.stack(for: library.sample.record?.id) == nil, "the sample keeps its icon")
                check(tiles.files.sourceIds == folder.map { [$0] }, "only the folder has saved photos")
                // The folder's disk goes away: a new pick reads nothing, and the saved set stays, with no notice.
                if let state = library.folders.first, let url = state.url {
                    let away = url.deletingLastPathComponent().appending(path: "away", directoryHint: .isDirectory)
                    try? FileManager.default.moveItem(at: url, to: away)
                    let before = tiles.stack(for: folder)?.id
                    tiles.pick(state, store: library.store)
                    await tiles.waitForPicks()
                    check(tiles.stack(for: folder)?.id == before && before != nil, "folder gone: the saved stack stays")
                    check(folder.map { tiles.files.saved(for: $0).count } == 3, "folder gone: the saved photos stay on disk")
                    check(library.notices.isEmpty, "folder gone: no notice")
                    try? FileManager.default.moveItem(at: away, to: url)
                }
                tiles.setEnabled(false, sources: library.realSources, store: library.store)
                check(tiles.stack(for: folder) == nil, "switch off: the folder shows its icon")
                check(tiles.files.isEmpty && !FileManager.default.fileExists(atPath: tiles.files.root.path), "switch off: no saved photo on disk")
                check(LaunchEnvironment.defaults.object(forKey: TilePhotos.enabledKey) as? Bool == false, "switch off: remembered")
                tiles.setEnabled(true, sources: library.realSources, store: library.store)
                await tiles.waitForPicks()
                check(folder.flatMap { tiles.stack(for: $0) }?.images.count == 3, "switch on: a stack again")
                if let id = library.folders.first?.id { library.removeFolder(id) }
                await library.waitForScans()
                check(tiles.files.isEmpty, "removing the folder deletes its photos")
                FileHandle.standardError.write(Data("checkTilePhotos: \(failures.isEmpty ? "PASS" : "FAIL \(failures)")\n".utf8))
                exit(failures.isEmpty ? 0 : 1)
            }
            return
        }
        // M16-04: the share image without the UI (isolated runs only): for every statistic of the
        // sample, with and without a range, the card's numbers are the screen's; a folder's card
        // never names it; the PNG is 2400 x 1800, Copy puts it on a pasteboard, the file stays in
        // the app's temporary folder and is cleaned up. Prints PASS or FAIL, then quits.
        // M21-00b: counting ahead without the UI (isolated runs only): for every allowed pair, on
        // the sample and on All sources, all time and two ranges, what was counted ahead is what
        // counting on demand gives, and choosing it draws at once; what discards it does. Prints
        // PASS or FAIL, then quits.
        if arguments.contains("-checkCountAhead"), LaunchEnvironment.isolated {
            Task { @MainActor [library] in
                let failures = await CountAheadCheck.run(library: library)
                FileHandle.standardError.write(Data("checkCountAhead: \(failures.isEmpty ? "PASS" : "FAIL \(failures)")\n".utf8))
                exit(failures.isEmpty ? 0 : 1)
            }
            return
        }
        // M36-04: a lens's page: its numbers, its fit, Back, and what opens and leaves it. PASS or FAIL.
        if arguments.contains("-checkLensPage"), LaunchEnvironment.isolated {
            Task { @MainActor in
                let failures = await LensPageCheck.run()
                FileHandle.standardError.write(Data("checkLensPage: \(failures.isEmpty ? "PASS" : "FAIL \(failures)")\n".utf8))
                exit(failures.isEmpty ? 0 : 1)
            }
            return
        }
        // M37-07: a split's legend and "mostly" lines: the forms chosen by arithmetic are the ones laid out. PASS or FAIL.
        if arguments.contains("-checkSplitForms"), LaunchEnvironment.isolated {
            Task { @MainActor in
                let failures = await SplitFormCheck.run()
                FileHandle.standardError.write(Data("checkSplitForms: \(failures.isEmpty ? "PASS" : "FAIL \(failures)")\n".utf8))
                exit(failures.isEmpty ? 0 : 1)
            }
            return
        }
        // M34-01: where the time goes from an input to its new frame, on the large invented store.
        if arguments.contains("-timeInteractions"), LaunchEnvironment.isolated {
            Task { @MainActor [store = library.store] in
                FileHandle.standardError.write(Data("Album Aster: interaction timing\n\(await InteractionTiming.run(store: store))\n".utf8))
                exit(0)
            }
            return
        }
        // M33-05: speed and size of Stops down on the large invented store.
        if arguments.contains("-timeStopsDown"), LaunchEnvironment.isolated {
            Task { @MainActor in
                FileHandle.standardError.write(Data("Album Aster: Stops down timing\n\(await StopsDownTiming.run())\n".utf8))
                exit(0)
            }
            return
        }
        // M32-02: every number and share card of Lenses, Focal ranges and Focal lengths, for
        // comparing with the same dump built at v1.4.0-build12 (isolated runs only).
        if arguments.contains("-dumpLensViews"), LaunchEnvironment.isolated {
            Task { @MainActor in
                await LensViewsDump.run()
                exit(0)
            }
            return
        }
        // M25-02: opening a saved view without the UI (isolated runs only): for views of every
        // kind, split, range and lens, on the sample and on All sources, a model that opens the
        // view and a fresh model on which the same choices are made by hand end alike, numbers,
        // settings and share image included; parts that do not fit are skipped. PASS or FAIL.
        if arguments.contains("-checkSavedViews"), LaunchEnvironment.isolated {
            Task { @MainActor [library] in
                let failures = await SavedViewsCheck.run(library: library)
                FileHandle.standardError.write(Data("checkSavedViews: \(failures.isEmpty ? "PASS" : "FAIL \(failures)")\n".utf8))
                exit(failures.isEmpty ? 0 : 1)
            }
            return
        }
        // M40: what 1.6.1 made steady: removing while another source scans, rescans in turn after
        // Photos access is refused, and counts that cannot be read. PASS or FAIL.
        if arguments.contains("-checkStability"), LaunchEnvironment.isolated {
            Task { @MainActor [library] in
                let failures = await StabilityCheck.run(library: library)
                FileHandle.standardError.write(Data("checkStability: \(failures.isEmpty ? "PASS" : "FAIL \(failures)")\n".utf8))
                exit(failures.isEmpty ? 0 : 1)
            }
            return
        }
        if arguments.contains("-checkShareImage"), LaunchEnvironment.isolated {
            Task { @MainActor [library] in
                let failures = await ShareImageCheck.run(library: library)
                FileHandle.standardError.write(Data("checkShareImage: \(failures.isEmpty ? "PASS" : "FAIL \(failures)")\n".utf8))
                exit(failures.isEmpty ? 0 : 1)
            }
            return
        }
        // M17: clicks and keys on the real window without XCUI (isolated runs only): made
        // events sent to the app's own window, elements read from its own accessibility tree.
        if arguments.contains("-checkClicksAndKeys"), LaunchEnvironment.isolated {
            Task { @MainActor [library] in
                let failures = await InteractionCheck.run(library: library)
                FileHandle.standardError.write(Data("checkClicksAndKeys: \(failures.isEmpty ? "PASS" : "FAIL \(failures)")\n".utf8))
                exit(failures.isEmpty ? 0 : 1)
            }
            return
        }
        // M17-04: the relaunch half of the custom accent check (after -checkClicksAndKeys,
        // with -keepIsolated): the accent set before is still the one in use.
        if arguments.contains("-checkAccentKept"), LaunchEnvironment.keepsIsolated {
            Task { @MainActor in
                let failures = await CarriedOverChecks.accentKept()
                FileHandle.standardError.write(Data("checkAccentKept: \(failures.isEmpty ? "PASS" : "FAIL \(failures)")\n".utf8))
                exit(failures.isEmpty ? 0 : 1)
            }
            return
        }
        // M15-03: pick tile photos for every scanned source, print what was read and how fast, then quit. Saves nothing.
        if arguments.contains("-timeTilePhotos") {
            let sources = library.realSources.map { ($0.record!.id, $0.kind, $0.url, $0.name) }
            Task.detached { [store = library.store] in
                for (id, kind, url, name) in sources {
                    let start = ContinuousClock.now
                    let outcome = TilePhotos.pick(sourceId: id, kind: kind, url: url, store: store)
                    let what = switch outcome {
                    case .saved(let photos): "\(photos.count) photos, \(photos.map(\.count).reduce(0, +) / 1024) KB"
                    case .none: "no stack"
                    case .keep: "kept the saved set"
                    }
                    FileHandle.standardError.write(Data("Album Aster: tile photos \(name): \(what) in \(ContinuousClock.now - start)\n".utf8))
                }
                exit(0)
            }
            return
        }
        // M15-00: after a handle is let go and after Reset, how long until the label and
        // the chart showing agree on the new range, and until every statistic is current.
        if arguments.contains("-timeRelease") {
            Task { @MainActor [library] in
                if arguments.contains("parts") {
                    let store = library.store
                    let parts = await Task.detached { StatisticsModel.timeLoadParts(store: store, sourceId: nil) }.value
                    FileHandle.standardError.write(Data("Album Aster: load parts, All sources\n\(parts)\n".utf8))
                    exit(0)
                }
                for (id, name) in [(nil, "All sources")] + library.scannedSources.map({ ($0.record?.id, $0.name) }) {
                    let lines = await StatisticsModel.timeRelease(store: library.store, sourceId: id)
                    FileHandle.standardError.write(Data("Album Aster: release \(name)\n\(lines)\n".utf8))
                }
                exit(0)
            }
            return
        }
        // Rescan the remembered library at launch, to check the bookmark needs no dialog.
        if arguments.contains("-rescanLightroom") { library.scanLightroom() }
        guard ScreenRenderer.isRequested else { return }
        ScreenRenderer.run(accent: Appearance().colors) { [library] in
            // `-renderScreens m14` renders only the date range screens.
            if arguments.contains("m14") { return await ScreenRenderer.dateRangeScreens(library: library) }
            // `-renderScreens m15` renders the M15 screens.
            if arguments.contains("m15") { return await ScreenRenderer.m15Screens(library: library) }
            // `-renderScreens m16` renders the share cards, the sheet and the M16-01 tile fixes.
            if arguments.contains("m16") { return await ScreenRenderer.m16Screens() }
            // `-renderScreens m17` renders the share cards with layout B, and the store screenshots.
            if arguments.contains("m17") { return await ScreenRenderer.m17Screens() }
            // `-renderScreens m19` renders the M19 screens: every share card, and the split charts.
            if arguments.contains("m19") { return await ScreenRenderer.m19Screens() }
            // `-renderScreens m20` renders the M20 screens: the split charts, hover, edge cases and split cards.
            if arguments.contains("m20") { return await ScreenRenderer.m20Screens() }
            // `-renderScreens m21` renders the M21 screens: the "mostly" line, Lenses by Camera,
            // the new mark, and the store screenshots.
            if arguments.contains("m21") { return await ScreenRenderer.m21Screens() }
            if arguments.contains("m23") { return await ScreenRenderer.m23Screens() }
            // `-renderScreens m24` renders the M24 screens: the M23 set again, the list, hover, the
            // long lens names, no switch, and the Over time cards.
            if arguments.contains("m24") { return await ScreenRenderer.m24Screens() }
            if arguments.contains("m25") { return await ScreenRenderer.m25Screens() }
            // `-renderScreens m26` renders the M26 screens: hover at the minimum window, the Focal
            // range screens and cards again, the kept line, and the store screenshots.
            if arguments.contains("m26") { return await ScreenRenderer.m26Screens() }
            // `-renderScreens m28` renders the M28 screens: Smaller items open, and My gear.
            if arguments.contains("m28") { return await ScreenRenderer.m28Screens() }
            // `-renderScreens m29`: Smaller items opened the real way, and the rest of My gear.
            if arguments.contains("m29") { return await ScreenRenderer.m29Screens() }
            // `-renderScreens m30`: the pick after two ticks, prime and zoom lens picks, the strip with
            // each place chosen, and the 1.4.0 store screenshots (M30-03).
            if arguments.contains("m30") { return await ScreenRenderer.m30Screens() }
            // `-renderScreens m30b`: the Take out today panel with long names, at both sizes.
            if arguments.contains("m30b") { return await ScreenRenderer.m30bScreens() }
            // `-renderScreens m32`: the Lenses tab with each of its views, and Apertures.
            if arguments.contains("m32") { return await ScreenRenderer.m32Screens() }
            // `-renderScreens m33`: Stops down, its split, the rescan note, Apertures on the new sample.
            if arguments.contains("m33") { return await ScreenRenderer.m33Screens() }
            // `-renderScreens m36`: a lens's page, and Cameras split by Stops down (1.6.0).
            if arguments.contains("m36") { return await ScreenRenderer.m36Screens() }
            // `-renderScreens m38`: the 1.6.0 store screenshots, the listing's ten apart.
            if arguments.contains("m38") { return await ScreenRenderer.m38Screens() }
            // `-renderScreens m38b`: a lens's name on its page, on one line first, at three window sizes.
            if arguments.contains("m38b") { return await ScreenRenderer.m38bScreens() }
            // `-renderScreens m37`: a prime's and a phone lens's own pages, and the lens cards.
            if arguments.contains("m37") { return await ScreenRenderer.m37Screens() }
            // `-renderScreens m40`: the store that cannot be opened, and a source being removed (1.6.1).
            if arguments.contains("m40") { return ScreenRenderer.m40Screens() }
            // `-renderScreens m34`: the 1.5.0 store screenshots, and the M34 review fixes.
            if arguments.contains("m34") { return await ScreenRenderer.m34Screens() }
            return await ScreenRenderer.reviewScreens(library: library)
        }
    }
}
#endif
