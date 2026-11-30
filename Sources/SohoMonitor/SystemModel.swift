import Observation
import SohoMonitorCore

/// Live CPU and memory state for the cards. Sampling runs in the shared `SamplingEngine` only while the panel is on
/// screen (`setDemand`); this model mirrors each metric's status and history on the main actor.
@MainActor @Observable
final class SystemModel {
    static let historyCapacity = 120

    private(set) var cpu: MetricStatus<CPUUsage> = .loading
    private(set) var cpuHistory: [Double] = []
    private(set) var memory: MetricStatus<MemoryReading> = .loading
    private(set) var memoryHistory: [Double] = []
    /// Chip name and core counts: read once, they do not change.
    let cpuInfo = CPUInfo.read()

    @ObservationIgnored private let engine = SamplingEngine(clock: ContinuousClock())
    /// Registered for the app's whole life: event driven, it costs nothing while the panel is hidden.
    @ObservationIgnored private let pressure = MemoryPressureMonitor()
    /// The demand on both metrics; created once the collectors are registered (a demand before that waits for it).
    @ObservationIgnored private var gate: DemandGate<[DemandToken]>?
    @ObservationIgnored private var demand = PanelDemand.off
    @ObservationIgnored private var started = false

    static let cpuID: MetricID = "cpu"
    static let memoryID: MetricID = "memory"

    /// Registers the collectors and mirrors their channels. Sampling starts only with `setDemand(.onScreen)`.
    func start() {
        guard !started else { return }
        started = true
        let pressure = pressure
        Task {
            let cpuChannel = await engine.register(
                Self.cpuID, collector: CPUCollector(), capacity: Self.historyCapacity)
            let memoryChannel = await engine.register(
                Self.memoryID, collector: MemoryCollector(pressure: { pressure.level }),
                capacity: Self.historyCapacity)
            mirror(cpuChannel) { model, status, history in
                model.cpu = status
                model.cpuHistory = history.map(\.total)
            }
            mirror(memoryChannel) { model, status, history in
                model.memory = status
                model.memoryHistory = history.map(\.usedFraction)
            }
            let (engine, cpu, memory) = (engine, Self.cpuID, Self.memoryID)
            let gate = DemandGate(
                acquire: { [await engine.acquire(cpu), await engine.acquire(memory)] },
                release: { tokens in for token in tokens { await engine.release(token) } })
            self.gate = gate
            gate.set(demand.startsWork)
        }
    }

    /// The desktop panel's demand: sampling runs only while the panel is on screen.
    func setDemand(_ demand: PanelDemand) {
        self.demand = demand
        gate?.set(demand.startsWork)
    }

    private func mirror<Value: Sendable>(
        _ channel: MetricChannel<Value>,
        apply: @escaping @MainActor (SystemModel, MetricStatus<Value>, [Value]) -> Void
    ) {
        Task { [weak self] in
            for await status in channel.updates() {
                guard let self else { return }
                apply(self, status, channel.history)
            }
        }
    }
}
