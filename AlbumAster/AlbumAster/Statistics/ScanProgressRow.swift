import AsterCore
import SwiftUI

/// A thin accent bar under the strip while a scan feeds this screen, with
/// the tile's status line and its Cancel (or Pause) button.
struct ScanProgressRow: View {
    let activity: ScanActivity
    /// More scans running for All sources.
    var others = 0
    /// All sources names the source scanning.
    var showsName = false
    let stop: () -> Void

    @Environment(\.accentColors) private var accent

    private var line: String {
        var parts = [activity.status]
        if showsName { parts.insert(activity.name, at: 0) }
        if others > 0 { parts.append(others == 1 ? "1 more source scanning" : "\(others) more sources scanning") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Text(line).labelText(12, weight: .regular, tracking: 0.08)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1).truncationMode(.middle)
                    .accessibilityIdentifier("statistics.scanStatus")
                Spacer(minLength: 0)
                Button(action: stop) {
                    Text(activity.stopTitle).labelText(12, tracking: 0.1)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 30)
                        .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
                        .frame(minHeight: Theme.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("statistics.stopScan")
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.rule)
                    Rectangle().fill(accent.accent).frame(width: geometry.size.width * (activity.fraction ?? 0))
                }
            }
            .frame(height: 3)
            .animation(.linear(duration: 0.3), value: activity.fraction)
            .accessibilityElement()
            .accessibilityLabel("Scan progress")
            .accessibilityValue(activity.fraction.map { "\(Int($0 * 100)) percent" } ?? "starting")
        }
        .transition(.opacity)
    }
}
