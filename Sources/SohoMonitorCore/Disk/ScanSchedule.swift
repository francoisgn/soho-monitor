import Foundation

/// When the next automatic scan runs.
public enum ScanSchedule {
    /// Now without any snapshot or attempt, otherwise one interval after the later of the last snapshot and the last
    /// attempt (a failed scan waits one interval instead of starting a long `du` pass again at once), and at most one
    /// interval from now, should the clock have moved backwards.
    public static func nextScan(lastUpdated: Date?, lastAttempt: Date? = nil, intervalMinutes: Int, now: Date) -> Date {
        guard let reference = [lastUpdated, lastAttempt].compactMap(\.self).max() else { return now }
        let interval = TimeInterval(max(1, intervalMinutes) * 60)
        let due = reference.addingTimeInterval(interval)
        return min(max(due, now), now.addingTimeInterval(interval))
    }
}
