import Foundation

// What the CPU, memory and network cards show, reduced from the samples (#107): the app writes a card's observable
// property only when the value it shows changed, and one engine tick reaches the app as one update.

/// One tick of the system cards: the outcomes of the same sampling pass, applied by the app in one main-actor
/// turn. A nil part is "no new reading" (the first CPU reading is only a baseline): that card keeps what
/// it shows.
public struct SystemSample: Sendable, Equatable {
    public var cpu: MetricStatus<CPUUsage>?
    public var memory: MetricStatus<MemoryReading>?
    public var network: MetricStatus<NetworkReading>?

    public init(
        cpu: MetricStatus<CPUUsage>?, memory: MetricStatus<MemoryReading>?,
        network: MetricStatus<NetworkReading>? = nil
    ) {
        self.cpu = cpu
        self.memory = memory
        self.network = network
    }
}

/// Samples CPU, memory and network in one call, so one engine tick is one channel update instead of three. Never
/// throws: a failed part is `.unavailable(reason)`, and the other parts are unaffected.
public struct SystemCollector<CPU: MetricCollector, Memory: MetricCollector, Network: MetricCollector>: MetricCollector
where CPU.Value == CPUUsage, Memory.Value == MemoryReading, Network.Value == NetworkReading {
    private let cpu: CPU
    private let memory: Memory
    private let network: Network

    public init(cpu: CPU, memory: Memory, network: Network) {
        self.cpu = cpu
        self.memory = memory
        self.network = network
    }

    public func sample() async throws -> SystemSample? {
        SystemSample(
            cpu: await Self.outcome(of: cpu), memory: await Self.outcome(of: memory),
            network: await Self.outcome(of: network))
    }

    public func reset() async {
        await cpu.reset()
        await memory.reset()
        await network.reset()
    }

    /// Same reason text as a failing collector registered on its own (`SamplingEngine.register`).
    private static func outcome<M: MetricCollector>(of collector: M) async -> MetricStatus<M.Value>? {
        do {
            return try await collector.sample().map { .value($0) }
        } catch {
            return .unavailable(String(describing: error))
        }
    }
}

/// The header of a compact card: large figure, subtitle line, hover text of the figure, level (tint).
public struct CardHeader: Sendable, Equatable {
    public var figure: String
    public var subtitle: String
    public var help: String
    public var level: MetricLevel

    public init(figure: String, subtitle: String, help: String, level: MetricLevel) {
        self.figure = figure
        self.subtitle = subtitle
        self.help = help
        self.level = level
    }
}

/// A pill of a compact card. No tint: no dot.
public struct CardPill: Sendable, Equatable {
    public enum Tint: Sendable, Equatable {
        /// The red of a failure.
        case critical
        /// The card's accent when normal, orange or red otherwise.
        case level(MetricLevel)
    }

    public var text: String
    public var tint: Tint?
    /// Hover text; nil: the text itself.
    public var help: String?
    /// What VoiceOver reads when the text is a shortened form; nil: the text itself.
    public var spoken: String?

    public init(text: String, tint: Tint? = nil, help: String? = nil, spoken: String? = nil) {
        self.text = text
        self.tint = tint
        self.help = help
        self.spoken = spoken
    }
}

/// Everything a compact card shows except its history line.
public struct MetricCardDisplay: Sendable, Equatable {
    public var header: CardHeader
    /// Share filled in the thin bar; nil: empty track.
    public var fraction: Double?
    public var pills: [CardPill]
    /// The history line is drawn only next to a value: no old line next to a dash.
    public var hasValue: Bool

    public init(header: CardHeader, fraction: Double?, pills: [CardPill], hasValue: Bool) {
        self.header = header
        self.fraction = fraction
        self.pills = pills
        self.hasValue = hasValue
    }

    /// The CPU card: total usage, chip name, user / system split on hover, status then core pills.
    public static func cpu(_ status: MetricStatus<CPUUsage>, info: CPUInfo) -> Self {
        let usage: CPUUsage? = if case .value(let usage) = status { usage } else { nil }
        let help = usage.map { "User \(PercentFormat.whole($0.user)) · System \(PercentFormat.whole($0.system))" }
        return MetricCardDisplay(
            header: CardHeader(
                figure: PercentFormat.whole(usage?.total), subtitle: info.name ?? " ", help: help ?? "",
                level: usage?.level ?? .normal),
            fraction: usage?.total, pills: statusPills(status) + info.pills.map { CardPill(text: $0) },
            hasValue: usage != nil)
    }

    /// The memory card: used share, used / total, breakdown on hover, status then pressure and swap pills.
    public static func memory(_ status: MetricStatus<MemoryReading>) -> Self {
        let reading: MemoryReading? = if case .value(let reading) = status { reading } else { nil }
        var pills = statusPills(status)
        if let reading {
            if let pressure = reading.pressure {
                // The short label keeps the pressure and swap pills on one line; hover and VoiceOver get the full one.
                let full = "Memory \(pressure.label.lowercased())"
                pills.append(CardPill(text: pressure.shortLabel, tint: .level(reading.level), help: full, spoken: full))
            }
            if let swap = reading.swapText {
                pills.append(
                    CardPill(text: swap, help: reading.swap.map { "Swap file: \(MemoryFormat.short($0.total))" }))
            }
        }
        return MetricCardDisplay(
            header: CardHeader(
                figure: PercentFormat.whole(reading?.usedFraction), subtitle: reading?.usedOfTotal ?? " ",
                help: reading?.breakdown ?? "", level: reading?.level ?? .normal),
            fraction: reading?.usedFraction, pills: pills, hasValue: reading != nil)
    }

