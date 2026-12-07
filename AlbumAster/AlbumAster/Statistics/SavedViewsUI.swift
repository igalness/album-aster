import AsterCore
import SwiftUI

// M25-03: the Saved list, the sheet and the menu's views. A saved view is a bookmark: opening
// one is `StatisticsModel.apply(_:)`, the choices made by hand; what is kept is
// `StatisticsModel.savedState`. The views themselves live in the app's settings
// (`SavedViewMemory`), one list for every source's screen.

/// The saved views of one settings store, shared by every statistics screen that keeps its
/// settings there, so a view saved on one source's screen is listed on all of them.
@MainActor @Observable
final class SavedViewList {
    private(set) var views: SavedViews
    @ObservationIgnored private let memory: SavedViewMemory

    init(defaults: UserDefaults) {
        memory = SavedViewMemory(defaults: defaults)
        views = memory.load()
    }

    @ObservationIgnored private static var lists: [ObjectIdentifier: SavedViewList] = [:]

    /// The one list of `defaults`.
    static func shared(for defaults: UserDefaults) -> SavedViewList {
        if let list = lists[ObjectIdentifier(defaults)] { return list }
        let list = SavedViewList(defaults: defaults)
        lists[ObjectIdentifier(defaults)] = list
        return list
    }

    /// Reads the settings again: after Reset, which forgets every view.
    func reload() { views = memory.load() }

    @discardableResult
    func save(_ view: SavedView, as name: String) -> SavedViews.SaveResult {
        var views = views
        let result = views.save(view, as: name)
        guard result != .refused else { return result }
        self.views = views
        memory.save(views)
        return result
    }

    func remove(named name: String) {
        var views = views
        views.remove(named: name)
        self.views = views
        memory.save(views)
    }
}

/// "SAVED" at the right end of the statistics strip, in the strip's type, with the number of
/// views when there are any ("SAVED · 3"). It opens a list in the style of the lens picker:
/// the views by name in the order saved, a tick on the one the screen matches, a rule, then
/// "Save this view…". The list's open state is the model's, so the screen's Escape closes it
/// before going back; while it is open the arrow keys and Return are the list's.
struct SavedPicker: View {
    let model: StatisticsModel
    /// Opens the sheet for a name, once the list has closed.
    let openSheet: () -> Void

    @Environment(\.accentColors) private var accent

    var body: some View {
        let count = model.savedViews.views.views.count
        Button { model.savedListOpen.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(count > 0 ? "Saved · \(count)" : "Saved").displayText(19).tracking(0.57)
                Text("▾").font(Typography.body(12)).accessibilityHidden(true)
            }
            .foregroundStyle(model.savedListOpen ? accent.accent : Theme.ink)
            .frame(minHeight: Theme.minHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Open a saved view, or save this one")
        .accessibilityLabel(count > 0 ? "Saved views, \(count)" : "Saved views, none")
        .accessibilityIdentifier("statistics.saved")
        .popover(isPresented: Binding(get: { model.savedListOpen }, set: { model.savedListOpen = $0 }), arrowEdge: .bottom) {
            SavedList(model: model, openSheet: openSheet)
        }
        // Where a rendered screenshot draws the list open.
        .anchorPreference(key: SavedButtonBounds.self, value: .bounds) { $0 }
    }
}

/// The Saved list's contents.
struct SavedList: View {
    let model: StatisticsModel
    let openSheet: () -> Void
    /// Rendered screenshots: the row under the pointer, shown with its remove control.
    var hoveredForRender: String?
    /// Rendered screenshots: drawn open, every row laid out.
    var drawnForRender = false

    @FocusState private var listFocused: Bool
    /// The row the arrow keys are on: a view's index, or `views.count` for "Save this view…".
    @State private var highlighted: Int?
    @State private var hovered: String?

    /// As wide as the lens list, so a 40-character name and Remove fit side by side.
    static let width: CGFloat = 420
    /// Rows beyond this height scroll.
    static let maxListHeight: CGFloat = 420

    private var list: SavedViewList { model.savedViews }
    private var views: [SavedView] { list.views.views }
    /// "Save this view…" works: fewer than twenty saved, and something to draw.
    private var canSave: Bool { !list.views.isFull && model.canShare && !model.showsGear }

