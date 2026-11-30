import Foundation

/// Runs the Claude card's refreshes: one profile at a time, each every `refresh_minutes`, only while the panel is on
/// screen (`PanelDemand`). Going off screen starts nothing new but lets a helper in flight finish and keeps its
/// result; coming back refreshes at once what is due; the panel hidden from the menu, or a new configuration, cancels
/// the helper in flight. What is due and when to wake are `ClaudeRefreshPlan`'s.
public actor ClaudeRefresher<C: Clock> where C.Duration == Duration {
    public typealias Fetch = @Sendable (ClaudeAccount) async -> Result<ClaudeUsage, ClaudeUsageProblem>

    /// What the card shows.
    public struct Snapshot: Sendable, Equatable {
        public var states: [ClaudeAccount: ClaudeAccountState]
        public var isRefreshing: Bool
    }

    private let clock: C
    private let now: @Sendable () -> Date
    private let fetch: Fetch

    private var config = ClaudeConfig.disabled
    private var demand = PanelDemand.off
    public private(set) var states: [ClaudeAccount: ClaudeAccountState] = [:]
    public private(set) var isRefreshing = false
    private var loop: Task<Void, Never>?
    /// Bumped when the loop is cancelled: a cancelled loop that resumes late must not touch the state.
    private var generation = 0
    private let sleeper: WakeableSleep<C>
    private let snapshots = Broadcast(Snapshot(states: [:], isRefreshing: false))

    public init(clock: C, now: @escaping @Sendable () -> Date = { Date() }, fetch: @escaping Fetch) {
        self.clock = clock
        self.now = now
        self.fetch = fetch
        sleeper = WakeableSleep(clock: clock)
    }

    /// True while a loop exists (fetching, or waiting for the next due profile or for the panel).
    public var isRunning: Bool { loop != nil }

    /// The current snapshot at once, then every change.
    public func updates() -> AsyncStream<Snapshot> {
        snapshots.updates()
    }

    /// A new configuration: the helper in flight is cancelled, removed profiles are forgotten, new ones are due.
    public func apply(_ config: ClaudeConfig) {
        guard config != self.config else { return }
        self.config = config
        states = ClaudeRefreshPlan.retained(states, for: config)
        cancelLoop()
        if demand.startsWork { startLoop() }
        publish()
    }

    /// The panel's demand changed. Off cancels the helper in flight. Off screen and on screen never do: the loop
    /// (if any) is only woken, finishes the fetch it is in, then either waits for the panel or serves what is due, so
    /// that an occlusion flapping (a window moved across the panel) never kills a helper nor starts a second one.
    public func setDemand(_ demand: PanelDemand) {
        guard demand != self.demand else { return }
        self.demand = demand
        if demand.cancelsWorkInFlight {
            cancelLoop()
            publish()
        } else if loop != nil {
            sleeper.wake()
        } else if demand.startsWork {
            startLoop()
        }
    }

    private func cancelLoop() {
        generation += 1
        loop?.cancel()
        loop = nil
        sleeper.wake()
        isRefreshing = false
    }

    private func startLoop() {
        guard loop == nil, config.isEnabled else { return }
        let generation = generation
        loop = Task { await self.run(generation: generation) }
    }

    private func run(generation: Int) async {
        while generation == self.generation, !Task.isCancelled {
            guard demand.startsWork else {
                setRefreshing(false)
                await sleeper.sleep(until: nil)
                continue
            }
            guard let account = ClaudeRefreshPlan.due(config: config, states: states, now: now()).first else {
                setRefreshing(false)
                let wait = ClaudeRefreshPlan.secondsUntilNextDue(config: config, states: states, now: now())
                await sleeper.sleep(until: clock.now.advanced(by: .seconds(wait)))
                continue
            }
            setRefreshing(true)
            let result = await fetch(account)
            // Cancelled (hidden from the menu, configuration changed): the helper was stopped, its error is not news.
            guard generation == self.generation, !Task.isCancelled else { return }
            var state = states[account] ?? ClaudeAccountState()
            state.record(result, at: now())
            states[account] = state
            publish()
        }
    }

    private func setRefreshing(_ refreshing: Bool) {
        guard refreshing != isRefreshing else { return }
        isRefreshing = refreshing
        publish()
    }

    private func publish() {
        snapshots.publish(Snapshot(states: states, isRefreshing: isRefreshing))
    }
}
