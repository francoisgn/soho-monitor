import Foundation

/// One line of the devices section: an adopted device, or one that waits for its adoption.
public struct UniFiDeviceRow: Sendable, Equatable {
    public var name: String
    /// Nil for a pending device: the console gives it no name, its model is used instead.
    public var model: String?
    /// As sent; a state this app does not know is shown as it is.
    public var state: String
    public var firmwareVersion: String?
    /// Nil: the console does not say (not in the 9.x documents).
    public var firmwareUpdatable: Bool?
    /// As last read, only for an online device; nil: not read yet, or not given.
    public var uptimeSeconds: Int64?

    public init(
        name: String, model: String?, state: String, firmwareVersion: String? = nil, firmwareUpdatable: Bool? = nil,
        uptimeSeconds: Int64? = nil
    ) {
        self.name = name
        self.model = model
        self.state = state
        self.firmwareVersion = firmwareVersion
        self.firmwareUpdatable = firmwareUpdatable
        self.uptimeSeconds = uptimeSeconds
    }

    /// The states of "Adopted device overview" (v11.0.97): text, level and place in the list (lower comes first).
    private static let known: [String: (text: String, level: MetricLevel, rank: Int)] = [
        "OFFLINE": ("Offline", .critical, 0),
        "CONNECTION_INTERRUPTED": ("Connection lost", .critical, 0),
        "ISOLATED": ("Isolated", .critical, 0),
        "U5G_INCORRECT_TOPOLOGY": ("Wrong 5G topology", .warning, 1),
        "PENDING_ADOPTION": ("Pending adoption", .warning, 1),
        "UPDATING": ("Updating", .warning, 2),
        "GETTING_READY": ("Getting ready", .warning, 2),
        "ADOPTING": ("Adopting", .warning, 2),
        "DELETING": ("Deleting", .warning, 2),
        UniFiInternet.online: ("Online", .normal, 4),
    ]

    public var level: MetricLevel { Self.known[state]?.level ?? .warning }

    var rank: Int { Self.known[state]?.rank ?? 3 }

    /// The uptime of an online device when known, else the state.
    public var statusText: String {
        if state == UniFiInternet.online, let uptimeSeconds {
            return DurationFormat.uptime(TimeInterval(uptimeSeconds))
        }
        return Self.known[state]?.text ?? state
    }

    /// Hover and VoiceOver text: everything the row holds.
    public var detail: String {
        var parts = [name]
        if let model { parts.append(model) }
        parts.append(Self.known[state]?.text ?? "unknown state \(state)")
        if state == UniFiInternet.online, uptimeSeconds != nil { parts.append("up \(statusText)") }
        if let firmwareVersion { parts.append("firmware \(firmwareVersion)") }
        if firmwareUpdatable == true { parts.append("firmware update available") }
        return parts.joined(separator: ", ")
    }
}

/// The devices section of the UniFi card.
public struct UniFiDevices: Sendable, Equatable {
    /// Rows the card draws; the rest is summed up in `hiddenText`.
    static let rowLimit = 8

    /// Adopted and pending devices, problems first, then by name.
    public var rows: [UniFiDeviceRow]
    /// The console's own count of adopted devices, pending ones excluded.
    public var adopted: Int
    /// Adopted devices that the list gave: fewer than `adopted` when the page cap was reached.
    public var listed: Int
    public var online: Int
    public var offline: Int
    public var pending: Int
    /// Why the pending devices are missing; nil when they are there, or when the console does not have them.
    public var pendingNotice: String?
    /// Set when the key may not read the uptimes.
    public var uptimeNotice: String?

