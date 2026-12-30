import Foundation
import Synchronization

/// What the app keeps for all its DSM clients for as long as it runs: the discovery (`SYNO.API.Info`) answers, and
/// the clients to log out when it quits.
///
/// A discovery is kept per scheme, host and port, and dropped: when the configuration changes
/// (`forgetDiscovery()`), when that NAS stops answering or ends a session (a restart, a DSM update), and on an error
/// a stale discovery could explain (`DSMClient.mayBeStaleDiscovery`). Never written to disk.
public final class DSMSessionStore: Sendable {
    /// The longest quitting waits for the logouts.
    public static let quitTimeout: Duration = .seconds(2)

    private struct Client {
        weak var client: DSMClient?
    }

    private struct State {
        var apis: [String: [String: DSMAPI]] = [:]
        var clients: [Client] = []
        /// NAS whose last request, from any client, got no answer.
        var silent: Set<String> = []
        var quitting = false
    }

    private let state = Mutex(State())

    public init() {}

    public func forgetDiscovery() {
        state.withLock { $0.apis = [:] }
    }

    func forgetDiscovery(of nas: URL) {
        state.withLock { $0.apis[nas.absoluteString] = nil }
    }

    func apis(of nas: URL) -> [String: DSMAPI] {
        state.withLock { $0.apis[nas.absoluteString] ?? [:] }
    }

    func remember(_ found: [String: DSMAPI], of nas: URL) {
        state.withLock { $0.apis[nas.absoluteString, default: [:]].merge(found) { _, new in new } }
    }

    func record(answered: Bool, by nas: URL) {
        state.withLock { state in
            if answered { state.silent.remove(nas.absoluteString) } else { state.silent.insert(nas.absoluteString) }
        }
    }

    /// Quitting sends nothing more to such a NAS.
    func isSilent(_ nas: URL) -> Bool {
        state.withLock { $0.silent.contains(nas.absoluteString) }
    }

    /// True once quitting started: a client made from then on is closed from the start.
    var isQuitting: Bool { state.withLock { $0.quitting } }

    /// Weakly: a client is kept alive by whoever uses it, and by its own logout while one runs.
    func register(_ client: DSMClient) {
        state.withLock { state in
            state.clients.removeAll { $0.client == nil }
            state.clients.append(Client(client: client))
        }
    }

    /// Logs out every session still open (and waits for the logouts already running), for `limit` at most: a NAS
    /// that does not answer never holds the exit longer. A client without a session sends nothing. Every client is
    /// closed for good.
    public func closeAll<C: Clock>(within limit: Duration, clock: C) async where C.Duration == Duration {
        let clients = state.withLock { state in
            state.quitting = true
            return state.clients.compactMap(\.client)
        }
        guard !clients.isEmpty else { return }
        // Not a task group: it would wait for the logouts the limit gives up on.
        let (finished, finish) = AsyncStream.makeStream(of: Void.self)
        let logouts = Task {
            await withTaskGroup(of: Void.self) { group in
                for client in clients { group.addTask { await client.closeAndWait() } }
            }
            finish.yield()
        }
        let timer = Task {
            try? await clock.sleep(for: limit)
            finish.yield()
        }
        for await _ in finished { break }
        logouts.cancel()
        timer.cancel()
    }

    /// `closeAll` for `applicationWillTerminate`, which cannot suspend: blocks the calling thread until the logouts
    /// end or `timeout` passes. Nothing it waits for runs on the main actor.
    public func closeAllAndWait(timeout: Duration = quitTimeout) {
        let done = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            await self.closeAll(within: timeout, clock: ContinuousClock())
            done.signal()
        }
        _ = done.wait(timeout: .now() + timeout.seconds)
    }
}
