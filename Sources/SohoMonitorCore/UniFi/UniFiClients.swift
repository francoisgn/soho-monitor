/// The clients section of the UniFi card: counts only, nothing that says who is connected.
public struct UniFiClients: Sendable, Equatable {
    /// The console's own count, VPN, Teleport and unknown types included.
    public var total: Int
    /// Clients whose type was read: fewer than `total` when the page cap was reached, and the counts by type are then
    /// lower bounds.
    public var listed: Int
    public var wired: Int
    public var wireless: Int
    public var vpn: Int
    public var teleport: Int
    /// The last totals, oldest first, the current one included.
    public var history: [Double]

    /// `types`: as sent ("Client overview", v11.0.97: `WIRED`, `WIRELESS`, `VPN`, `TELEPORT`).
    public init(types: [String], total: Int, history: [Double] = []) {
        listed = types.count
        // The list is read page by page: it can grow past the total announced with its last page.
        self.total = max(total, types.count)
        wired = types.count { $0 == "WIRED" }
        wireless = types.count { $0 == "WIRELESS" }
        vpn = types.count { $0 == "VPN" }
        teleport = types.count { $0 == "TELEPORT" }
        self.history = history
    }

    private var isPartial: Bool { listed < total }

    /// Total, wired, wireless, and VPN when there is one.
    public var pills: [CardPill] {
        var pills = [
            CardPill(text: total == 1 ? "1 client" : "\(total) clients", help: totalHelp),
            pill(wired, "wired"),
            pill(wireless, "wireless"),
        ]
        if vpn > 0 { pills.append(pill(vpn, "VPN")) }
        return pills
    }

    /// Why the counts by type are lower bounds; nil when every client was read.
    public var note: String? {
        isPartial ? "Split counted on the first \(listed) of \(total) clients" : nil
    }

    private func pill(_ count: Int, _ name: String) -> CardPill {
        guard isPartial else { return CardPill(text: "\(count) \(name)") }
        return CardPill(text: "≥ \(count) \(name)", help: note, spoken: "at least \(count) \(name)")
    }

    /// What the total holds besides wired and wireless clients.
    private var totalHelp: String {
        let others = listed - wired - wireless - vpn - teleport
        let parts = [(vpn, "VPN"), (teleport, "Teleport"), (others, "of another type")]
            .filter { $0.0 > 0 }
            .map { "\(isPartial ? "at least " : "")\($0.0) \($0.1)" }
        let all = "All connected clients"
        return parts.isEmpty ? all : "\(all), including \(parts.joined(separator: ", "))"
    }
}
