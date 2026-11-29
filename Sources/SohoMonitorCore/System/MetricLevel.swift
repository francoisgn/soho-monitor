import Foundation

/// Colour state of a figure and its bar: normal (metric accent), warning (orange), critical (red). The one level type
/// of the app: the free-space pill (`FreeSpaceLevel`) and a Claude row (`UsageSeverity`) are this type under the name
/// of their domain, so "worse than" is defined once.
public enum MetricLevel: String, Sendable, Comparable {
    case normal
    case warning
    case critical

    /// Higher is worse. A missing or non-finite value is `normal`: the card shows a dash, not an alarm.
    public init(fraction: Double?, warning: Double, critical: Double) {
        guard let fraction, fraction.isFinite else {
            self = .normal
            return
        }
        if fraction >= critical {
            self = .critical
        } else if fraction >= warning {
            self = .warning
        } else {
            self = .normal
        }
    }

    /// Free space as a share of the total: below `criticalPercent` is critical, below `warningPercent` a warning;
    /// without a total (nothing known) normal.
    public init(free: Int64, total: Int64, warningPercent: Double, criticalPercent: Double) {
        guard total > 0 else {
            self = .normal
            return
        }
        let percent = Double(free) / Double(total) * 100
        if percent < criticalPercent {
            self = .critical
        } else if percent < warningPercent {
            self = .warning
        } else {
            self = .normal
        }
    }

    /// An unknown or missing value from the Claude helper is `normal`: a new server grade must not turn the card red.
    public init(server: String?) {
        self = server.flatMap(MetricLevel.init(rawValue:)) ?? .normal
    }

    private var rank: Int {
        switch self {
        case .normal: 0
        case .warning: 1
        case .critical: 2
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

/// Free-space colour of the pill.
public typealias FreeSpaceLevel = MetricLevel

/// The reading of a Claude row, for its colour: the server's `severity`, raised by the client's pace reading
/// (`UsageLimit.reading(now:)`, ADR 0001, amended by #78).
public typealias UsageSeverity = MetricLevel
