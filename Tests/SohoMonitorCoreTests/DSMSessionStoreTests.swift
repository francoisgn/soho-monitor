import Foundation
import Synchronization
import Testing

@testable import SohoMonitorCore

/// Holds every request of one method until `open()`: a login or a logout that the NAS does not answer yet.
private final class HeldTransport: HTTPTransport {
    let stub: StubTransport
    private let method: String
    private let gate = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))
    var trustState: TLSTrustState? { stub.trustState }

    init(_ method: String, _ stub: StubTransport) {
        self.method = method
        self.stub = stub
    }

    var holding: Bool { gate.withLock { !$0.waiters.isEmpty } }

    func open() {
        let waiters = gate.withLock { state in
            state.open = true
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters { waiter.resume() }
    }

    func send(_ request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
        if request["method"] == method {
            await withCheckedContinuation { continuation in
                let resumeNow = gate.withLock { state in
                    if state.open { return true }
                    state.waiters.append(continuation)
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        }
        return try await stub.send(request)
    }
}

/// Waits for a condition reached by another task; fails the test after 5 s.
private func wait(_ what: Comment, until condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while !condition() {
        try #require(ContinuousClock.now < deadline, what)
        await Task.yield()
    }
}

private func nas(sid: String = "SID-1") -> StubTransport {
    let transport = StubTransport()
    transport.on("SYNO.API.Info query", json: DSMFixtures.info)
    transport.on("SYNO.API.Auth login", json: DSMFixtures.login(sid: sid))
    transport.on("SYNO.API.Auth logout", json: DSMFixtures.ok)
    transport.on("SYNO.Core.System info", json: DSMFixtures.system)
    return transport
}

private let config = SynologyConfig(host: "nas.example.test", user: "<user>")

private func client(_ transport: any HTTPTransport, store: DSMSessionStore, url: URL = config.baseURL) -> DSMClient {
    DSMClient(baseURL: url, account: "<user>", password: { .success("pw") }, transport: transport, store: store)
}

private func info(_ client: DSMClient) async throws {
    _ = try await client.call("SYNO.Core.System", version: 1, method: "info")
}

/// #68.
@Suite(.timeLimit(.minutes(1))) struct DSMTestConnectionTests {
    @Test func theResultIsDeliveredBeforeTheLogoutEndsAndTheLogoutStillHappens() async throws {
        let transport = HeldTransport("logout", nas())
        let result = await SynologyConnection.test(
            config: config, password: "typed", transport: transport, store: DSMSessionStore())
        #expect(result == .success(.trusted))
        #expect(transport.stub.requests("SYNO.API.Auth logout").isEmpty)
        try await wait("the logout was never sent") { transport.holding }
        transport.open()
        try await wait("the logout never reached the NAS") {
            transport.stub.requests("SYNO.API.Auth logout").count == 1
        }
    }

    @Test func aSecondTestDoesNotAskForTheDiscoveryAgain() async {
        let transport = nas()
        let store = DSMSessionStore()
        for _ in 0..<2 {
            _ = await SynologyConnection.test(config: config, password: "typed", transport: transport, store: store)
        }
        #expect(transport.requests("SYNO.API.Auth login").count == 2)
        #expect(transport.requests("SYNO.API.Info query").count == 1)
    }
}

/// #68: how long a discovery is kept.
@Suite(.timeLimit(.minutes(1))) struct DSMDiscoveryCacheTests {
    @Test func aConfigurationChangeDropsIt() async throws {
        let transport = nas()
        let store = DSMSessionStore()
        try await info(client(transport, store: store))
        try await info(client(transport, store: store))
        #expect(transport.requests("SYNO.API.Info query").count == 1)
        store.forgetDiscovery()
        try await info(client(transport, store: store))
        #expect(transport.requests("SYNO.API.Info query").count == 2)
    }

    @Test func anotherHostOrPortHasItsOwn() async throws {
        let transport = nas()
        let store = DSMSessionStore()
        try await client(transport, store: store).login()
        try await client(transport, store: store, url: URL(string: "https://nas.example.test:5002")!).login()
        #expect(transport.requests("SYNO.API.Info query").count == 2)
    }

    @Test func anUnreachableNASDropsIt() async throws {
        let transport = nas()
        transport.replace(
            "SYNO.API.Auth login", .failure(.unreachable("timed out")),
            .success(StubTransport.Reply(body: DSMFixtures.login(sid: "SID-1"))))
        let store = DSMSessionStore()
        await #expect(throws: DSMError.unreachable("timed out")) { try await client(transport, store: store).login() }
        try await client(transport, store: store).login()
        #expect(transport.requests("SYNO.API.Info query").count == 2)
    }

    /// A DSM update restarts the NAS and ends the sessions: the next login discovers again.
    @Test func aLostSessionDropsIt() async throws {
        let transport = nas()
        transport.replace("SYNO.Core.System info", json: DSMFixtures.error(106), DSMFixtures.system)
        try await info(client(transport, store: DSMSessionStore()))
        #expect(transport.requests("SYNO.API.Info query").filter { $0["query"] == "SYNO.API.Auth" }.count == 2)
    }

    /// 105 is a permission, not a sign of a restart: the discovery stays.
    @Test func aRefusedPermissionKeepsIt() async {
        let transport = nas()
        transport.replace("SYNO.Core.System info", json: DSMFixtures.error(105))
        await #expect(throws: DSMError.permissionDenied) {
            try await info(client(transport, store: DSMSessionStore()))
        }
        #expect(transport.requests("SYNO.API.Info query").count == 1)
    }

    @Test func theRetryAfterALostSessionUsesTheNewDiscovery() async throws {
        let transport = nas()
        transport.replace(
            "SYNO.API.Info query", json: DSMFixtures.info,
            DSMFixtures.info.replacingOccurrences(of: "entry.cgi", with: "moved.cgi"))
        transport.replace("SYNO.Core.System info", json: DSMFixtures.error(106), DSMFixtures.system)
        try await info(client(transport, store: DSMSessionStore()))
        #expect(
            transport.requests("SYNO.Core.System info").map { $0.url.lastPathComponent } == ["entry.cgi", "moved.cgi"])
    }

    @Test(arguments: [DSMFixtures.error(102), DSMFixtures.error(103), DSMFixtures.error(104), "404"])
    func anErrorThatAStaleDiscoveryExplainsGetsOneRediscoveryAndOneRetry(answer: String) async throws {
        let transport = nas()
        let stale: Result<StubTransport.Reply, TransportError> = .success(
            answer == "404" ? StubTransport.Reply(status: 404, body: "") : StubTransport.Reply(body: answer))
        transport.replace("SYNO.Core.System info", stale, .success(StubTransport.Reply(body: DSMFixtures.system)))
        try await info(client(transport, store: DSMSessionStore()))
        #expect(transport.requests("SYNO.Core.System info").count == 2)
        // The login's discovery (the stub lists every API in it), then the one after the error.
        #expect(transport.requests("SYNO.API.Info query").count == 2)
    }

    @Test func aPersistentErrorIsRediscoveredOnceNotAtEveryCall() async throws {
        let transport = nas()
        transport.replace("SYNO.Core.System info", json: DSMFixtures.error(103))
        let client = client(transport, store: DSMSessionStore())
        for _ in 0..<3 {
            await #expect(throws: DSMError.api(name: "SYNO.Core.System", code: 103)) { try await info(client) }
        }
        #expect(transport.requests("SYNO.Core.System info").count == 4)
        // The login's discovery (the stub lists every API in it), then the one after the error.
        #expect(transport.requests("SYNO.API.Info query").count == 2)
    }

    @Test func aLoginOnAStaleDiscoveryIsRetriedOnce() async throws {
        let transport = nas()
        transport.replace("SYNO.API.Auth login", json: DSMFixtures.error(104), DSMFixtures.login(sid: "SID-1"))
        try await client(transport, store: DSMSessionStore()).login()
        #expect(transport.requests("SYNO.API.Auth login").count == 2)
        #expect(transport.requests("SYNO.API.Info query").count == 2)
    }

    @Test func aLogoutNeedsNoDiscoveryEvenAfterItWasDropped() async throws {
        let transport = nas()
        let store = DSMSessionStore()
        let client = client(transport, store: store)
        try await client.login()
        store.forgetDiscovery()
        await client.logout()
        #expect(transport.requests("SYNO.API.Info query").count == 1)
        #expect(transport.requests("SYNO.API.Auth logout").count == 1)
    }
}

