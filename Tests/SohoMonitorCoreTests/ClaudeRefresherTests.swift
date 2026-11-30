import Foundation
import Synchronization
import Testing

@testable import SohoMonitorCore

@Suite struct PanelDemandTests {
    @Test func theToggleAndTheWindowGiveOneSignal() {
        #expect(PanelDemand(shown: false, visible: false) == .off)
        // The toggle wins: a window still ordered in while the toggle goes off is off.
        #expect(PanelDemand(shown: false, visible: true) == .off)
        #expect(PanelDemand(shown: true, visible: false) == .offScreen)
        #expect(PanelDemand(shown: true, visible: true) == .onScreen)
    }

    @Test func onlyOnScreenStartsWorkAndOnlyOffCancelsIt() {
        #expect([PanelDemand.off, .offScreen, .onScreen].map(\.startsWork) == [false, false, true])
        #expect([PanelDemand.off, .offScreen, .onScreen].map(\.cancelsWorkInFlight) == [true, false, false])
    }
}

/// Drives a `ClaudeRefresher` with a manual clock (`SamplingEngineTests.swift`) and a fetch that answers only when
/// the test says so, as a helper process would after a while.
@Suite(.timeLimit(.minutes(1))) struct ClaudeRefresherTests {
    typealias Outcome = Result<ClaudeUsage, ClaudeUsageProblem>

    /// Records every call; holds each one until `answer` (or answers at once in `immediate` mode). A cancelled call
    /// returns at once, as `ProcessRunner` stops its process, and is counted.
    final class GatedFetch: Sendable {
        private struct Pending {
            var id: Int
            var continuation: CheckedContinuation<Outcome, Never>
        }

        private struct State {
            var immediate: Outcome?
            var calls: [ClaudeAccount] = []
            var cancelled = 0
            var nextID = 0
            var pending: [Pending] = []
        }

        private let state: Mutex<State>
        /// False: a cancelled call keeps waiting for `answer`, as a helper that does not stop at once would.
        private let honoursCancellation: Bool

        init(immediate: Outcome? = nil, honoursCancellation: Bool = true) {
            state = Mutex(State(immediate: immediate))
            self.honoursCancellation = honoursCancellation
        }

        var calls: [ClaudeAccount] { state.withLock { $0.calls } }
        var cancelled: Int { state.withLock { $0.cancelled } }
        var inFlight: Int { state.withLock { $0.pending.count } }

        func callAsFunction(_ account: ClaudeAccount) async -> Outcome {
            let id = state.withLock { state in
                state.nextID += 1
                return state.nextID
            }
            return await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
                    let now = state.withLock { state -> Outcome? in
                        state.calls.append(account)
                        if let immediate = state.immediate { return immediate }
                        state.pending.append(Pending(id: id, continuation: continuation))
                        return nil
                    }
                    if let now { continuation.resume(returning: now) }
                }
            } onCancel: { [honoursCancellation] in
                guard honoursCancellation else { return }
                let pending = state.withLock { state -> Pending? in
                    guard let index = state.pending.firstIndex(where: { $0.id == id }) else { return nil }
                    state.cancelled += 1
                    return state.pending.remove(at: index)
                }
                pending?.continuation.resume(returning: .failure(.helperFailed("cancelled")))
            }
        }

        /// Answers the oldest call in flight.
        func answer(_ outcome: Outcome) {
            let pending = state.withLock { state in state.pending.isEmpty ? nil : state.pending.removeFirst() }
            pending?.continuation.resume(returning: outcome)
        }
    }

    let clock = ManualClock()
    private let work = ClaudeAccount(label: "Work", configDir: "/Users/me/.claude-work")
    private let personal = ClaudeAccount(label: "Personal", configDir: "/Users/me/.claude-personal")
    /// Five minutes.
    private var config: ClaudeConfig { ClaudeConfig(refreshMinutes: 5, accounts: [work, personal]) }

    private func refresher(_ fetch: GatedFetch) -> ClaudeRefresher<ManualClock> {
        let clock = clock
        return ClaudeRefresher(
            clock: clock, now: { Date(timeIntervalSince1970: clock.now.offset.seconds) },
            fetch: { await fetch($0) })
    }

    /// Waits in real time, at most 5 s, for `condition`: a regression then fails with its name instead of hanging the
    /// whole run (a test's time limit does not end a continuation that is never resumed).
    private func eventually(
        _ what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async -> Bool
    ) async {
        for _ in 0..<500 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("never happened: \(what)", sourceLocation: sourceLocation)
    }

    /// The refresher waits again (its fetches are done).
    private func settled(sourceLocation: SourceLocation = #_sourceLocation) async {
        await eventually("the refresher sleeps", sourceLocation: sourceLocation) { clock.sleeperCount > 0 }
    }

    /// `count` fetches have started.
    private func started(
        _ fetch: GatedFetch, _ count: Int, sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await eventually("\(count) fetches started", sourceLocation: sourceLocation) { fetch.calls.count >= count }
    }

    private var usage: ClaudeUsage {
        get throws {
            try ClaudeUsageParser.parse(ClaudeFixtures.output(ClaudeFixtures.max), fetchedAt: ClaudeFixtures.fetchedAt)
                .get()
        }
    }

    @Test func offScreenNothingStartsHoweverLong() async {
        let fetch = GatedFetch(immediate: .failure(.timedOut(seconds: 30)))
        let refresher = refresher(fetch)
        await refresher.apply(config)
        await refresher.setDemand(.offScreen)
        for _ in 1...15 { clock.advance(by: .seconds(60)) }
        await refresher.setDemand(.off)
        await refresher.setDemand(.offScreen)
        clock.advance(by: .seconds(3600))
        // No loop at all, so nothing can start later either.
        #expect(await refresher.isRunning == false)
        #expect(fetch.calls.isEmpty)
    }

    @Test func goingOffScreenStopsTheCadence() async {
        let fetch = GatedFetch(immediate: .failure(.timedOut(seconds: 30)))
        let refresher = refresher(fetch)
        await refresher.apply(config)
        await refresher.setDemand(.onScreen)
        await settled()
        #expect(fetch.calls == [work, personal])
        await refresher.setDemand(.offScreen)
        await settled()
        // Locked for 15 minutes: three intervals pass, nothing starts.
        for _ in 1...15 { clock.advance(by: .seconds(60)) }
        await settled()
        #expect(fetch.calls == [work, personal])
    }

    @Test func aHelperInFlightWhenThePanelGoesOffScreenFinishesAndIsKept() async throws {
        let fetch = GatedFetch()
        let refresher = refresher(fetch)
        await refresher.apply(ClaudeConfig(refreshMinutes: 5, accounts: [work]))
        await refresher.setDemand(.onScreen)
        await started(fetch, 1)
        await refresher.setDemand(.offScreen)
        clock.advance(by: .seconds(20))
        fetch.answer(.success(try usage))
        await settled()
        #expect(fetch.cancelled == 0)
        #expect(await refresher.states[work]?.usage == (try usage))
        #expect(await refresher.states[work]?.lastAttempt == Date(timeIntervalSince1970: 20))
        // Back on screen before `refresh_minutes`: no second helper for that profile.
        await refresher.setDemand(.onScreen)
        await settled()
        clock.advance(by: .seconds(250))
        await settled()
        #expect(fetch.calls == [work])
        clock.advance(by: .seconds(50))
        await started(fetch, 2)
        #expect(fetch.calls == [work, work])
        await refresher.setDemand(.off)
    }

    @Test func aFailureInFlightIsRecordedAndTheNextTryWaitsForTheScreenAndTheInterval() async {
        let fetch = GatedFetch()
        let refresher = refresher(fetch)
        await refresher.apply(ClaudeConfig(refreshMinutes: 5, accounts: [work]))
        await refresher.setDemand(.onScreen)
        await started(fetch, 1)
        await refresher.setDemand(.offScreen)
        clock.advance(by: .seconds(30))
        fetch.answer(.failure(.timedOut(seconds: 30)))
        await settled()
        #expect(await refresher.states[work]?.problem == .timedOut(seconds: 30))
        clock.advance(by: .seconds(600))
        await settled()
        #expect(fetch.calls == [work])
        await refresher.setDemand(.onScreen)
        await started(fetch, 2)
        await refresher.setDemand(.off)
    }

    @Test func offScreenBetweenTwoProfilesLeavesTheSecondForLater() async {
        let fetch = GatedFetch()
        let refresher = refresher(fetch)
        await refresher.apply(config)
        await refresher.setDemand(.onScreen)
        await started(fetch, 1)
        await refresher.setDemand(.offScreen)
        fetch.answer(.failure(.timedOut(seconds: 30)))
        await settled()
        #expect(fetch.calls == [work])
        await refresher.setDemand(.onScreen)
        await started(fetch, 2)
        #expect(fetch.calls == [work, personal])
        await refresher.setDemand(.off)
    }

    @Test func twentyFlapsInAMinuteFetchEachProfileOnce() async {
        let fetch = GatedFetch()
        let refresher = refresher(fetch)
        await refresher.apply(config)
        await refresher.setDemand(.onScreen)
        await started(fetch, 1)
        for _ in 1...20 {
            await refresher.setDemand(.offScreen)
            clock.advance(by: .seconds(1))
            await refresher.setDemand(.onScreen)
            clock.advance(by: .seconds(1))
        }
        #expect(fetch.cancelled == 0)
        #expect(fetch.inFlight == 1)
        fetch.answer(.failure(.timedOut(seconds: 30)))
        await started(fetch, 2)
        for _ in 1...10 {
            await refresher.setDemand(.offScreen)
            await refresher.setDemand(.onScreen)
        }
        fetch.answer(.failure(.timedOut(seconds: 30)))
        await settled()
        for _ in 1...10 {
            await refresher.setDemand(.offScreen)
            await refresher.setDemand(.onScreen)
            await settled()
        }
        #expect(fetch.calls == [work, personal])
        #expect(fetch.cancelled == 0)
        await refresher.setDemand(.off)
    }

    @Test func backOnScreenAfterThirtyMinutesRefreshesEveryDueProfileAtOnce() async {
        let fetch = GatedFetch(immediate: .failure(.timedOut(seconds: 30)))
        let refresher = refresher(fetch)
        await refresher.apply(config)
        await refresher.setDemand(.onScreen)
        await settled()
        await refresher.setDemand(.offScreen)
        await settled()
        clock.advance(by: .seconds(1800))
        await settled()
        #expect(fetch.calls == [work, personal])
        await refresher.setDemand(.onScreen)
        await started(fetch, 4)
        #expect(fetch.calls == [work, personal, work, personal])
        await refresher.setDemand(.off)
    }

    @Test func turningTheToggleOffCancelsTheHelperInFlight() async {
        let fetch = GatedFetch()
        let refresher = refresher(fetch)
        await refresher.apply(config)
        await refresher.setDemand(.onScreen)
        await started(fetch, 1)
        await refresher.setDemand(.off)
        #expect(fetch.cancelled == 1)
        // Its (cancelled) answer is not news: nothing recorded, and it is due again once shown.
        #expect(await refresher.states[work]?.lastAttempt == nil)
        #expect(await refresher.isRefreshing == false)
        await refresher.setDemand(.offScreen)
        await refresher.setDemand(.onScreen)
        await started(fetch, 2)
        #expect(fetch.calls == [work, work])
        await refresher.setDemand(.off)
    }

    @Test func aConfigurationChangeCancelsTheHelperInFlight() async {
        let fetch = GatedFetch()
        let refresher = refresher(fetch)
        await refresher.apply(config)
        await refresher.setDemand(.onScreen)
        await started(fetch, 1)
        await refresher.apply(ClaudeConfig(refreshMinutes: 10, accounts: [personal]))
        #expect(fetch.cancelled == 1)
        await started(fetch, 2)
        #expect(fetch.calls == [work, personal])
        #expect(await refresher.states[work] == nil)
        await refresher.setDemand(.off)
    }

    @Test func aLateResultAfterAConfigurationChangeIsDropped() async throws {
        let fetch = GatedFetch(honoursCancellation: false)
        let refresher = refresher(fetch)
        await refresher.apply(ClaudeConfig(refreshMinutes: 5, accounts: [work]))
        await refresher.setDemand(.onScreen)
        await started(fetch, 1)
        // Same profile, another interval: the old loop's helper is still running when the new loop starts its own.
        await refresher.apply(ClaudeConfig(refreshMinutes: 10, accounts: [work]))
        await started(fetch, 2)
        fetch.answer(.success(try usage))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await refresher.states[work]?.lastAttempt == nil)
        #expect(await refresher.isRefreshing)
        fetch.answer(.failure(.notLoggedIn))
        await settled()
        #expect(await refresher.states[work]?.problem == .notLoggedIn)
        #expect(await refresher.states[work]?.usage == nil)
        await refresher.setDemand(.off)
    }

    @Test func aDisabledConfigurationFetchesNothing() async {
        let fetch = GatedFetch(immediate: .failure(.timedOut(seconds: 30)))
        let refresher = refresher(fetch)
        await refresher.apply(.disabled)
        await refresher.setDemand(.onScreen)
        clock.advance(by: .seconds(3600))
        #expect(fetch.calls.isEmpty)
        #expect(await refresher.isRunning == false)
    }

    @Test func updatesCarryTheStatesAndTheRefreshingFlag() async {
        typealias Snapshot = ClaudeRefresher<ManualClock>.Snapshot
        let fetch = GatedFetch()
        let refresher = refresher(fetch)
        await refresher.apply(ClaudeConfig(refreshMinutes: 5, accounts: [work]))
        let updates = await refresher.updates()
        let seen = Mutex<[Snapshot]>([])
        let reader = Task {
            for await snapshot in updates { seen.withLock { $0.append(snapshot) } }
        }
        await eventually("the current snapshot") {
            seen.withLock { $0.first } == Snapshot(states: [:], isRefreshing: false)
        }
        await refresher.setDemand(.onScreen)
        await started(fetch, 1)
        await eventually("refreshing") { seen.withLock { $0.last?.isRefreshing } == true }
        fetch.answer(.failure(.notLoggedIn))
        await eventually("the problem, refresh over") {
            seen.withLock { $0.last }.map { !$0.isRefreshing && $0.states[work]?.problem == .notLoggedIn } == true
        }
        await refresher.setDemand(.off)
        reader.cancel()
    }
}
