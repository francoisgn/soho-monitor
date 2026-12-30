import Foundation
import Synchronization
import Testing

@testable import SohoMonitorCore

// Addresses are documentation ranges only (RFC 5737, RFC 3849).

private enum Fixture {
    static let start = ContinuousClock.now
    static let wifi = NetworkInterface(kind: .wifi, name: "en0")
    static let ethernet = NetworkInterface(kind: .ethernet, name: "en7")

    static func counters(
        _ received: UInt64, _ sent: UInt64 = 0, index: UInt32 = 11, linkSpeed: UInt64 = 1_000_000_000,
        at seconds: Double = 0
    ) -> InterfaceCounters {
        InterfaceCounters(
            index: index, received: received, sent: sent, linkSpeed: linkSpeed,
            at: start.advanced(by: .milliseconds(Int(seconds * 1000))))
    }

    static func reading(_ counters: InterfaceCounters) -> InterfaceReading {
        InterfaceReading(counters: counters, ipv4: ["192.0.2.10"], ipv6: ["2001:db8::10"])
    }

    static func activity(_ rate: NetworkRate?, on interface: NetworkInterface = wifi) -> NetworkActivity {
        NetworkActivity(interface: interface, ipv4: ["192.0.2.10"], ipv6: ["2001:db8::10"], rate: rate)
    }
}

@Suite struct NetworkRateTests {
    @Test func ratesAreTheDeltaOverTheElapsedTime() {
        let old = Fixture.counters(1_000, 500)
        #expect(
            NetworkRate.between(old, Fixture.counters(3_000, 800, at: 1)) == NetworkRate(download: 2_000, upload: 300))
        #expect(
            NetworkRate.between(old, Fixture.counters(3_000, 800, at: 2)) == NetworkRate(download: 1_000, upload: 150))
        #expect(NetworkRate.between(old, Fixture.counters(1_000, 500, at: 1)) == NetworkRate(download: 0, upload: 0))
    }

    @Test func aWrapped32BitCounterGivesTheRealDelta() {
        let old = Fixture.counters(4_294_966_296, 10)  // 1000 bytes below 2^32
        let rate = NetworkRate.between(old, Fixture.counters(2_000, 20, at: 1))
        #expect(rate == NetworkRate(download: 3_000, upload: 10))
    }

    @Test func eachDirectionWrapsOnItsOwn() {
        let old = Fixture.counters(10, 4_294_966_296)
        #expect(
            NetworkRate.between(old, Fixture.counters(20, 2_000, at: 1)) == NetworkRate(download: 10, upload: 3_000))
    }

    @Test func aRestartedCounterIsNotTakenForAWrap() {
        // Read as a wrap, 3e9 → 0 would be a 1.3 GB/s peak on a 1 Gbit/s link.
        #expect(NetworkRate.between(Fixture.counters(3_000_000_000), Fixture.counters(0, at: 1)) == nil)
        // Without a link speed the bound is 10 Gbit/s.
        #expect(
            NetworkRate.between(
                Fixture.counters(1_000_000), Fixture.counters(0, linkSpeed: 0, at: 1)) == nil)
    }

    @Test func aWiderCounterGoingBackwardsGivesNoRate() {
        #expect(NetworkRate.between(Fixture.counters(5_000_000_000), Fixture.counters(4_999_999_999, at: 1)) == nil)
        #expect(NetworkRate.between(Fixture.counters(5_000_000_000), Fixture.counters(10, at: 1)) == nil)
    }

    @Test func noRateWithoutElapsedTimeOrAcrossInterfaces() {
        let old = Fixture.counters(1_000, at: 1)
        #expect(NetworkRate.between(old, Fixture.counters(2_000, at: 1)) == nil)
        #expect(NetworkRate.between(old, Fixture.counters(2_000, at: 0)) == nil)
        #expect(NetworkRate.between(old, Fixture.counters(2_000, index: 12, at: 2)) == nil)
    }
}

@Suite struct NetworkLinkTests {
    @Test func theFirstPhysicalInterfaceIsThePrimaryOne() {
        #expect(NetworkLink(satisfied: true, interfaces: [Fixture.ethernet, Fixture.wifi]) == .up(Fixture.ethernet))
    }

    @Test func aTunnelOrLoopbackIsNeverThePrimaryOne() {
        let tunnel = NetworkInterface(kind: .other, name: "utun4")
        #expect(NetworkLink(satisfied: true, interfaces: [tunnel, Fixture.wifi]) == .up(Fixture.wifi))
        #expect(NetworkLink(satisfied: true, interfaces: [tunnel]) == .offline)
    }

