import Testing

@testable import SohoMonitorCore

/// What a configuration reload does to the disk scan, scanning or not (#123).
@Suite struct DiskReloadActionTests {
    private let disk = DiskConfig(categories: [DiskCategory(group: "A", label: "A", source: .paths(["/x"]))])

    private func edit(_ change: (inout AppConfig) -> Void) -> (AppConfig, AppConfig) {
        let before = AppConfig(disk: disk)
        var after = before
        change(&after)
        return (before, after)
    }

    @Test func intervalOnlyChangeKeepsAScanInFlight() {
        let (before, after) = edit { $0.disk.scanIntervalMinutes = 45 }
        #expect(ConfigChange.diskAction(from: before, to: after, scanning: true) == .keepRunning)
        #expect(ConfigChange.diskAction(from: before, to: after, scanning: false) == .reschedule)
    }

    @Test func categoryChangeRestartsIdleOrQueuesBehindARunningScan() {
        let (before, after) = edit {
            $0.disk.categories = [DiskCategory(group: "B", label: "B", source: .paths(["/y"]))]
        }
        #expect(ConfigChange.diskAction(from: before, to: after, scanning: false) == .rescanNow)
        #expect(ConfigChange.diskAction(from: before, to: after, scanning: true) == .rescanAfterCurrent)
    }

    @Test func nonDiskChangeDoesNothing() {
        let (before, after) = edit { $0.claude = ClaudeConfig(accounts: []) }
        #expect(ConfigChange.diskAction(from: before, to: after, scanning: true) == .keepRunning)
        #expect(ConfigChange.diskAction(from: before, to: after, scanning: false) == .keepRunning)
    }

    @Test func firstValidConfigurationSchedulesOrWaitsForTheRunningScan() {
        let first = AppConfig(disk: disk)
        #expect(ConfigChange.diskAction(from: nil, to: first, scanning: false) == .reschedule)
        #expect(ConfigChange.diskAction(from: nil, to: first, scanning: true) == .keepRunning)
    }
}
