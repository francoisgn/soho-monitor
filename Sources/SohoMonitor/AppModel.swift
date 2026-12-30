import AppKit
import Observation
import SohoMonitorCore

/// UI state of the app: configuration, last snapshot, scan state. Everything heavy runs off the main actor.
@MainActor @Observable
final class AppModel {
    let configURL: URL
    private(set) var configState = ConfigState()
    /// `didSet` does not run in `init`: set the snapshot after init (as `start()` does), or `presentation` stays nil.
    private(set) var snapshot: DiskSnapshot? {
        didSet { presentation = presentationCache.update(snapshot) }
    }
    /// The disk card's derived data (groups, bar scale, partial note), built once per snapshot, not per card body.
    private(set) var presentation: DiskPresentation?
    @ObservationIgnored private var presentationCache = DiskPresentationCache()
    private(set) var isScanning = false
    private(set) var lastScanError: String?
    var panelVisible: Bool {
        didSet {
            UserDefaults.standard.set(panelVisible, forKey: Self.panelVisibleKey)
            updatePanelDemand()
        }
    }
    /// One signal for every module that works for the panel (live sampling, Claude, NAS): the menu toggle and the
    /// window's on-screen state together. The toggle alone starts nothing; turning it off stops everything at once,
    /// before the window is even ordered out.
    @ObservationIgnored private(set) var panelDemand = PanelDemand.off
    /// Told of every `panelDemand` change, after Claude and the NAS; set by the app delegate for the system cards.
    @ObservationIgnored var onPanelDemand: ((PanelDemand) -> Void)?
    /// Told of the `system:` section at each (re)load; set by the app delegate for the system cards.
    @ObservationIgnored var onSystemConfig: ((SystemConfig) -> Void)?
    /// The panel's window is ordered in and not fully occluded, as `DesktopPanelController` last reported it.
    @ObservationIgnored private var panelOnScreen = false
    /// How opaque the desktop panel's tiles are, picked in the menu bar menu. A UI preference saved in UserDefaults,
    /// like the panel's visibility and position, not a key of the YAML (which says what to monitor).
    var tileOpacity: TileOpacity {
        didSet { UserDefaults.standard.set(tileOpacity.rawValue, forKey: TileOpacity.defaultsKey) }
    }
    /// How opaque the whole desktop panel is, picked in the menu bar menu; saved in UserDefaults like `tileOpacity`.
    var panelOpacity: PanelOpacity {
        didSet { UserDefaults.standard.set(panelOpacity.rawValue, forKey: PanelOpacity.defaultsKey) }
    }
    /// System Settings › Accessibility › Display, kept current from `start()`: either one shows the panel in full
    /// whatever `panelOpacity` says (`PanelOpacity.alpha`).
    private(set) var increaseContrast = false
    private(set) var reduceTransparency = false
    /// The alpha the desktop panel window takes.
    var panelAlpha: Double {
        panelOpacity.alpha(increaseContrast: increaseContrast, reduceTransparency: reduceTransparency)
    }
    /// The panel is shown in full because of an accessibility setting, not because 100 % is picked.
    var panelOpacityOverridden: Bool {
        panelOpacity.isOverridden(increaseContrast: increaseContrast, reduceTransparency: reduceTransparency)
    }
    /// The Claude card's state; refreshed only while the panel is on screen.
    let claude = ClaudeUsageModel()
    /// The NAS module: configuration, Keychain state (credential window) and the card's data, polled only while the
    /// panel is on screen.
    let synology = SynologyModel()
    /// The UniFi module, polled only while the panel is on screen.
    let unifi = UniFiModel()
    /// The disk card's Full Disk Access block.
    let fullDiskAccess = FullDiskAccessModel()
    var refusedByMacOS: Bool { presentation?.refusedByMacOS ?? false }

    @ObservationIgnored private let store: SnapshotStore
    @ObservationIgnored private let coordinator: ScanCoordinator
    @ObservationIgnored private var scheduleTask: Task<Void, Never>?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var displayOptionsObserver: NSObjectProtocol?
    @ObservationIgnored private var configFingerprint: FileFingerprint?
    /// End of the last scan attempt, failed ones included: a failure waits one interval before the next try.
    @ObservationIgnored private var lastAttempt: Date?
    /// Categories (or the access to folders) changed while a scan was running: scan again when it ends.
    @ObservationIgnored private var rescanPending = false

    static let panelVisibleKey = "panel.visible"

    init(
        configURL: URL = ConfigFile.defaultURL(
            environment: ProcessInfo.processInfo.environment, home: NSHomeDirectory()),
        store: SnapshotStore = SnapshotStore(directory: SnapshotStore.defaultDirectory)
    ) {
        self.configURL = configURL
        self.store = store
        coordinator = ScanCoordinator(
            scanner: DiskScanner(runner: ProcessRunner(), paths: GlobPathResolver(home: NSHomeDirectory())),
            lockURL: SnapshotStore.defaultLockURL)
        panelVisible = UserDefaults.standard.object(forKey: Self.panelVisibleKey) as? Bool ?? true
        tileOpacity = TileOpacity(stored: UserDefaults.standard.object(forKey: TileOpacity.defaultsKey))
        panelOpacity = PanelOpacity(stored: UserDefaults.standard.object(forKey: PanelOpacity.defaultsKey))
    }

    var disk: DiskConfig { configState.config.disk }

    /// Loads the configuration and the cached snapshot, then schedules scans and watches the file.
    func start() {
        snapshot = store.load()
        reloadConfig()
        schedule()
        watchConfig()
        watchDisplayOptions()
        fullDiskAccess.recheck = { [weak self] in self?.rescanNowOrNext() }
        fullDiskAccess.launched(refused: refusedByMacOS)
    }