    @Test func noPathOrNoInterfaceIsOffline() {
        #expect(NetworkLink(satisfied: false, interfaces: [Fixture.wifi]) == .offline)
        #expect(NetworkLink(satisfied: true, interfaces: []) == .offline)
    }
}

/// Plays back links and readings; `reading` nil: the interface does not exist.
private final class Playback: Sendable {
    struct State {
        var link: NetworkLink? = .up(Fixture.wifi)
        var reading: Result<InterfaceReading?, ProbeError> = .success(nil)
        var names: [String] = []
    }
    let state = Mutex(State())

    func set(link: NetworkLink? = .up(Fixture.wifi), _ counters: InterfaceCounters?) {
        state.withLock {
            $0.link = link
            $0.reading = .success(counters.map(Fixture.reading))
        }
    }

    var collector: NetworkCollector {
        NetworkCollector(
            link: { self.state.withLock { $0.link } },
            read: { name throws(ProbeError) in
                let result = self.state.withLock { state in
                    state.names.append(name)
                    return state.reading
                }
                return try result.get()
            })
    }
}

@Suite struct NetworkCollectorTests {
    @Test func theInterfaceShowsAtOnceAndTheRateFromTheSecondSample() async throws {
        let playback = Playback()
        let collector = playback.collector
        playback.set(Fixture.counters(1_000, 100))
        #expect(try await collector.sample() == .online(Fixture.activity(nil)))
        playback.set(Fixture.counters(2_000, 300, at: 1))
        #expect(try await collector.sample() == .online(Fixture.activity(NetworkRate(download: 1_000, upload: 200))))
        #expect(playback.state.withLock { $0.names } == ["en0", "en0"])
    }

    @Test func nothingIsReadBeforeTheLinkIsKnownOrWhenOffline() async throws {
        let playback = Playback()
        let collector = playback.collector
        playback.set(link: nil, Fixture.counters(1_000))
        #expect(try await collector.sample() == nil)
        playback.set(link: .offline, Fixture.counters(1_000))
        #expect(try await collector.sample() == .offline)
        #expect(playback.state.withLock { $0.names }.isEmpty)
    }

    @Test func anotherInterfaceRestartsTheRate() async throws {
        let playback = Playback()
        let collector = playback.collector
        playback.set(Fixture.counters(1_000))
        _ = try await collector.sample()
        playback.set(link: .up(Fixture.ethernet), Fixture.counters(900_000_000, index: 20, at: 1))
        #expect(try await collector.sample() == .online(Fixture.activity(nil, on: Fixture.ethernet)))
        playback.set(link: .up(Fixture.ethernet), Fixture.counters(900_000_500, index: 20, at: 2))
        #expect(
            try await collector.sample()
                == .online(Fixture.activity(NetworkRate(download: 500, upload: 0), on: Fixture.ethernet)))
    }

    @Test func anInterfaceThatDisappearsIsOfflineAndRestartsTheRate() async throws {
        let playback = Playback()
        let collector = playback.collector
        playback.set(Fixture.counters(5_000))
        _ = try await collector.sample()
        playback.set(nil)
        #expect(try await collector.sample() == .offline)
        playback.set(Fixture.counters(10, at: 2))
        #expect(try await collector.sample() == .online(Fixture.activity(nil)))
    }

    @Test func afterAResetTheCardKeepsItsRateForOneSample() async throws {
        let playback = Playback()
        let collector = playback.collector
        playback.set(Fixture.counters(1_000))
        _ = try await collector.sample()
        await collector.reset()  // the engine's answer to a sleep or a hidden panel
        playback.set(Fixture.counters(800_000_000, at: 3_600))
        #expect(try await collector.sample() == nil)
        playback.set(Fixture.counters(800_000_100, at: 3_601))
        #expect(try await collector.sample() == .online(Fixture.activity(NetworkRate(download: 100, upload: 0))))
    }

    @Test func anInterfaceChangedDuringAGapShowsAtOnce() async throws {
        let playback = Playback()
        let collector = playback.collector
        playback.set(Fixture.counters(1_000))
        _ = try await collector.sample()
        await collector.reset()
        playback.set(link: .up(Fixture.ethernet), Fixture.counters(1_000, index: 20, at: 60))
        #expect(try await collector.sample() == .online(Fixture.activity(nil, on: Fixture.ethernet)))
    }

    @Test func aFailedReadThrowsAndTheNextOneStartsAgain() async throws {
        let playback = Playback()
        let collector = playback.collector
        playback.set(Fixture.counters(1_000))
        _ = try await collector.sample()
        playback.state.withLock { $0.reading = .failure(.unreadable("getifaddrs: refused")) }
        await #expect(throws: ProbeError.unreadable("getifaddrs: refused")) { try await collector.sample() }
        playback.set(Fixture.counters(9_000, at: 2))
        #expect(try await collector.sample() == .online(Fixture.activity(nil)))
    }
}

