import Foundation
import Synchronization

/// What a card of a LAN service (NAS, controller) shows.
public enum RemoteState<Value: Sendable>: Sendable {
    /// Nothing known yet.
    case loading
    case ok(Value, at: Date)
    /// Data of `since` that missed a refresh while nothing was demanded (panel hidden): shown as old while the first
    /// attempt after the pause runs.
    case refreshing(Value, since: Date)
    /// The last attempts failed; the last good data, fetched at `since`, is still shown for a bounded time.
    case stale(Value, since: Date, reason: String)
    /// The host cannot be reached (off the LAN, no network) since the first failure of the streak.
    case unreachable(since: Date, reason: String)
    /// Another failure (TLS refusal, unexpected answer) with no data left to show.
    case failed(String)
    /// Credentials refused: polling stopped until they or the configuration change.
    case authFailed(String)
    /// No credentials saved: nothing is sent until they are.
    case needsSetup
}

extension RemoteState: Equatable where Value: Equatable {}

extension RemoteState {
    /// The data to show, current or not, with the date it was fetched when it is not current.
    public var data: (value: Value, oldSince: Date?)? {
        switch self {
        case .ok(let value, _): (value, nil)
        case .refreshing(let value, let since), .stale(let value, let since, _): (value, since)
        case .loading, .unreachable, .failed, .authFailed, .needsSetup: nil
        }
    }
}

/// The outcome of one failed fetch, as the poller needs it.
public enum RemoteFailure: Error, Sendable, Equatable {
    /// DNS failure, refused, timeout: retried with backoff.
    case unreachable(String)
    /// Anything else that may go away by itself: retried with backoff.
    case failed(String)
    /// Stops polling until `credentialsChanged()`: never lock an account out by repeating a bad login.
    case authFailed(String)
    /// Stops polling until `credentialsChanged()`.
    case needsSetup
}

/// Timing rules of a poller.
public struct RemotePollPolicy: Sendable, Equatable {
    /// Between two successful fetches; also the base of the backoff. The module's floor is applied by its config.
    public var interval: Duration
    /// The longest wait between two attempts after failures.
    public var cap: Duration
    /// How long the last good data stays visible (as stale) after it was fetched; then it is cleared.
    public var staleLimit: Duration
    /// Upper bound of the random extra wait added to a backoff delay, as a fraction of it (never past `cap`).
    public var jitter: Double

    public init(
        interval: Duration, cap: Duration = .seconds(600), staleLimit: Duration = .seconds(900), jitter: Double = 0.2
    ) {
        self.interval = interval
        self.cap = max(cap, interval)
        self.staleLimit = staleLimit
        self.jitter = jitter
    }

    /// Wait before the next attempt after `failures` consecutive failures (at least 1): the interval, then doubled
    /// at each failure, capped; plus up to `jitter` of it (`random` in 0...1), still capped. Never below the
    /// interval, so the module's polling floor holds during failures too.
    public func backoff(afterFailures failures: Int, random: Double) -> Duration {
        let doublings = min(max(failures - 1, 0), 20)
        let raw = min(cap, interval * (1 << doublings))
        let extra = raw * (jitter * min(max(random, 0), 1))
        return min(cap, raw + extra)
    }
}

/// Held by a consumer (visible card) while it needs the data.
public struct RemoteDemand: Hashable, Sendable {
    let serial: UInt64
}

