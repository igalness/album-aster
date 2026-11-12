import AsterCore
import SwiftUI

/// Step one: the grid of sources, as in `design/boards/Main.dc.html`.
struct SourcesView: View {
    let library: Library
    var openStatistics: (Int64, String) -> Void = { _, _ in }
    var openAppearance: () -> Void = {}

    @Environment(\.accentColors) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            header
            headline
            grid
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 28, leading: 36, bottom: 24, trailing: 36))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
    }

    private var header: some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                AsterMark(size: 26)
                Text("Album Aster").displayText(20).tracking(0.8)
            }
            Spacer()
            HStack(spacing: 10) {
                GlyphView(glyph: .lock, size: 14, lineWidth: 2, color: Theme.inkSecondary)
                Text("Nothing leaves this Mac").labelText(12, weight: .regular, tracking: 0.12).foregroundStyle(Theme.inkSecondary)
                Button(action: openAppearance) {
                    HStack(spacing: 8) {
                        Circle().fill(accent.accent).frame(width: 12, height: 12)
                        Text("Appearance").labelText(12, tracking: 0.12)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: Theme.minHitTarget)
                    .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 12)
            }
        }
    }

    private var headline: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Choose a").font(Typography.serif(34))
                Text("Source").headlineText(112).foregroundStyle(accent.accent).padding(.top, 8)
            }
            Spacer()
            HStack(spacing: 18) {
                GlyphView(glyph: .crosshair, size: 44, lineWidth: 1.5)
                Text("Scan a library or a folder, then open it to see how you really shoot.")
                    .font(Typography.body(13)).foregroundStyle(Theme.inkSecondary)
                    .lineSpacing(3).frame(maxWidth: 260, alignment: .leading)
            }
            .padding(.bottom, 14)
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 16)], spacing: 16) {
            SourceTile(library: library, state: library.lightroom, number: 1, openStatistics: openStatistics)
            ApplePhotosTile()
            ForEach(Array(library.folders.enumerated()), id: \.element.id) { index, folder in
                SourceTile(library: library, state: folder, number: index + 3, openStatistics: openStatistics)
            }
            AddFolderTile { library.chooseFolder() }
        }
    }
}

// MARK: tiles

/// A square tile: number and big icon on top, name, status and actions below.
private struct Tile<Actions: View>: View {
    let number: String
    let glyph: Glyph
    let name: String
    let status: String
    var progress: Double?? = nil
    var filled = false
    var remove: (() -> Void)? = nil
    @ViewBuilder var actions: Actions

    @Environment(\.accentColors) private var accent

    var body: some View {
        let ink = filled ? Theme.panelInk : Theme.ink
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(number).font(Typography.display(22))
                    if let remove {
                        Button("Remove", action: remove)
                            .buttonStyle(.plain)
                            .labelText(11, tracking: 0.1)
                            .foregroundStyle(filled ? Theme.panelInkSecondary : Theme.inkSecondary)
                            .frame(minHeight: 28)
                            .contentShape(Rectangle())
                            .help("Removes this folder's photos from Album Aster. Nothing on disk changes.")
                    }
                }
                Spacer()
                GlyphView(glyph: glyph, size: 84, lineWidth: 1.3, color: ink)
            }
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: 8) {
                Text(name).displayText(34).lineLimit(1).minimumScaleFactor(0.6)
                if let progress {
                    ProgressBar(fraction: progress)
                }
                Text(status).font(Typography.body(13))
                    .foregroundStyle(filled ? Theme.panelInkSecondary : Theme.inkSecondary)
                    .lineLimit(2)
                actions.padding(.top, 2)
            }
        }
        .foregroundStyle(ink)
        .padding(20)
        .square()
        .background(filled ? Theme.panel : Color.clear)
        .overlay { if !filled { Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth) } }
    }
}

/// The 6-point bar from the boards. `nil` fraction shows an empty track
/// until the total is known.
private struct ProgressBar: View {
    let fraction: Double?
    @Environment(\.accentColors) private var accent

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.rule)
                Rectangle().fill(accent.accent).frame(width: geometry.size.width * (fraction ?? 0))
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Scan progress")
        .accessibilityValue(fraction.map { "\(Int($0 * 100)) percent" } ?? "starting")
    }
}

/// A Lightroom library or folder tile: choose, scan with progress, then Rescan and Open.
private struct SourceTile: View {
    let library: Library
    let state: Library.SourceState
    let number: Int
    let openStatistics: (Int64, String) -> Void

    private var glyph: Glyph { state.kind == .lightroom ? .lightroom : .folder }
    private var numberText: String { String(format: "%02d", number) }

