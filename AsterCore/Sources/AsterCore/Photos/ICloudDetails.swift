import Foundation

/// When Apple Photos asks for the Photos library file (M9-02): many photos have
/// no camera details because their originals are in iCloud only, which the
/// Photos library's own database can fill in.
extension ApplePhotosHeaderPass.Coverage {
    /// Below this share of photos with camera details, the tile makes adding
    /// iCloud details its main step.
    public static let iCloudStepThreshold = 0.5

    /// The share of photos with camera details, 0 to 1; 1 for an empty library.
    public var detailsShare: Double { photos > 0 ? Double(withDetails) / Double(photos) : 1 }

    /// The share as a whole percentage, rounded down, so 99.6% never reads as 100%.
    public var detailsPercent: Int { Int((detailsShare * 100).rounded(.down)) }

    /// Some photos are in iCloud only, and fewer than half have camera details.
    public var needsICloudStep: Bool { notLocal > 0 && detailsShare < Self.iCloudStepThreshold }
}
