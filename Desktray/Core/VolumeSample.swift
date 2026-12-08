import Foundation

/// One reading of the boot volume's free space.
struct VolumeSample: Codable, Equatable {
    var date: Date
    /// Bytes available for important usage (includes purgeable space macOS would free on demand).
    var available: Int64
    var total: Int64

    var usedFraction: Double { total > 0 ? Double(total - available) / Double(total) : 0 }
    var stage: TrayStage { .for(usedFraction: usedFraction) }

    /// Reads the volume that holds the home folder. Cheap: one stat-like call.
    static func read(at url: URL = URL(fileURLWithPath: NSHomeDirectory()), now: Date = Date()) -> VolumeSample? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let values = try? url.resourceValues(forKeys: keys),
              let available = values.volumeAvailableCapacityForImportantUsage,
              let total = values.volumeTotalCapacity else { return nil }
        return VolumeSample(date: now, available: available, total: Int64(total))
    }
}
