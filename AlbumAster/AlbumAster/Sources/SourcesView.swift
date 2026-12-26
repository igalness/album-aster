import AsterCore
import SwiftUI

/// Step one: the grid of sources, as in `design/boards/Main.dc.html`.
struct SourcesView: View {
    let library: Library
    /// Opens one source's statistics, or all sources' with `nil`.
    var openStatistics: (Int64?, String) -> Void = { _, _ in }
    var openSettings: () -> Void = {}

    /// Scroll when the tiles do not fit; off for rendered screenshots, which cannot scroll.
    var scrolls = true
    /// The tile the arrow keys have selected (M17-02), kept by the window so it is
    /// still there on coming back from a source's statistics.
    var selection: Binding<Int?> = .constant(nil)

    @Environment(\.accentColors) private var accent
    /// Return on the selected tile: each change asks the selected tile to do what a click does.
    @State private var activation = 0
    @State private var columns = 1
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            header
            headline
            ForEach(library.notices.prefix(2)) { notice in
                NoticeBanner(notice: notice, perform: { library.perform(notice) }, dismiss: { library.dismiss(notice) })
            }
            if scrolls {
                ScrollViewReader { proxy in
                    ScrollView { grid }.scrollIndicators(.automatic)
                        .onChange(of: selection.wrappedValue) { _, index in
                            if let index { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(Self.tileId(index)) } }
                        }
                }
            } else {
                grid
                Spacer(minLength: 0)
            }
        }
        // M16-01: with photos on the tiles, every tile is as tall as one with a stack from the first frame.
        .environment(\.tilesReserveStack, library.tilePhotos.isEnabled)
        .padding(EdgeInsets(top: 28, leading: 36, bottom: 24, trailing: 36))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
        // M17-02: arrows move a visible selection between tiles; Return does what a click does.
        .focusable(interactions: .edit)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { press in
            handle(press.key) ? .handled : .ignored
        }
        .onAppear { focused = true }
        .onChange(of: tileCount) { _, count in
            if let index = selection.wrappedValue, index >= count { selection.wrappedValue = count > 0 ? count - 1 : nil }
        }
    }

    static func tileId(_ index: Int) -> String { "tile-\(index)" }

    /// Tiles in the grid, in order: All sources (with two or more scanned), Lightroom,
    /// Apple Photos, the folders, the sample, Add folder, and Try the sample on a first run.
    private var tileCount: Int {
        (library.realSources.count >= 2 ? 1 : 0) + 2 + library.folders.count + (showsSample ? 1 : 0) + 1 + (showsTrySample ? 1 : 0)
    }
    private var showsSample: Bool { library.sample.record != nil || library.sample.isScanning }
    private var showsTrySample: Bool { library.realSources.isEmpty && library.sample.record == nil && !library.sample.isScanning }

    /// Moves the selection, or asks the selected tile to act. The first arrow
    /// press selects the first tile; up and down move a row, stopping at the edges.
    private func handle(_ key: KeyEquivalent) -> Bool {
        let count = tileCount
        guard count > 0 else { return false }
        guard let current = selection.wrappedValue, current < count else {
            if key == .return { return false }
            selection.wrappedValue = 0
            return true
        }
        switch key {
        case .return:
            activation += 1
            return true
        case .leftArrow: selection.wrappedValue = max(current - 1, 0)
        case .rightArrow: selection.wrappedValue = min(current + 1, count - 1)
        case .upArrow: if current - columns >= 0 { selection.wrappedValue = current - columns }
        case .downArrow:
            // The tile below, or the last tile when the row below is shorter.
            if current + columns < count { selection.wrappedValue = current + columns }
            else if current / columns < (count - 1) / columns { selection.wrappedValue = count - 1 }
        default: return false
        }
        return true
    }

    /// The tile at `index`: whether the arrows have selected it, and Return's requests.
    private func place<Tile: View>(_ tile: Tile, _ index: Int) -> some View {
        tile.id(Self.tileId(index))
            // On the tile's own accessibility element, so VoiceOver and checks read it.
            .accessibilityAddTraits(selection.wrappedValue == index ? .isSelected : [])
            .environment(\.tileSelected, selection.wrappedValue == index)
            .environment(\.tileActivation, activation)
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
                Button(action: openSettings) {
                    HStack(spacing: 8) {
                        Circle().fill(accent.accent).frame(width: 12, height: 12)
                        Text("Settings").labelText(12, tracking: 0.12)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: Theme.minHitTarget)
                    .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings")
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
        let all = library.realSources.count >= 2 ? 1 : 0
        let folders = library.folders.count
        return TileGrid {
            if all == 1 {
                place(AllSourcesTile(library: library) { openStatistics(nil, "All sources") }
                    .accessibilityElement(children: .contain).accessibilityIdentifier("tile.all"), 0)
            }
            place(SourceTile(library: library, state: library.lightroom, number: 1, openStatistics: openStatistics)
                .accessibilityElement(children: .contain).accessibilityIdentifier("tile.lightroom"), all)
            place(ApplePhotosTile(library: library, openStatistics: openStatistics)
                .accessibilityElement(children: .contain).accessibilityIdentifier("tile.applePhotos"), all + 1)
            ForEach(Array(library.folders.enumerated()), id: \.element.id) { index, folder in
                place(SourceTile(library: library, state: folder, number: index + 3, openStatistics: openStatistics)
                    .accessibilityElement(children: .contain).accessibilityIdentifier("tile.folder.\(index + 1)"), all + 2 + index)
            }
            if showsSample {
                place(SampleTile(library: library, number: library.folders.count + 3, openStatistics: openStatistics)
                    .accessibilityElement(children: .contain).accessibilityIdentifier("tile.sample"), all + 2 + folders)
            }
            place(AddFolderTile { library.chooseFolder() }
                .accessibilityIdentifier("tile.addFolder"), all + 2 + folders + (showsSample ? 1 : 0))
            // On a first run, a way to look around before connecting anything.
            if showsTrySample {
                place(TrySampleTile { library.addSample() }
                    .accessibilityIdentifier("tile.trySample"), all + 3 + folders)
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { columns = TileGrid().columns($0).count }
    }
}

// MARK: tiles

/// Tiles in rows (M9-03): as many 220-point columns as fit, and each row as
/// tall as its tallest tile, never shorter than square. Every tile in a row is
/// given the row's full height, so their buttons share one line at the bottom.
struct TileGrid: Layout {
    var minimumWidth: CGFloat = 220
    var spacing: CGFloat = 16

    func columns(_ width: CGFloat) -> (count: Int, width: CGFloat) {
        let count = max(1, Int((width + spacing) / (minimumWidth + spacing)))
        return (count, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
    }

    private func rowHeights(_ subviews: Subviews, columnWidth: CGFloat, count: Int) -> [CGFloat] {
        stride(from: 0, to: subviews.count, by: count).map { start in
            subviews[start..<min(start + count, subviews.count)].reduce(columnWidth) { tallest, tile in
                max(tallest, tile.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height)
            }
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? (minimumWidth * 5 + spacing * 4)
        let (count, columnWidth) = columns(width)
        let heights = rowHeights(subviews, columnWidth: columnWidth, count: count)
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (count, columnWidth) = columns(bounds.width)
        let heights = rowHeights(subviews, columnWidth: columnWidth, count: count)
        var y = bounds.minY
        for (row, height) in heights.enumerated() {
            for column in 0..<count {
                let index = row * count + column
                guard index < subviews.count else { break }
                let x = bounds.minX + CGFloat(column) * (columnWidth + spacing)
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: columnWidth, height: height))
            }
            y += height + spacing
        }
    }
}

/// A tile in three zones (M9-03): number and icon pinned to the top, buttons
/// pinned to the bottom, and between them the name on one line and the status
/// on two, cut short with an ellipsis (the full status is in the tooltip). The
/// status always keeps room for two lines, so names line up across a row too.
private struct Tile<Actions: View>: View {
    let number: String
    let glyph: Glyph
    let name: String
    let status: String
    var progress: Double?? = nil
    var filled = false
    var remove: (() -> Void)? = nil
    var removeHelp = "Removes this folder's photos from Album Aster. Nothing in the folder changes."
    /// The source's photos (M15-04), in place of the large icon.
    var stack: TilePhotos.Stack? = nil
    /// What a click anywhere on the tile does (M17-02): open a scanned source's
    /// statistics, or what the main button does. `nil`: the tile does nothing.
    var primary: (() -> Void)? = nil
    @ViewBuilder var actions: Actions

    @Environment(\.accentColors) private var accent
    @Environment(\.tilesHovered) private var shownHovered
    @Environment(\.tilesReserveStack) private var reservesStack
    @State private var hovering = false

    var body: some View {
        let ink = filled ? Theme.panelInk : Theme.ink
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(number).font(Typography.display(22))
                        .accessibilityRemoveTraits(.isButton)
                    if let remove {
                        Button("Remove", action: remove)
                            .buttonStyle(.plain)
                            .labelText(11, tracking: 0.1)
                            .foregroundStyle(filled ? Theme.panelInkSecondary : Theme.inkSecondary)
                            .frame(minHeight: 28)
                            .contentShape(Rectangle())
                            .help(removeHelp)
                            .fixedSize()
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                if let stack {
                    PhotoStack(stack: stack, glyph: glyph, spread: hovering || shownHovered)
                } else {
                    GlyphView(glyph: glyph, size: 68, lineWidth: 1.3, color: ink)
                        // M16-01: the stack's height whether or not photos arrive, so rows never
                        // grow a moment after launch and buttons never move under the pointer.
                        .frame(height: reservesStack ? PhotoStack.size.height : nil, alignment: .top)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: 8) {
                Text(name).displayText(34).lineLimit(1).minimumScaleFactor(0.6).truncationMode(.middle)
                    .help(name)
                    // The tile's click makes its texts look like buttons to VoiceOver; they are text (M17-02).
                    .accessibilityRemoveTraits(.isButton)
                if let progress {
                    ProgressBar(fraction: progress)
                }
                Text(status).font(Typography.body(13))
                    .foregroundStyle(filled ? Theme.panelInkSecondary : Theme.inkSecondary)
                    .lineLimit(2, reservesSpace: true)
                    .truncationMode(.tail)
                    .help(status)
                    .accessibilityRemoveTraits(.isButton)
            }
            actions.padding(.top, 10)
        }
        .foregroundStyle(ink)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(filled ? Theme.panel : Color.clear)
        .overlay { if !filled { Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth) } }
        .modifier(TileInteraction(primary: primary, hovering: $hovering))
    }
}

/// A whole tile as one click target (M17-02). A click anywhere on it that is
/// not on one of its own buttons does `primary`: the buttons' own gestures win
/// over the tile's, so a click on one never also opens the tile. With hover
/// (an accent border) and pressed (dimmed) states, the arrow keys' selection
/// (an accent ring inside the border), and Return on the selected tile.
struct TileInteraction: ViewModifier {
    let primary: (() -> Void)?
    @Binding var hovering: Bool

    @Environment(\.accentColors) private var accent
    @Environment(\.tileSelected) private var selected
    @Environment(\.tileActivation) private var activation
    @Environment(\.tilesHovered) private var shownHovered
    @State private var pressed = false
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        let active = primary != nil
        content
            .overlay {
                if active, hovering || shownHovered { Rectangle().stroke(accent.accent, lineWidth: 2) }
            }
            .overlay {
                if selected { Rectangle().strokeBorder(accent.accent, lineWidth: 3).padding(5).accessibilityHidden(true) }
            }
            .opacity(pressed ? 0.8 : 1)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in pressed = CGRect(origin: .zero, size: size).contains(drag.location) }
                    .onEnded { drag in
                        pressed = false
                        if CGRect(origin: .zero, size: size).contains(drag.location) { primary?() }
                    },
                including: active ? .all : .subviews
            )
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .onChange(of: activation) { if selected { primary?() } }
            .accessibilityAction { primary?() }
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

