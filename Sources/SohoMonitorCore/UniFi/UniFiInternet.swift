import Foundation

/// The unit of the rates that the console reports, in one place. The API document (v11.0.97 and v11.1.65) only calls
/// them `txRateBps` and `rxRateBps`, without saying whether "B" is bits or bytes.
enum UniFiRate {
    /// Assumed: bits per second, "bps" capitalised by camel case as in the document's other names (`uptimeSec`).
    /// 8 if a console proves to report bytes: the card would then read 8 times less than the console's dashboard.
    static let bitsPerReportedUnit = 1.0

    /// Nil when the rate is not reported, or negative.
    static func bitsPerSecond(reported: Int64?) -> Double? {
        guard let reported, reported >= 0 else { return nil }
        return Double(reported) * bitsPerReportedUnit
    }
}

/// One direction of the Internet access: the current rate and the last ones, oldest first, the current one included.
public struct UniFiThroughput: Sendable, Equatable {
    public enum Direction: Sendable {
        case download
        case upload

        var arrow: String { self == .download ? "↓" : "↑" }
        var name: String { self == .download ? "Download" : "Upload" }
    }

    public var bitsPerSecond: Double
    public var history: [Double]

    public init(bitsPerSecond: Double, history: [Double]) {
        self.bitsPerSecond = bitsPerSecond
        self.history = history
    }

    /// "↓ 34.0 Mbps".
    public func pill(_ direction: Direction) -> CardPill {
        let rate = BitRateFormat.short(bitsPerSecond)
        return CardPill(
            text: "\(direction.arrow) \(rate)",
            help: "\(direction.name): current rate of the gateway's uplink (unit assumed: bits per second)",
            spoken: "\(direction.name) \(rate)")
    }
}

/// The Internet section of the UniFi card. The API gives neither the state nor the address of a WAN (`/wans` is an id
/// and a name): they are not here, rather than guessed from the gateway.
public struct UniFiInternet: Sendable, Equatable {
    static let online = "ONLINE"

    /// State of the gateway device itself, as sent; it says nothing of the Internet access behind it.
    public var gatewayState: String
    /// Nil: not reported, or the gateway is not online.
    public var download: UniFiThroughput?
    public var upload: UniFiThroughput?

    public init(gatewayState: String, download: UniFiThroughput?, upload: UniFiThroughput?) {
        self.gatewayState = gatewayState
        self.download = download
        self.upload = upload
    }

    /// Only for a gateway that is not online: why there is no throughput.
    public var gatewayPill: CardPill? {
        switch gatewayState {
        case Self.online: nil
        case "OFFLINE":
            CardPill(
                text: "Gateway offline", tint: .level(.critical),
                help: "State of the gateway device as the console sees it, not of the Internet access")
        default: CardPill(text: "Gateway: \(gatewayState)", tint: .level(.warning))
        }
    }
}
