import Foundation

// What the compact CPU and memory cards show, reduced from the samples (#107): the app writes a card's observable
// property only when the value it shows changed, and one engine tick reaches the app as one update.

/// One tick of the system cards: the CPU and memory outcomes of the same sampling pass, applied by the app in one
/// main-actor turn. A nil part is "no new reading" (the first CPU reading is only a baseline): that card keeps what
/// it shows.
public struct SystemSample: Sendable, Equatable {
    public var cpu: MetricStatus<CPUUsage>?
    public var memory: MetricStatus<MemoryReading>?

    public init(cpu: MetricStatus<CPUUsage>?, memory: MetricStatus<MemoryReading>?) {
        self.cpu = cpu
        self.memory = memory
    }
}

/// Samples CPU and memory in one call, so one engine tick is one channel update instead of two. Never throws: a
/// failed part is `.unavailable(reason)`, and the other part is unaffected.
public struct SystemCollector<CPU: MetricCollector, Memory: MetricCollector>: MetricCollector
where CPU.Value == CPUUsage, Memory.Value == MemoryReading {
    private let cpu: CPU
    private let memory: Memory

    public init(cpu: CPU, memory: Memory) {
        self.cpu = cpu
        self.memory = memory
    }

    public func sample() async throws -> SystemSample? {
        SystemSample(cpu: await Self.outcome(of: cpu), memory: await Self.outcome(of: memory))
    }

    public func reset() async {
        await cpu.reset()
        await memory.reset()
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

/// One compact card's state: what it shows and its history. `apply` says which parts changed, so the app writes
/// only those (an equal value written to an observable property would still invalidate its readers).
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

    /// `history` is for previews: only its last `capacity` values are kept. A capacity below 1 is raised to 1.
    public init(capacity: Int, display: MetricCardDisplay, history: [Double] = []) {
        self.capacity = max(1, capacity)
        self.display = display
        self.history = Array(history.suffix(self.capacity))
        self.history.reserveCapacity(self.capacity)
    }

    /// The history line drawn: the history next to a value, nothing next to a dash.
    public var line: [Double] { display.hasValue ? history : [] }

    /// Shows `new`; `sample`, the value of a new reading, is appended to the history (nil: no new reading).
    public mutating func apply(_ new: MetricCardDisplay, sample: Double?) -> Changes {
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
            if new.hasValue { changes.insert(.line) }
        }
        return changes
    }
}

/// Both compact cards. A part of a `SystemSample` that is nil leaves its card untouched.
public struct SystemCardsState: Sendable, Equatable {
    public let info: CPUInfo
    public private(set) var cpu: MetricCardState
    public private(set) var memory: MetricCardState

    public init(info: CPUInfo, capacity: Int) {
        self.info = info
        cpu = MetricCardState(capacity: capacity, display: .cpu(.loading, info: info))
        memory = MetricCardState(capacity: capacity, display: .memory(.loading))
    }

    /// Applies one tick to both cards and returns what changed in each; a nil part changes nothing.
    public mutating func apply(_ sample: SystemSample) -> (
        cpu: MetricCardState.Changes, memory: MetricCardState.Changes
    ) {
        var changes: (cpu: MetricCardState.Changes, memory: MetricCardState.Changes) = ([], [])
        if let status = sample.cpu {
            let usage: CPUUsage? = if case .value(let usage) = status { usage } else { nil }
            changes.cpu = cpu.apply(.cpu(status, info: info), sample: usage?.total)
        }
        if let status = sample.memory {
            let reading: MemoryReading? = if case .value(let reading) = status { reading } else { nil }
            changes.memory = memory.apply(.memory(status), sample: reading?.usedFraction)
        }
        return changes
    }
}
