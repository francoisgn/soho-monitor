import Foundation

/// What the disk card derives from one snapshot, computed once when the snapshot changes rather than at every body
/// evaluation (a pointer move re-runs the card's body). Immutable; identity (`===`) says "same snapshot".
public final class DiskPresentation: Sendable {
    public let snapshot: DiskSnapshot
    /// Non-empty groups in the bar's order.
    public let groups: [DiskGroup]
    /// Width of the full bar in bytes.
    public let scale: Int64
    /// Why the scan is partial, nil when complete.
    public let partialNote: PartialNote?
    /// macOS refused folders to the scan, which Full Disk Access usually fixes.
    public var refusedByMacOS: Bool {
        if case .fullDiskAccess = partialNote { true } else { false }
    }

    public init(snapshot: DiskSnapshot) {
        let groups = DiskSummary.groups(of: snapshot)
        self.snapshot = snapshot
        self.groups = groups
        self.scale = DiskSummary.barScale(of: snapshot, groups: groups)
        self.partialNote = DiskSummary.partialNote(of: snapshot.categories)
    }
}

/// Keeps the presentation of the current snapshot: rebuilt when the snapshot changes, never otherwise.
public struct DiskPresentationCache {
    private let build: (DiskSnapshot) -> DiskPresentation
    public private(set) var current: DiskPresentation?

    /// `build` is injectable so a test can count the rebuilds.
    public init(build: @escaping (DiskSnapshot) -> DiskPresentation = { DiskPresentation(snapshot: $0) }) {
        self.build = build
    }

    /// The presentation of `snapshot` (nil for none), rebuilt only if it differs from the last one given.
    @discardableResult
    public mutating func update(_ snapshot: DiskSnapshot?) -> DiskPresentation? {
        guard let snapshot else {
            current = nil
            return nil
        }
        if current?.snapshot != snapshot { current = build(snapshot) }
        return current
    }
}

/// The bar's segments for one presentation and width, laid out once and shared by drawing and hit testing.
/// Not thread-safe: used from the main actor only (the card's body and pointer handler).
public final class BarLayoutCache {
    private var presentation: DiskPresentation?
    private var width = 0.0
    private var segments: [BarSegment] = []
    /// How many times the bar was laid out (tests).
    public private(set) var layoutCount = 0

    public init() {}

    /// Laid out again only when the presentation or the width changed since the last call.
    public func segments(for presentation: DiskPresentation, width: Double) -> [BarSegment] {
        if self.presentation !== presentation || self.width != width {
            segments = DiskBar.layout(
                groups: presentation.groups, free: presentation.snapshot.free, scale: presentation.scale, width: width)
            self.presentation = presentation
            self.width = width
            layoutCount += 1
        }
        return segments
    }
}

/// The result of a pointer report against the current hover.
public enum HoverUpdate: Equatable {
    /// The hovered segment is the same: write nothing.
    case unchanged
    /// The hover becomes this (nil: nothing hovered).
    case set(BarSegment.Kind?)
}

extension DiskBar {
    /// The hover after the pointer reports `x` (nil: outside the bar); `.unchanged` while it stays in one segment, so
    /// the card's state is written only when the highlighted segment changes.
    public static func hoverUpdate(current: BarSegment.Kind?, x: Double?, segments: [BarSegment]) -> HoverUpdate {
        let next = x.flatMap { segment(at: $0, in: segments)?.kind }
        return next == current ? .unchanged : .set(next)
    }
}