@Suite struct InterfaceAddressTests {
    @Test func linkLocalAddressesAreSkipped() {
        let reading = InterfaceReading(
            counters: Fixture.counters(0),
            addresses: ["169.254.7.7", "192.0.2.10", "fe80::1", "febf::1", "2001:db8::10"])
        #expect(reading.ipv4 == ["192.0.2.10"])
        #expect(reading.ipv6 == ["2001:db8::10"])
    }

    /// The real call on the loopback interface, the only one every Mac and CI runner has: no address of the machine.
    @Test func loopbackIsReadAndAnUnknownInterfaceIsNil() throws {
        let loopback = try #require(try SystemInterfaces.read("lo0"))
        #expect(loopback.counters.index == if_nametoindex("lo0"))
        #expect(loopback.ipv4.contains("127.0.0.1"))
        #expect(loopback.ipv6.contains("::1"))
        #expect(try SystemInterfaces.read("none0") == nil)
    }
}

@Suite struct NetworkFormatTests {
    static let bytes: [(Double, String)] = [
        (-1, "0 KB/s"), (0, "0 KB/s"), (850_000, "850 KB/s"), (999_499, "999 KB/s"), (999_500, "1.0 MB/s"),
        (12_400_000, "12.4 MB/s"), (999_949_000, "999.9 MB/s"), (999_950_000, "1.00 GB/s"),
    ]

    @Test(arguments: bytes)
    func bytesPerSecondScaleByThemselves(rate: Double, expected: String) {
        #expect(ByteRateFormat.short(rate) == expected)
        #expect(NetworkRateUnit.bytes.format(bytesPerSecond: rate) == expected)
    }

    @Test func bitsAreEightTimesTheBytes() {
        #expect(NetworkRateUnit.bits.format(bytesPerSecond: 12_500_000) == "100.0 Mbps")
    }
}

@Suite struct NetworkCardDisplayTests {
    @Test func onlineShowsBothRatesTheInterfaceAndTheAddresses() {
        let rate = NetworkRate(download: 12_400_000, upload: 1_200_000)
        let display = MetricCardDisplay.network(.value(.online(Fixture.activity(rate))), unit: .bytes)
        #expect(
            display.header
                == CardHeader(
                    figure: "↓ 12.4 MB/s", subtitle: "↑ 1.2 MB/s",
                    help: "Download 12.4 MB/s · Upload 1.2 MB/s", level: .normal))
        #expect(
            display.pills == [
                CardPill(text: "Wi-Fi · en0", help: "Primary network interface", spoken: "Wi-Fi, interface en0"),
                CardPill(text: "192.0.2.10", help: "Local IPv4: 192.0.2.10"),
                CardPill(text: "2001:db8::10", help: "Local IPv6: 2001:db8::10"),
            ])
        #expect(display.fraction == nil)
        #expect(display.hasValue)
        let bits = MetricCardDisplay.network(.value(.online(Fixture.activity(rate))), unit: .bits)
        #expect(bits.header.figure == "↓ 99.2 Mbps")
    }

    @Test func severalAddressesOfAFamilyShareAPill() {
        var activity = Fixture.activity(nil)
        activity.ipv4 = []
        activity.ipv6 = ["2001:db8::10", "2001:db8::11", "2001:db8::12"]
        let pills = MetricCardDisplay.network(.value(.online(activity)), unit: .bytes).pills
        #expect(
            pills.dropFirst() == [
                CardPill(
                    text: "2001:db8::10 +2", help: "Local IPv6: 2001:db8::10, 2001:db8::11, 2001:db8::12",
                    spoken: "2001:db8::10 and 2 more")
            ])
    }

    @Test func withoutARateTheCardShowsADashNotAZero() {
        let display = MetricCardDisplay.network(.value(.online(Fixture.activity(nil))), unit: .bytes)
        #expect(display.header == CardHeader(figure: "—", subtitle: " ", help: "", level: .normal))
        #expect(display.pills.first?.text == "Wi-Fi · en0")
        #expect(!display.hasValue)
    }

    @Test func offlineLoadingAndUnavailable() {
        let offline = MetricCardDisplay.network(.value(.offline), unit: .bytes)
        #expect(offline.header.figure == "Offline")
        #expect(offline.header.subtitle == "No active network interface")
        #expect(offline.pills.isEmpty)
        #expect(!offline.hasValue)
        #expect(MetricCardDisplay.network(.loading, unit: .bytes).pills == [CardPill(text: "Sampling…")])
        let failed = MetricCardDisplay.network(.unavailable("boom"), unit: .bytes)
        #expect(failed.header.figure == "—")
        #expect(failed.pills == [CardPill(text: "boom", tint: .critical, help: "Unavailable: boom")])
    }
}