    var body: some View {
        content
            .focusable(interactions: .edit)
            .focusEffectDisabled()
            .focused($listFocused)
            .onAppear { listFocused = true }
            .onKeyPress(.escape) {
                model.savedListOpen = false
                return .handled
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                let last = canSave ? views.count : views.count - 1
                guard last >= 0 else { return .handled }
                if let current = highlighted {
                    highlighted = press.key == .upArrow ? max(current - 1, 0) : min(current + 1, last)
                } else {
                    highlighted = press.key == .upArrow ? last : 0
                }
                return .handled
            }
            .onKeyPress(.return) {
                guard let highlighted else { return .handled }
                if highlighted < views.count { open(views[highlighted]) } else if canSave { saveThisView() }
                return .handled
            }
    }

    var content: some View {
        let ticked = list.views.matching(model.savedState)?.name
        return VStack(alignment: .leading, spacing: 0) {
            if views.isEmpty {
                Text("Save what is on screen to open it again later.")
                    .font(Typography.body(13)).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .accessibilityIdentifier("saved.empty")
            } else if hoveredForRender != nil || drawnForRender {
                // Rendered screenshots: a scroll view's rows are not drawn off screen, so the rows
                // the list shows before it scrolls are laid out as they are.
                rows(ticked: ticked, limit: Int(Self.maxListHeight / 32))
            } else {
                ScrollView { rows(ticked: ticked) }
                    .frame(maxHeight: min(CGFloat(views.count) * 32, Self.maxListHeight))
            }
            Rectangle().fill(Theme.rule).frame(height: 1).padding(.vertical, 6)
            if list.views.isFull {
                Text("Twenty views are saved. Remove one to save another.")
                    .font(Typography.body(12)).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.bottom, 4)
                    .accessibilityIdentifier("saved.full")
            }
            Button { saveThisView() } label: {
                HStack {
                    Text("Save this view…").font(Typography.body(13, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(canSave ? Theme.ink : Theme.inkSecondary)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(highlighted == views.count ? Theme.rule : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .accessibilityIdentifier("saved.save")
        }
        .frame(width: Self.width)
        .padding(.vertical, 6)
        .background(Theme.ground)
    }

    private func rows(ticked: String?, limit: Int = SavedViews.limit) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(views.prefix(limit).enumerated()), id: \.element.name) { index, view in
                row(view, index: index, ticked: view.name == ticked)
            }
        }
    }

    private func row(_ view: SavedView, index: Int, ticked: Bool) -> some View {
        let showsRemove = hovered == view.name || hoveredForRender == view.name
        return HStack(spacing: 0) {
            Button { open(view) } label: {
                HStack(spacing: 8) {
                    Text(ticked ? "✓" : "").font(Typography.body(13, weight: .semibold)).frame(width: 14, alignment: .leading)
                        .accessibilityHidden(true)
                    Text(view.name).font(Typography.body(13, weight: ticked ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                }
                .padding(.leading, 12)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(view.name)
            .accessibilityValue(ticked ? "current view" : "")
            .accessibilityAddTraits(ticked ? .isSelected : [])
            .accessibilityIdentifier("saved.view.\(index)")
            // On hover; always there for VoiceOver. Removing asks nothing.
            // Drawn clear rather than at no opacity, which would take it out of VoiceOver's reach.
            Button { list.remove(named: view.name) } label: {
                // The label type's capitals written out, not set as a text case, which would also
                // turn VoiceOver's "Remove Cameras by Lens" into capitals.
                Text("REMOVE").font(Typography.body(10, weight: .semibold)).tracking(1)
                    .foregroundStyle(showsRemove ? Theme.ink : .clear)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(showsRemove)
            .accessibilityLabel("Remove \(view.name)")
            .accessibilityIdentifier("saved.remove.\(index)")
        }
        .foregroundStyle(Theme.ink)
        .background(ticked || highlighted == index || showsRemove ? Theme.rule : .clear)
        .onHover { inside in
            if inside { hovered = view.name } else if hovered == view.name { hovered = nil }
        }
    }

    private func open(_ view: SavedView) {
        model.savedListOpen = false
        model.apply(view)
    }

    private func saveThisView() {
        guard canSave else { return }
        model.savedListOpen = false
        // The sheet comes up once the list's popover has gone.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            openSheet()
        }
    }

    /// Rendered screenshots: the list as the popover shows it, under the button at `bounds`,
    /// its right edge at the button's.
    static func drawnOpen(model: StatisticsModel, under bounds: CGRect, hovered: String? = nil) -> some View {
        SavedList(model: model, openSheet: {}, hoveredForRender: hovered, drawnForRender: true).content
            .overlay(Rectangle().stroke(Theme.rule, lineWidth: 1))
            .shadow(radius: 8)
            .fixedSize()
            .offset(x: bounds.maxX - width, y: bounds.maxY + 8)
    }
}

/// The SAVED control's bounds, for drawing its list open in a rendered screenshot.
struct SavedButtonBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

extension EnvironmentValues {
    /// Rendered screenshots: the Saved list shown open, as a popover cannot be.
    @Entry var savedListDrawnOpen = false
    /// Rendered screenshots: the saved view under the pointer in the list drawn open.
    @Entry var savedListDrawnHover: String? = nil
}

/// What the sheet saves: the screen's choices when it opened, with the name it suggests.
struct SaveViewRequest: Identifiable {
    let id = UUID()
    let state: SavedView
    let suggested: String
    let kept: String
}

/// The sheet for a view's name (M25-03), the app's first text field. Built from the existing
/// tokens: the field is the body type at 15 points on the ground colour, in a 1.5-point ink
/// rule, 44 points tall like every hit target; the buttons are the tiles' (Cancel outlined,
/// Save on the accent). The field opens with the suggested name, selected, and the keyboard;
/// Return saves, Escape cancels; the button reads "Replace" when the name exists.
struct SaveViewSheet: View {
    let request: SaveViewRequest
    /// Whether a view of this name is saved already.
    let exists: (String) -> Bool
    let save: (String) -> Void
    let cancel: () -> Void
    /// Rendered screenshots (M25-05).
    var drawnForRender = false

    @State private var name: String
    @FocusState private var fieldFocused: Bool

    init(request: SaveViewRequest, exists: @escaping (String) -> Bool, save: @escaping (String) -> Void, cancel: @escaping () -> Void,
         drawnForRender: Bool = false) {
        self.drawnForRender = drawnForRender
        self.request = request
        self.exists = exists
        self.save = save
        self.cancel = cancel
        _name = State(initialValue: request.suggested)
    }

    private var cleaned: String { SavedViews.cleanName(name) }
    private var replaces: Bool { !cleaned.isEmpty && exists(cleaned) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save view").displayText(26)
            VStack(alignment: .leading, spacing: 8) {
                Text("Name").labelText(11, weight: .regular, tracking: 0.12).foregroundStyle(Theme.inkSecondary)
                Group {
                    if drawnForRender {
                        // Rendered screenshots: an AppKit field is not drawn off screen; its text, selected.
                        Text(name).font(Typography.body(15)).foregroundStyle(Theme.ink).background(Theme.rule)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        TextField("Name", text: $name, prompt: Text("Name").foregroundStyle(Theme.inkSecondary))
                            .textFieldStyle(.plain)
                            .font(Typography.body(15))
                            .foregroundStyle(Theme.ink)
                    }
                }
                    .padding(.horizontal, 12)
                    .frame(height: Theme.minHitTarget)
                    .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
                    .focused($fieldFocused)
                    .onChange(of: name) {
                        // Typing stops at 40 characters.
                        if name.count > SavedViews.nameLimit { name = String(name.prefix(SavedViews.nameLimit)) }
                    }
                    .accessibilityLabel("Name")
                    .accessibilityIdentifier("saveView.name")
                // What will be kept, in words.
                Text(request.kept).labelText(11, weight: .regular, tracking: 0.12).foregroundStyle(Theme.inkSecondary)
                    .lineLimit(2)
                    .accessibilityIdentifier("saveView.kept")
            }
            HStack(spacing: 10) {
                Spacer()
                TileButton("Cancel", style: .outline, action: cancel)
                    .frame(width: 110)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("saveView.cancel")
                TileButton(replaces ? "Replace" : "Save", style: .accent) { if !cleaned.isEmpty { save(cleaned) } }
                    .frame(width: 130)
                    .keyboardShortcut(.defaultAction)
                    .disabled(cleaned.isEmpty)
                    .accessibilityIdentifier("saveView.save")
            }
        }
        .padding(28)
        .frame(width: 480)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
        .onAppear { fieldFocused = true }
        // The field leaves Escape to SwiftUI, which would hand it on to the screen behind: the
        // sheet takes it here and cancels.
        .onKeyPress(.escape) {
            cancel()
            return .handled
        }
    }
}
