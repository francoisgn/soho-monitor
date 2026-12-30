import Foundation
import Testing

@testable import SohoMonitorCore

private let gb: Int64 = 1_000_000_000

private func snapshot(updated: TimeInterval = 0, dev: Int64 = 100 * gb) -> DiskSnapshot {
    DiskSnapshot(
        updated: Date(timeIntervalSince1970: updated), duration: 1, volume: "Mac", total: 500 * gb,
        used: 150 * gb, free: 350 * gb,
        categories: [CategoryUsage(group: "Dev", label: "Dev", bytes: dev)], tops: [])
}

@Suite struct DiskPresentationTests {
    @Test func onlyAMacOSRefusalCountsAsRefused() {
        func refused(_ usage: CategoryUsage) -> Bool {
            var s = snapshot()
            s.categories = [usage]
            return DiskPresentation(snapshot: s).refusedByMacOS
        }
        #expect(
            refused(CategoryUsage(group: "Mail", label: "Mail", bytes: 0, partial: true, fullDiskAccessDenied: true)))
        #expect(!refused(CategoryUsage(group: "A", label: "A", bytes: 1, partial: true, unreadable: ["/u/locked"])))
        #expect(!refused(CategoryUsage(group: "Dev", label: "iOS", bytes: 0, partial: true)))
        #expect(!refused(CategoryUsage(group: "A", label: "A", bytes: 1)))
    }

    @Test func theCacheRebuildsOncePerSnapshotNotPerRead() {
        var builds = 0
        var cache = DiskPresentationCache {
            builds += 1
            return DiskPresentation(snapshot: $0)
        }
        let first = cache.update(snapshot())
        let second = cache.update(snapshot())  // an equal snapshot: a hover re-render, nothing to rebuild
        #expect(builds == 1)
        #expect(first === second)
        cache.update(snapshot(updated: 1, dev: 50 * gb))
        #expect(builds == 2)
        #expect(cache.current?.groups.map(\.bytes) == [50 * gb])
        #expect(cache.update(nil) == nil)
    }

    @Test func thePresentationHoldsWhatTheCardDerived() {
        let presentation = DiskPresentation(snapshot: snapshot())
        #expect(presentation.groups.map(\.name) == ["Dev"])
        #expect(presentation.scale == 500 * gb)
        #expect(presentation.partialNote == nil)
    }

    @Test func theLayoutIsComputedOncePerPresentationAndWidth() {
        let presentation = DiskPresentation(snapshot: snapshot())
        let cache = BarLayoutCache()
        let first = cache.segments(for: presentation, width: 100)
        #expect(first.map(\.width) == [20, 80])
        #expect(cache.layoutCount == 1)
        #expect(cache.segments(for: presentation, width: 100) == first)
        #expect(cache.layoutCount == 1)
        #expect(cache.segments(for: presentation, width: 50).map(\.width) == [10, 40])
        #expect(cache.layoutCount == 2)
        let other = DiskPresentation(snapshot: snapshot(dev: 250 * gb))
        #expect(cache.segments(for: other, width: 50).first?.bytes == 250 * gb)
        #expect(cache.layoutCount == 3)
    }
}

@Suite struct DiskHoverUpdateTests {
    private let segments = [
        BarSegment(kind: .group("Dev"), bytes: 1, start: 0, width: 20),
        BarSegment(kind: .free, bytes: 1, start: 20, width: 80),
    ]

    @Test func movingInsideOneSegmentChangesNothing() {
        #expect(DiskBar.hoverUpdate(current: .group("Dev"), x: 5, segments: segments) == .unchanged)
        #expect(DiskBar.hoverUpdate(current: .group("Dev"), x: 19.5, segments: segments) == .unchanged)
        #expect(DiskBar.hoverUpdate(current: nil, x: nil, segments: segments) == .unchanged)
    }

    @Test func crossingASegmentEnteringOrLeavingSetsTheHover() {
        #expect(DiskBar.hoverUpdate(current: .group("Dev"), x: 30, segments: segments) == .set(.free))
        #expect(DiskBar.hoverUpdate(current: nil, x: 5, segments: segments) == .set(.group("Dev")))
        #expect(DiskBar.hoverUpdate(current: .free, x: nil, segments: segments) == .set(nil))
        #expect(DiskBar.hoverUpdate(current: .free, x: 500, segments: segments) == .set(nil))
    }
}