    /// "Sampling…" while loading; after a failure, the reason itself in a red pill (whole text on hover); nothing
    /// once there is a value.
    static func statusPills<Value>(_ status: MetricStatus<Value>) -> [CardPill] {
        switch status {
        case .loading: [CardPill(text: "Sampling…")]
        case .value: []
        case .unavailable(let reason): [CardPill(text: reason, tint: .critical, help: "Unavailable: \(reason)")]
        }
    }
}

/// One compact card's state: what it shows and its history. `apply` compares display values (figure, texts, level,
/// pills), not raw readings, and says which parts changed, so the app writes only those.
public struct MetricCardState: Sendable, Equatable {
    /// The parts of a card the app observes separately.
    public struct Changes: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let header = Changes(rawValue: 1 << 0)
        public static let fraction = Changes(rawValue: 1 << 1)
        public static let pills = Changes(rawValue: 1 << 2)
        public static let line = Changes(rawValue: 1 << 3)
    }

    public let capacity: Int
    public private(set) var display: MetricCardDisplay
    /// Every value seen, oldest first, at most `capacity`: kept while the metric is unavailable.
    public private(set) var history: [Double]
    /// A second series drawn over the first (upload over download), point for point; empty on the other cards.
    public private(set) var secondHistory: [Double]

    /// The histories are for previews: only their last `capacity` values are kept. A capacity below 1 is raised to 1.
    public init(capacity: Int, display: MetricCardDisplay, history: [Double] = [], secondHistory: [Double] = []) {
        self.capacity = max(1, capacity)
        self.display = display
        self.history = Array(history.suffix(self.capacity))
        self.history.reserveCapacity(self.capacity)
        self.secondHistory = Array(secondHistory.suffix(self.capacity))
    }

    /// The history line drawn: the history next to a value, nothing next to a dash.
    public var line: [Double] { display.hasValue ? history : [] }

    /// The second line, shown and hidden with the first.
    public var secondLine: [Double] { display.hasValue ? secondHistory : [] }

    /// Shows `new`; `sample`, the value of a new reading, is appended to the history (nil: no new reading), and
    /// `second` to the second one.
    public mutating func apply(_ new: MetricCardDisplay, sample: Double?, second: Double? = nil) -> Changes {
        var changes: Changes = []
        if new.header != display.header { changes.insert(.header) }
        if new.fraction != display.fraction { changes.insert(.fraction) }
        if new.pills != display.pills { changes.insert(.pills) }
        if new.hasValue != display.hasValue, !history.isEmpty { changes.insert(.line) }
        display = new
        if let sample {
            // Storage reserved for `capacity` values; when the app shares this buffer (`MetricCardModel.line`),
            // the next append copies it: at most `capacity` doubles per tick.
            if history.count == capacity { history.removeFirst() }
            history.append(sample)
            if let second {
                if secondHistory.count == capacity { secondHistory.removeFirst() }
                secondHistory.append(second)
            }
            if new.hasValue { changes.insert(.line) }
        }
        return changes
    }
}

/// The system cards. A part of a `SystemSample` that is nil leaves its card untouched.
public struct SystemCardsState: Sendable, Equatable {
    public let info: CPUInfo
    public private(set) var cpu: MetricCardState
    public private(set) var memory: MetricCardState
    public private(set) var network: MetricCardState
    private var rateUnit: NetworkRateUnit
    /// The last network status, shown again when the unit changes.
    private var networkStatus = MetricStatus<NetworkReading>.loading

    public init(info: CPUInfo, capacity: Int, rateUnit: NetworkRateUnit = .bytes) {
        self.info = info
        cpu = MetricCardState(capacity: capacity, display: .cpu(.loading, info: info))
        memory = MetricCardState(capacity: capacity, display: .memory(.loading))
        network = MetricCardState(capacity: capacity, display: .network(.loading, unit: rateUnit))
        self.rateUnit = rateUnit
    }

    /// Shows the network rates in another unit, at once.
    public mutating func setRateUnit(_ unit: NetworkRateUnit) -> MetricCardState.Changes {
        rateUnit = unit
        return network.apply(.network(networkStatus, unit: unit), sample: nil)
    }

    /// Applies one tick to the cards and returns what changed in each; a nil part changes nothing.
    public mutating func apply(_ sample: SystemSample) -> (
        cpu: MetricCardState.Changes, memory: MetricCardState.Changes, network: MetricCardState.Changes
    ) {
        var changes = (
            cpu: MetricCardState.Changes(), memory: MetricCardState.Changes(), network: MetricCardState.Changes()
        )
        if let status = sample.cpu {
            let usage: CPUUsage? = if case .value(let usage) = status { usage } else { nil }
            changes.cpu = cpu.apply(.cpu(status, info: info), sample: usage?.total)
        }
        if let status = sample.memory {
            let reading: MemoryReading? = if case .value(let reading) = status { reading } else { nil }
            changes.memory = memory.apply(.memory(status), sample: reading?.usedFraction)
        }
        if let status = sample.network {
            networkStatus = status
            let rate: NetworkRate? =
                if case .value(.online(let activity)) = status { activity.rate } else { nil }
            changes.network = network.apply(
                .network(status, unit: rateUnit), sample: rate?.download, second: rate?.upload)
        }
        return changes
    }
}
