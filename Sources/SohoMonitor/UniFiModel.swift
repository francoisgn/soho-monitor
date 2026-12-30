import Foundation
import Network
import Observation
import SohoMonitorCore

/// State of the UniFi module: its configuration and the card's data. A `RemotePoller` runs `UniFiFetcher` cycles every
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
    @ObservationIgnored private var poller: RemotePoller<UniFiSnapshot, ContinuousClock>?
    /// Bumped at each rebuild: updates from an older poller are dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var observeTask: Task<Void, Never>?
    /// The demand on the current poller, held while the panel is on screen.
    @ObservationIgnored private var gate: DemandGate<RemoteDemand>?
    @ObservationIgnored private var onScreen = false
    @ObservationIgnored private var pathSatisfied = true
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    /// `SOHO_MONITOR_UNIFI_DEMO`: a folder of recorded API answers played back instead of the console (screenshots,
    /// demos); no Keychain read and no network then.
    @ObservationIgnored private let demoDirectory = ProcessInfo.processInfo.environment["SOHO_MONITOR_UNIFI_DEMO"]
        .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }

    init(store: any SecretStore = KeychainSecretStore()) {
        secrets = SecretCache(store: store)
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in self?.setPathSatisfied(satisfied) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "soho-monitor.unifi.path", qos: .utility))
    }

    var isEnabled: Bool { config != nil }

    func apply(_ config: UniFiConfig?) {
        guard config != self.config else { return }
        self.config = config
        rebuildPoller()
    }

    /// The desktop panel's demand: covered, locked or asleep, it is released; a cycle in flight finishes and is kept,
    /// and the next one waits for the panel and for its due time (`RemotePoller`).
    func setDemand(_ demand: PanelDemand) {
        let onScreen = demand.startsWork
        guard onScreen != self.onScreen else { return }
        self.onScreen = onScreen
        gate?.set(onScreen)
    }

    /// The key was saved or changed outside the app: read it again and resume polling.
    func checkKeyAgain() {
        guard let config, let poller else { return }
        secrets.forget(config.keychainItem)
        Task { await poller.credentialsChanged() }
    }

    private func setPathSatisfied(_ satisfied: Bool) {
        guard satisfied != pathSatisfied else { return }
        pathSatisfied = satisfied
        guard let poller else { return }
        Task { await poller.setPathSatisfied(satisfied) }
    }

    /// A new poller for the current configuration (or none), replacing the old one, whose demand is released.
    private func rebuildPoller() {
        generation += 1
        observeTask?.cancel()
        observeTask = nil
        gate?.set(false)
        gate = nil
        poller = nil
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
        let fetcher = UniFiFetcher(client: client, trust: { transport.trustState })
        let poller = RemotePoller<UniFiSnapshot, ContinuousClock>(
            policy: RemotePollPolicy(interval: .seconds(config.intervalSeconds)), clock: ContinuousClock(),
            fetch: { await fetcher.fetch() })
        self.poller = poller
        let generation = generation
        let satisfied = pathSatisfied
        observeTask = Task { [weak self] in
            await poller.setPathSatisfied(satisfied)
            for await state in await poller.updates() {
                let failure = await fetcher.lastTLSFailure
                guard let self, self.generation == generation else { return }
                self.receive(state, tlsFailure: failure)
            }
        }
        let gate = DemandGate(acquire: { await poller.acquire() }, release: { await poller.release($0) })
        self.gate = gate
        gate.set(onScreen)
    }

    private func receive(_ state: RemoteState<UniFiSnapshot>, tlsFailure: TLSFailure?) {
        self.state = state
        switch state {
        case .failed, .stale: self.tlsFailure = tlsFailure
        default: self.tlsFailure = nil
        }
        if case .ok(let snapshot, _) = state { lastTrust = snapshot.trust }
    }

    private nonisolated static func demoKey() -> @Sendable () async -> Result<String, UniFiError> {
        { .success("demo") }
    }
}
