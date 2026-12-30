import Foundation
import Synchronization
import Testing

@testable import SohoMonitorCore

private enum Fixture {
    static let info = CPUInfo(
        name: "Apple M4", physicalCores: 10, logicalCores: 10, levels: [(4, "Performance"), (6, "Efficiency")])

    static func cpu(_ total: Double) -> CPUUsage {
        CPUUsage(total: total, user: total * 0.75, system: total * 0.25, perCore: [total, total])
    }

    static func memory(usedPages: UInt64, pressure: MemoryPressure? = .normal, swapUsed: UInt64 = 805_306_368)
        -> MemoryReading
    {
        let pages = VMPageCounts(
            free: 0, active: usedPages, inactive: 0, speculative: 0, wired: 80_000, compressed: 40_000, purgeable: 0,
            external: 120_000)
        return MemoryReading(
            pages: pages, pageSize: 16_384, total: 17_179_869_184,
            swap: SwapUsage(total: 2_147_483_648, used: swapUsed), pressure: pressure)
    }
}

@Suite struct MetricCardDisplayTests {
    @Test func loadingCPUShowsADashTheChipAndSampling() {
        let display = MetricCardDisplay.cpu(.loading, info: Fixture.info)
        #expect(display.header == CardHeader(figure: "—", subtitle: "Apple M4", help: "", level: .normal))
        #expect(display.fraction == nil)
        #expect(display.pills == [CardPill(text: "Sampling…"), CardPill(text: "10 cores"), CardPill(text: "4P + 6E")])
        #expect(!display.hasValue)
    }

    @Test func cpuValueShowsTheFigureTheSplitAndTheLevel() {
        let display = MetricCardDisplay.cpu(.value(Fixture.cpu(0.78)), info: Fixture.info)
        #expect(
            display.header
                == CardHeader(figure: "78%", subtitle: "Apple M4", help: "User 59% · System 20%", level: .warning))
        #expect(display.fraction == 0.78)
        #expect(display.pills == [CardPill(text: "10 cores"), CardPill(text: "4P + 6E")])
        #expect(display.hasValue)
    }

    @Test func unavailableCPUShowsTheReasonInARedPill() {
        let display = MetricCardDisplay.cpu(
            .unavailable("boom"), info: CPUInfo(name: nil, physicalCores: nil, logicalCores: nil, levels: []))
        #expect(display.header == CardHeader(figure: "—", subtitle: " ", help: "", level: .normal))
        #expect(display.pills == [CardPill(text: "boom", tint: .critical, help: "Unavailable: boom")])
        #expect(!display.hasValue)
    }

    @Test func memoryValueShowsUsedOfTotalPressureAndSwap() {
        let reading = Fixture.memory(usedPages: 800_000, pressure: .warning)
        let display = MetricCardDisplay.memory(.value(reading))
        #expect(
            display.header
                == CardHeader(
                    figure: PercentFormat.whole(reading.usedFraction), subtitle: reading.usedOfTotal,
                    help: reading.breakdown, level: .warning))
        #expect(display.fraction == reading.usedFraction)
        #expect(
            display.pills == [
                CardPill(
                    text: "Warning", tint: .level(.warning), help: "Memory pressure warning",
                    spoken: "Memory pressure warning"),
                CardPill(
                    text: "Swap \(MemoryFormat.short(805_306_368))",
                    help: "Swap file: \(MemoryFormat.short(2_147_483_648))"),
            ])
    }

    @Test func memoryWithoutPressureOrSwapHasNoPills() {
        var reading = Fixture.memory(usedPages: 100_000, pressure: nil)
        reading.swap = nil
        #expect(MetricCardDisplay.memory(.value(reading)).pills.isEmpty)
        #expect(MetricCardDisplay.memory(.loading).pills == [CardPill(text: "Sampling…")])
        #expect(MetricCardDisplay.memory(.loading).header.subtitle == " ")
    }
}

@Suite struct MetricCardStateTests {
    @Test func aNewSampleWithTheSameDisplayChangesOnlyTheLine() {
        let display = MetricCardDisplay.memory(.value(Fixture.memory(usedPages: 400_000)))
        var state = MetricCardState(capacity: 120, display: .memory(.loading))
        #expect(state.apply(display, sample: 0.5) == [.header, .fraction, .pills, .line])
        for _ in 0..<120 {
            #expect(state.apply(display, sample: 0.5) == [.line])
        }
        #expect(state.display == display)
        #expect(state.line.count == 120)
    }

    @Test func noNewReadingAndTheSameDisplayChangesNothing() {
        let display = MetricCardDisplay.cpu(.unavailable("boom"), info: Fixture.info)
        var state = MetricCardState(capacity: 120, display: .cpu(.loading, info: Fixture.info))
        #expect(state.apply(display, sample: nil) == [.pills])
        for _ in 0..<120 {
            #expect(state.apply(display, sample: nil) == [])
        }
    }

    @Test func historyKeepsTheLatestCapacityValuesOldestFirst() {
        var state = MetricCardState(capacity: 3, display: .cpu(.loading, info: Fixture.info))
        for value in [0.1, 0.2, 0.3, 0.4, 0.5] {
            _ = state.apply(.cpu(.value(Fixture.cpu(value)), info: Fixture.info), sample: value)
        }
        #expect(state.history == [0.3, 0.4, 0.5])
        #expect(state.line == [0.3, 0.4, 0.5])
    }

