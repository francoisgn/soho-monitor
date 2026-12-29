import Foundation

/// The read endpoints in use, after the UniFi Network API document v11.0.97
/// (https://developer.ui.com/network/v11.0.97/openapi.json).
enum UniFiEndpoint {
    case info
    case sites
    case pendingDevices
    case devices(siteID: String)
    case statistics(siteID: String, deviceID: String)
    case clients(siteID: String)
    case wans(siteID: String)

    /// The path as the document writes it, for messages.
    var template: String {
        switch self {
        case .info: "/v1/info"
        case .sites: "/v1/sites"
        case .pendingDevices: "/v1/pending-devices"
        case .devices: "/v1/sites/{siteId}/devices"
        case .statistics: "/v1/sites/{siteId}/devices/{deviceId}/statistics/latest"
        case .clients: "/v1/sites/{siteId}/clients"
        case .wans: "/v1/sites/{siteId}/wans"
        }
    }

    /// The Network application version it is known from. The API came with 9.0.108
    /// (https://community.ui.com/releases/r/network/9.0.108); the documents of 9.1.119 to 9.5.21 have neither pending
    /// devices nor WANs, the one of 10.0.160 has both.
    var since: String {
        switch self {
        case .info, .sites, .devices, .statistics, .clients: "9.0.108"
        case .pendingDevices, .wans: "10.0.160"
        }
    }

    /// The path with its ids. An id comes from the console: anything but a UUID (the documented format) is refused, so
    /// that it cannot lead to another path.
    func path() throws(UniFiError) -> String {
        switch self {
        case .info, .sites, .pendingDevices: return template
        case .devices(let site): return "/v1/sites/\(try Self.checked(site))/devices"
        case .statistics(let site, let device):
            return "/v1/sites/\(try Self.checked(site))/devices/\(try Self.checked(device))/statistics/latest"
        case .clients(let site): return "/v1/sites/\(try Self.checked(site))/clients"
        case .wans(let site): return "/v1/sites/\(try Self.checked(site))/wans"
        }
    }

    private static func checked(_ id: String) throws(UniFiError) -> String {
        guard UUID(uuidString: id) != nil else { throw .invalidResponse("an id is not a UUID") }
        return id
    }
}

