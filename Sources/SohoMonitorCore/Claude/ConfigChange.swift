import Foundation

/// What a configuration reload must redo.
public enum ConfigChange {
    /// Rescheduling the disk scan cancels a scan in progress: only a change of the disk section (or the first valid
    /// configuration) does it.
    public static func reschedulesDisk(from previous: AppConfig?, to current: AppConfig) -> Bool {
        previous?.disk != current.disk
    }
}