/// #174.
@Suite(.timeLimit(.minutes(1))) struct DSMQuitTests {
    private let bound = DSMSessionStore.quitTimeout

    @Test func theBoundIsTwoSeconds() {
        #expect(bound == .seconds(2))
    }

    @Test func anOpenSessionGetsOneLogout() async throws {
        let transport = nas()
        let store = DSMSessionStore()
        let client = client(transport, store: store)
        try await client.login()
        await store.closeAll(within: bound, clock: ManualClock())
        await store.closeAll(within: bound, clock: ManualClock())
        #expect(transport.requests("SYNO.API.Auth logout").map { $0["_sid"] } == ["SID-1"])
        await #expect(throws: DSMError.closed) { try await client.login() }
    }

    @Test func withoutASessionNothingIsSent() async throws {
        let transport = nas()
        let store = DSMSessionStore()
        let idle = client(transport, store: store)
        await store.closeAll(within: bound, clock: ManualClock())
        #expect(transport.requests.isEmpty)
        await #expect(throws: DSMError.closed) { try await idle.login() }
    }

    @Test func aClientMadeWhileQuittingSendsNothing() async {
        let transport = nas()
        let store = DSMSessionStore()
        await store.closeAll(within: bound, clock: ManualClock())
        await #expect(throws: DSMError.closed) { try await client(transport, store: store).login() }
        #expect(transport.requests.isEmpty)
    }

    /// The NAS stopped answering (the Mac left its network): quitting sends it nothing.
    @Test func aNASThatStoppedAnsweringGetsNoLogout() async throws {
        let transport = nas()
        let store = DSMSessionStore()
        let client = client(transport, store: store)
        try await info(client)
        transport.replace("SYNO.Core.System info", .failure(.unreachable("timed out")))
        await #expect(throws: DSMError.unreachable("timed out")) { try await info(client) }
        await store.closeAll(within: bound, clock: ManualClock())
        #expect(transport.requests("SYNO.API.Auth logout").isEmpty)
    }

    @Test func aNASThatAnswersAgainGetsItsLogout() async throws {
        let transport = nas()
        let store = DSMSessionStore()
        let client = client(transport, store: store)
        try await client.login()
        transport.replace(
            "SYNO.Core.System info", .failure(.unreachable("timed out")),
            .success(StubTransport.Reply(body: DSMFixtures.system)))
        await #expect(throws: DSMError.unreachable("timed out")) { try await info(client) }
        try await info(client)
        await store.closeAll(within: bound, clock: ManualClock())
        #expect(transport.requests("SYNO.API.Auth logout").count == 1)
    }

    /// The silence is the NAS's, not one client's: a test that timed out spares the polling client's logout too.
    @Test func aNASSilentForAnotherClientGetsNoLogout() async throws {
        let transport = nas()
        let store = DSMSessionStore()
        let polling = client(transport, store: store)
        try await polling.login()
        let silent = StubTransport()
        silent.on("SYNO.API.Info query", .failure(.unreachable("timed out")))
        silent.on("SYNO.API.Auth login", .failure(.unreachable("timed out")))
        await #expect(throws: DSMError.unreachable("timed out")) { try await client(silent, store: store).login() }
        await store.closeAll(within: bound, clock: ManualClock())
        #expect(transport.requests("SYNO.API.Auth logout").isEmpty)
    }

    /// A login refused for a stale discovery once quitting started: no new discovery.
    @Test func aStaleLoginAnsweredWhileQuittingSendsNothingMore() async throws {
        let stub = nas()
        stub.replace("SYNO.API.Auth login", json: DSMFixtures.error(104))
        let transport = HeldTransport("login", stub)
        let store = DSMSessionStore()
        let client = client(transport, store: store)
        let login = Task { try? await client.login() }
        try await wait("the login was never sent") { transport.holding }
        let quit = Task { await store.closeAll(within: bound, clock: ManualClock()) }
        try await wait("quitting never started") { store.isQuitting }
        transport.open()
        await quit.value
        await login.value
        #expect(stub.requests("SYNO.API.Info query").count == 1)
        #expect(stub.requests("SYNO.API.Auth login").count == 1)
    }

    /// A call in flight at quit that then loses its session: no password read, discovery or login any more.
    @Test func aSessionLostWhileQuittingSendsNothingMore() async throws {
        let stub = nas()
        stub.replace("SYNO.Core.System info", json: DSMFixtures.error(119))
        let transport = HeldTransport("info", stub)
        let store = DSMSessionStore()
        let client = client(transport, store: store)
        let call = Task { try? await info(client) }
        try await wait("the call was never sent") { transport.holding }
        await store.closeAll(within: bound, clock: ManualClock())
        let sent = stub.requests.count
        transport.open()
        await call.value
        #expect(stub.requests.count == sent + 1)  // the held call only
    }

    @Test func aLogoutStillRunningIsAwaited() async throws {
        let transport = HeldTransport("logout", nas())
        let store = DSMSessionStore()
        _ = await SynologyConnection.test(config: config, password: "typed", transport: transport, store: store)
        try await wait("the logout was never sent") { transport.holding }
        let done = Mutex(false)
        let quit = Task {
            await store.closeAll(within: bound, clock: ManualClock())
            done.withLock { $0 = true }
        }
        for _ in 0..<100 { await Task.yield() }
        #expect(!done.withLock { $0 })
        transport.open()
        await quit.value
        #expect(transport.stub.requests("SYNO.API.Auth logout").count == 1)
    }

    @Test func aNASThatDoesNotAnswerDelaysQuittingByTheBoundOnly() async throws {
        let transport = HeldTransport("logout", nas())
        let store = DSMSessionStore()
        let client = client(transport, store: store)
        try await client.login()
        let clock = ManualClock()
        let done = Mutex(false)
        let quit = Task {
            await store.closeAll(within: bound, clock: clock)
            done.withLock { $0 = true }
        }
        await clock.waitForSleeper()
        try await wait("the logout was never sent") { transport.holding }
        clock.advance(by: bound - .milliseconds(1))
        for _ in 0..<100 { await Task.yield() }
        #expect(!done.withLock { $0 })
        clock.advance(by: .milliseconds(1))
        await quit.value
        transport.open()
    }

    @Test func aLoginOnTheWireIsLoggedOutBeforeQuitting() async throws {
        let transport = HeldTransport("login", nas(sid: "SID-LATE"))
        let store = DSMSessionStore()
        let client = client(transport, store: store)
        let login = Task { try? await client.login() }
        try await wait("the login was never sent") { transport.holding }
        let quit = Task { await store.closeAll(within: bound, clock: ManualClock()) }
        for _ in 0..<100 { await Task.yield() }
        transport.open()
        await quit.value
        #expect(transport.stub.requests("SYNO.API.Auth logout").map { $0["_sid"] } == ["SID-LATE"])
        await login.value
    }

    /// Nothing to log out yet: a discovery the NAS does not answer does not delay the exit, and no login follows.
    @Test func aDiscoveryInFlightIsNotWaitedForAndNoLoginFollows() async throws {
        let transport = HeldTransport("query", nas())
        let store = DSMSessionStore()
        let client = client(transport, store: store)
        let login = Task { try? await client.login() }
        try await wait("the discovery was never sent") { transport.holding }
        await store.closeAll(within: bound, clock: ManualClock())
        transport.open()
        await login.value
        #expect(transport.stub.requests("SYNO.API.Auth login").isEmpty)
        #expect(transport.stub.requests("SYNO.API.Auth logout").isEmpty)
    }

    /// Called as the app does, on the main thread: nothing it waits for may need the main actor.
    @MainActor @Test func theBlockingFormReturnsAfterTheLogout() async throws {
        let transport = nas()
        let store = DSMSessionStore()
        let client = client(transport, store: store)
        try await client.login()
        store.closeAllAndWait()
        #expect(transport.requests("SYNO.API.Auth logout").count == 1)
    }
}
