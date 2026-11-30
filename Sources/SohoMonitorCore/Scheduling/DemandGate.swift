/// Holds one demand token on a loop (sampling engine, poller) while a model wants it (ADR 0002). Acquire and release
/// are actor calls that take a while; the gate runs them one at a time and, whatever the order and speed of the
/// toggles, ends holding a token exactly when the last wish was "wanted". A wish changed during a call is served
/// after it: a token acquired for a wish already withdrawn is released at once.
@MainActor
public final class DemandGate<Token: Sendable> {
    private let acquire: @Sendable () async -> Token
    private let release: @Sendable (Token) async -> Void
    private var wanted = false
    private var held: Token?
    private var running: Task<Void, Never>?

    public init(
        acquire: @escaping @Sendable () async -> Token, release: @escaping @Sendable (Token) async -> Void
    ) {
        self.acquire = acquire
        self.release = release
    }

    /// True while a token is held (it may be on its way back).
    public var isHeld: Bool { held != nil }

    /// The new wish; the calls that bring the token in line run after the one in progress, if any.
    public func set(_ wanted: Bool) {
        self.wanted = wanted
        guard running == nil, (held != nil) != wanted else { return }
        running = Task { await reconcile() }
    }

    /// Returns once the token held matches the last wish and no call is in progress.
    public func settled() async {
        while let running { await running.value }
    }

    private func reconcile() async {
        while (held != nil) != wanted {
            if let token = held {
                held = nil
                await release(token)
            } else {
                held = await acquire()
            }
        }
        running = nil
    }
}
