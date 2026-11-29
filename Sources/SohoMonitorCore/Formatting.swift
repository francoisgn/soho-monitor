import Foundation

/// Byte counts in decimal units (1 GB = 10⁹ bytes), like Finder and System Settings › Storage.
public enum ByteFormat {
    public static func short(_ bytes: Int64) -> String {
        let b = Double(max(0, bytes))
        // Thresholds on the rounded value: 999.96 GB reads "1.00 TB", never "1000.0 GB".
        if b >= 999.95e9 { return String(format: "%.2f TB", b / 1e12) }
        if b >= 999.5e6 { return String(format: "%.1f GB", b / 1e9) }
        return String(format: "%.0f MB", (b / 1e6).rounded())
    }
}

/// The large figure of a card.
public enum PercentFormat {
    /// `0.234` → "23%"; nil or NaN → "—" (never a fake 0 %).
    public static func whole(_ fraction: Double?) -> String {
        guard let fraction, let clamped = MetricFraction.clamped(fraction) else { return "—" }
        return "\(Int((clamped * 100).rounded()))%"
    }
}

/// Memory sizes in binary units (1 GB = 2³⁰ bytes), so a 16 GiB Mac reads "16.0 GB" as on its spec sheet; disk sizes
/// stay decimal (`ByteFormat`), as Finder shows them.
public enum MemoryFormat {
    public static func short(_ bytes: UInt64) -> String {
        let mib = Double(bytes) / 1_048_576
        // Thresholds on the rounded value: 1023.5 MiB reads "1.0 GB", never "1024 MB".
        if mib < 1023.5 { return "\(Int(mib.rounded())) MB" }
        let gib = mib / 1024
        if gib >= 99.95 { return "\(Int(gib.rounded())) GB" }
        return String(format: "%.1f GB", gib)
    }
}

/// "Updated N min ago" style ages.
public enum RelativeAge {
    public static func string(from date: Date, now: Date) -> String {
        let minutes = Int((now.timeIntervalSince(date) / 60).rounded())
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = Int((Double(minutes) / 60).rounded())
        if hours < 48 { return "\(hours) h ago" }
        return "\(Int((Double(hours) / 24).rounded())) d ago"
    }
}
