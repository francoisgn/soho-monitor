import Foundation
import Testing

@testable import SohoMonitorCore

@Suite struct FullDiskAccessHintTests {
    @Test func aRefusalShowsTheHintAndAScanWithoutOneRemovesIt() {
        var hint = FullDiskAccessHint()
        #expect(hint.isShown(refused: true))
        hint.scanCompleted(refused: false, anotherPending: false)
        #expect(!hint.isShown(refused: false))
    }

    @Test func dismissingLastsAcrossRefusedScansAndLaunches() {
        var hint = FullDiskAccessHint()
        hint.dismiss()
        hint.scanCompleted(refused: true, anotherPending: false)
        #expect(!hint.isShown(refused: true))
        var relaunched = FullDiskAccessHint(dismissed: hint.dismissed, recheckAtLaunch: hint.recheckAtLaunch)
        let rescan1 = relaunched.launched(refused: true)
        #expect(!rescan1)
        #expect(!relaunched.isShown(refused: true))
    }

    @Test func aRefusalAfterAScanWithoutOneIsNewsAgain() {
        // The access worked, then was lost (an ad hoc rebuild): the old dismissal was about another situation.
        var hint = FullDiskAccessHint(dismissed: true)
        hint.scanCompleted(refused: false, anotherPending: false)
        #expect(hint.isShown(refused: true))
    }

    @Test func leavingSettingsRechecksOnlyAfterTheButtonWasUsed() {
        var hint = FullDiskAccessHint()
        let rescan2 = hint.settingsLeft()
        #expect(!rescan2)
        hint.settingsOpened()
        let rescan3 = hint.settingsLeft()
        #expect(rescan3)
        hint.scanCompleted(refused: true, anotherPending: false)
        // Still refused: a later, unrelated visit to System Settings starts nothing.
        let rescan4 = hint.settingsLeft()
        #expect(!rescan4)
        #expect(hint.isShown(refused: true))
    }

    @Test func aScanThatEndsWhileSettingsIsOpenDoesNotCountAsTheRecheck() {
        var hint = FullDiskAccessHint()
        hint.settingsOpened()
        hint.scanCompleted(refused: true, anotherPending: false)
        let rescan5 = hint.settingsLeft()
        #expect(rescan5)
    }

    @Test func aScanStartedBeforeTheReturnDoesNotCountAsTheRecheck() {
        // Left during a scan: that scan may have measured before the grant, another one follows it and is the recheck.
        var hint = FullDiskAccessHint()
        hint.settingsOpened()
        let left = hint.settingsLeft()
        #expect(left)
        hint.scanCompleted(refused: true, anotherPending: true)
        #expect(hint.awaitsRecheck)
        hint.scanCompleted(refused: true, anotherPending: false)
        #expect(!hint.awaitsRecheck)
    }

    @Test func oneReturnAsksForOneScan() {
        // Switching to another app, then quitting System Settings during the scan, is still the same return.
        var hint = FullDiskAccessHint()
        hint.settingsOpened()
        let left = hint.settingsLeft()
        let quit = hint.settingsLeft()
        #expect(left)
        #expect(!quit)
    }

    @Test func goingBackToSettingsMakesTheNextReturnCount() {
        // The password dialog, or a detour by another app, can report a first return before the access is given.
        var hint = FullDiskAccessHint()
        hint.settingsOpened()
        _ = hint.settingsLeft()
        hint.settingsEntered()
        hint.scanCompleted(refused: true, anotherPending: false)
        let left = hint.settingsLeft()
        #expect(left)
    }

    @Test func aRecheckThatDoesNotCompleteEndsTheWait() {
        // Failed, or another process was scanning: later visits to System Settings must not each start a scan.
        var hint = FullDiskAccessHint()
        hint.settingsOpened()
        _ = hint.settingsLeft()
        hint.scanNotCompleted(anotherPending: false)
        hint.settingsEntered()
        let left = hint.settingsLeft()
        #expect(!left)
        #expect(hint.recheckAtLaunch)
        #expect(hint.isShown(refused: true))
    }

    @Test func anIncompleteScanBeforeTheRecheckKeepsTheWait() {
        var hint = FullDiskAccessHint()
        hint.settingsOpened()
        hint.scanNotCompleted(anotherPending: false)  // ended while System Settings was in front
        #expect(hint.awaitsRecheck)
        _ = hint.settingsLeft()
        hint.scanNotCompleted(anotherPending: true)  // the recheck comes next
        #expect(hint.awaitsRecheck)
    }

