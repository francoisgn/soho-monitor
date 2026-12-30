# ADR 0002: demand and polling primitives of the modules

- Status: accepted (2026-11-30, [#113](https://github.com/francoisgn/soho-monitor/issues/113), audit
  [#103](https://github.com/francoisgn/soho-monitor/issues/103) duplicate D7)
- Scope: the modules that work on a schedule for the desktop panel: live sampling (CPU, memory), the NAS, Claude, and
  UniFi once it is built. Disk scans are out of scope (their own scheduler,
  [#109](https://github.com/francoisgn/soho-monitor/issues/109)).

## Context

After the on-screen lot ([#106](https://github.com/francoisgn/soho-monitor/issues/106)) the three modules take one
signal, `PanelDemand` (`off`, `offScreen`, `onScreen`), and each runs its work in a Core actor:

| | Loop (Core) | Demand on the loop | Model side (app) |
|---|---|---|---|
| System | `SamplingEngine` | tokens per metric | tokens for two metrics, reconciled one engine call at a time |
| NAS | `RemotePoller` | tokens | one token on the current poller, released on a rebuild before the old session is closed |
| Claude | `ClaudeRefresher` | `setDemand(PanelDemand)` | calls kept in order |

The same pieces were written three times: an observer registry (current value at once, newest value buffered,
removal on termination) in `MetricChannel`, `RemotePoller` and `ClaudeRefresher`; a sleep that a demand change
ends early in `RemotePoller` and `ClaudeRefresher`; and a main-actor loop that brings held tokens in line with a
wanted flag in `SystemModel.reconcile` and `SynologyModel.updateDemand`. The models also named the same thing
differently (`setDemand(Bool)` for the system cards, `setDemand(PanelDemand)` for the others).

## Decision

1. **`Broadcast<Value>`** (Core, `Scheduling/Broadcast.swift`): the one observer registry. It holds the current
   value; `updates()` yields it at once, then every change, buffering only the newest for a slow reader; a reader
   that stops is removed at once (a lock, no hop through an actor). `MetricChannel`, `RemotePoller` and
   `ClaudeRefresher` publish through it.
2. **`WakeableSleep<C>`** (Core, `Scheduling/WakeableSleep.swift`): sleep until a deadline (or until woken), and
   `wake()` from any event. `RemotePoller` and `ClaudeRefresher` pause with it. `SamplingEngine` keeps its plain
   sleep: it restarts its loop rather than waking it.
3. **`DemandGate<Token>`** (Core, `Scheduling/DemandGate.swift`, main actor): holds one token while demand is
   wanted, one acquire or release at a time, whatever the order and speed of the toggles; `settled()` waits until
   the token held matches the last wish. `SystemModel` (one token: CPU and memory are one metric since #107) and `SynologyModel` (one token per
   poller; a rebuild drops the old poller's gate, and the old DSM session is closed once that gate has released)
   use it.
4. **One verb**: every module model takes `setDemand(_: PanelDemand)` and decides what the three cases mean for it.
5. **Two loops stay two**: `SamplingEngine` (1 Hz, many metrics, rate resets after a gap, no failure state) and
   `RemotePoller` (minute-scale, one request in flight, backoff, stale data, auth stop, network path) do different
   jobs. They share the primitives above, not a loop.
6. **Claude keeps its own loop, `ClaudeRefresher`**, in Core and tested with a fake clock
   (`ClaudeRefresherTests`), built on the same primitives. `ClaudeRefreshPlan` keeps the decisions (which profile is
   due, how long to wait, which states to keep).

## Rejected

- **Claude refreshes on `RemotePoller`** (one poller per profile, or one poller whose fetch walks the due profiles).
  The behaviours pinned by the on-screen lot do not fit:
  - `off` (hidden from the menu) and a new configuration **cancel** the helper in flight
    (`turningTheToggleOffCancelsTheHelperInFlight`, `aConfigurationChangeCancelsTheHelperInFlight`), while
    `RemotePoller.release` lets a cycle finish so that a DSM session is never cut mid-request
    (`aCycleInFlightWhenThePanelGoesOffScreenFinishesAndIsKept`). Supporting both means a cancel mode in the poller
    that the NAS must never use.
  - Going off screen **between two profiles** leaves the second one for later
    (`offScreenBetweenTwoProfilesLeavesTheSecondForLater`): one poller whose fetch walks the due profiles would
    fetch the second one off screen.
  - One poller per profile would run the helpers **in parallel** (each poller has its own "one request in flight"),
    against "one profile at a time" (`twentyFlapsInAMinuteFetchEachProfileOnce`), or need a cross-poller lock.
  - Claude has **no backoff, stale or auth state**: a failure is shown in the profile's row and retried at the next
    `refresh_minutes`, and the state is per profile (`ClaudeAccountState`), not one `RemoteState`.
  What `RemotePoller` would have brought (demand, due time, restart safety, one fetch at a time, observers, a
  wakeable sleep) is already in Core for Claude, and the parts that were duplicated are now shared (1, 2).
- **A `DemandDriven` protocol on the loops** (`acquire()` / `release(_:)`). `ClaudeRefresher` takes the three-valued
  `PanelDemand` (it cancels on `off`, the token loops cannot), and a protocol with one conformer per shape abstracts
  nothing. The shared part is on the model side (`DemandGate`), where the duplicated serialisation was.
- **One loop for sampling and polling** (for symmetry): see 5.

## Consequences

- A new scheduled module (UniFi) uses `RemotePoller` + `DemandGate` + `setDemand(PanelDemand)`, with no new
  registry, sleep or reconcile loop.
- Since the UniFi card (#34), the model side of a `RemotePoller` (its gate, the path monitor, the updates, dropping a
  replaced poller) is one type too: `RemoteFeed` (Core, `Network/RemoteFeed.swift`), used by `SynologyModel` and
  `UniFiModel`.
- Each primitive is tested once in Core (`BroadcastTests`, `WakeableSleepTests`, `DemandGateTests`); no assertion
  of the module tests (`SamplingEngineTests`, `RemotePollerTests`, `ClaudeRefresherTests`, `NASFetcherTests`)
  changed (`ClaudeRefresherTests` gains one test: a late result after a configuration change is dropped).
- `ClaudeUsageModel` keeps a plain chain of actor calls rather than a `DemandGate`: it holds no token, and its
  demand and configuration changes only need to reach `ClaudeRefresher` in order (the actor makes each call
  idempotent).
- The NAS rebuild no longer orders "close the old session" before "acquire the new poller": the two sessions are
  separate (`DSMClient` instances with their own session id), and the old one is still closed only after its
  demand is released.
