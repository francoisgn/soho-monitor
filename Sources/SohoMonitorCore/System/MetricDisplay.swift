import Foundation

/// Values shown as a share (0...1) of a bar or a percentage.
public enum MetricFraction {
    /// Clamped into 0...1; nil for NaN or an infinity, which the card shows as a dash rather than a fake figure.
    public static func clamped(_ value: Double) -> Double? {
        guard value.isFinite else { return nil }
        return min(1, max(0, value))
    }
}

/// Maps a history to 0...1 heights for the sparkline.
public enum SparklineScale {
    public enum Domain: Sendable {
        /// Values already are shares (CPU, memory): clamped into 0...1, non-finite → 0.
        case unit
        /// Stretched from the lowest to the highest value; a flat history sits in the middle.
        case auto
        /// From zero to the highest value (rates): small variations of a quiet line stay small. Below zero or
        /// non-finite → 0.
        case fromZero
        /// From zero to a given peak: two lines (download, upload) drawn on one scale. Clamped; non-finite → 0.
        case upTo(Double)
    }

    public static func normalized(_ values: [Double], domain: Domain) -> [Double] {
        switch domain {
        case .unit:
            return values.map { MetricFraction.clamped($0) ?? 0 }
        case .auto:
            let finite = values.filter(\.isFinite)
            guard let low = finite.min(), let high = finite.max(), high > low else {
                return values.map { _ in 0.5 }
            }
            return values.map { $0.isFinite ? ($0 - low) / (high - low) : 0.5 }
        case .fromZero:
            guard let high = values.filter(\.isFinite).max(), high > 0 else { return values.map { _ in 0 } }
            return normalized(values, domain: .upTo(high))
        case .upTo(let peak):
            guard peak > 0 else { return values.map { _ in 0 } }
            return values.map { MetricFraction.clamped($0 / peak) ?? 0 }
        }
    }
}
