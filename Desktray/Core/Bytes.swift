import Foundation

/// Short decimal byte strings, matching Finder's units (1 GB = 10^9 bytes): "54 GB", "3.2 GB", "850 MB".
enum Bytes {
    static func string(_ bytes: Int64) -> String {
        let b = Double(bytes)
        let units: [(Double, String)] = [(1e12, "TB"), (1e9, "GB"), (1e6, "MB"), (1e3, "KB")]
        for (size, unit) in units where b >= size {
            let v = b / size
            // 10 or more: whole numbers. Under 10: one decimal, unless the TB figure needs it anyway.
            return v >= 10 ? "\(Int(v.rounded())) \(unit)" : String(format: "%.1f %@", v, unit)
        }
        return "\(bytes) bytes"
    }

    /// "+3.2 GB", "−850 MB"; changes under 1 MB read as no change.
    static func delta(_ bytes: Int64) -> String {
        if abs(bytes) < 1_000_000 { return "±0" }
        return (bytes > 0 ? "+" : "−") + string(abs(bytes))
    }

    static func gigabytes(_ bytes: Int64) -> Double { Double(bytes) / 1e9 }
}