/// M40-02: a source on its way out of the store; nothing to press until it has gone.
private struct RemovingTile: View {
    let number: String
    let glyph: Glyph
    let name: String
    let waits: Bool
    var stack: TilePhotos.Stack? = nil

    var body: some View {
        Tile(number: number, glyph: glyph, name: name, status: ScanActivity.removingStatus(waits: waits), stack: stack) { EmptyView() }
    }
}

/// A Lightroom library or folder tile: choose, scan with progress, then Rescan and Open.
private struct SourceTile: View {
    let library: Library
    let state: Library.SourceState
    let number: Int
    let openStatistics: (Int64?, String) -> Void

    private var glyph: Glyph { state.kind == .lightroom ? .lightroom : .folder }
    private var numberText: String { String(format: "%02d", number) }
    private var stack: TilePhotos.Stack? { library.tilePhotos.stack(for: state.record?.id) }

    var body: some View {
        switch state.phase {
        case .scanning(let progress):
            Tile(number: numberText, glyph: glyph, name: state.name, status: ScanActivity.scanningStatus(progress, kind: state.kind),
                 progress: .some(progress?.fraction), stack: stack, primary: openWhileScanning) {
                ScanningButtons(cancel: { library.cancelScan(state.id) }, open: openWhileScanning)
            }
        case .removing:
            RemovingTile(number: numberText, glyph: glyph, name: state.name, waits: library.otherScanRunning(than: state.id), stack: stack)
        case .failed(let message) where state.record == nil:
            let retry = { state.url == nil ? library.chooseLightroomLibrary() : library.scan(state.id) }
            Tile(number: numberText, glyph: glyph, name: state.name, status: message, primary: retry) {
                TileButton(state.url == nil ? "Choose library" : "Scan again", style: .accent, action: retry)
            }
        default:
            if let record = state.record {
                Tile(number: numberText, glyph: glyph, name: state.name, status: Self.scannedStatus(state), filled: true,
                     remove: state.kind == .folder ? { library.removeFolder(state.id) } : nil, stack: stack,
                     primary: { openStatistics(record.id, state.name) }) {
                    HStack(spacing: 8) {
                        TileButton("Rescan", style: .outlineDark) { library.rescanFromTile(state.id) }
                        TileButton("Open", style: .ground, arrow: true) { openStatistics(record.id, state.name) }
                    }
                }
            } else if state.kind == .lightroom {
                Tile(number: numberText, glyph: glyph, name: state.name, status: "Not connected · pick your Lightroom library",
                     primary: { library.chooseLightroomLibrary() }) {
                    TileButton("Choose library", style: .accent) { library.chooseLightroomLibrary() }
                }
            } else {
                Tile(number: numberText, glyph: glyph, name: state.name, status: "Folder · not scanned yet",
                     remove: { library.removeFolder(state.id) }, primary: { library.scan(state.id) }) {
                    TileButton("Scan", style: .accent) { library.scan(state.id) }
                }
            }
        }
    }

