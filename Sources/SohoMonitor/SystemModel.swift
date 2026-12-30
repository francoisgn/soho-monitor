import Observation
import SohoMonitorCore

/// What one compact card shows, one observable property per part the card draws separately (header, bar, line,
/// pills): a part is written only when its value changed (`MetricCardState.apply`), so an update redraws only it.
@MainActor @Observable
final class MetricCardModel {
    private(set) var header: CardHeader
    private(set) var fraction: Double?
    private(set) var pills: [CardPill]
    private(set) var line: [Double]
    /// Drawn over `line` on the same scale (the network card's upload); empty on the other cards.
    private(set) var secondLine: [Double]

    init(_ state: MetricCardState) {
        header = state.display.header
        fraction = state.display.fraction
        pills = state.display.pills
        line = state.line
        secondLine = state.secondLine
    }

    func update(from state: MetricCardState, changes: MetricCardState.Changes) {
        if changes.contains(.header) { header = state.display.header }
        if changes.contains(.fraction) { fraction = state.display.fraction }
        if changes.contains(.pills) { pills = state.display.pills }
        if changes.contains(.line) {
            line = state.line
            if !(secondLine.isEmpty && state.secondLine.isEmpty) { secondLine = state.secondLine }
        }
    }
}

/// Live CPU, memory and network state for the cards. Sampling runs in the shared `SamplingEngine` only while the panel
/// is on screen (`setDemand`); all metrics are read by one collector, so each tick reaches the cards in one main-actor
/// turn (#107).
@MainActor
final class SystemModel {
    static let historyCapacity = 120

    /// Chip name and core counts: read once, they do not change.
    let cpuInfo: CPUInfo
    let cpuCard: MetricCardModel
    let memoryCard: MetricCardModel
    let networkCard: MetricCardModel

    private var state: SystemCardsState
    private let engine = SamplingEngine(clock: ContinuousClock())
    /// Registered for the app's whole life: event driven, it costs nothing while the panel is hidden.
    private let pressure = MemoryPressureMonitor()
    /// Same: told by the system when the network changes.
    private let link = NetworkLinkMonitor()
    /// The demand on the metrics; created once the collector is registered (a demand before that waits for it).
    private var gate: DemandGate<DemandToken>?
    private var demand = PanelDemand.off
    private var started = false

    static let systemID: MetricID = "system"

    init() {
        let info = CPUInfo.read()
        let state = SystemCardsState(info: info, capacity: Self.historyCapacity)
        cpuInfo = info
        self.state = state
        cpuCard = MetricCardModel(state.cpu)
        memoryCard = MetricCardModel(state.memory)
        networkCard = MetricCardModel(state.network)
    }

    /// Registers the collector and mirrors its channel. Sampling starts only with `setDemand(.onScreen)`.
    func start() {
        guard !started else { return }
        started = true
        let (pressure, link) = (pressure, link)
        Task {
            // Capacity 1: the cards keep their own history of the shown values (`MetricCardState`).
            let channel = await engine.register(
                Self.systemID,
                collector: SystemCollector(
                    cpu: CPUCollector(), memory: MemoryCollector(pressure: { pressure.level }),
                    network: NetworkCollector(link: { link.link })),
                capacity: 1)
            mirror(channel)
            let (engine, id) = (engine, Self.systemID)
            let gate = DemandGate(
                acquire: { await engine.acquire(id) },
                release: { token in await engine.release(token) })
            self.gate = gate
            gate.set(demand.startsWork)
        }
    }

    /// The desktop panel's demand: sampling runs only while the panel is on screen.
    func setDemand(_ demand: PanelDemand) {
        self.demand = demand
        gate?.set(demand.startsWork)
    }

    /// The `system:` section, at launch and at each reload of the file.
    func apply(_ config: SystemConfig) {
        let changes = state.setRateUnit(config.network.rateUnit)
        networkCard.update(from: state.network, changes: changes)
    }

    private func mirror(_ channel: MetricChannel<SystemSample>) {
        Task { [weak self] in
            for await status in channel.updates() {
                guard let self else { return }
                // The collector never throws, and `.loading` is the state the cards start in. Only the newest status
                // is buffered: if the main actor is held for more than a tick, the skipped reading is missing from
                // the line too, as it already was from the figure.
                guard case .value(let sample) = status else { continue }
                let changes = state.apply(sample)
                cpuCard.update(from: state.cpu, changes: changes.cpu)
                memoryCard.update(from: state.memory, changes: changes.memory)
                networkCard.update(from: state.network, changes: changes.network)
            }
        }
    }
}
