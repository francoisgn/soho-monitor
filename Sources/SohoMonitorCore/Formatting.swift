import Foundation

/// Byte counts. Disk sizes are decimal (1 GB = 10⁹ bytes), like Finder and System Settings › Storage; memory sizes are
/// binary (1 GB = 2³⁰ bytes), so a 16 GiB Mac reads "16.0 GB" as on its spec sheet. Both go through `short(_:base:)`.
public enum ByteFormat {
    /// The unit base of a size: what "1 KB" means.
    public enum Base: Sendable {
        case decimal
        case binary
    }

    /// Decimal, for disks: `999.95 GB` reads "1.00 TB".
    public static func short(_ bytes: Int64) -> String {
        short(Double(bytes), base: .decimal)
    }

    /// Negative sizes read as zero. The thresholds are on the rounded value, so 999.96 GB reads "1.00 TB" and
    /// 1023.5 MiB reads "1.0 GB", never "1000.0 GB" or "1024 MB". Decimal sizes go up to terabytes with two decimals;
    /// binary sizes (memory) stop at gigabytes, whole from 99.95 GB on.
    public static func short(_ bytes: Double, base: Base) -> String {
        let step: Double = base == .decimal ? 1000 : 1024
        let megabytes = max(0, bytes) / (step * step)
        if megabytes < step - 0.5 { return String(format: "%.0f MB", megabytes.rounded()) }
        let gigabytes = megabytes / step
        switch base {
        case .decimal:
            if gigabytes >= step - 0.05 { return String(format: "%.2f TB", gigabytes / step) }
        case .binary:
            if gigabytes >= 99.95 { return String(format: "%.0f GB", gigabytes.rounded()) }
        }
        return String(format: "%.1f GB", gigabytes)
    }
}

/// Memory sizes in binary units (`ByteFormat.Base.binary`).
public enum MemoryFormat {
    public static func short(_ bytes: UInt64) -> String {
        ByteFormat.short(Double(bytes), base: .binary)
    }
}

/// Network rates in bits per second, decimal units, as the UniFi console shows them.
public enum BitRateFormat {
    /// "850 kbps", "34.0 Mbps", "2.50 Gbps"; negative reads as zero. The thresholds are on the rounded value, as in
    /// `ByteFormat`: never "1000 kbps".
    public static func short(_ bitsPerSecond: Double) -> String {
        let kilobits = max(0, bitsPerSecond) / 1000
        if kilobits < 999.5 { return String(format: "%.0f kbps", kilobits) }
        let megabits = kilobits / 1000
        if megabits < 999.95 { return String(format: "%.1f Mbps", megabits) }
        return String(format: "%.2f Gbps", megabits / 1000)
    }
}

/// Network rates in bytes per second, decimal units.
public enum ByteRateFormat {
    /// "850 KB/s", "12.4 MB/s", "1.25 GB/s"; negative reads as zero. The thresholds are on the rounded value, as in
    /// `ByteFormat`: never "1000 KB/s".
    public static func short(_ bytesPerSecond: Double) -> String {
        let kilobytes = max(0, bytesPerSecond) / 1000
        if kilobytes < 999.5 { return String(format: "%.0f KB/s", kilobytes) }
        let megabytes = kilobytes / 1000
        if megabytes < 999.95 { return String(format: "%.1f MB/s", megabytes) }
        return String(format: "%.2f GB/s", megabytes / 1000)
    }
}

/// Percentages, all rounded the same way (half away from zero).
public enum PercentFormat {
    /// The large figure of a card: `0.234` → "23%"; nil or NaN → "—" (never a fake 0 %).
    public static func whole(_ fraction: Double?) -> String {
        guard let fraction, let clamped = MetricFraction.clamped(fraction) else { return "—" }
        return value(clamped * 100)
    }

    /// A percentage value, not a fraction: `83.4` → "83%".
    public static func value(_ percent: Double) -> String {
        "\(rounded(percent))%"
    }

    /// The whole number of a percentage value, for texts that spell the sign their own way.
    public static func rounded(_ percent: Double) -> Int {
        Int(percent.rounded())
    }
}

/// A length of time split into days, hours and minutes (truncating), the one split behind every duration text.
public struct DurationParts: Sendable, Equatable {
    public let days: Int
    public let hours: Int
    public let minutes: Int

    /// A negative count reads as zero.
    public init(minutes total: Int) {
        let total = max(0, total)
        days = total / 1440
        hours = total % 1440 / 60
        minutes = total % 60
    }
}

/// How long a machine has been running.
public enum DurationFormat {
    /// "77 d 8 h", "12 h 30 min", "10 min", "< 1 min"; negative reads as zero.
    public static func uptime(_ seconds: TimeInterval) -> String {
        let parts = DurationParts(minutes: Int(max(seconds, 0)) / 60)
        if parts.days > 0 { return "\(parts.days) d \(parts.hours) h" }
        if parts.hours > 0 { return "\(parts.hours) h \(parts.minutes) min" }
        if parts.minutes > 0 { return "\(parts.minutes) min" }
        return "< 1 min"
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
