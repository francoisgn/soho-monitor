import Darwin
import Synchronization

/// A network interface of this Mac, as the path monitor names it.
public struct NetworkInterface: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case wifi
        case ethernet
        case cellular
        /// Virtual or unknown (VPN tunnel, loopback): never the primary interface.
        case other
    }

    public var kind: Kind
    /// BSD name, "en0".
    public var name: String

    public init(kind: Kind, name: String) {
        self.kind = kind
        self.name = name
    }
}

/// Which interface carries the traffic of this Mac.
public enum NetworkLink: Sendable, Equatable {
    case offline
    case up(NetworkInterface)

    /// `interfaces` in the system's order of preference: the first physical one is the primary. Only that one is
    /// measured: the bytes of a VPN tunnel, a bridge or a virtual machine also pass through it, so a sum over the
    /// interfaces would count them twice.
    public init(satisfied: Bool, interfaces: [NetworkInterface]) {
        if satisfied, let primary = interfaces.first(where: { $0.kind != .other }) {
            self = .up(primary)
        } else {
            self = .offline
        }
    }
}

/// Cumulative byte counters of one interface at one moment.
public struct InterfaceCounters: Sendable, Equatable {
    /// Interface index: the same name with another index is another attachment, with its own counters.
    public var index: UInt32
    public var received: UInt64
    public var sent: UInt64
    /// Bits per second as the interface reports it (Wi-Fi: the current link rate); 0 when unknown.
    public var linkSpeed: UInt64
    public var at: ContinuousClock.Instant

    public init(index: UInt32, received: UInt64, sent: UInt64, linkSpeed: UInt64, at: ContinuousClock.Instant) {
        self.index = index
        self.received = received
        self.sent = sent
        self.linkSpeed = linkSpeed
        self.at = at
    }
}

/// Bytes per second in each direction between two readings of the same interface.
public struct NetworkRate: Sendable, Equatable {
    public var download: Double
    public var upload: Double

    public init(download: Double, upload: Double) {
        self.download = download
        self.upload = upload
    }

    /// The lines are never stretched above this peak, so that the background chatter of an idle Mac stays low.
    public static let quietPeak = 100_000.0

    /// The peak that both lines are drawn against.
    public static func scalePeak(_ download: [Double], _ upload: [Double]) -> Double {
        (download + upload).reduce(quietPeak) { $1.isFinite ? max($0, $1) : $0 }
    }

    /// Nil when the pair gives no rate: another interface, no time elapsed, or a counter that started again. The
    /// caller discards that sample.
    public static func between(_ old: InterfaceCounters, _ new: InterfaceCounters) -> NetworkRate? {
        let elapsed = old.at.duration(to: new.at) / .seconds(1)
        guard old.index == new.index, elapsed > 0 else { return nil }
        let limit = plausibleBytes(linkSpeed: new.linkSpeed, elapsed: elapsed)
        guard let received = delta(old.received, new.received, limit: limit),
            let sent = delta(old.sent, new.sent, limit: limit)
        else { return nil }
        return NetworkRate(download: Double(received) / elapsed, upload: Double(sent) / elapsed)
    }

    /// A counter that went backwards wrapped at 2³² if both readings are below it and the bytes this supposes could
    /// have been transferred; otherwise it started again, and there is no delta.
    private static func delta(_ old: UInt64, _ new: UInt64, limit: Double) -> UInt64? {
        if new >= old { return new - old }
        let modulus: UInt64 = 1 << 32
        guard old < modulus else { return nil }
        let wrapped = new + modulus - old
        return Double(wrapped) <= limit ? wrapped : nil
    }

    /// Four times the link speed (on Wi-Fi it is one direction's rate of the moment), or 10 Gbit/s when unknown.
    private static func plausibleBytes(linkSpeed: UInt64, elapsed: Double) -> Double {
        let bitsPerSecond = linkSpeed > 0 ? Double(linkSpeed) * 4 : 10_000_000_000
        return bitsPerSecond / 8 * elapsed
    }
}

/// One raw reading of an interface: counters and addresses.
public struct InterfaceReading: Sendable, Equatable {
    public var counters: InterfaceCounters
    public var ipv4: [String]
    public var ipv6: [String]

    public init(counters: InterfaceCounters, ipv4: [String], ipv6: [String]) {
        self.counters = counters
        self.ipv4 = ipv4
        self.ipv6 = ipv6
    }

    /// Sorts numeric addresses by family, in the system's order, without the link-local ones (169.254.0.0/16,
    /// fe80::/10), which say nothing of the connection.
    public init(counters: InterfaceCounters, addresses: [String]) {
        let usable = addresses.filter { !Self.isLinkLocal($0) }
        self.init(
            counters: counters, ipv4: usable.filter { !$0.contains(":") }, ipv6: usable.filter { $0.contains(":") })
    }

    private static func isLinkLocal(_ address: String) -> Bool {
        guard address.contains(":") else { return address.hasPrefix("169.254.") }
        let first = address.prefix { $0 != ":" }
        return UInt16(first, radix: 16).map { $0 & 0xffc0 == 0xfe80 } ?? false
    }
}