    /// From `DesktopPanelController`: the window is (or is no longer) on screen. Covered, screen locked and display
    /// asleep all report it occluded.
    func setPanelOnScreen(_ onScreen: Bool) {
        panelOnScreen = onScreen
        updatePanelDemand()
    }

    private func updatePanelDemand() {
        let demand = PanelDemand(shown: panelVisible, visible: panelOnScreen)
        guard demand != panelDemand else { return }
        panelDemand = demand
        claude.setDemand(demand)
        synology.setDemand(demand)
        unifi.setDemand(demand)
        onPanelDemand?(demand)
        // The scan cadence depends on it: coming on screen with a stale cache starts one scan at once, going off
        // screen stretches the wait. A scan in flight finishes and reschedules itself.
        if !isScanning { schedule() }
    }

    func rescanNow() {
        Task { await scan() }
    }

    /// The scan in flight may have measured before what changed: another one follows it.
    private func rescanNowOrNext() {
        if isScanning { rescanPending = true } else { rescanNow() }
    }

    // MARK: Configuration

    private func reloadConfig() {
        configFingerprint = FileFingerprint(url: configURL)
        let previous = configState.hasValidConfig ? configState.config : nil
        configState.apply(ConfigFile.load(configURL))
        claude.apply(configState.config.claude)
        synology.apply(configState.config.synology)
        unifi.apply(configState.config.unifi)
        onSystemConfig?(configState.config.system)
        guard configState.hasValidConfig else { return }
        switch ConfigChange.diskAction(from: previous, to: configState.config, scanning: isScanning) {
        case .keepRunning: break
        case .reschedule: schedule()
        case .rescanNow: rescanNow()
        case .rescanAfterCurrent: rescanPending = true
        }
    }

    /// Polls the file's identity every 2 s: it follows a symbolic link (a config kept in a dotfiles repository) and
    /// survives editors that save by replacing the file, which a vnode watcher on the old inode would miss.
    private func watchConfig() {
        watchTask?.cancel()
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                if FileFingerprint(url: self.configURL) != self.configFingerprint { self.reloadConfig() }
            }
        }
    }

    /// Reads the accessibility display options now and whenever they change: AppKit posts the change on the workspace
    /// notification centre (`NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification`, NSAccessibility.h).
    private func watchDisplayOptions() {
        readDisplayOptions()
        guard displayOptionsObserver == nil else { return }
        displayOptionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.readDisplayOptions() }
        }
    }

    private func readDisplayOptions() {
        let workspace = NSWorkspace.shared
        // Assigned only on a change: the notification also fires for options this does not read (Reduce Motion…).
        if workspace.accessibilityDisplayShouldIncreaseContrast != increaseContrast {
            increaseContrast = workspace.accessibilityDisplayShouldIncreaseContrast
        }
        if workspace.accessibilityDisplayShouldReduceTransparency != reduceTransparency {
            reduceTransparency = workspace.accessibilityDisplayShouldReduceTransparency
        }
    }

    // MARK: Scans

    private func schedule() {
        scheduleTask?.cancel()
        let next = ScanSchedule.nextScan(
            lastUpdated: snapshot?.updated, lastAttempt: lastAttempt, intervalMinutes: disk.scanIntervalMinutes,
            now: .now, demand: panelDemand)
        scheduleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            await self.scanIfDue()
        }
    }

    /// Automatic scans only: adopt a newer cache first (written by `SohoMonitor --scan`), then scan only if it is
    /// still due.
    private func scanIfDue() async {
        if let cached = store.load(), cached.updated > (snapshot?.updated ?? .distantPast) { snapshot = cached }
        let next = ScanSchedule.nextScan(
            lastUpdated: snapshot?.updated, lastAttempt: lastAttempt, intervalMinutes: disk.scanIntervalMinutes,
            now: .now, demand: panelDemand)
        if next.timeIntervalSinceNow > 1 {
            schedule()
        } else {
            await scan()
        }
    }

    private func scan() async {
        guard configState.hasValidConfig, !isScanning else { return }
        isScanning = true
        let outcome = await coordinator.scanIfIdle(disk)
        isScanning = false
        lastAttempt = .now
        switch outcome {
        case .completed(let result):
            snapshot = result
            lastScanError = nil
            fullDiskAccess.scanCompleted(refused: refusedByMacOS, anotherPending: rescanPending)
            let store = store
            let saved = await Task.detached(priority: .background) { () -> String? in
                do {
                    try store.save(result)
                    return nil
                } catch {
                    return "cannot write the cache \(store.url.path): \(error.localizedDescription)"
                }
            }.value
            if let saved { lastScanError = saved }
        case .failed(let message):
            lastScanError = message
            fullDiskAccess.scanNotCompleted(anotherPending: rescanPending)
        case .alreadyRunning:
            // Another process (`SohoMonitor --scan`) holds the lock. Its result is adopted from the shared cache by
            // the next automatic scan (`scanIfDue`), one interval (or the slow off-screen cadence) from now.
            lastScanError = "another scan is running (SohoMonitor --scan); its result will be picked up"
            fullDiskAccess.scanNotCompleted(anotherPending: rescanPending)
        }
        if rescanPending {
            rescanPending = false
            rescanNow()
        } else {
            schedule()
        }
    }

    // MARK: Presentation

    var menuSummary: String {
        snapshot.map(DiskSummary.menuLine(of:)) ?? (isScanning ? "First scan in progress…" : "No disk data yet")
    }

    var freeLevel: FreeSpaceLevel {
        guard let snapshot else { return .normal }
        return FreeSpaceLevel(
            free: snapshot.free, total: snapshot.total, warningPercent: disk.freeWarningPercent,
            criticalPercent: disk.freeCriticalPercent)
    }
}
