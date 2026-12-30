import AppKit
import Observation
import SohoMonitorCore

/// Ties `FullDiskAccessHint` to the system: saved values, System Settings opened and left, this build's signature.
@MainActor @Observable
final class FullDiskAccessModel {
    private(set) var hint: FullDiskAccessHint {
        didSet {
            guard hint != oldValue else { return }
            UserDefaults.standard.set(hint.dismissed, forKey: FullDiskAccessHint.dismissedKey)
            UserDefaults.standard.set(hint.recheckAtLaunch, forKey: FullDiskAccessHint.recheckAtLaunchKey)
        }
    }
    /// No link opened, not even System Settings itself.
    private(set) var openFailed = false
    /// Asks for one new scan; set by `AppModel`.
    @ObservationIgnored var recheck: (() -> Void)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// Read once, when the block is first shown: the signature does not change while the app runs.
    static let isAdHoc = CodeSignature.isAdHoc(at: Bundle.main.bundleURL) ?? false

    init() {
        let defaults = UserDefaults.standard
        hint = FullDiskAccessHint(
            dismissed: defaults.object(forKey: FullDiskAccessHint.dismissedKey) as? Bool ?? false,
            recheckAtLaunch: defaults.object(forKey: FullDiskAccessHint.recheckAtLaunchKey) as? Bool ?? false)
    }

    func dismiss() { hint.dismiss() }

    func openSettings() {
        observeSettings()
        openFailed = !FullDiskAccessLink.open { NSWorkspace.shared.open($0) }
        if !openFailed { hint.settingsOpened() }
    }

    func launched(refused: Bool) {
        if hint.launched(refused: refused) { recheck?() }
    }

    func scanCompleted(refused: Bool, anotherPending: Bool) {
        hint.scanCompleted(refused: refused, anotherPending: anotherPending)
    }

    func scanNotCompleted(anotherPending: Bool) {
        hint.scanNotCompleted(anotherPending: anotherPending)
    }

    /// The app is an accessory whose panel never activates it, so it gets no `didBecomeActive` when the user comes
    /// back: the return is System Settings leaving the front, or quitting.
    private func observeSettings() {
        guard observers.isEmpty else { return }
        let names = [
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ]
        observers = names.map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == FullDiskAccessLink.settingsBundleIdentifier else { return }
                let entered = name == NSWorkspace.didActivateApplicationNotification
                MainActor.assumeIsolated { entered ? self?.hint.settingsEntered() : self?.settingsLeft() }
            }
        }
    }

    private func settingsLeft() {
        if hint.settingsLeft() { recheck?() }
    }
}