    var body: some View {
        switch state.phase {
        case .scanning(let progress):
            Tile(number: numberText, glyph: glyph, name: state.name, status: Self.scanningStatus(progress, kind: state.kind),
                 progress: .some(progress?.fraction)) {
                TileButton("Cancel", style: .outline) { library.cancelScan(state.id) }
            }
        case .failed(let message) where state.record == nil:
            Tile(number: numberText, glyph: glyph, name: state.name, status: message) {
                TileButton(state.url == nil ? "Choose library" : "Scan again", style: .accent) {
                    state.url == nil ? library.chooseLightroomLibrary() : library.scan(state.id)
                }
            }
        default:
            if let record = state.record {
                Tile(number: numberText, glyph: glyph, name: state.name, status: Self.scannedStatus(state), filled: true,
                     remove: state.kind == .folder ? { library.removeFolder(state.id) } : nil) {
                    HStack(spacing: 8) {
                        TileButton("Rescan", style: .outlineDark) { library.scan(state.id) }
                        TileButton("Open", style: .ground, arrow: true) { openStatistics(record.id, state.name) }
                    }
                }
            } else if state.kind == .lightroom {
                Tile(number: numberText, glyph: glyph, name: state.name, status: "Library not chosen yet") {
                    TileButton("Choose library", style: .accent) { library.chooseLightroomLibrary() }
                }
            } else {
                Tile(number: numberText, glyph: glyph, name: state.name, status: "Folder · not scanned yet",
                     remove: { library.removeFolder(state.id) }) {
                    TileButton("Scan", style: .accent) { library.scan(state.id) }
                }
            }
        }
    }

    static func scanningStatus(_ progress: ImportProgress?, kind: Library.Kind) -> String {
        guard let progress else { return kind == .lightroom ? "Copying the catalog…" : "Looking for photos…" }
        let read = progress.itemsRead.formatted()
        if let total = progress.expectedTotal { return "Reading · \(read) of \(total.formatted()) items" }
        return "Reading · \(read) items"
    }

    static func scannedStatus(_ state: Library.SourceState) -> String {
        if case .failed(let message) = state.phase { return message }
        var parts = ["\(state.photoCount.formatted()) photos"]
        if state.kind == .folder, state.videoCount > 0 { parts.append("\(state.videoCount.formatted()) videos") }
        if let when = state.record?.importedAt.flatMap({ try? Date($0, strategy: .iso8601) }) {
            parts.append("scanned " + Self.relativeDay(when))
        }
        return parts.joined(separator: " · ")
    }

    static func relativeDay(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today" }
        if calendar.isDateInYesterday(date) { return "yesterday" }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

/// Apple Photos arrives in M3; the tile is listed but cannot be used yet.
private struct ApplePhotosTile: View {
    var body: some View {
        Tile(number: "02", glyph: .applePhotos, name: "Apple Photos", status: "Coming in the next build") {
            TileButton("Scan", style: .accent) {}.disabled(true)
        }
        .opacity(0.45)
    }
}

/// The last tile: adds a folder with the open dialog. Folders can also be dropped anywhere.
private struct AddFolderTile: View {
    let add: () -> Void

    var body: some View {
        Button(action: add) {
            VStack(spacing: 14) {
                GlyphView(glyph: .add, size: 72, lineWidth: 1.5)
                Text("Add folder").displayText(28)
                Text("or drop one anywhere").font(Typography.body(13)).foregroundStyle(Theme.inkSecondary)
            }
            .padding(20)
            .square()
            .overlay(Rectangle().stroke(Theme.dashedBorder, style: StrokeStyle(lineWidth: Theme.ruleWidth, dash: [6, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.ink)
    }
}

extension View {
    /// Fills a square as wide as the space offered.
    func square() -> some View {
        Color.clear.aspectRatio(1, contentMode: .fit).overlay { self.frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
}

// MARK: buttons

struct TileButton: View {
    enum Style { case accent, ground, outline, outlineDark }

    let title: String
    let style: Style
    var arrow = false
    let action: () -> Void

    @Environment(\.accentColors) private var accent
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, style: Style, arrow: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.style = style
        self.arrow = arrow
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).labelText(13, tracking: 0.08)
                if arrow {
                    Spacer()
                    Text("→").font(Typography.body(13, weight: .semibold)).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: Theme.minHitTarget)
            .foregroundStyle(foreground)
            .background(background)
            .overlay { if let border { Rectangle().stroke(border, lineWidth: Theme.ruleWidth) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var foreground: Color {
        switch style {
        case .accent: accent.onAccent
        case .ground: Theme.ink
        case .outline: Theme.ink
        case .outlineDark: Theme.panelInk
        }
    }

    private var background: Color {
        switch style {
        case .accent: accent.accent
        case .ground: Theme.ground
        case .outline, .outlineDark: .clear
        }
    }

    private var border: Color? {
        switch style {
        case .outline: Theme.ink
        case .outlineDark: Theme.panelInk
        default: nil
        }
    }
}