@Suite struct NetworkCardStateTests {
    private static let info = CPUInfo(name: nil, physicalCores: nil, logicalCores: nil, levels: [])

    private static func sample(_ rate: NetworkRate?) -> SystemSample {
        SystemSample(cpu: nil, memory: nil, network: .value(.online(Fixture.activity(rate))))
    }

    @Test func aTickAddsOnePointToBothLinesAndTouchesNoOtherCard() {
        var state = SystemCardsState(info: Self.info, capacity: 2)
        for value in [1.0, 2, 3] {
            let changes = state.apply(Self.sample(NetworkRate(download: value * 1_000_000, upload: value)))
            #expect(changes.network.contains(.line))
            #expect(changes.cpu.isEmpty && changes.memory.isEmpty)
        }
        #expect(state.network.line == [2_000_000, 3_000_000])
        #expect(state.network.secondLine == [2, 3])
    }

    @Test func offlineHidesTheLinesAndAddsNoPoint() {
        var state = SystemCardsState(info: Self.info, capacity: 120)
        _ = state.apply(Self.sample(NetworkRate(download: 1, upload: 2)))
        _ = state.apply(SystemSample(cpu: nil, memory: nil, network: .value(.offline)))
        #expect(state.network.line.isEmpty && state.network.secondLine.isEmpty)
        #expect(state.network.history == [1])
    }

    @Test func aNewUnitRewritesTheFigureWithoutAPoint() {
        var state = SystemCardsState(info: Self.info, capacity: 120)
        _ = state.apply(Self.sample(NetworkRate(download: 1_000_000, upload: 0)))
        #expect(state.setRateUnit(.bits) == [.header])
        #expect(state.network.display.header.figure == "↓ 8.0 Mbps")
        #expect(state.network.history == [1_000_000])
        #expect(state.setRateUnit(.bits) == [])
        _ = state.apply(Self.sample(NetworkRate(download: 2_000_000, upload: 0)))
        #expect(state.network.display.header.figure == "↓ 16.0 Mbps")
    }

    @Test func bothLinesShareOneScaleWithAFloor() {
        #expect(SparklineScale.normalized([5, 10, -1, .nan], domain: .upTo(20)) == [0.25, 0.5, 0, 0])
        #expect(SparklineScale.normalized([1], domain: .upTo(0)) == [0])
        #expect(NetworkRate.scalePeak([1, 2_000_000], [3_000_000, .nan]) == 3_000_000)
        #expect(NetworkRate.scalePeak([1, 2], []) == NetworkRate.quietPeak)
    }
}

@Suite struct SystemConfigTests {
    private static func parse(_ system: String) throws(ConfigError) -> ConfigLoadResult {
        try ConfigParser.parse("disk:\n  categories: [{group: Apps, paths: [/Applications]}]\n\(system)")
    }

    @Test func theRateUnitDefaultsToBytes() throws {
        #expect(try Self.parse("").config.system.network.rateUnit == .bytes)
        #expect(try Self.parse("system:\n  network: {}\n").config.system.network.rateUnit == .bytes)
    }

    @Test func theRateUnitIsRead() throws {
        let result = try Self.parse("system:\n  network:\n    rate_unit: bits\n")
        #expect(result.config.system.network.rateUnit == .bits)
        #expect(result.warnings.isEmpty)
    }

    @Test func anUnknownUnitOrShapeIsAnErrorWithItsLine() {
        #expect(
            throws: ConfigError(issues: [
                ConfigIssue(line: 5, keyPath: "system.network.rate_unit", message: "must be one of: bytes, bits")
            ])
        ) { try Self.parse("system:\n  network:\n    rate_unit: octets\n") }
        #expect(throws: ConfigError.self) { try Self.parse("system: 3\n") }
        #expect(throws: ConfigError.self) { try Self.parse("system:\n  network: fast\n") }
    }

    @Test func anUnknownKeyIsAWarning() throws {
        let warnings = try Self.parse("system:\n  gpu: {}\n  network:\n    speed: 1\n").warnings
        #expect(warnings.map(\.keyPath) == ["system.gpu", "system.network.speed"])
    }
}