/// A client of the UniFi Network local integration API (`https://<console>/proxy/network/integration`) that can only
/// read: every call goes through one private function that builds a GET, and no other method exists. The key travels in
/// the `X-API-KEY` header, never in a URL.
///
/// Nothing is retried here: `RemotePoller` decides when to ask again. The one rule kept here is `Retry-After`: after a
/// 429 that carries it, every call fails with `.rateLimited` without being sent until the wait is over, whatever wakes
/// the poller (network path, new demand).
public actor UniFiClient {
    static let apiPath = "/proxy/network/integration"
    static let keyHeader = "X-API-KEY"
    /// The largest page the document allows.
    static let pageLimit = 200
    /// 2000 items: beyond a home or small office, and a bound on the requests of one cycle.
    public static let defaultMaxPages = 10
    /// A longer `Retry-After` is cut to this: a senseless value must not silence the card until a restart.
    static let longestHold = Duration.seconds(3600)

    private let baseURL: URL
    private let apiKey: @Sendable () async -> Result<String, UniFiError>
    private let transport: any HTTPTransport
    private let maxPages: Int
    private let now: @Sendable () -> ContinuousClock.Instant
    /// End of the wait asked for by the last 429.
    private var heldUntil: ContinuousClock.Instant?

    /// `baseURL`: `https://host[:port]`. `apiKey` is asked for at each request (`UniFiConnection.apiKey`, cached).
    public init(
        baseURL: URL, apiKey: @escaping @Sendable () async -> Result<String, UniFiError>,
        transport: any HTTPTransport, maxPages: Int = defaultMaxPages,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.transport = transport
        self.maxPages = max(1, maxPages)
        self.now = now
    }

    /// Version of the console's Network application; also the cheapest call to test a key.
    public func applicationVersion() async throws(UniFiError) -> String {
        struct Info: Decodable {
            var applicationVersion: String
        }
        return try await get(.info, as: Info.self).applicationVersion
    }

    public func sites() async throws(UniFiError) -> UniFiList<UniFiSite> {
        try await list(.sites)
    }

    /// The site with this name or id; the first one the console lists when `nameOrID` is nil.
    public func site(matching nameOrID: String?) async throws(UniFiError) -> UniFiSite {
        let sites = try await sites().items
        let found =
            if let nameOrID {
                sites.first { $0.name == nameOrID || $0.id.lowercased() == nameOrID.lowercased() }
            } else {
                sites.first
            }
        guard let found else { throw .siteNotFound(nameOrID, available: sites.map(\.name)) }
        return found
    }

    /// The site's adopted devices.
    public func devices(siteID: String) async throws(UniFiError) -> UniFiList<UniFiDevice> {
        try await list(.devices(siteID: siteID))
    }

    /// Uptime, load and uplink rates of one adopted device.
    public func statistics(siteID: String, deviceID: String) async throws(UniFiError) -> UniFiDeviceStatistics {
        try await get(.statistics(siteID: siteID, deviceID: deviceID), as: UniFiDeviceStatistics.self)
    }

    /// Devices waiting for adoption, for the whole console.
    public func pendingDevices() async throws(UniFiError) -> UniFiList<UniFiPendingDevice> {
        try await list(.pendingDevices)
    }

    /// The site's connected clients, by type only.
    public func clients(siteID: String) async throws(UniFiError) -> UniFiList<UniFiNetworkClient> {
        try await list(.clients(siteID: siteID))
    }

    /// The site's WAN interfaces (names).
    public func wans(siteID: String) async throws(UniFiError) -> UniFiList<UniFiWAN> {
        try await list(.wans(siteID: siteID))
    }

    // MARK: Requests

    /// The envelope of every paginated resource ("… page" in the document).
    private struct Page<Item: Decodable>: Decodable {
        var totalCount: Int
        var data: [Item]
    }

    /// Every page of a resource, until its `totalCount`, an empty page or the page cap.
    private func list<Item: Decodable & Sendable>(_ endpoint: UniFiEndpoint) async throws(UniFiError)
        -> UniFiList<Item>
    {
        var result = UniFiList<Item>(items: [], totalCount: 0)
        for _ in 0..<maxPages {
            let query = [
                URLQueryItem(name: "offset", value: String(result.items.count)),
                URLQueryItem(name: "limit", value: String(Self.pageLimit)),
            ]
            let page = try await get(endpoint, query: query, as: Page<Item>.self)
            result.items += page.data
            result.totalCount = page.totalCount
            if page.data.isEmpty || !result.isTruncated { break }
        }
        return result
    }

    /// The only place that sends a request, always a GET.
    private func get<T: Decodable>(_ endpoint: UniFiEndpoint, query: [URLQueryItem] = [], as type: T.Type)
        async throws(UniFiError) -> T
    {
        guard baseURL.scheme == "https" else { throw .unreachable("the address is not https") }
        let path = try endpoint.path()
        let key = try await apiKey().get().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw .needsSetup }
        // Checked last: another call may have been told to wait while the key was read.
        if let holdLeft { throw .rateLimited(retryAfter: holdLeft) }
        let request = HTTPRequest(
            get: baseURL.appending(path: Self.apiPath + path).appending(queryItems: query),
            headers: [(name: Self.keyHeader, value: key), (name: "Accept", value: "application/json")])
        let response: HTTPResponse
        do throws(TransportError) {
            response = try await transport.send(request)
        } catch {
            switch error {
            case .unreachable(let reason), .failed(let reason): throw .unreachable(reason)
            case .tls(let failure): throw .tls(failure)
            }
        }
        try check(response, endpoint)
        do {
            return try JSONDecoder().decode(type, from: response.body)
        } catch {
            throw .invalidResponse("\(endpoint.template): unexpected data")
        }
    }

    /// What is left of the wait asked for by the console; nil when nothing is held.
    private var holdLeft: Duration? {
        guard let heldUntil else { return nil }
        let left = now().duration(to: heldUntil)
        return left > .zero ? left : nil
    }

    private func check(_ response: HTTPResponse, _ endpoint: UniFiEndpoint) throws(UniFiError) {
        switch response.status {
        case 200: return
        case 401, 403: throw .authFailed(status: response.status)
        case 404: throw .unsupported(endpoint: endpoint.template, since: endpoint.since)
        case 429:
            let asked = response.header("Retry-After").flatMap { RetryAfter.wait($0, now: Date()) }
            let wait = asked.map { min($0, Self.longestHold) }
            if let wait {
                let end = now().advanced(by: wait)
                heldUntil = max(heldUntil ?? end, end)
            }
            // Not `wait`: an overlapping call may have been told to wait longer.
            throw .rateLimited(retryAfter: holdLeft)
        case 500...599: throw .serverError(status: response.status)
        default: throw .invalidResponse("\(endpoint.template): HTTP \(response.status)")
        }
    }
}
