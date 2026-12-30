import Foundation
import Network

/// The main-actor side of a LAN service module (NAS, UniFi): one `RemotePoller` at a time, demanded while the desktop
/// panel is on screen and told about the network path, whose states reach the model. A replaced poller is never heard
/// again.
@MainActor
public final class RemoteFeed<Value: Sendable> {
    private(set) var poller: RemotePoller<Value, ContinuousClock>?
    private var gate: DemandGate<RemoteDemand>?
    private var observeTask: Task<Void, Never>?
    /// Bumped at each start and stop: updates from an older poller are dropped.
    private var generation = 0
    private var onScreen = false
    private var pathSatisfied = true
    /// Path changes reach the poller in the order they happened.
    private var pathTask: Task<Void, Never>?
    private let monitor: NWPathMonitor?

    /// `label`: name of the path monitor's queue; nil: the path is only what `pathChanged` says (tests).
    public init(monitorLabel label: String?) {
        monitor = label.map { _ in NWPathMonitor() }
        guard let monitor, let label else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in self?.pathChanged(satisfied: satisfied) }
        }
        monitor.start(queue: DispatchQueue(label: label, qos: .utility))
    }

    deinit { monitor?.cancel() }

    /// The desktop panel's demand: covered, locked or asleep, it is released; a cycle in flight finishes and is kept,
    /// and the next one waits for the panel and for its due time (`RemotePoller`).
    public func setDemand(_ demand: PanelDemand) {
        let onScreen = demand.startsWork
        guard onScreen != self.onScreen else { return }
        self.onScreen = onScreen
        gate?.set(onScreen)
    }

    /// Replaces the poller. `receive` gets the current state, then every change, with the certificate refusal
    /// (`tlsFailure`) behind a failed or stale one.
    public func start(
        intervalSeconds: Int, fetch: @escaping @Sendable () async -> Result<Value, RemoteFailure>,
        tlsFailure: @escaping @Sendable () async -> TLSFailure?,
        receive: @escaping @MainActor (RemoteState<Value>, TLSFailure?) -> Void
    ) {
        stop()
        let poller = RemotePoller<Value, ContinuousClock>(
            policy: RemotePollPolicy(interval: .seconds(intervalSeconds)), clock: ContinuousClock(), fetch: fetch)
        self.poller = poller
        let generation = generation
        if !pathSatisfied { sendPath(to: poller) }
        observeTask = Task { [weak self] in
            for await state in await poller.updates() {
                var failure: TLSFailure?
                switch state {
                case .failed, .stale: failure = await tlsFailure()
                default: break
                }
                guard let self, self.generation == generation else { return }
                receive(state, failure)
            }
        }
        let gate = DemandGate(acquire: { await poller.acquire() }, release: { await poller.release($0) })
        self.gate = gate
        gate.set(onScreen)
    }

    /// Ends polling. A cycle in flight finishes, unheard; `closing` runs once the demand is released.
    public func stop(closing: (@Sendable () async -> Void)? = nil) {
        generation += 1
        observeTask?.cancel()
        observeTask = nil
        poller = nil
        let gate = gate
        self.gate = nil
        gate?.set(false)
        guard let closing else { return }
        Task {
            await gate?.settled()
            await closing()
        }
    }

    /// The secret changed: polling resumes at once.
    public func credentialsChanged() {
        guard let poller else { return }
        Task { await poller.credentialsChanged() }
    }

    /// Every update of the path monitor, "still satisfied" included: another Wi-Fi or a VPN may bring the host back
    /// without a cut. `RemotePoller` bounds what a changing network can send.
    func pathChanged(satisfied: Bool) {
        guard satisfied || pathSatisfied else { return }
        pathSatisfied = satisfied
        if let poller { sendPath(to: poller) }
    }

    private func sendPath(to poller: RemotePoller<Value, ContinuousClock>) {
        let satisfied = pathSatisfied
        pathTask = Task { [previous = pathTask] in
            await previous?.value
            await poller.setPathSatisfied(satisfied)
        }
    }
}
