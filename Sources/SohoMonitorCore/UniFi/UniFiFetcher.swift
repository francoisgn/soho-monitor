import Foundation

/// What one polling cycle brought back; one property per section of the card.
public struct UniFiSnapshot: Sendable, Equatable {
    /// `.absent`: the site has no gateway (access points only).
    public var internet: RemoteSection<UniFiInternet>
    /// Nil only in previews: the device list is read by every cycle.
    public var devices: UniFiDevices?
    /// `.off` only in previews: every cycle reads the client list.
    public var clients: RemoteSection<UniFiClients>
    /// TLS state of the connection, for the card's warning.
    public var trust: TLSTrustState?

    public init(
        internet: RemoteSection<UniFiInternet> = .off, devices: UniFiDevices? = nil,
        clients: RemoteSection<UniFiClients> = .off, trust: TLSTrustState? = nil
    ) {
        self.internet = internet
        self.devices = devices
        self.clients = clients
        self.trust = trust
    }
}

/// One polling cycle of the UniFi card, for `RemotePoller`: the site (asked for once), its devices, then what each
/// section needs, one request at a time.
///
/// Requests of a cycle: the device list, the pending devices (one call for up to 200), the gateway's statistics, at
/// most `UniFiUptimes.callsPerCycle` other statistics for uptimes, and the client list (one call per 200 clients, up
/// to the client's page cap).
///
/// A failure ends the whole cycle when it concerns the console or the key (unreachable, TLS refused, key missing or
/// refused, too many requests) or when the device list, which the sections share, cannot be read. Any other failure
/// costs only its section.
public actor UniFiFetcher {
    /// As the CPU and memory cards: 120 samples, one hour at the shortest interval.
    public static let defaultHistoryCapacity = 120

    private let client: UniFiClient
    private let trust: @Sendable () -> TLSTrustState?
    private var siteID: String?
    private var downloads: RingBuffer<Double>
    private var uploads: RingBuffer<Double>
    private var clientTotals: RingBuffer<Double>
    private var uptimes = UniFiUptimes()
    private let now: @Sendable () -> ContinuousClock.Instant
    /// The TLS refusal behind the last cycle, for the fingerprint to pin; nil when it ended any other way.
    public private(set) var lastTLSFailure: TLSFailure?

    public init(
        client: UniFiClient, trust: @escaping @Sendable () -> TLSTrustState?,
        historyCapacity: Int = defaultHistoryCapacity,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.client = client
        self.now = now
        self.trust = trust
        downloads = RingBuffer(capacity: historyCapacity)
        uploads = RingBuffer(capacity: historyCapacity)
        clientTotals = RingBuffer(capacity: historyCapacity)
    }

    public func fetch() async -> Result<UniFiSnapshot, RemoteFailure> {
        do throws(UniFiError) {
            let (site, devices) = try await siteDevices()
            uptimes.keep(devices.items)
            let internet = try await fetchInternet(siteID: site, devices: devices)
            let section = try await fetchDevices(siteID: site, devices: devices)
            let clients = try await fetchClients(siteID: site)
            lastTLSFailure = nil
            return .success(UniFiSnapshot(internet: internet, devices: section, clients: clients, trust: trust()))
        } catch {
            lastTLSFailure = if case .tls(let failure) = error { failure } else { nil }
            return .failure(error.remoteFailure)
        }
    }

    /// The first site of the console and its devices. A failed list forgets the site: it may have been replaced.
    private func siteDevices() async throws(UniFiError) -> (site: String, devices: UniFiList<UniFiDevice>) {
        let site: String
        if let siteID {
            site = siteID
        } else {
            site = try await client.site(matching: nil).id
        }
        do throws(UniFiError) {
            let devices = try await client.devices(siteID: site)
            siteID = site
            return (site, devices)
        } catch {
            siteID = nil
            throw error
        }
    }

    // MARK: Internet

    private func fetchInternet(siteID: String, devices: UniFiList<UniFiDevice>) async throws(UniFiError)
        -> RemoteSection<UniFiInternet>
    {
        let gateways = devices.items.filter { $0.features.contains("gateway") }
        guard let gateway = gateways.first(where: { $0.state == UniFiInternet.online }) ?? gateways.first else {
            return devices.isTruncated ? .unavailable("the device list is incomplete") : .absent
        }
        var internet = UniFiInternet(gatewayState: gateway.state, download: nil, upload: nil)
        // The "latest" statistics of a gateway that is not online are old ones.
        guard gateway.state == UniFiInternet.online else { return .value(internet) }
        do throws(UniFiError) {
            let statistics = try await client.statistics(siteID: siteID, deviceID: gateway.id)
            uptimes.record(gateway, seconds: statistics.uptimeSeconds, at: now())
            let uplink = statistics.uplink
            internet.download = Self.record(uplink?.rxRateBps, in: &downloads)
            internet.upload = Self.record(uplink?.txRateBps, in: &uploads)
            return .value(internet)
        } catch {
            if Self.endsCycle(error) { throw error }
            uptimes.recordFailure(gateway, error, at: now())
            return .unavailable(error.message)
        }
    }

    private static func record(_ reported: Int64?, in history: inout RingBuffer<Double>) -> UniFiThroughput? {
        guard let rate = UniFiRate.bitsPerSecond(reported: reported) else { return nil }
        history.append(rate)
        return UniFiThroughput(bitsPerSecond: rate, history: history.elements)
    }

    // MARK: Devices

    private func fetchDevices(siteID: String, devices: UniFiList<UniFiDevice>) async throws(UniFiError)
        -> UniFiDevices
    {
        var pending: [UniFiDeviceRow] = []
        var pendingNotice: String?
        do throws(UniFiError) {
            let list = try await client.pendingDevices()
            if list.isTruncated { pendingNotice = "Pending adoption: list cut short, there may be more" }
            pending = list.items
                .filter { device in
                    device.adoptionTargetSiteIDs.contains { $0.lowercased() == siteID.lowercased() }
                }
                .map { UniFiDeviceRow(name: $0.model, model: nil, state: $0.state) }
        } catch {
            if Self.endsCycle(error) { throw error }
            switch error {
            // A console older than 10.x has no such list: nothing to say.
            case .unsupported: break
            case .authFailed(let status): pendingNotice = "Pending adoption: no permission (HTTP \(status))"
            default: pendingNotice = "Pending adoption: \(error.message)"
            }
        }

        for device in uptimes.due(devices.items, now: now()) {
            do throws(UniFiError) {
                let statistics = try await client.statistics(siteID: siteID, deviceID: device.id)
                uptimes.record(device, seconds: statistics.uptimeSeconds, at: now())
            } catch {
                // The lists have just been read from this console: one device that does not answer costs only its
                // uptime, and the other calls wait for the next cycle.
                let silent = if case .unreachable = error { true } else { false }
                if !silent && Self.endsCycle(error) { throw error }
                // Recorded too: a device that cannot be read is not asked again at every cycle.
                uptimes.recordFailure(device, error, at: now())
                if silent { break }
            }
        }

        let rows = devices.items.map {
            UniFiDeviceRow(
                name: $0.name, model: $0.model, state: $0.state, firmwareVersion: $0.firmwareVersion,
                firmwareUpdatable: $0.firmwareUpdatable, uptimeSeconds: uptimes.seconds($0.id, now: now()))
        }
        return UniFiDevices(
            adopted: rows, total: devices.totalCount, pending: pending, pendingNotice: pendingNotice,
            uptimeNotice: uptimes.notice)
    }

    // MARK: Clients

    /// Counted from the list, not asked for by type: the document does not say that `totalCount` follows a filter.
    private func fetchClients(siteID: String) async throws(UniFiError) -> RemoteSection<UniFiClients> {
        do throws(UniFiError) {
            let list = try await client.clients(siteID: siteID)
            var clients = UniFiClients(types: list.items.map(\.type), total: list.totalCount)
            clientTotals.append(Double(clients.total))
            clients.history = clientTotals.elements
            return .value(clients)
        } catch {
            if Self.endsCycle(error) { throw error }
            return .unavailable(error.message)
        }
    }

    /// True for what concerns the console or the key, not one resource.
    static func endsCycle(_ error: UniFiError) -> Bool {
        switch error {
        case .needsSetup, .keychain, .unreachable, .tls, .rateLimited, .authFailed(401): true
        case .authFailed, .unsupported, .serverError, .siteNotFound, .invalidResponse: false
        }
    }
}
