import Foundation

/// What one polling cycle brought back; one property per section of the card.
public struct UniFiSnapshot: Sendable, Equatable {
    /// `.absent`: the site has no gateway (access points only).
    public var internet: RemoteSection<UniFiInternet>
    /// TLS state of the connection, for the card's warning.
    public var trust: TLSTrustState?

    public init(internet: RemoteSection<UniFiInternet> = .off, trust: TLSTrustState? = nil) {
        self.internet = internet
        self.trust = trust
    }
}

/// One polling cycle of the UniFi card, for `RemotePoller`: the site (asked for once), its devices, then what each
/// section needs, one request at a time.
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
    /// The TLS refusal behind the last cycle, for the fingerprint to pin; nil when it ended any other way.
    public private(set) var lastTLSFailure: TLSFailure?

    public init(
        client: UniFiClient, trust: @escaping @Sendable () -> TLSTrustState?,
        historyCapacity: Int = defaultHistoryCapacity
    ) {
        self.client = client
        self.trust = trust
        downloads = RingBuffer(capacity: historyCapacity)
        uploads = RingBuffer(capacity: historyCapacity)
    }

    public func fetch() async -> Result<UniFiSnapshot, RemoteFailure> {
        do throws(UniFiError) {
            let (site, devices) = try await siteDevices()
            let internet = try await fetchInternet(siteID: site, devices: devices)
            lastTLSFailure = nil
            return .success(UniFiSnapshot(internet: internet, trust: trust()))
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
            let uplink = try await client.statistics(siteID: siteID, deviceID: gateway.id).uplink
            internet.download = Self.record(uplink?.rxRateBps, in: &downloads)
            internet.upload = Self.record(uplink?.txRateBps, in: &uploads)
            return .value(internet)
        } catch {
            if Self.endsCycle(error) { throw error }
            return .unavailable(error.message)
        }
    }

    private static func record(_ reported: Int64?, in history: inout RingBuffer<Double>) -> UniFiThroughput? {
        guard let rate = UniFiRate.bitsPerSecond(reported: reported) else { return nil }
        history.append(rate)
        return UniFiThroughput(bitsPerSecond: rate, history: history.elements)
    }

    /// True for what concerns the console or the key, not one resource.
    static func endsCycle(_ error: UniFiError) -> Bool {
        switch error {
        case .needsSetup, .keychain, .unreachable, .tls, .rateLimited, .authFailed(401): true
        case .authFailed, .unsupported, .serverError, .siteNotFound, .invalidResponse: false
        }
    }
}
