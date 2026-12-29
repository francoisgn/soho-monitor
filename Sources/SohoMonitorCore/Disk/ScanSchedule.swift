import Foundation

/// When the next automatic scan runs.
public enum ScanSchedule {
    /// Slowest cadence of a scan that nobody watches: the menu bar's first line, reachable while the panel is hidden,
    /// is never older than this (plus the scan's duration). Not a configuration key: `scan_interval_minutes` already
    /// says how fresh the card is while it is looked at (docs/DECISIONS.md, 2026-11-30).
    public static let offScreenIntervalMinutes = 6 * 60

    /// Now without any snapshot or attempt, otherwise one interval after the later of the last snapshot and the last
    /// attempt (a failed scan waits one interval instead of starting a long `du` pass again at once), and at most one
    /// interval from now, should the clock have moved backwards.
    public static func nextScan(lastUpdated: Date?, lastAttempt: Date? = nil, intervalMinutes: Int, now: Date) -> Date {
        guard let reference = [lastUpdated, lastAttempt].compactMap(\.self).max() else { return now }
        let interval = TimeInterval(max(1, intervalMinutes) * 60)
        let due = reference.addingTimeInterval(interval)
        return min(max(due, now), now.addingTimeInterval(interval))
    }

    /// Same rule, with the panel's state: on screen the interval is `scan_interval_minutes`; hidden or covered it is
    /// at least `offScreenIntervalMinutes` (a longer configured interval is kept), so a locked Mac does not run `du`
    /// every half hour. Coming on screen, the caller asks again: a cache older than the interval is due at once.
    public static func nextScan(
        lastUpdated: Date?, lastAttempt: Date? = nil, intervalMinutes: Int, now: Date, demand: PanelDemand
    ) -> Date {
        let effective = demand.startsWork ? intervalMinutes : max(intervalMinutes, offScreenIntervalMinutes)
        return nextScan(lastUpdated: lastUpdated, lastAttempt: lastAttempt, intervalMinutes: effective, now: now)
    }

    /// The menu bar menu was just opened: somebody reads the figures, so the cache is held to `scan_interval_minutes`
    /// whatever the panel's state. Never due during a scan, nor within one interval of a failed attempt (opening the
    /// menu repeatedly must not repeat a failing `du` pass).
    public static func isDueOnMenuOpening(
        lastUpdated: Date?, lastAttempt: Date? = nil, intervalMinutes: Int, now: Date, scanning: Bool
    ) -> Bool {
        guard !scanning else { return false }
        return nextScan(lastUpdated: lastUpdated, lastAttempt: lastAttempt, intervalMinutes: intervalMinutes, now: now)
            <= now
    }
}
