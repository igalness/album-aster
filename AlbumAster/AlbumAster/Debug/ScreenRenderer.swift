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

    /// The screens sent for review: one per screen of the app.
    static func reviewScreens(library: Library) async -> [Screen] {
        let window = CGSize(width: 1280, height: 820)
        var screens = [
            Screen(name: "00-design-reference", size: CGSize(width: 1280, height: 1560), view: AnyView(DesignReferenceSheet())),
            Screen(name: "01-sources", size: window, view: AnyView(SourcesView(library: library))),
        ]
        guard let record = library.lightroom.record else { return screens }
        for statistic in Statistic.standard {
            let model = StatisticsModel(store: library.store, sourceId: record.id, sourceName: "Lightroom", selected: statistic)
            await model.load()
            let name = String(format: "%02d-%@-%@", statistic.number + 1, statistic.id, model.chartStyle(for: statistic).rawValue)
            screens.append(Screen(name: name, size: window, view: AnyView(StatisticsView(model: model))))
        }
        // Appearance (M2-06), then the same screens in another accent to show it applies everywhere.
        let appearance = Appearance(defaults: UserDefaults(suiteName: "render-appearance")!)
        screens.append(Screen(name: "12-appearance", size: CGSize(width: 1280, height: 820),
                              view: AnyView(AppearanceView(appearance: appearance))))
        let safelight = AccentColors(rgb: AccentPreset.safelight.rgb)
        let picked = Appearance(defaults: UserDefaults(suiteName: "render-appearance-safelight")!)
        picked.accentChoice = .preset(.safelight)
        screens.append(Screen(name: "13-appearance-safelight", size: window, view: AnyView(AppearanceView(appearance: picked)), accent: safelight))
        screens.append(Screen(name: "14-sources-safelight", size: window, view: AnyView(SourcesView(library: library)), accent: safelight))
        let cameras = StatisticsModel(store: library.store, sourceId: record.id, sourceName: "Lightroom", selected: Statistic.standard[1])
        await cameras.load()
        screens.append(Screen(name: "15-cameras-safelight", size: window, view: AnyView(StatisticsView(model: cameras)), accent: safelight))

        // Focal lengths with the Tamron 24-70 picked (M2-05).
        let tamron = StatisticsModel(store: library.store, sourceId: record.id, sourceName: "Lightroom",
                                     selected: Statistic.standard[5])
        await tamron.load()
        tamron.lens = "TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N"
        await tamron.loadFocalLengths()
        screens.append(Screen(name: "10-focalLengths-tamron-24-70", size: window, view: AnyView(StatisticsView(model: tamron))))
        return screens
    }

    enum RenderError: Error {
        case noImage(String)
    }
}