    public init(
        adopted: [UniFiDeviceRow], total: Int, pending: [UniFiDeviceRow] = [], pendingNotice: String? = nil,
        uptimeNotice: String? = nil
    ) {
        rows = (adopted + pending).sorted {
            $0.rank != $1.rank ? $0.rank < $1.rank : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        self.adopted = total
        listed = adopted.count
        online = adopted.count { $0.state == UniFiInternet.online }
        offline = adopted.count { $0.state == "OFFLINE" }
        self.pending = pending.count
        self.pendingNotice = pendingNotice
        self.uptimeNotice = uptimeNotice
    }

    public var isEmpty: Bool { rows.isEmpty && adopted == 0 }

    public var pills: [CardPill] {
        var pills = [
            CardPill(text: "\(adopted) adopted"),
            CardPill(text: "\(online) online", tint: online > 0 ? .level(.normal) : nil),
            CardPill(text: "\(offline) offline", tint: offline > 0 ? .critical : nil),
        ]
        let other = listed - online - offline
        if other > 0 {
            pills.append(
                CardPill(
                    text: "\(other) other", tint: .level(.warning), help: "Adopted, neither online nor offline"))
        }
        if pending > 0 { pills.append(CardPill(text: "\(pending) pending", tint: .level(.warning))) }
        return pills
    }

    public var truncationText: String? {
        listed < adopted ? "Showing first \(listed) of \(adopted) devices" : nil
    }

    public var visibleRows: [UniFiDeviceRow] { Array(rows.prefix(Self.rowLimit)) }

    public var hiddenText: String? {
        let hidden = rows.dropFirst(Self.rowLimit)
        guard !hidden.isEmpty else { return nil }
        let troubled = hidden.count { $0.state != UniFiInternet.online }
        return "and \(hidden.count) more" + (troubled > 0 ? ", \(troubled) not online" : "")
    }
}

/// The uptimes read so far, one statistics call per device: which ones to read in a cycle, and what is known.
struct UniFiUptimes {
    /// Statistics calls of a cycle for uptimes, the gateway's own call not counted: with many devices, the list fills
    /// over several cycles.
    static let callsPerCycle = 4
    static let refreshAge = Duration.seconds(600)
    /// An older reading is not shown: the device may have restarted since (panel covered, Mac asleep, long interval).
    static let maximumAge = Duration.seconds(1800)

    private struct Reading {
        var seconds: Int64?
        /// When `seconds` was read.
        var readAt: ContinuousClock.Instant
        /// The last call, answered or not.
        var triedAt: ContinuousClock.Instant
        /// The key may not read this device's statistics.
        var refused: Int?
        /// An upgrade restarts the device.
        var firmware: String?
    }

    private var readings: [String: Reading] = [:]

    /// Forgets the devices that are not online any more (they restart) or have another firmware.
    mutating func keep(_ devices: [UniFiDevice]) {
        let online = Dictionary(
            devices.filter { $0.state == UniFiInternet.online }.map { ($0.id, $0.firmwareVersion) },
            uniquingKeysWith: { first, _ in first })
        readings = readings.filter { id, reading in
            online.index(forKey: id).map { online[$0].value == reading.firmware } ?? false
        }
    }

    /// The online devices to ask now: never asked first, then the longest ago, `callsPerCycle` at most.
    func due(_ devices: [UniFiDevice], now: ContinuousClock.Instant) -> [UniFiDevice] {
        let online = devices.filter { $0.state == UniFiInternet.online }
        let unread = online.filter { readings[$0.id] == nil }
        let old = online.compactMap { device in readings[device.id].map { (device, $0.triedAt) } }
            .filter { $0.1.duration(to: now) >= Self.refreshAge }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
        return Array((unread + old).prefix(Self.callsPerCycle))
    }

    /// The device answered; `seconds` nil or negative: it gives no uptime.
    mutating func record(_ device: UniFiDevice, seconds: Int64?, at: ContinuousClock.Instant) {
        readings[device.id] = Reading(
            seconds: seconds.flatMap { $0 >= 0 ? $0 : nil }, readAt: at, triedAt: at,
            firmware: device.firmwareVersion)
    }

    /// The call failed. A refusal (403) drops the reading; a passing failure keeps the last one.
    mutating func recordFailure(_ device: UniFiDevice, _ error: UniFiError, at: ContinuousClock.Instant) {
        let refused: Int? = if case .authFailed(let status) = error { status } else { nil }
        let last = refused == nil ? readings[device.id] : nil
        readings[device.id] = Reading(
            seconds: last?.seconds, readAt: last?.readAt ?? at, triedAt: at, refused: refused,
            firmware: device.firmwareVersion)
    }

    func seconds(_ id: String, now: ContinuousClock.Instant) -> Int64? {
        guard let reading = readings[id], reading.readAt.duration(to: now) < Self.maximumAge else { return nil }
        return reading.seconds
    }

    var notice: String? {
        readings.values.compactMap(\.refused).first.map { "Uptime: no permission (HTTP \($0))" }
    }
}