    @Test func theLineIsEmptyWithoutAValueAndComesBackWithIt() {
        let info = Fixture.info
        var state = MetricCardState(capacity: 120, display: .cpu(.loading, info: info))
        _ = state.apply(.cpu(.value(Fixture.cpu(0.2)), info: info), sample: 0.2)
        _ = state.apply(.cpu(.value(Fixture.cpu(0.3)), info: info), sample: 0.3)
        let failed = state.apply(.cpu(.unavailable("boom"), info: info), sample: nil)
        #expect(failed.contains(.line))
        #expect(state.line.isEmpty)
        #expect(state.history == [0.2, 0.3])
        let back = state.apply(.cpu(.value(Fixture.cpu(0.4)), info: info), sample: 0.4)
        #expect(back.contains(.line))
        #expect(state.line == [0.2, 0.3, 0.4])
    }

    @Test func aFailureWithAnEmptyHistoryLeavesTheLineUnchanged() {
        // From a value with no history yet: `hasValue` turns false, but there is no line to hide.
        var state = MetricCardState(capacity: 120, display: .cpu(.value(Fixture.cpu(0.2)), info: Fixture.info))
        #expect(!state.apply(.cpu(.unavailable("boom"), info: Fixture.info), sample: nil).contains(.line))
    }

    @Test func aPreviewHistoryIsTrimmedToTheCapacity() {
        let state = MetricCardState(
            capacity: 2, display: .cpu(.value(Fixture.cpu(0.1)), info: Fixture.info), history: [0.1, 0.2, 0.3])
        #expect(state.line == [0.2, 0.3])
    }
}

@Suite struct SystemCardsStateTests {
    /// Both cards showing a value, as on a running panel: a part left nil must not fall back to "Sampling…".
    private static func running() -> SystemCardsState {
        var state = SystemCardsState(info: Fixture.info, capacity: 120)
        _ = state.apply(SystemSample(cpu: .value(Fixture.cpu(0.3)), memory: .value(Fixture.memory(usedPages: 400_000))))
        return state
    }

    @Test func aCPUSampleLeavesTheMemoryCardUntouched() {
        var state = Self.running()
        let memory = state.memory
        let changes = state.apply(SystemSample(cpu: .value(Fixture.cpu(0.5)), memory: nil))
        #expect(!changes.cpu.isEmpty)
        #expect(changes.memory.isEmpty)
        #expect(state.memory == memory)
    }

    @Test func aMemorySampleLeavesTheCPUCardUntouched() {
        var state = Self.running()
        let cpu = state.cpu
        let changes = state.apply(SystemSample(cpu: nil, memory: .value(Fixture.memory(usedPages: 500_000))))
        #expect(changes.cpu.isEmpty)
        #expect(!changes.memory.isEmpty)
        #expect(state.cpu == cpu)
    }

    @Test func oneTickAppliesBothCards() {
        var state = SystemCardsState(info: Fixture.info, capacity: 120)
        let reading = Fixture.memory(usedPages: 400_000)
        _ = state.apply(SystemSample(cpu: .value(Fixture.cpu(0.3)), memory: .value(reading)))
        #expect(state.cpu.history == [0.3])
        #expect(state.memory.history == [reading.usedFraction])
        #expect(state.cpu.display.header.figure == "30%")
    }
}

/// Collector stand-in: a scripted list of outcomes (nil = no value yet), counts its resets.
private final class Scripted<Value: Sendable>: MetricCollector, Sendable {
    private let script: Mutex<[Result<Value?, ProbeError>]>
    let resets = Mutex(0)
    init(_ script: [Result<Value?, ProbeError>]) { self.script = Mutex(script) }
    func sample() async throws -> Value? {
        let next = script.withLock { $0.isEmpty ? .success(nil) : $0.removeFirst() }
        return try next.get()
    }
    func reset() async { resets.withLock { $0 += 1 } }
}

@Suite struct SystemCollectorTests {
    @Test func samplesEveryPartAndKeepsAFailureToItsOwnPart() async throws {
        let cpu = Scripted<CPUUsage>([.success(nil), .failure(.unreadable("cpu gone")), .success(Fixture.cpu(0.5))])
        let reading = Fixture.memory(usedPages: 1)
        let memory = Scripted<MemoryReading>([.success(reading), .success(reading), .failure(.unreadable("mem gone"))])
        let network = Scripted<NetworkReading>([
            .success(.offline), .success(nil), .failure(.unreadable("net gone")),
        ])
        let collector = SystemCollector(cpu: cpu, memory: memory, network: network)

        let first = try await collector.sample()
        #expect(first == SystemSample(cpu: nil, memory: .value(reading), network: .value(.offline)))
        let second = try await collector.sample()
        #expect(second?.cpu == .unavailable(String(describing: ProbeError.unreadable("cpu gone"))))
        #expect(second?.memory == .value(reading))
        #expect(second?.network == nil)
        let third = try await collector.sample()
        #expect(third?.cpu == .value(Fixture.cpu(0.5)))
        #expect(third?.memory == .unavailable(String(describing: ProbeError.unreadable("mem gone"))))
        #expect(third?.network == .unavailable(String(describing: ProbeError.unreadable("net gone"))))
    }

    @Test func resetResetsEveryPart() async {
        let cpu = Scripted<CPUUsage>([])
        let memory = Scripted<MemoryReading>([])
        let network = Scripted<NetworkReading>([])
        await SystemCollector(cpu: cpu, memory: memory, network: network).reset()
        #expect(cpu.resets.withLock { $0 } == 1)
        #expect(memory.resets.withLock { $0 } == 1)
        #expect(network.resets.withLock { $0 } == 1)
    }
}
