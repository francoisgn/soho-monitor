import Foundation
import Observation
import SohoMonitorCore

/// State of the UniFi module: its configuration and the card's data. A `RemoteFeed` runs `UniFiFetcher` cycles every
/// `interval_seconds`, only while the desktop panel is on screen and the network path is up; everything network runs
/// off the main actor (poller and fetcher are actors). The API key is read by the first cycle: without one nothing is
/// sent, and the card says how to save it.
@MainActor @Observable
final class UniFiModel {
    private(set) var config: UniFiConfig?
    private(set) var state: RemoteState<UniFiSnapshot> = .loading
    /// The certificate refusal behind a failed cycle, for the fingerprint row.
    private(set) var tlsFailure: TLSFailure?
    /// TLS state of the last successful cycle, for its warning.
    private(set) var lastTrust: TLSTrustState?

    /// Session cache in front of the Keychain: the key is read at most once per session.
    @ObservationIgnored private let secrets: SecretCache
    @ObservationIgnored private let feed = RemoteFeed<UniFiSnapshot>(monitorLabel: "soho-monitor.unifi.path")
    /// `SOHO_MONITOR_UNIFI_DEMO`: a folder of recorded API answers played back instead of the console (screenshots,
    /// demos); no Keychain read and no network then.
    @ObservationIgnored private let demoDirectory = ProcessInfo.processInfo.environment["SOHO_MONITOR_UNIFI_DEMO"]
        .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }

    init(store: any SecretStore = KeychainSecretStore()) {
        secrets = SecretCache(store: store)
    }

    var isEnabled: Bool { config != nil }

    func apply(_ config: UniFiConfig?) {
        guard config != self.config else { return }
        self.config = config
        restart()
    }

    func setDemand(_ demand: PanelDemand) {
        feed.setDemand(demand)
    }

    /// The key was saved or changed outside the app: read it again and resume polling.
    func checkKeyAgain() {
        guard let config else { return }
        secrets.forget(config.keychainItem)
        feed.credentialsChanged()
    }

    /// A new poller for the current configuration (or none).
    private func restart() {
        feed.stop()
        state = .loading
        tlsFailure = nil
        lastTrust = nil
        guard let config else { return }
        let transport: any HTTPTransport =
            demoDirectory.map { UniFiReplayTransport(directory: $0) } ?? UniFiConnection.transport(for: config)
        let apiKey =
            demoDirectory == nil
            ? UniFiConnection.apiKey(item: config.keychainItem, secrets: secrets) : Self.demoKey()
        let client = UniFiClient(baseURL: config.baseURL, apiKey: apiKey, transport: transport)
        let fetcher = UniFiFetcher(
            client: client, trust: { transport.trustState }, site: config.site, sections: config.sections)
        feed.start(
            intervalSeconds: config.intervalSeconds, fetch: { await fetcher.fetch() },
            tlsFailure: { await fetcher.lastTLSFailure },
            receive: { [weak self] state, failure in self?.receive(state, tlsFailure: failure) })
    }

    private func receive(_ state: RemoteState<UniFiSnapshot>, tlsFailure: TLSFailure?) {
        self.state = state
        self.tlsFailure = tlsFailure
        if case .ok(let snapshot, _) = state { lastTrust = snapshot.trust }
    }

    private nonisolated static func demoKey() -> @Sendable () async -> Result<String, UniFiError> {
        { .success("demo") }
    }
}
