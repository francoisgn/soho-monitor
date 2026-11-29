import Foundation
import Testing

@testable import SohoMonitorCore

/// Characterisation of every rounding threshold of the formatters (#112): pinned before the formatters were merged
/// into one family, so a shared rounding cannot shift a displayed string.
@Suite struct FormatThresholdTests {
    @Test func decimalBytesAtTheThresholds() {
        #expect(ByteFormat.short(999_949_999_999) == "999.9 GB")
        #expect(ByteFormat.short(999_950_000_000) == "1.00 TB")
        #expect(ByteFormat.short(999_499_999) == "999 MB")
        #expect(ByteFormat.short(999_500_000) == "1.0 GB")
    }

    @Test func binaryMemoryAtTheThresholds() {
        let mib: UInt64 = 1_048_576
        #expect(MemoryFormat.short(1023 * mib) == "1023 MB")
        #expect(MemoryFormat.short(UInt64(1023.4 * Double(mib))) == "1023 MB")
        #expect(MemoryFormat.short(UInt64(1023.5 * Double(mib))) == "1.0 GB")
        #expect(MemoryFormat.short(16 * 1024 * mib) == "16.0 GB")
        #expect(MemoryFormat.short(UInt64(99.94 * 1024 * Double(mib))) == "99.9 GB")
        #expect(MemoryFormat.short(UInt64(99.96 * 1024 * Double(mib))) == "100 GB")
        #expect(MemoryFormat.short(0) == "0 MB")
    }

    static let percents: [(Double?, String)] = [
        (nil, "—"), (.nan, "—"), (.infinity, "—"), (-0.2, "0%"), (0, "0%"), (0.004, "0%"), (0.005, "1%"),
        (0.234, "23%"), (0.995, "100%"), (1, "100%"), (1.7, "100%"),
    ]

    @Test(arguments: percents)
    func fractionAsWholePercent(fraction: Double?, expected: String) {
        #expect(PercentFormat.whole(fraction) == expected)
    }

    @Test func percentValueRounding() {
        #expect(ResetFormat.percent(0.4) == "0%")
        #expect(ResetFormat.percent(0.5) == "1%")
        #expect(ResetFormat.percent(83.4) == "83%")
        #expect(ResetFormat.percent(83.5) == "84%")
    }

    static let bars: [(Int64, Int64, String)] = [
        (0, 100, "0%"), (-5, 100, "0%"), (10, 0, "0%"), (1, 1000, "<1%"), (49, 10_000, "<1%"), (50, 10_000, "1%"),
        (1, 200, "1%"), (999, 1000, "100%"),
    ]

    @Test(arguments: bars)
    func barShare(bytes: Int64, scale: Int64, expected: String) {
        #expect(DiskBar.share(bytes, of: scale) == expected)
    }

    @Test func relativeAgeRoundsAtTheBoundaries() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func age(_ seconds: Double) -> String { RelativeAge.string(from: now.addingTimeInterval(-seconds), now: now) }
        #expect(age(29.9) == "just now")
        #expect(age(30) == "1 min ago")
        #expect(age(59.4 * 60) == "59 min ago")
        #expect(age(59.5 * 60) == "1 h ago")
        #expect(age(47.4 * 3600) == "47 h ago")
        #expect(age(47.5 * 3600) == "2 d ago")
        #expect(age(36 * 24 * 3600) == "36 d ago")
    }

    static let uptimes: [(TimeInterval, String)] = [
        (-3, "< 1 min"), (59, "< 1 min"), (60, "1 min"), (3599, "59 min"), (3600, "1 h 0 min"), (45_000, "12 h 30 min"),
        (86_400, "1 d 0 h"), (6_652_800 + 8 * 3600, "77 d 8 h"),
    ]

    @Test(arguments: uptimes)
    func uptimeWording(seconds: TimeInterval, expected: String) {
        #expect(NASFormat.uptime(seconds) == expected)
    }

    @Test func resetWordingFromOneParts() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func short(_ seconds: Double) -> String { ResetFormat.short(now.addingTimeInterval(seconds), now: now) }
        func spoken(_ seconds: Double) -> String { ResetFormat.spoken(now.addingTimeInterval(seconds), now: now) }
        #expect(short(0.4) == "1m")
        #expect(short(-5) == "now")
        #expect(short(44 * 60 - 30) == "44m")
        #expect(short(3 * 3600 + 5 * 60) == "3h05")
        #expect(short(3 * 3600) == "3h")
        #expect(short(2 * 86_400 + 12 * 3600) == "2d12h")
        #expect(short(2 * 86_400) == "2d")
        #expect(spoken(3 * 3600 + 5 * 60) == "resets in 3 hours 5 minutes")
        #expect(spoken(86_400 + 3600) == "resets in 1 day 1 hour")
        #expect(spoken(-1) == "resets now")
    }
}
