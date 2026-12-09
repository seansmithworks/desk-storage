import Foundation

/// How full the boot volume is, shown as books between bookends in the menu bar.
enum TrayStage: Equatable, CaseIterable {
    case empty, low, tall, overflowing

    /// Stage thresholds, as the fraction of the volume in use.
    static let lowFrom = 0.60
    static let tallFrom = 0.80
    static let overflowingFrom = 0.92

    static func `for`(usedFraction used: Double) -> TrayStage {
        if used >= overflowingFrom { return .overflowing }
        if used >= tallFrom { return .tall }
        if used >= lowFrom { return .low }
        return .empty
    }

    /// Plain words for VoiceOver.
    var word: String {
        switch self {
        case .empty: return "plenty of space"
        case .low: return "filling up"
        case .tall: return "getting full"
        case .overflowing: return "almost full"
        }
    }
}