/// Polls one LAN service: one request in flight at most, only while demanded and while the network path is
/// satisfied, every `interval` after a success and with exponential backoff after failures. An auth failure or
/// missing credentials stop it until `credentialsChanged()`. Shared by the Synology and UniFi modules.
public actor RemotePoller<Value: Sendable, C: Clock> where C.Duration == Duration {
    private let policy: RemotePollPolicy
    private let clock: C
    private let now: @Sendable () -> Date
    private let random: @Sendable () -> Double
    private let fetch: @Sendable () async -> Result<Value, RemoteFailure>

    private let states = Broadcast(RemoteState<Value>.loading)
    public var state: RemoteState<Value> { states.value }
    /// When the next attempt is due; nil: as soon as possible (or never, while stopped or off the network).
    private(set) var nextAttempt: C.Instant?
    private var demand: Set<UInt64> = []
    private var serial: UInt64 = 0
    private var pathSatisfied = true
    private var stopped = false
    private var failures = 0
    private var failingSince: Date?
    private var lastGood: (value: Value, at: Date)?
    private var loop: Task<Void, Never>?
    /// Bumped by `credentialsChanged()`: a fetch that started before is ignored (it used the old credentials).
    private var generation = 0
    /// When the last attempt started: a repeated path event never brings the next one closer than an interval.
    private var lastAttempt: C.Instant?
    /// When a returning path last asked for an attempt at once: a flapping one gets that once per `returnSpacing`.
    private var lastReturn: C.Instant?
    /// One interval, a minute at most: with a long one, a reachable host must not stay dimmed until the next refresh.
    private var returnSpacing: Duration { min(policy.interval, .seconds(60)) }
    private let sleeper: WakeableSleep<C>

    public init(
        policy: RemotePollPolicy, clock: C, now: @escaping @Sendable () -> Date = { Date() },
        random: @escaping @Sendable () -> Double = { Double.random(in: 0...1) },
        fetch: @escaping @Sendable () async -> Result<Value, RemoteFailure>
    ) {
        self.policy = policy
        self.clock = clock
        self.now = now
        self.random = random
        self.fetch = fetch
        sleeper = WakeableSleep(clock: clock)
    }

    /// True while the polling loop runs (something is demanded).
    public var isRunning: Bool { loop != nil }

    /// The current state at once, then every change.
    public func updates() -> AsyncStream<RemoteState<Value>> {
        states.updates()
    }

    /// Starts polling (an attempt at once if one is due) until every demand is released.
    public func acquire() -> RemoteDemand {
        serial += 1
        demand.insert(serial)
        if loop == nil {
            ageData()
            loop = Task { await self.run() }
        } else {
            sleeper.wake()
        }
        return RemoteDemand(serial: serial)
    }

    /// Ends one demand; the loop stops (after a request in flight) when none is left. Releasing twice is harmless.
    public func release(_ token: RemoteDemand) {
        guard demand.remove(token.serial) != nil, demand.isEmpty else { return }
        sleeper.wake()
    }

    /// Demanded again after a pause: data that missed a refresh is not current any more, and is cleared past
    /// `staleLimit`. Within twice the interval nothing changes; nor when no attempt is due, since only an attempt
    /// tells what follows.
    private func ageData() {
        guard let good = lastGood, nextAttempt.map({ $0 <= clock.now }) ?? true else { return }
        let age = now().timeIntervalSince(good.at)
        switch state {
        case .ok where age <= 2 * policy.interval.seconds: return
        case .ok, .refreshing, .stale: break
        default: return
        }
        if age > policy.staleLimit.seconds {
            lastGood = nil
            publish(.loading)
        } else if case .ok = state {
            publish(.refreshing(good.value, since: good.at))
        }
    }

    /// From `NWPathMonitor`. Unsatisfied: `.unreachable` at once, no request. Satisfied (a new path): one attempt at
    /// once, then the normal cadence; when the path returns again within `returnSpacing`, that attempt waits for its end.
    /// While stopped (auth failure, needs setup), the state that asks for the user's action is kept.
    public func setPathSatisfied(_ satisfied: Bool) {
        let wasSatisfied = pathSatisfied
        pathSatisfied = satisfied
        if satisfied {
            if !wasSatisfied {
                if let due = nextAttempt, let floor = lastReturn?.advanced(by: returnSpacing), floor > clock.now {
                    nextAttempt = min(due, floor)
                    publishFailure(.unreachable("the network changed, trying again shortly"))
                } else {
                    nextAttempt = nil
                    lastReturn = clock.now
                }
            } else if let due = nextAttempt, let last = lastAttempt {
                // Another satisfied path (Wi-Fi to Ethernet, VPN up): try soon, but never within an interval of
                // the last attempt, so that a flapping path cannot defeat the backoff or the polling floor. Without
                // a due time, an attempt is already on its way.
                nextAttempt = min(due, max(last.advanced(by: policy.interval), clock.now))
            }
        } else if !stopped {
            let since = failingSince ?? now()
            failingSince = since
            publish(.unreachable(since: since, reason: "no network"))
        }
        sleeper.wake()
    }

    /// The secret or the configuration changed: polling resumes at once with a clean slate.
    public func credentialsChanged() {
        generation += 1
        stopped = false
        failures = 0
        failingSince = nil
        nextAttempt = nil
        publish(.loading)
        sleeper.wake()
    }

    private func run() async {
        while !demand.isEmpty, !Task.isCancelled {
            if !pathSatisfied || stopped {
                await sleeper.sleep(until: nil)
                continue
            }
            if let due = nextAttempt, due > clock.now {
                await sleeper.sleep(until: due)
                continue
            }
            let started = generation
            lastAttempt = clock.now
            let result = await fetch()
            // Credentials changed while it ran: its answer is about the old ones (a stale auth failure would stop
            // polling right after a good password was saved).
            guard started == generation else { continue }
            record(result)
        }
        loop = nil
    }

    private func record(_ result: Result<Value, RemoteFailure>) {
        let date = now()
        switch result {
        case .success(let value):
            failures = 0
            failingSince = nil
            lastGood = (value, date)
            nextAttempt = clock.now.advanced(by: policy.interval)
            publish(.ok(value, at: date))
        case .failure(.authFailed(let reason)):
            stop(.authFailed(reason))
        case .failure(.needsSetup):
            stop(.needsSetup)
        case .failure(.unreachable(let reason)), .failure(.failed(let reason)):
            failures += 1
            nextAttempt = clock.now.advanced(by: policy.backoff(afterFailures: failures, random: random()))
            if !pathSatisfied {
                // The path went away while the request was in flight: that is the reason to show.
                let since = failingSince ?? date
                failingSince = since
                publish(.unreachable(since: since, reason: "no network"))
            } else if case .unreachable = result.failure {
                publishFailure(.unreachable(reason))
            } else {
                publishFailure(.failed(reason))
            }
        }
    }

    /// The last good data as stale while it is recent enough, else the failure alone.
    private func publishFailure(_ failure: RetriedFailure) {
        let date = now()
        let since = failingSince ?? date
        failingSince = since
        if let good = lastGood, date.timeIntervalSince(good.at) <= policy.staleLimit.seconds {
            publish(.stale(good.value, since: good.at, reason: failure.reason))
            return
        }
        lastGood = nil
        switch failure {
        case .unreachable(let reason): publish(.unreachable(since: since, reason: reason))
        case .failed(let reason): publish(.failed(reason))
        }
    }

    private enum RetriedFailure {
        case unreachable(String)
        case failed(String)

        var reason: String {
            switch self {
            case .unreachable(let reason), .failed(let reason): reason
            }
        }
    }

    private func stop(_ state: RemoteState<Value>) {
        stopped = true
        failures = 0
        nextAttempt = nil
        publish(state)
    }

    private func publish(_ new: RemoteState<Value>) {
        states.publish(new)
    }
}

extension Result {
    fileprivate var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}

extension Duration {
    /// In seconds, with the fraction.
    var seconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}
