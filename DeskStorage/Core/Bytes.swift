import Foundation

/// Short decimal byte strings, matching Finder's units (1 GB = 10^9 bytes): "54 GB", "3.2 GB", "850 MB".
enum Bytes {
    static func string(_ bytes: Int64) -> String {
        let b = Double(bytes)
        let units: [(Double, String)] = [(1e12, "TB"), (1e9, "GB"), (1e6, "MB"), (1e3, "KB")]
        for (i, (size, unit)) in units.enumerated() where b >= size {
            let v = b / size
            // 10 or more: whole numbers. Under 10: one decimal. Round first, so 999.6 MB reads "1 GB", not "1000 MB".
            let shown = v >= 10 ? v.rounded() : (v * 10).rounded() / 10
            if shown >= 1000, i > 0 { return string(Int64(units[i - 1].0)) }
            return v >= 10 ? "\(Int(shown)) \(unit)" : String(format: "%.1f %@", shown, unit)
        }
        return "\(bytes) bytes"
    }

    /// "+3.2 GB", "−850 MB"; changes under 1 MB read as no change.
    static func delta(_ bytes: Int64) -> String {
        if abs(bytes) < 1_000_000 { return "±0" }
        return (bytes > 0 ? "+" : "−") + string(abs(bytes))
    }

    static func gigabytes(_ bytes: Int64) -> Double { Double(bytes) / 1e9 }

    /// A GB number without the unit, for "12.6 of 18.4 GB": one decimal, whole numbers from 100, and "0" for nothing.
    static func gb(_ bytes: Int64) -> String {
        let v = gigabytes(bytes)
        if bytes == 0 { return "0" }
        return v >= 99.95 ? String(Int(v.rounded())) : String(format: "%.1f", v)
    }
}
