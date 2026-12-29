import Foundation

// Resources of the UniFi Network API v11.0.97 (https://developer.ui.com/network/v11.0.97/openapi.json), reduced to what
// the cards need. Unknown fields are ignored; a field that the document does not require, or that the 9.x documents
// lack, is optional. MAC and IP addresses are never decoded.

/// Every item of a paginated resource, up to the client's page cap.
public struct UniFiList<Item: Sendable>: Sendable {
    public var items: [Item]
    /// The console's own count (`totalCount`).
    public var totalCount: Int

    /// The page cap was reached, or the console stopped early: only the first items are here.
    public var isTruncated: Bool { items.count < totalCount }
}

/// "Site overview".
public struct UniFiSite: Sendable, Equatable, Identifiable, Decodable {
    public var id: String
    public var name: String
    /// The site's name in the older APIs.
    public var internalReference: String
}

/// "Adopted device overview".
public struct UniFiDevice: Sendable, Equatable, Identifiable, Decodable {
    public var id: String
    public var name: String
    public var model: String
    /// As sent: `ONLINE`, `OFFLINE`, `PENDING_ADOPTION`, `UPDATING`, `GETTING_READY`, `ADOPTING`, `DELETING`,
    /// `CONNECTION_INTERRUPTED`, `ISOLATED`, `U5G_INCORRECT_TOPOLOGY`, or one that a later version adds.
    public var state: String
    /// As sent: `switching`, `accessPoint`, `gateway`.
    public var features: [String]
    public var firmwareVersion: String?
    public var firmwareUpdatable: Bool?
}

/// "Device pending adoption": listed for the whole console, not per site.
public struct UniFiPendingDevice: Sendable, Equatable, Decodable {
    public var model: String
    public var state: String
    /// The sites that could adopt it.
    public var adoptionTargetSiteIDs: [String]

    private enum CodingKeys: String, CodingKey {
        case model, state
        case adoptionTargetSiteIDs = "adoptionTargetSiteIds"
    }
}

/// "Latest statistics for a device"; the document requires none of these.
public struct UniFiDeviceStatistics: Sendable, Equatable, Decodable {
    /// Current rates of the device's uplink. The document gives no unit beyond the `Bps` of the names (bits or bytes).
    public struct Uplink: Sendable, Equatable, Decodable {
        public var txRateBps: Int64?
        public var rxRateBps: Int64?
    }

    public var uptimeSeconds: Int64?
    public var cpuPercent: Double?
    public var memoryPercent: Double?
    public var uplink: Uplink?

    private enum CodingKeys: String, CodingKey {
        case uptimeSeconds = "uptimeSec"
        case cpuPercent = "cpuUtilizationPct"
        case memoryPercent = "memoryUtilizationPct"
        case uplink
    }
}

/// "Client overview", without anything that identifies the client: its name and addresses are not decoded.
public struct UniFiNetworkClient: Sendable, Equatable, Decodable {
    /// As sent: `WIRED`, `WIRELESS`, `VPN`, `TELEPORT`.
    public var type: String
}

/// "WAN overview": a name only, the API gives neither its state nor its address.
public struct UniFiWAN: Sendable, Equatable, Identifiable, Decodable {
    public var id: String
    public var name: String
}
