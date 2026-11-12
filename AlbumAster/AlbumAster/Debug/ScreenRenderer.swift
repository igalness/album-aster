import AppKit
import AsterCore
import SwiftUI

/// Renders screens to PNG for review. Started by launching the app binary
/// with `-renderScreens`. The sandbox lets the app write only inside its own
/// container, so each PNG is written to standard output as one line,
/// `ASTER-PNG <name> <base64>`, for the caller to decode. The app quits when
/// done, or after a minute whatever happens.
@MainActor
enum ScreenRenderer {
    static let launchArgument = "-renderScreens"
    static let linePrefix = "ASTER-PNG"

    static var isRequested: Bool { CommandLine.arguments.contains(launchArgument) }

    struct Screen {
        let name: String
        let size: CGSize
        let view: AnyView
        /// Renders with this accent instead of the stored one.
        var accent: AccentColors?
    }

    /// Writes each screen to standard output as a PNG at twice its point size.
    static func render(_ screens: [Screen], accent: AccentColors) throws {
        for screen in screens {
            let content = screen.view
                .environment(\.accentColors, screen.accent ?? accent)
                .environment(\.colorScheme, .dark)
                .frame(width: screen.size.width, height: screen.size.height)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            guard let image = renderer.cgImage else { throw RenderError.noImage(screen.name) }
            let bitmap = NSBitmapImageRep(cgImage: image)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw RenderError.noImage(screen.name) }
            FileHandle.standardOutput.write(Data("\(linePrefix) \(screen.name) \(png.base64EncodedString())\n".utf8))
        }
    }

    /// Renders `screens()` and quits. A watchdog quits after 60 seconds.
    static func run(accent: AccentColors, screens: @escaping @MainActor () async throws -> [Screen]) {
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 60)
            FileHandle.standardError.write(Data("renderScreens: timed out\n".utf8))
            exit(3)
        }
        Task { @MainActor in
            do {
                try render(try await screens(), accent: accent)
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("renderScreens: \(error)\n".utf8))
                exit(1)
            }
        }
    }

    /// The screens sent for review, from the store the app itself uses. Each
    /// is the app's own view at the window's design size (1280 × 820).
    static func reviewScreens(library: Library) async -> [Screen] {
        let window = CGSize(width: 1280, height: 820)
        var screens = [
            Screen(name: "00-design-reference", size: CGSize(width: 1280, height: 1560), view: AnyView(DesignReferenceSheet())),
            Screen(name: "01-sources", size: window, view: AnyView(SourcesView(library: library))),
        ]
        guard let record = library.lightroom.record else { return screens }
        func model(_ index: Int, defaults: UserDefaults = .standard) async -> StatisticsModel {
            let model = StatisticsModel(store: library.store, sourceId: record.id, sourceName: "Lightroom",
                                        selected: Statistic.standard[index], defaults: defaults)
            await model.load()
            return model
        }

        // Every statistic in the chart style it opens with.
        for (index, statistic) in Statistic.standard.enumerated() {
            let shown = await model(index)
            let name = String(format: "%02d-%@-%@", statistic.number + 1, statistic.id, shown.chartStyle(for: statistic).rawValue)
            screens.append(Screen(name: name, size: window, view: AnyView(StatisticsView(model: shown))))
        }

        // The other style of every statistic that can switch (choices kept in a throwaway domain).
        let switched = UserDefaults(suiteName: "render-switched")!
        switched.removePersistentDomain(forName: "render-switched")
        for (index, statistic) in Statistic.standard.enumerated() where statistic.canSwitch {
            guard let other = statistic.charts.first(where: { $0 != statistic.defaultChart }) else { continue }
            let shown = await model(index, defaults: switched)
            shown.setChartStyle(other, for: statistic)
            screens.append(Screen(name: String(format: "%02d-%@-%@", statistic.number + 1, statistic.id, other.rawValue),
                                  size: window, view: AnyView(StatisticsView(model: shown))))
        }

        // Linked hover: the pointer over the D500 bar lights its list row and shows its numbers.
        let hovered = await model(1)
        hovered.hoveredKey = "Nikon · D500"
        screens.append(Screen(name: "10-cameras-hover-d500", size: window, view: AnyView(StatisticsView(model: hovered))))

        // Focal lengths with the Tamron 24-70 picked (M2-05).
        let tamron = await model(5)
        tamron.lens = "TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N"
        await tamron.loadFocalLengths()
        screens.append(Screen(name: "11-focalLengths-tamron-24-70", size: window, view: AnyView(StatisticsView(model: tamron))))

        // Appearance (M2-06), then other screens in another accent to show it applies everywhere.
        let stored = Appearance(defaults: UserDefaults(suiteName: "render-appearance")!)
        stored.accentChoice = .default
        screens.append(Screen(name: "12-appearance", size: window, view: AnyView(AppearanceView(appearance: stored)),
                              accent: stored.colors))
        let safelight = Appearance(defaults: UserDefaults(suiteName: "render-appearance-safelight")!)
        safelight.accentChoice = .preset(.safelight)
        screens.append(Screen(name: "13-appearance-safelight", size: window,
                              view: AnyView(AppearanceView(appearance: safelight)), accent: safelight.colors))
        screens.append(Screen(name: "14-sources-safelight", size: window,
                              view: AnyView(SourcesView(library: library)), accent: safelight.colors))
        screens.append(Screen(name: "15-cameras-safelight", size: window,
                              view: AnyView(StatisticsView(model: await model(1))), accent: safelight.colors))
        return screens
    }

    enum RenderError: Error {
        case noImage(String)
    }
}
