import Foundation
import Synchronization
import Testing

@testable import SohoMonitorCore

/// Waits in real time, at most 5 s, for `condition`: a regression then fails with its name instead of hanging.
private func eventually(
    _ what: Comment, isolation: isolated (any Actor)? = #isolation, sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () async -> Bool
) async {
    for _ in 0..<500 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("never happened: \(what)", sourceLocation: sourceLocation)
}

@Suite(.timeLimit(.minutes(1))) struct BroadcastTests {
    @Test func aReaderGetsTheCurrentValueAtOnceThenEveryChange() async {
        let broadcast = Broadcast(0)
        broadcast.publish(1)
        var iterator = broadcast.updates().makeAsyncIterator()
        #expect(await iterator.next() == 1)
        broadcast.publish(2)
        #expect(await iterator.next() == 2)
        #expect(broadcast.value == 2)
    }

    @Test func aSlowReaderGetsOnlyTheNewestValue() async {
        let broadcast = Broadcast(0)
        var iterator = broadcast.updates().makeAsyncIterator()
        for value in 1...5 { broadcast.publish(value) }
        #expect(await iterator.next() == 5)
    }

    @Test func everyReaderGetsEveryChange() async {
        let broadcast = Broadcast("a")
        var first = broadcast.updates().makeAsyncIterator()
        var second = broadcast.updates().makeAsyncIterator()
        broadcast.publish("b")
        #expect(await first.next() == "b")
        #expect(await second.next() == "b")
    }

    @Test func aReaderThatStopsIsRemoved() async {
        let broadcast = Broadcast(0)
        let stream = broadcast.updates()
        let reader = Task {
            for await _ in stream {}
        }
        #expect(broadcast.readerCount == 1)
        reader.cancel()
        await eventually("the reader is removed") { broadcast.readerCount == 0 }
        // Publishing after that reaches nobody and does not trap.
        broadcast.publish(1)
        #expect(broadcast.value == 1)
    }
}

@Suite(.timeLimit(.minutes(1))) struct WakeableSleepTests {
    let clock = ManualClock()

    @Test func itSleepsUntilTheDeadline() async {
        let sleep = WakeableSleep(clock: clock)
        let clock = clock
        let done = Mutex(false)
        let sleeper = Task {
            await sleep.sleep(until: clock.now.advanced(by: .seconds(60)))
            done.withLock { $0 = true }
        }
        await eventually("asleep") { clock.sleeperCount == 1 }
        clock.advance(by: .seconds(59))
        try? await Task.sleep(for: .milliseconds(20))
        #expect(done.withLock { $0 } == false)
        clock.advance(by: .seconds(1))
        await sleeper.value
        #expect(done.withLock { $0 })
    }

    @Test func wakeEndsTheSleepEarly() async {
        let sleep = WakeableSleep(clock: clock)
        let clock = clock
        let sleeper = Task { await sleep.sleep(until: clock.now.advanced(by: .seconds(600))) }
        await eventually("asleep") { clock.sleeperCount == 1 }
        sleep.wake()
        await sleeper.value
        #expect(clock.now.offset == .zero)
        #expect(clock.sleeperCount == 0)
    }

    @Test func withoutADeadlineOnlyWakeEndsIt() async {
        let sleep = WakeableSleep(clock: clock)
        let clock = clock
        let sleeper = Task { await sleep.sleep(until: nil) }
        await eventually("asleep") { clock.sleeperCount == 1 }
        clock.advance(by: .seconds(86_400))
        try? await Task.sleep(for: .milliseconds(20))
        #expect(clock.sleeperCount == 1)
        sleep.wake()
        await sleeper.value
    }

    /// A loop on an actor whose event (queued on the same actor) arrives right after its last look at its state.
    actor Loop {
        let sleep: WakeableSleep<ManualClock>
        init(clock: ManualClock) { sleep = WakeableSleep(clock: clock) }

        func wakeUp() { sleep.wake() }

        func pauseWithAnEventQueued() async {
            Task { await self.wakeUp() }
            await sleep.sleep(until: nil)
        }
    }

    @Test func anEventQueuedOnTheLoopsActorAlwaysFindsTheSleepToWake() async {
        let loop = Loop(clock: clock)
        for _ in 1...200 {
            let pause = Task { await loop.pauseWithAnEventQueued() }
            let woken = await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    await pause.value
                    return true
                }
                group.addTask {
                    // Lost: wake it from here so that the group (which waits for every child) ends with a failure.
                    guard (try? await Task.sleep(for: .seconds(1))) != nil else { return true }
                    await loop.wakeUp()
                    return false
                }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            guard woken else {
                Issue.record("a wake queued on the loop's actor was lost")
                return
            }
        }
    }

    @Test func aWakeWithNobodyAsleepIsNotKept() async {
        let sleep = WakeableSleep(clock: clock)
        sleep.wake()
        let clock = clock
        let sleeper = Task { await sleep.sleep(until: clock.now.advanced(by: .seconds(5))) }
        await eventually("asleep, the earlier wake forgotten") { clock.sleeperCount == 1 }
        clock.advance(by: .seconds(5))
        await sleeper.value
    }
}