    /// A first scan can be opened once it has committed its first items (M10-01).
    private var openWhileScanning: (() -> Void)? {
        state.record.map { record in { openStatistics(record.id, state.name) } }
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

/// Apple Photos: pass one gives years and countries at once; pass two reads
/// camera details from each photo whose original is on this Mac, with Pause.
private struct ApplePhotosTile: View {
    let library: Library
    let openStatistics: (Int64?, String) -> Void

    var body: some View {
        let state = library.applePhotos
        let pass = library.headerPass
        let coverage = pass.coverage
        let limited = library.photosAccess == .limited ? "Selected photos only · " : ""
        let stack = library.tilePhotos.stack(for: state.record?.id)
        // M17-02: a click on a scanned tile opens its statistics.
        let open = state.record.map { record in { openStatistics(record.id, state.name) } }
        switch state.phase {
        case .scanning(let progress):
            Tile(number: "02", glyph: .applePhotos, name: "Apple Photos",
                 status: limited + ScanActivity.applePhotosStatus(progress),
                 progress: .some(progress?.fraction), stack: stack, primary: open) {
                ScanningButtons(cancel: { library.cancelScan(state.id) }, open: open)
            }
        case .failed(let message) where state.record == nil:
            Tile(number: "02", glyph: .applePhotos, name: "Apple Photos", status: message, primary: { library.scanApplePhotos() }) {
                TileButton("Scan again", style: .accent) { library.scanApplePhotos() }
            }
        default:
            if let record = state.record {
                let fraction = ScanActivity.camerasFraction(coverage)
                switch pass.status {
                case _ where library.photosAccessMissing:
                    // M16-01: scanned, but this copy of the app has no Photos access (another copy
                    // was given it, or it was turned off). Never asked for on its own; the tile
                    // says so calmly and offers the way back.
                    let declined = library.photosAccess == .denied
                    Tile(number: "02", glyph: .applePhotos, name: "Apple Photos",
                         status: "\(state.photoCount.formatted()) photos · "
                            + (declined ? "access is off in System Settings" : "allow access to show photos here"),
                         filled: true, stack: stack, primary: open) {
                        // As the iCloud details tile: the way back on its own line, so it reads whole at 220 points.
                        VStack(spacing: 8) {
                            if declined {
                                TileButton("Open Settings", style: .accent) { library.openPhotosSettings() }
                            } else {
                                TileButton("Allow access", style: .accent) { library.allowPhotosAccess() }
                            }
                            TileButton("Open", style: .ground, arrow: true) { openStatistics(record.id, state.name) }
                        }
                    }
                case _ where library.readingICloudDetails:
                    Tile(number: "02", glyph: .applePhotos, name: "Apple Photos",
                         status: ScanActivity.iCloudDetailsStatus, progress: .some(nil), stack: stack, primary: open) {
                        ScanningButtons(cancel: { library.cancelICloudDetails() }, open: { openStatistics(record.id, state.name) })
                    }
                case .running:
                    Tile(number: "02", glyph: .applePhotos, name: "Apple Photos",
                         status: limited + ScanActivity.camerasStatus, progress: .some(fraction), stack: stack, primary: open) {
                        HStack(spacing: 8) {
                            TileButton("Pause", style: .outline) { library.pauseHeaderPass() }
                            TileButton("Open", style: .paper) { openStatistics(record.id, state.name) }
                        }
                    }
                case .paused where coverage.pending > 0:
                    Tile(number: "02", glyph: .applePhotos, name: "Apple Photos",
                         status: limited + "Cameras paused · \(coverage.read.formatted()) of \(coverage.photos.formatted()) read",
                         progress: .some(fraction), stack: stack, primary: open) {
                        HStack(spacing: 8) {
                            TileButton("Resume", style: .accent) { library.startHeaderPass(userAsked: true) }
                            TileButton("Open", style: .paper) { openStatistics(record.id, state.name) }
                        }
                    }
                default:
                    if library.needsICloudDetails {
                        // M9-02: most photos lack camera details because they are in iCloud; adding them is the next step.
                        Tile(number: "02", glyph: .applePhotos, name: "Apple Photos",
                             status: limited + Self.iCloudStatus(coverage), filled: true, stack: stack, primary: open) {
                            VStack(spacing: 8) {
                                AddICloudDetailsButton { library.choosePhotosLibraryFile() }
                                HStack(spacing: 8) {
                                    TileButton("Rescan", style: .outlineDark) { library.rescanFromTile(library.applePhotos.id) }
                                    TileButton("Open", style: .ground, arrow: true) { openStatistics(record.id, state.name) }
                                }
                            }
                        }
                    } else {
                        Tile(number: "02", glyph: .applePhotos, name: "Apple Photos",
                             status: limited + Self.doneStatus(state, coverage), filled: true, stack: stack, primary: open) {
                            HStack(spacing: 8) {
                                TileButton("Rescan", style: .outlineDark) { library.rescanFromTile(library.applePhotos.id) }
                                TileButton("Open", style: .ground, arrow: true) { openStatistics(record.id, state.name) }
                            }
                        }
                    }
                }
            } else {
                let declined = library.photosAccess == .denied
                Tile(number: "02", glyph: .applePhotos, name: "Apple Photos",
                     status: declined ? "Not connected · access is off. Turn it on in System Settings, then try again."
                                      : "Not connected · your Mac asks before Album Aster reads it",
                     primary: declined ? { library.openPhotosSettings() } : { library.scanApplePhotos() }) {
                    if declined {
                        HStack(spacing: 8) {
                            TileButton("Settings", style: .accent) { library.openPhotosSettings() }
                            TileButton("Try again", style: .outline) { library.scanApplePhotos() }
                        }
                    } else {
                        TileButton("Allow access", style: .accent) { library.scanApplePhotos() }
                    }
                }
            }
        }
    }

    static func doneStatus(_ state: Library.SourceState, _ coverage: ApplePhotosHeaderPass.Coverage) -> String {
        "\(state.photoCount.formatted()) photos · \(coverage.withDetails.formatted()) with camera details"
    }

    static func iCloudStatus(_ coverage: ApplePhotosHeaderPass.Coverage) -> String {
        "Camera details for \(coverage.detailsPercent)% · the rest are in iCloud"
    }
}

/// Cancel while a scan runs, and Open beside it once there is something to show.
private struct ScanningButtons: View {
    let cancel: () -> Void
    var open: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            TileButton("Cancel", style: .outline, action: cancel)
            if let open { TileButton("Open", style: .paper, action: open) }
        }
    }
}