    @Test func theRelaunchAskedByMacOSRechecksOnce() {
        var hint = FullDiskAccessHint()
        hint.settingsOpened()
        let rescan8 = hint.settingsLeft()
        #expect(rescan8)
        // Even when the scan at the return was still refused: the grant may count only after the relaunch.
        hint.scanCompleted(refused: true, anotherPending: false)
        var relaunched = FullDiskAccessHint(dismissed: hint.dismissed, recheckAtLaunch: hint.recheckAtLaunch)
        let rescan9 = relaunched.launched(refused: true)
        #expect(rescan9)
        #expect(!relaunched.recheckAtLaunch)
        let rescan10 = relaunched.launched(refused: true)
        #expect(!rescan10)
    }

    @Test func aLaunchWithoutARefusalRechecksNothing() {
        var hint = FullDiskAccessHint(recheckAtLaunch: true)
        let rescan11 = hint.launched(refused: false)
        #expect(!rescan11)
        #expect(!hint.recheckAtLaunch)
    }

    @Test func aScanWithoutARefusalEndsEveryWait() {
        var hint = FullDiskAccessHint()
        hint.settingsOpened()
        hint.scanCompleted(refused: false, anotherPending: false)
        let rescan12 = hint.settingsLeft()
        #expect(!rescan12)
        #expect(!hint.recheckAtLaunch)
    }
}

@Suite struct FullDiskAccessTextTests {
    private let texts = [true, false].map { FullDiskAccessText.lines(adHoc: $0, openFailed: false) }

    @Test func neverClaimsThePermissionIsMissingOrGranted() {
        // Only the refusal is known (no API reports the permission): the text says what macOS did and what usually helps.
        for text in texts.map({ $0.joined(separator: " ") }) + [FullDiskAccessText.title] {
            for claim in ["not granted", "is missing", "lacks", "does not have", "is granted"] {
                #expect(!text.localizedCaseInsensitiveContains(claim), "\(claim)")
            }
        }
        #expect(texts[1].joined().contains("usually"))
    }

    @Test func explainsThePlaceAndTheRelaunch() {
        let text = texts[1].joined(separator: " ")
        #expect(text.contains("System Settings › Privacy & Security › Full Disk Access"))
        #expect(text.contains("reopen"))
        #expect(!text.contains("ad hoc"))
    }

    @Test func anAdHocBuildSaysTheAccessMayBeLost() {
        #expect(texts[0].contains { $0.contains("ad hoc") && $0.contains("each new build") })
    }

    @Test func aFailedLinkSaysHowToOpenSettings() {
        #expect(FullDiskAccessText.lines(adHoc: false, openFailed: true).contains { $0.contains("Apple menu") })
    }
}

@Suite struct FullDiskAccessLinkTests {
    @Test func triesTheCurrentPaneThenTheLegacyOneThenSettingsItself() {
        var tried: [String] = []
        let opened = FullDiskAccessLink.open {
            tried.append($0.absoluteString)
            return false
        }
        #expect(!opened)
        #expect(
            tried == [
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
                "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
                "x-apple.systempreferences:",
            ])
    }

    @Test func stopsAtTheFirstLinkThatOpens() {
        var count = 0
        let opened = FullDiskAccessLink.open { _ in
            count += 1
            return count == 2
        }
        #expect(opened)
        #expect(count == 2)
    }
}

@Suite struct CodeSignatureTests {
    @Test func anAppleBinaryIsNotAdHoc() {
        #expect(CodeSignature.isAdHoc(at: URL(fileURLWithPath: "/bin/ls")) == false)
    }

    @Test func noCodeIsUnknown() {
        #expect(CodeSignature.isAdHoc(at: URL(fileURLWithPath: "/nonexistent/app")) == nil)
    }

    @Test func aBinarySignedWithoutIdentityIsAdHoc() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lot43-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tool = folder.appendingPathComponent("tool")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/ls"), to: tool)
        let signed = try await ProcessRunner().run("/usr/bin/codesign", ["--force", "--sign", "-", tool.path])
        #expect(signed.status == 0)
        #expect(CodeSignature.isAdHoc(at: tool) == true)
    }
}
