import Foundation
import Synchronization
import Testing

@testable import SohoMonitorCore

/// The model side shared by the NAS and UniFi cards. The poller's timing has its own tests (`RemotePollerTests`).
@MainActor @Suite(.timeLimit(.minutes(1))) struct RemoteFeedTests {
    private final class Log: Sendable {
        private let calls = Mutex(0)
        private let closings = Mutex(0)
        var fetches: Int { calls.withLock { $0 } }
        var closed: Int { closings.withLock { $0 } }
        func fetch() -> Int {
            calls.withLock {
                $0 += 1
                return $0
            }
        }
        func close() { closings.withLock { $0 += 1 } }
    }

    private let feed = RemoteFeed<Int>(monitorLabel: nil)
    private let log = Log()

    private final class Received {
        var states: [RemoteState<Int>] = []
        var failures: [TLSFailure?] = []
    }

    private let received = Received()

    private func start(result: RemoteFailure? = nil, tlsFailure: TLSFailure? = nil) {
        let log = log
        let received = received
        feed.start(
            intervalSeconds: 3600,
            fetch: {
                let call = log.fetch()
                return result.map { .failure($0) } ?? .success(call)
            },
            tlsFailure: { tlsFailure },
            receive: { state, failure in
                received.states.append(state)
                received.failures.append(failure)
            })
    }

    private func eventually(
        _ what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
    ) async {
        for _ in 0..<500 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("never happened: \(what)", sourceLocation: sourceLocation)
    }

    private var lastValue: Int? { received.states.last?.data?.value }

    @Test func nothingIsAskedWhileThePanelIsHidden() async {
        start()
        await eventually("the first state") { received.states == [.loading] }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(log.fetches == 0)
        feed.setDemand(.onScreen)
        await eventually("the data") { lastValue == 1 }
        #expect(log.fetches == 1)
    }

    @Test func aDemandMadeBeforeTheStartHolds() async {
        feed.setDemand(.onScreen)
        start()
        await eventually("the data") { lastValue == 1 }
    }

    @Test func aReplacedPollerIsNotHeardAndItsClosingRuns() async {
        feed.setDemand(.onScreen)
        start()
        await eventually("the data") { lastValue == 1 }
        let log = log
        feed.stop(closing: { log.close() })
        await eventually("the closing") { log.closed == 1 }
        let heard = received.states.count
        feed.setDemand(.off)
        feed.setDemand(.onScreen)
        feed.pathChanged(satisfied: false)
        feed.pathChanged(satisfied: true)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(received.states.count == heard)
        #expect(log.fetches == 1)
    }

    @Test func withoutANetworkPathNothingIsSentUntilItReturns() async {
        feed.pathChanged(satisfied: false)
        start()
        await eventually("no network") {
            if case .unreachable(_, "no network") = received.states.last { return true }
            return false
        }
        feed.setDemand(.onScreen)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(log.fetches == 0)
        feed.pathChanged(satisfied: true)
        await eventually("the data") { lastValue == 1 }
    }

    /// Repeated "satisfied" updates (Wi-Fi to Ethernet, VPN) ask for nothing within the interval.
    @Test func repeatedPathUpdatesSendNothingMore() async {
        feed.setDemand(.onScreen)
        start()
        await eventually("the data") { lastValue == 1 }
        for _ in 1...20 { feed.pathChanged(satisfied: true) }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(log.fetches == 1)
    }

    /// Off the LAN on another Wi-Fi, then home without a cut in between: the backoff gives way to the interval.
    @Test func anotherSatisfiedPathShortensTheBackoff() async throws {
        feed.setDemand(.onScreen)
        start(result: .unreachable("timed out"))
        await eventually("the failure") {
            if case .unreachable = received.states.last { return true }
            return false
        }
        let poller = try #require(feed.poller)
        let backoff = try #require(await poller.nextAttempt)
        feed.pathChanged(satisfied: true)
        for _ in 0..<500 where await poller.nextAttempt == backoff {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try #require(await poller.nextAttempt) < backoff)
        #expect(log.fetches == 1)
    }

    /// Stopped while the refusal behind a state is being read: that state is dropped too.
    @Test func aStateOnItsWayWhenTheFeedStopsIsDropped() async {
        let received = received
        let feed = feed
        feed.setDemand(.onScreen)
        let asked = Mutex(false)
        feed.start(
            intervalSeconds: 3600, fetch: { .failure(.failed("HTTP 502")) },
            tlsFailure: {
                await feed.stop()
                asked.withLock { $0 = true }
                return nil
            },
            receive: { state, _ in received.states.append(state) })
        await eventually("the refusal is read") { asked.withLock { $0 } }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!received.states.contains(.failed("HTTP 502")))
    }

    @Test func theCertificateRefusalComesWithTheFailure() async {
        let refusal = TLSFailure.certificateMismatch(presented: CertificateFingerprint(sha256Of: Data("new".utf8)))
        feed.setDemand(.onScreen)
        start(result: .failed("refused"), tlsFailure: refusal)
        await eventually("the failure") { received.states.last == .failed("refused") }
        #expect(received.failures.last == refusal)
    }

    @Test func newCredentialsResumeAStoppedPoller() async {
        feed.setDemand(.onScreen)
        start(result: .needsSetup)
        await eventually("stopped") { received.states.last == .needsSetup }
        feed.credentialsChanged()
        await eventually("asked again") { log.fetches == 2 }
    }
}