/// Links the Photos library file, whose database holds camera details for
/// photos stored in iCloud (M9-02). Nothing is downloaded.
struct AddICloudDetailsButton: View {
    let action: () -> Void

    var body: some View {
        TileButton("Add iCloud details", style: .accent, action: action)
            .help("Reads camera details for photos stored in iCloud from your Photos library\u{2019}s own database. Nothing is downloaded.")
            .accessibilityIdentifier("addICloudDetails")
    }
}

/// The invented sample library: Open and Remove, never Rescan (it is made from code).
private struct SampleTile: View {
    let library: Library
    let number: Int
    let openStatistics: (Int64?, String) -> Void

    var body: some View {
        let state = library.sample
        let numberText = String(format: "%02d", number)
        switch state.phase {
        case .scanning(let progress):
            let open = state.record.map { record in { openStatistics(record.id, state.name) } }
            Tile(number: numberText, glyph: .mirrorless, name: state.name, status: ScanActivity.sampleStatus,
                 progress: .some(progress?.fraction), primary: open) {
                ScanningButtons(cancel: { library.cancelScan(state.id) }, open: open)
            }
        case .removing:
            RemovingTile(number: numberText, glyph: .mirrorless, name: state.name, waits: library.otherScanRunning(than: state.id))
        case .failed(let message) where state.record == nil:
            Tile(number: numberText, glyph: .mirrorless, name: state.name, status: message, primary: { library.addSample() }) {
                TileButton("Try again", style: .accent) { library.addSample() }
            }
        default:
            if let record = state.record {
                Tile(number: numberText, glyph: .mirrorless, name: state.name,
                     status: "Sample data, not your photos · \(state.photoCount.formatted()) invented photos", filled: true,
                     remove: { library.removeSample() },
                     removeHelp: "Removes the sample library from Album Aster.",
                     primary: { openStatistics(record.id, state.name) }) {
                    TileButton("Open", style: .ground, arrow: true) { openStatistics(record.id, state.name) }
                }
            }
        }
    }
}

