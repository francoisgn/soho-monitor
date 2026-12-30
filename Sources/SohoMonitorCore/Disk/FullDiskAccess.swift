import Foundation
import Security

// macOS has no API that reports Full Disk Access. The app infers nothing beyond what its own scan met: `du` prints
// "Operation not permitted" (EPERM) when something other than POSIX permissions refuses a folder, macOS privacy being
// the usual case ("On File System Permissions", https://developer.apple.com/forums/thread/678819). Full Disk Access
// may not lift every such refusal (data vaults, same page), so the texts say what happened and what usually helps,
// never that the permission is granted or missing. No other app's data is opened to probe it.

/// When the disk card offers Full Disk Access, and when a visit to System Settings is worth a new scan.
/// `refused` is always the last known scan's answer (`DiskPresentation.refusedByMacOS`).
public struct FullDiskAccessHint: Sendable, Equatable {
    /// UserDefaults keys of the two values that survive a launch.
    public static let dismissedKey = "disk.fullDiskAccess.dismissed"
    public static let recheckAtLaunchKey = "disk.fullDiskAccess.recheckAtLaunch"

    /// Dismissed by the user: lasts until one of the app's scans meets no refusal.
    public private(set) var dismissed: Bool
    /// The Settings pane was opened: the next launch scans at once, as macOS may ask to quit and reopen the app
    /// before the access counts.
    public private(set) var recheckAtLaunch: Bool
    /// The pane was opened in this session and no scan has followed the return yet.
    private(set) var awaitsRecheck = false
    /// System Settings was left since it was last in front: the scan for this return is asked for.
    private var returned = false

    public init(dismissed: Bool = false, recheckAtLaunch: Bool = false) {
        self.dismissed = dismissed
        self.recheckAtLaunch = recheckAtLaunch
    }

    public func isShown(refused: Bool) -> Bool { refused && !dismissed }

    public mutating func dismiss() { dismissed = true }

    public mutating func settingsOpened() {
        recheckAtLaunch = true
        awaitsRecheck = true
        returned = false
    }

    /// System Settings is in front again: the next return counts as a new one.
    public mutating func settingsEntered() { returned = false }

    /// System Settings is no longer in front. True: scan again (now, or after the scan in flight). True once per
    /// return: switching to another app, then quitting System Settings, reports it twice.
    public mutating func settingsLeft() -> Bool {
        guard awaitsRecheck, !returned else { return false }
        returned = true
        return true
    }

    /// The app starts. True: scan now, whatever the age of the cache.
    public mutating func launched(refused: Bool) -> Bool {
        defer { recheckAtLaunch = false }
        return recheckAtLaunch && refused
    }

    /// One of the app's own scans ended (not a cache written by `--scan`, which runs with the terminal's rights).
    /// `anotherPending`: a new scan follows because of something that happened during this one.
    public mutating func scanCompleted(refused: Bool, anotherPending: Bool) {
        if !refused {
            self = FullDiskAccessHint()
        } else {
            endWait(anotherPending: anotherPending)
        }
    }

    /// A scan failed, or another process was scanning. The wait ends too, or each later visit to System Settings
    /// would start a full scan; the schedule and the next launch still scan again.
    public mutating func scanNotCompleted(anotherPending: Bool) { endWait(anotherPending: anotherPending) }

    private mutating func endWait(anotherPending: Bool) {
        guard returned, !anotherPending else { return }
        awaitsRecheck = false
        returned = false
    }
}

/// The texts of the disk card's Full Disk Access block.
public enum FullDiskAccessText {
    public static let title = "macOS refused some folders"

    /// One paragraph per line. `adHoc`: this build is signed without a certificate, so macOS ties a permission to
    /// this exact build (TN3127, "Designated requirement":
    /// https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).
    public static func lines(adHoc: Bool, openFailed: Bool) -> [String] {
        var lines = [
            "What they hold is counted in Other, not in the groups marked ⚠︎. Full Disk Access usually fixes it: turn "
                + "on SohoMonitor in System Settings › Privacy & Security › Full Disk Access, then quit and reopen it "
                + "if macOS asks."
        ]
        if adHoc {
            lines.append(
                "This build has an ad hoc signature: each new build may need the access again. If SohoMonitor is "
                    + "already on in the list, remove it and add it again.")
        }
        if openFailed { lines.append("System Settings did not open: open it from the Apple menu.") }
        return lines
    }
}

/// Links to the Full Disk Access pane. Apple documents no such link. The identifiers were read on macOS 27.2.1 in
/// `SecurityPrivacyExtension.appex`: its bundle identifier, its `legacyBundleIdentifier`, and the pane's
/// `revealElementKeyName` in `TCCServiceList.plist`.
public enum FullDiskAccessLink {
    static let candidates = [
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
        "x-apple.systempreferences:",
    ]
    public static let settingsBundleIdentifier = "com.apple.systempreferences"

    /// Tries each link until `opener` accepts one: the pane, its older name, then System Settings itself.
    public static func open(using opener: (URL) -> Bool) -> Bool {
        candidates.lazy.compactMap(URL.init(string:)).contains(where: opener)
    }
}

/// How a piece of code on disk is signed.
public enum CodeSignature {
    /// True for an ad hoc signature (no identity), nil when there is no readable signature.
    public static func isAdHoc(at url: URL) -> Bool? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
            let flags = (information as? [String: Any])?[kSecCodeInfoFlags as String] as? NSNumber
        else { return nil }
        return SecCodeSignatureFlags(rawValue: flags.uint32Value).contains(.adhoc)
    }
}