/// Drives a `DemandGate` with acquire and release calls that answer only when the test says so, as actor calls that
/// take a while would.
@MainActor @Suite(.timeLimit(.minutes(1))) struct DemandGateTests {
    /// Records each call; each one waits until `proceed()`.
    final class Ledger: Sendable {
        enum Event: Equatable {
            case acquire(Int)
            case release(Int)
        }

        private struct State {
            var events: [Event] = []
            var running = 0
            var maxRunning = 0
            var nextToken = 0
            var pending: [CheckedContinuation<Void, Never>] = []
            var gated: Bool
        }

        private let state: Mutex<State>

        init(gated: Bool) {
            state = Mutex(State(gated: gated))
        }

        var events: [Event] { state.withLock { $0.events } }
        var maxRunning: Int { state.withLock { $0.maxRunning } }
        var waiting: Int { state.withLock { $0.pending.count } }

        func acquire() async -> Int {
            await call { state in
                state.nextToken += 1
                state.events.append(.acquire(state.nextToken))
                return state.nextToken
            }
        }

        func release(_ token: Int) async {
            await call { state in state.events.append(.release(token)) }
        }

        /// Lets the oldest waiting call finish.
        func proceed() {
            let next = state.withLock { state in state.pending.isEmpty ? nil : state.pending.removeFirst() }
            next?.resume()
        }

        private func call<T: Sendable>(_ record: @Sendable (inout State) -> T) async -> T {
            let (value, gated) = state.withLock { state in
                state.running += 1
                state.maxRunning = max(state.maxRunning, state.running)
                return (record(&state), state.gated)
            }
            if gated {
                await withCheckedContinuation { continuation in
                    state.withLock { $0.pending.append(continuation) }
                }
            }
            state.withLock { $0.running -= 1 }
            return value
        }
    }

    private func gate(_ ledger: Ledger) -> DemandGate<Int> {
        DemandGate(acquire: { await ledger.acquire() }, release: { await ledger.release($0) })
    }

    @Test func wantedAcquiresOnceAndUnwantedReleasesIt() async {
        let ledger = Ledger(gated: false)
        let gate = gate(ledger)
        gate.set(true)
        gate.set(true)
        await gate.settled()
        #expect(gate.isHeld)
        #expect(ledger.events == [.acquire(1)])
        gate.set(false)
        gate.set(false)
        await gate.settled()
        #expect(!gate.isHeld)
        #expect(ledger.events == [.acquire(1), .release(1)])
    }

    @Test func unwantedWhileAcquiringReleasesWhatWasAcquired() async {
        let ledger = Ledger(gated: true)
        let gate = gate(ledger)
        gate.set(true)
        await eventually("acquiring") { ledger.waiting == 1 }
        gate.set(false)
        ledger.proceed()
        await eventually("releasing") { ledger.waiting == 1 }
        ledger.proceed()
        await gate.settled()
        #expect(!gate.isHeld)
        #expect(ledger.events == [.acquire(1), .release(1)])
        #expect(ledger.maxRunning == 1)
    }

    @Test func wantedWhileReleasingAcquiresAgainAfterwards() async {
        let ledger = Ledger(gated: true)
        let gate = gate(ledger)
        gate.set(true)
        await eventually("acquiring") { ledger.waiting == 1 }
        ledger.proceed()
        await eventually("held") { gate.isHeld }
        gate.set(false)
        await eventually("releasing") { ledger.waiting == 1 }
        gate.set(true)
        ledger.proceed()
        await eventually("acquiring again") { ledger.waiting == 1 }
        ledger.proceed()
        await gate.settled()
        #expect(gate.isHeld)
        #expect(ledger.events == [.acquire(1), .release(1), .acquire(2)])
        #expect(ledger.maxRunning == 1)
    }

    @Test func manyTogglesDuringACallEndOnTheLastWishWithoutOverlap() async {
        for last in [true, false] {
            let ledger = Ledger(gated: true)
            let gate = gate(ledger)
            gate.set(true)
            await eventually("acquiring") { ledger.waiting == 1 }
            for _ in 1...20 {
                gate.set(false)
                gate.set(true)
            }
            gate.set(last)
            ledger.proceed()
            if !last {
                await eventually("releasing") { ledger.waiting == 1 }
                ledger.proceed()
            }
            await gate.settled()
            #expect(gate.isHeld == last)
            #expect(ledger.events == (last ? [.acquire(1)] : [.acquire(1), .release(1)]))
            #expect(ledger.maxRunning == 1)
        }
    }

    @Test func settledReturnsAtOnceWhenNothingIsPending() async {
        let gate = gate(Ledger(gated: false))
        await gate.settled()
        #expect(!gate.isHeld)
    }
}