/// First in the grid once two or more sources are scanned: every source together.
private struct AllSourcesTile: View {
    let library: Library
    let open: () -> Void

    var body: some View {
        let scanned = library.realSources
        let photos = scanned.reduce(0) { $0 + $1.photoCount }
        Tile(number: "00", glyph: .allSources, name: "All sources",
             status: "\(photos.formatted()) photos in \(scanned.count) sources · duplicates count in each",
             filled: true, stack: library.tilePhotos.allSourcesStack(scanned.compactMap { $0.record?.id }), primary: open) {
            TileButton("Open", style: .ground, arrow: true, action: open)
        }
    }
}

/// On a first run: adds the invented sample library, to look around before connecting anything.
private struct TrySampleTile: View {
    let add: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: add) {
            VStack(spacing: 14) {
                GlyphView(glyph: .mirrorless, size: 60, lineWidth: 1.3)
                Text("Try the sample library").displayText(28).multilineTextAlignment(.center)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text("Invented photos to explore").font(Typography.body(13)).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(Rectangle().stroke(Theme.dashedBorder, style: StrokeStyle(lineWidth: Theme.ruleWidth, dash: [6, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(TilePressStyle())
        .foregroundStyle(Theme.ink)
        // M17-02: the same hover, pressed and keyboard states as every other tile.
        .modifier(TileInteraction(primary: add, hovering: $hovering))
    }
}

/// The last tile: adds a folder with the open dialog. Folders can also be dropped anywhere.
private struct AddFolderTile: View {
    let add: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: add) {
            VStack(spacing: 14) {
                GlyphView(glyph: .add, size: 72, lineWidth: 1.5)
                Text("Add folder").displayText(28)
                Text("or drop one anywhere").font(Typography.body(13)).foregroundStyle(Theme.inkSecondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(Rectangle().stroke(Theme.dashedBorder, style: StrokeStyle(lineWidth: Theme.ruleWidth, dash: [6, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(TilePressStyle())
        .foregroundStyle(Theme.ink)
        // M17-02: the same hover, pressed and keyboard states as every other tile.
        .modifier(TileInteraction(primary: add, hovering: $hovering))
    }
}

// MARK: buttons

/// A tile that is one button (Add folder, Try the sample): dimmed while pressed, as every tile is (M17-02).
private struct TilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct TileButton: View {
    enum Style { case accent, ground, paper, outline, outlineDark }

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
            HStack(spacing: 6) {
                // One line always: a narrow tile tightens the label instead of breaking a word.
                Text(title).labelText(13, tracking: 0.08).lineLimit(1).minimumScaleFactor(0.8)
                if arrow {
                    Spacer(minLength: 0)
                    Text("→").font(Typography.body(13, weight: .semibold)).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: Theme.minHitTarget)
            .foregroundStyle(foreground)
            .background(background)
            .overlay { if let border { Rectangle().stroke(border, lineWidth: Theme.ruleWidth) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The label is drawn in capitals; VoiceOver and UI tests get it as written.
        .accessibilityLabel(title)
    }

    private var foreground: Color {
        switch style {
        case .accent: accent.onAccent
        case .ground: Theme.ink
        case .paper: Theme.panelInk
        case .outline: Theme.ink
        case .outlineDark: Theme.panelInk
        }
    }

    private var background: Color {
        switch style {
        case .accent: accent.accent
        case .ground: Theme.ground
        case .paper: Theme.panel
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

/// One message above the grid: title in the accent, what happened, and what to do.
struct NoticeBanner: View {
    let notice: Notice
    let perform: () -> Void
    let dismiss: () -> Void

    @Environment(\.accentColors) private var accent

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            Rectangle().fill(accent.accent).frame(width: 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(notice.title).displayText(22).foregroundStyle(accent.accent)
                Text(notice.message).font(Typography.body(14)).foregroundStyle(Theme.ink)
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
            Spacer(minLength: 12)
            if let title = notice.actionTitle {
                TileButton(title, style: .accent, action: perform).fixedSize()
            }
            TileButton("Dismiss", style: .outline, action: dismiss).fixedSize()
        }
        .padding(.trailing, 16)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
        .accessibilityElement(children: .contain)
    }
}

extension EnvironmentValues {
    /// Rendered screens: draw every tile as if the pointer were over it (M15-04).
    @Entry var tilesHovered = false
    /// "Photos on library tiles" is on: tiles keep room for a stack (M16-01).
    @Entry var tilesReserveStack = false
    /// The arrow keys have selected this tile (M17-02).
    @Entry var tileSelected = false
    /// Changes each time Return is pressed on the grid; the selected tile then does what a click does.
    @Entry var tileActivation = 0
}
