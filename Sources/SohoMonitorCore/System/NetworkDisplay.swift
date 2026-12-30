// What the network card shows, built from `NetworkReading`.

/// The unit of the rates on the network card (`system.network.rate_unit`).
public enum NetworkRateUnit: String, Sendable, Equatable, CaseIterable {
    /// KB/s, MB/s, GB/s (decimal), as Finder and Activity Monitor count.
    case bytes
    /// kbps, Mbps, Gbps, as Internet plans and the UniFi card count.
    case bits

    public func format(bytesPerSecond: Double) -> String {
        switch self {
        case .bytes: ByteRateFormat.short(bytesPerSecond)
        case .bits: BitRateFormat.short(bytesPerSecond * 8)
        }
    }
}

extension NetworkInterface.Kind {
    var label: String {
        switch self {
        case .wifi: "Wi-Fi"
        case .ethernet: "Ethernet"
        case .cellular: "Cellular"
        case .other: "Other"
        }
    }
}

extension MetricCardDisplay {
    /// The network card: download rate, upload rate below it, then the interface and its addresses.
    public static func network(_ status: MetricStatus<NetworkReading>, unit: NetworkRateUnit) -> Self {
        guard case .value(let reading) = status else {
            return card(figure: "—", subtitle: " ", pills: statusPills(status))
        }
        guard case .online(let activity) = reading else {
            return card(figure: "Offline", subtitle: "No active network interface", pills: [])
        }
        let interface = activity.interface
        let pills =
            [
                CardPill(
                    text: "\(interface.kind.label) · \(interface.name)", help: "Primary network interface",
                    spoken: "\(interface.kind.label), interface \(interface.name)")
            ]
            + [addressPill(activity.ipv4, family: "IPv4"), addressPill(activity.ipv6, family: "IPv6")].compactMap(
                \.self)
        guard let rate = activity.rate else { return card(figure: "—", subtitle: " ", pills: pills) }
        let download = unit.format(bytesPerSecond: rate.download)
        let upload = unit.format(bytesPerSecond: rate.upload)
        return card(
            figure: "↓ \(download)", subtitle: "↑ \(upload)", help: "Download \(download) · Upload \(upload)",
            pills: pills, hasValue: true)
    }

    private static func card(
        figure: String, subtitle: String, help: String = "", pills: [CardPill], hasValue: Bool = false
    ) -> Self {
        MetricCardDisplay(
            header: CardHeader(figure: figure, subtitle: subtitle, help: help, level: .normal), fraction: nil,
            pills: pills, hasValue: hasValue)
    }

    /// The first address and how many more there are (IPv6 has several: temporary, stable); all of them on hover.
    private static func addressPill(_ addresses: [String], family: String) -> CardPill? {
        guard let first = addresses.first else { return nil }
        let more = addresses.count - 1
        return CardPill(
            text: more > 0 ? "\(first) +\(more)" : first, help: "Local \(family): \(addresses.joined(separator: ", "))",
            spoken: more > 0 ? "\(first) and \(more) more" : nil)
    }
}
