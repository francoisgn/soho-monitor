import Foundation

/// What a configuration reload must redo.
public enum ConfigChange {
    /// Rescheduling the disk scan cancels a scan in progress: only a change of the disk section (or the first valid
    /// configuration) does it.
    public static func reschedulesDisk(from previous: AppConfig?, to current: AppConfig) -> Bool {
        previous?.disk != current.disk
    }
}

/// What a configuration reload does to the disk scan.
public enum DiskReloadAction: Equatable, Sendable {
    /// Leave the scan and its schedule as they are (a scan in flight reschedules itself when it ends).
    case keepRunning
    /// Replace the scheduled wait; only valid while no scan runs, as rescheduling cancels a scan in flight.
    case reschedule
    /// The categories changed and no scan runs: scan now.
    case rescanNow
    /// The categories changed during a scan: let it end, then scan again.
    case rescanAfterCurrent
}

extension ConfigChange {
    /// Decides what a reload does to the disk scan. `scanning` is whether one is in flight: a change that only
    /// moves the schedule must not cancel it (#123).
    public static func diskAction(from previous: AppConfig?, to current: AppConfig, scanning: Bool) -> DiskReloadAction
    {
        guard reschedulesDisk(from: previous, to: current) else { return .keepRunning }
        if let previous, previous.disk.categories != current.disk.categories {
            return scanning ? .rescanAfterCurrent : .rescanNow
        }
        return scanning ? .keepRunning : .reschedule
    }
}
