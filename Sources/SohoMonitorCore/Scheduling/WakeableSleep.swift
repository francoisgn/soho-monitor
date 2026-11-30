import Synchronization

/// A loop's wait that any event can end early (ADR 0002): the pollers sleep until their next due time, or until a
/// demand, network or configuration change wakes them to look again. A wake with nobody asleep is not kept: a loop
/// re-reads its state before it sleeps, in the same actor turn as the event.
public final class WakeableSleep<C: Clock>: Sendable where C.Duration == Duration {
    private let clock: C
    private let current = Mutex<Task<Void, Never>?>(nil)

    public init(clock: C) {
        self.clock = clock
    }

    /// Returns at `deadline` (nil: only when woken), or as soon as `wake()` is called. Runs on the caller's actor up
    /// to the wait, so that the sleep is registered in the same actor turn as the loop's last look at its state: an
    /// event handled by that actor afterwards always finds it to wake.
    public func sleep(until deadline: C.Instant?, isolation: isolated (any Actor)? = #isolation) async {
        let clock = clock
        let wake = deadline ?? clock.now.advanced(by: .seconds(86_400 * 365))
        let task = Task { _ = try? await clock.sleep(until: wake, tolerance: nil) }
        current.withLock { $0 = task }
        await task.value
        // Another loop (a restart) may be asleep on its own task by now: leave it.
        current.withLock { if $0 == task { $0 = nil } }
    }

    /// Ends the sleep in progress, if any.
    public func wake() {
        current.withLock { $0 }?.cancel()
    }
}