/// What the network card shows of the primary interface.
public struct NetworkActivity: Sendable, Equatable {
    public var interface: NetworkInterface
    public var ipv4: [String]
    public var ipv6: [String]
    /// Nil: not known yet (first reading of this interface).
    public var rate: NetworkRate?

    public init(interface: NetworkInterface, ipv4: [String], ipv6: [String], rate: NetworkRate?) {
        self.interface = interface
        self.ipv4 = ipv4
        self.ipv6 = ipv6
        self.rate = rate
    }
}

/// One sample of the network card.
public enum NetworkReading: Sendable, Equatable {
    case offline
    case online(NetworkActivity)
}

/// Collector of `NetworkReading`: keeps the previous counters to compute the rate. An interface seen for the first
/// time is reported at once without a rate; a sample without a rate of the interface already shown (after `reset`, or
/// a discarded pair) yields no value, so the card keeps what it shows for one more tick.
public final class NetworkCollector: MetricCollector {
    private struct State {
        var previous: InterfaceCounters?
        var shown: NetworkInterface?
    }

    private let link: @Sendable () -> NetworkLink?
    private let read: @Sendable (String) throws(ProbeError) -> InterfaceReading?
    private let state = Mutex(State())

    /// `link` is nil while unknown; `read` returns nil when the interface does not exist.
    public init(
        link: @escaping @Sendable () -> NetworkLink?,
        read: @escaping @Sendable (String) throws(ProbeError) -> InterfaceReading? = { name throws(ProbeError) in
            try SystemInterfaces.read(name)
        }
    ) {
        self.link = link
        self.read = read
    }

    public func sample() async throws -> NetworkReading? {
        guard let link = link() else { return nil }
        guard case .up(let interface) = link else { return forget(.offline) }
        let reading: InterfaceReading?
        do {
            reading = try read(interface.name)
        } catch {
            _ = forget(.offline)
            throw error
        }
        // Unplugged since the last path update: the next update names the interface that takes over, if any.
        guard let reading else { return forget(.offline) }
        return state.withLock { state in
            let same = state.shown == interface
            let rate = same ? state.previous.flatMap { NetworkRate.between($0, reading.counters) } : nil
            state = State(previous: reading.counters, shown: interface)
            if rate == nil, same { return nil }
            return .online(
                NetworkActivity(interface: interface, ipv4: reading.ipv4, ipv6: reading.ipv6, rate: rate))
        }
    }

    public func reset() async {
        state.withLock { $0.previous = nil }
    }

    private func forget(_ reading: NetworkReading) -> NetworkReading {
        state.withLock { $0 = State() }
        return reading
    }
}

/// Counters and addresses from `getifaddrs(3)`, in one call.
///
/// Its counters are 32 bits wide. The 64-bit ones of `sysctl` `NET_RT_IFLIST2` (`if_msghdr2`) bring nothing more:
/// measured on macOS 27.2, an app gets them cut to 32 bits too, in steps of 1024 bytes, where `netstat` sees them
/// whole. So a counter wraps every 4 GB, which `NetworkRate.between` handles.
public enum SystemInterfaces {
    /// Nil when no interface has this name.
    public static func read(_ name: String) throws(ProbeError) -> InterfaceReading? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else {
            throw .unreadable("getifaddrs: \(String(cString: strerror(errno)))")
        }
        defer { freeifaddrs(list) }
        let now = ContinuousClock.now
        var counters: InterfaceCounters?
        var addresses: [String] = []
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let entry = entry?.pointee else { break }
            guard let address = entry.ifa_addr, strcmp(entry.ifa_name, name) == 0 else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_LINK:
                guard let data = entry.ifa_data?.loadUnaligned(as: if_data.self) else { continue }
                let index = UnsafeRawPointer(address).loadUnaligned(as: sockaddr_dl.self).sdl_index
                counters = InterfaceCounters(
                    index: UInt32(index), received: UInt64(data.ifi_ibytes), sent: UInt64(data.ifi_obytes),
                    linkSpeed: UInt64(data.ifi_baudrate), at: now)
            case AF_INET, AF_INET6:
                if let text = numeric(address) { addresses.append(text) }
            default: continue
            }
        }
        return counters.map { InterfaceReading(counters: $0, addresses: addresses) }
    }

    /// The address as text, without a scope ("%en0").
    private static func numeric(_ address: UnsafePointer<sockaddr>) -> String? {
        let raw = UnsafeRawPointer(address)
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let written: UnsafePointer<CChar>?
        if Int32(address.pointee.sa_family) == AF_INET {
            var ip = raw.loadUnaligned(as: sockaddr_in.self).sin_addr
            written = inet_ntop(AF_INET, &ip, &buffer, socklen_t(buffer.count))
        } else {
            var ip = raw.loadUnaligned(as: sockaddr_in6.self).sin6_addr
            written = inet_ntop(AF_INET6, &ip, &buffer, socklen_t(buffer.count))
        }
        guard written != nil else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
