import Foundation
import Synchronization
import Testing

@testable import SohoMonitorCore

/// Answers each GET by its path below `/proxy/network/integration`, and records every request. The last reply of a
/// path repeats; a path without a reply answers 404, as a console that lacks the endpoint.
final class UniFiStubTransport: HTTPTransport {
    private struct State {
        var replies: [String: [Result<HTTPResponse, TransportError>]] = [:]
        var requests: [HTTPRequest] = []
        var hooks: [String: @Sendable () async -> Void] = [:]
    }

    static let prefix = "/proxy/network/integration"
    let trustState: TLSTrustState? = .trusted
    private let state = Mutex(State())

    var requests: [HTTPRequest] { state.withLock { $0.requests } }

    func on(_ path: String, _ replies: Result<HTTPResponse, TransportError>...) {
        state.withLock { $0.replies[path] = replies }
    }

    func on(_ path: String, status: Int, body: String = "", headers: [(name: String, value: String)] = []) {
        on(path, .success(HTTPResponse(status: status, body: Data(body.utf8), headers: headers)))
    }

    func on(_ path: String, fixture: String) throws {
        on(path, .success(HTTPResponse(status: 200, body: try UniFiFixtures.data(fixture))))
    }

    /// Runs `action` once a request for `path` has been sent, before its reply: another call overlaps it.
    func whileInFlight(_ path: String, _ action: @escaping @Sendable () async -> Void) {
        state.withLock { $0.hooks[path] = action }
    }

    func send(_ request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
        await state.withLock { $0.hooks[String(request.url.path.dropFirst(Self.prefix.count))] }?()
        let reply = state.withLock { state -> Result<HTTPResponse, TransportError>? in
            state.requests.append(request)
            let path = String(request.url.path.dropFirst(Self.prefix.count))
            guard request.url.path.hasPrefix(Self.prefix), var queue = state.replies[path], !queue.isEmpty else {
                return nil
            }
            let next = queue.count > 1 ? queue.removeFirst() : queue[0]
            state.replies[path] = queue
            return next
        }
        return try (reply ?? .success(HTTPResponse(status: 404, body: Data()))).get()
    }
}

/// Built from the schemas of the UniFi Network API v11.0.97 (https://developer.ui.com/network/v11.0.97/openapi.json)
/// with made-up values: documentation addresses (RFC 5737, RFC 7042), numbered ids, generic names.
enum UniFiFixtures {
    static func data(_ name: String) throws -> Data {
        let url = try #require(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/UniFi"))
        return try Data(contentsOf: url)
    }

    static func id(_ number: Int) -> String { "00000000-0000-4000-8000-" + String(format: "%012d", number) }

    /// A page of clients of a list of `total`.
    static func clientPage(count: Int, offset: Int, total: Int) -> Result<HTTPResponse, TransportError> {
        let items = Array(repeating: #"{"type":"WIRED"}"#, count: count).joined(separator: ",")
        let body = """
            {"offset":\(offset),"limit":200,"count":\(count),"totalCount":\(total),"data":[\(items)]}
            """
        return .success(HTTPResponse(status: 200, body: Data(body.utf8)))
    }
}

@Suite(.timeLimit(.minutes(1))) struct UniFiClientTests {
    private let key = "KEY-SECRET"
    private let transport = UniFiStubTransport()
    private let site = UniFiFixtures.id(1)
    private let device = UniFiFixtures.id(11)

    private func client(
        maxPages: Int = UniFiClient.defaultMaxPages,
        apiKey: Result<String, UniFiError> = .success("KEY-SECRET"),
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) -> UniFiClient {
        UniFiClient(
            baseURL: URL(string: "https://console.example.test")!, apiKey: { apiKey }, transport: transport,
            maxPages: maxPages, now: now)
    }

    private func scriptEveryEndpoint() throws {
        try transport.on("/v1/info", fixture: "info")
        try transport.on("/v1/sites", fixture: "sites")
        try transport.on("/v1/pending-devices", fixture: "pending-devices")
        try transport.on("/v1/sites/\(site)/devices", fixture: "devices")
        try transport.on("/v1/sites/\(site)/devices/\(device)/statistics/latest", fixture: "device-statistics")
        try transport.on("/v1/sites/\(site)/clients", fixture: "clients")
        try transport.on("/v1/sites/\(site)/wans", fixture: "wans")
    }

    // MARK: Requests

    @Test func everyPublicCallIsAGetWithTheKeyInItsHeaderOnly() async throws {
        try scriptEveryEndpoint()
        let client = client()
        _ = try await client.applicationVersion()
        _ = try await client.sites()
        _ = try await client.site(matching: nil)
        _ = try await client.pendingDevices()
        _ = try await client.devices(siteID: site)
        _ = try await client.statistics(siteID: site, deviceID: device)
        _ = try await client.clients(siteID: site)
        _ = try await client.wans(siteID: site)

        #expect(transport.requests.count == 8)
        for request in transport.requests {
            let sent = URLSessionTransport.urlRequest(for: request, defaultTimeout: 10)
            #expect(sent.httpMethod == "GET")
            #expect(sent.httpBody == nil)
            #expect(sent.value(forHTTPHeaderField: "Content-Type") == nil)
            #expect(sent.value(forHTTPHeaderField: "X-API-KEY") == key)
            #expect(sent.url?.scheme == "https")
            #expect(sent.url?.host == "console.example.test")
            #expect(sent.url?.path.hasPrefix("/proxy/network/integration/v1/") == true)
            #expect(sent.url?.absoluteString.contains(key) == false)
            #expect(!String(describing: request).contains(key))
            #expect(!String(reflecting: request).contains(key))
        }
    }

    @Test func withoutASavedKeyNothingIsSent() async {
        await #expect(throws: UniFiError.needsSetup) {
            try await client(apiKey: .failure(.needsSetup)).applicationVersion()
        }
        await #expect(throws: UniFiError.needsSetup) {
            try await client(apiKey: .success(" \n")).applicationVersion()
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func thePlainHTTPAddressNeverGetsTheKey() async {
        let http = UniFiClient(baseURL: URL(string: "http://a.test")!, apiKey: { .success("K") }, transport: transport)
        await #expect(throws: UniFiError.unreachable("the address is not https")) { try await http.sites() }
        #expect(transport.requests.isEmpty)
    }

    @Test func aTrailingNewlineOfTheSavedKeyIsNotSent() async throws {
        try transport.on("/v1/info", fixture: "info")
        _ = try await client(apiKey: .success("KEY-SECRET\n")).applicationVersion()
        #expect(transport.requests.first?.header("X-API-KEY") == key)
    }

    @Test(arguments: ["", "../../v1/info", "a/b", "default"])
    func anIdThatIsNotAUUIDNeverReachesThePath(id: String) async {
        await #expect(throws: UniFiError.invalidResponse("an id is not a UUID")) {
            try await client().devices(siteID: id)
        }
        await #expect(throws: UniFiError.invalidResponse("an id is not a UUID")) {
            try await client().statistics(siteID: site, deviceID: id)
        }
        #expect(transport.requests.isEmpty)
    }

    // MARK: Decoding

    @Test func theFixturesDecodeAndUnknownFieldsAreIgnored() async throws {
        try scriptEveryEndpoint()
        let client = client()
        #expect(try await client.applicationVersion() == "11.0.97")
        #expect(
            try await client.sites().items == [
                UniFiSite(id: UniFiFixtures.id(1), name: "Main Site", internalReference: "default"),
                UniFiSite(id: UniFiFixtures.id(2), name: "Second Site", internalReference: "site-two"),
            ])
        let devices = try await client.devices(siteID: site).items
        #expect(devices.map(\.name) == ["Gateway", "Access Point", "Old Switch", "Office AP"])
        #expect(devices.map(\.state) == ["ONLINE", "OFFLINE", "SOME_NEW_STATE", "ONLINE"])
        #expect(
            devices.map(\.features) == [["gateway", "switching"], ["accessPoint"], ["switching"], ["accessPoint"]])
        // Absent from the device list of the 9.x documents.
        #expect(devices.map(\.firmwareUpdatable) == [false, true, nil, true])
        #expect(
            try await client.statistics(siteID: site, deviceID: device)
                == UniFiDeviceStatistics(
                    uptimeSeconds: 93_784, cpuPercent: 12.5, memoryPercent: 48.25,
                    uplink: .init(txRateBps: 1_200_000, rxRateBps: 34_000_000)))
        #expect(
            try await client.pendingDevices().items == [
                UniFiPendingDevice(
                    model: "AP-TEST", state: "PENDING_ADOPTION", adoptionTargetSiteIDs: [UniFiFixtures.id(1)])
            ])
        #expect(
            try await client.clients(siteID: site).items.map(\.type)
                == ["WIRED", "WIRELESS", "WIRELESS", "VPN", "TELEPORT"])
        #expect(try await client.wans(siteID: site).items.map(\.name) == ["Internet 1", "Internet 2"])
    }

    @Test func statisticsWithoutAnyOptionalFieldStillDecode() async throws {
        transport.on("/v1/sites/\(site)/devices/\(device)/statistics/latest", status: 200, body: #"{"interfaces":{}}"#)
        let statistics = try await client().statistics(siteID: site, deviceID: device)
        #expect(statistics == UniFiDeviceStatistics())
    }

    @Test func noClientIdentifierIsKept() async throws {
        try transport.on("/v1/sites/\(site)/clients", fixture: "clients")
        var kept = ""
        dump(try await client().clients(siteID: site), to: &kept)
        for identifier in ["client-31", "192.0.2.", "00:00:5e", UniFiFixtures.id(31)] {
            #expect(!kept.contains(identifier))
        }
    }

    @Test func aBodyThatIsNotTheDocumentedJSONIsAnInvalidResponse() async {
        transport.on("/v1/info", status: 200, body: "<html>login</html>")
        await #expect(throws: UniFiError.invalidResponse("/v1/info: unexpected data")) {
            try await client().applicationVersion()
        }
    }

    // MARK: Pagination

    @Test func pagesAreMergedUntilTheTotal() async throws {
        transport.on(
            "/v1/sites/\(site)/clients", UniFiFixtures.clientPage(count: 200, offset: 0, total: 450),
            UniFiFixtures.clientPage(count: 200, offset: 200, total: 450),
            UniFiFixtures.clientPage(count: 50, offset: 400, total: 450))
        let list = try await client().clients(siteID: site)
        #expect(list.items.count == 450)
        #expect(list.totalCount == 450)
        #expect(!list.isTruncated)
        #expect(
            transport.requests.map { $0.url.query } == [
                "offset=0&limit=200", "offset=200&limit=200", "offset=400&limit=200",
            ])
    }

    @Test func theNextOffsetFollowsWhatTheServerReturned() async throws {
        transport.on(
            "/v1/sites/\(site)/clients", UniFiFixtures.clientPage(count: 25, offset: 0, total: 30),
            UniFiFixtures.clientPage(count: 5, offset: 25, total: 30))
        #expect(try await client().clients(siteID: site).items.count == 30)
        #expect(transport.requests.map { $0.url.query } == ["offset=0&limit=200", "offset=25&limit=200"])
    }

    @Test func thePageCapStopsAndMarksTheListTruncated() async throws {
        transport.on("/v1/sites/\(site)/clients", UniFiFixtures.clientPage(count: 200, offset: 0, total: 1000))
        let list = try await client(maxPages: 2).clients(siteID: site)
        #expect(transport.requests.count == 2)
        #expect(list.items.count == 400)
        #expect(list.totalCount == 1000)
        #expect(list.isTruncated)
        #expect(try await client(maxPages: -1).clients(siteID: site).items.count == 200)
    }

    @Test func anEmptyPageBeforeTheTotalEndsTheList() async throws {
        transport.on(
            "/v1/sites/\(site)/clients", UniFiFixtures.clientPage(count: 3, offset: 0, total: 5),
            UniFiFixtures.clientPage(count: 0, offset: 3, total: 5))
        let list = try await client().clients(siteID: site)
        #expect(transport.requests.count == 2)
        #expect(list.items.count == 3)
        #expect(list.isTruncated)
    }

    // MARK: Site

    @Test func theSiteIsTheFirstOneOrTheOneNamed() async throws {
        try transport.on("/v1/sites", fixture: "sites")
        let client = client()
        #expect(try await client.site(matching: nil).name == "Main Site")
        #expect(try await client.site(matching: "Second Site").id == UniFiFixtures.id(2))
        #expect(try await client.site(matching: UniFiFixtures.id(2)).name == "Second Site")
    }

    @Test func anUnknownSiteListsTheAvailableOnes() async throws {
        try transport.on("/v1/sites", fixture: "sites")
        let expected = UniFiError.siteNotFound("Attic", available: ["Main Site", "Second Site"])
        await #expect(throws: expected) { try await client().site(matching: "Attic") }
        #expect(
            expected.message
                == #"site "Attic" (unifi.site) not found on the console; available: Main Site, Second Site"#)
    }

    @Test func aConsoleWithoutAnySiteSaysSo() async {
        transport.on("/v1/sites", status: 200, body: #"{"offset":0,"limit":200,"count":0,"totalCount":0,"data":[]}"#)
        await #expect(throws: UniFiError.siteNotFound(nil, available: [])) { try await client().site(matching: nil) }
        #expect(UniFiError.siteNotFound(nil, available: []).message == "the console lists no site for this API key")
    }

    // MARK: Errors

    @Test(arguments: [401, 403])
    func aRefusedKeyIsAnAuthFailureSentOnce(status: Int) async {
        transport.on("/v1/info", status: status)
        await #expect(throws: UniFiError.authFailed(status: status)) { try await client().applicationVersion() }
        #expect(transport.requests.count == 1)
        #expect(
            UniFiError.authFailed(status: status).remoteFailure
                == .authFailed(
                    UniFiError.authFailed(status: status).message))
    }

    @Test func aMissingEndpointNamesItAndTheVersionThatHasIt() async {
        await #expect(throws: UniFiError.unsupported(endpoint: "/v1/info", since: "9.0.108")) {
            try await client().applicationVersion()
        }
        let wans = UniFiError.unsupported(endpoint: "/v1/sites/{siteId}/wans", since: "10.0.160")
        await #expect(throws: wans) { try await client().wans(siteID: site) }
        #expect(
            wans.message == "the console does not have /v1/sites/{siteId}/wans (HTTP 404): "
                + "documented from UniFi Network 10.0.160")
    }

    @Test(arguments: [500, 502, 503])
    func aServerErrorKeepsItsStatus(status: Int) async {
        transport.on("/v1/info", status: status)
        await #expect(throws: UniFiError.serverError(status: status)) { try await client().applicationVersion() }
    }

    @Test(arguments: [302, 400])
    func anyOtherStatusIsAnInvalidResponse(status: Int) async {
        transport.on("/v1/info", status: status)
        await #expect(throws: UniFiError.invalidResponse("/v1/info: HTTP \(status)")) {
            try await client().applicationVersion()
        }
    }

    @Test func transportFailuresKeepTheirReason() async {
        let presented = CertificateFingerprint(sha256Of: Data("other".utf8))
        transport.on(
            "/v1/info", .failure(.tls(.certificateMismatch(presented: presented))), .failure(.unreachable("timed out")))
        let client = client()
        await #expect(throws: UniFiError.tls(.certificateMismatch(presented: presented))) {
            try await client.applicationVersion()
        }
        await #expect(throws: UniFiError.unreachable("timed out")) { try await client.applicationVersion() }
        #expect(UniFiError.unreachable("timed out").remoteFailure == .unreachable("timed out"))
    }

    // MARK: Rate limit

    /// A monotonic clock moved by hand.
    final class TestClock: Sendable {
        private let instant = Mutex(ContinuousClock.now)
        var now: ContinuousClock.Instant { instant.withLock { $0 } }
        func advance(_ duration: Duration) { instant.withLock { $0 = $0.advanced(by: duration) } }
    }

    @Test func nothingIsSentBeforeRetryAfterHasPassed() async throws {
        let clock = TestClock()
        try scriptEveryEndpoint()
        transport.on(
            "/v1/info",
            .success(HTTPResponse(status: 429, body: Data(), headers: [("retry-after", "120")])),
            .success(HTTPResponse(status: 200, body: try UniFiFixtures.data("info"))))
        let client = client(now: { clock.now })
        await #expect(throws: UniFiError.rateLimited(retryAfter: .seconds(120))) {
            try await client.applicationVersion()
        }
        clock.advance(.seconds(119))
        // Every endpoint is held, not only the one that was refused.
        await #expect(throws: UniFiError.rateLimited(retryAfter: .seconds(1))) { try await client.sites() }
        await #expect(throws: UniFiError.rateLimited(retryAfter: .seconds(1))) {
            try await client.applicationVersion()
        }
        #expect(transport.requests.count == 1)
        clock.advance(.seconds(1))
        #expect(try await client.applicationVersion() == "11.0.97")
        #expect(transport.requests.count == 2)
    }

    /// The site list is still in flight when another call is told to wait 120 s; its own 429 comes last.
    @Test(arguments: [[(name: "Retry-After", value: "5")], []])
    func overlappingRefusalsBothReportTheLongestWait(lastHeaders: [(name: String, value: String)]) async {
        let clock = TestClock()
        transport.on("/v1/info", status: 429, headers: [("Retry-After", "120")])
        transport.on("/v1/sites", status: 429, headers: lastHeaders)
        let client = client(now: { clock.now })
        transport.whileInFlight("/v1/sites") {
            await #expect(throws: UniFiError.rateLimited(retryAfter: .seconds(120))) {
                try await client.applicationVersion()
            }
        }
        await #expect(throws: UniFiError.rateLimited(retryAfter: .seconds(120))) { try await client.sites() }
        #expect(transport.requests.count == 2)
    }

    @Test func anEndlessRetryAfterIsCutToOneHour() async {
        let clock = TestClock()
        transport.on("/v1/sites", status: 429, headers: [("Retry-After", "999999999")])
        await #expect(throws: UniFiError.rateLimited(retryAfter: .seconds(3600))) {
            try await client(now: { clock.now }).sites()
        }
    }

    @Test func aRateLimitWithoutRetryAfterIsLeftToThePollersBackoff() async {
        transport.on("/v1/info", status: 429)
        let client = client()
        await #expect(throws: UniFiError.rateLimited(retryAfter: nil)) { try await client.applicationVersion() }
        await #expect(throws: UniFiError.rateLimited(retryAfter: nil)) { try await client.applicationVersion() }
        #expect(transport.requests.count == 2)
        let error = UniFiError.rateLimited(retryAfter: nil)
        #expect(error.remoteFailure == .failed(error.message))
    }

    @Test func aRateLimitInTheMiddleOfAListStopsIt() async {
        transport.on(
            "/v1/sites/\(site)/clients", UniFiFixtures.clientPage(count: 200, offset: 0, total: 1000),
            .success(HTTPResponse(status: 429, body: Data(), headers: [("Retry-After", "30")])))
        let clock = TestClock()
        await #expect(throws: UniFiError.rateLimited(retryAfter: .seconds(30))) {
            try await client(now: { clock.now }).clients(siteID: site)
        }
        #expect(transport.requests.count == 2)
    }
}

@Suite struct UniFiConnectionTests {
    @Test func theKeyComesFromTheSecretStore() async {
        let store = InMemorySecretStore(["unifi": "KEY-SECRET"])
        let secrets = SecretCache(store: store)
        #expect(await UniFiConnection.apiKey(item: "unifi", secrets: secrets)() == .success("KEY-SECRET"))
        #expect(await UniFiConnection.apiKey(item: "other", secrets: secrets)() == .failure(.needsSetup))
        store.failure = .accessDenied
        let denied = await UniFiConnection.apiKey(item: "third", secrets: secrets)()
        #expect(denied == .failure(.keychain(.accessDenied)))
        #expect(UniFiError.keychain(.accessDenied).remoteFailure == .authFailed(SecretStoreError.accessDenied.message))
        #expect(UniFiError.needsSetup.remoteFailure == .needsSetup)
    }
}

@Suite struct HTTPGetTests {
    @Test func responseHeadersAreFoundWhateverTheirCase() throws {
        let url = try #require(URL(string: "https://console.example.test/"))
        let http = try #require(
            HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "7"]))
        let response = URLSessionTransport.response(http, body: Data("x".utf8))
        #expect(response.status == 429)
        #expect(response.body == Data("x".utf8))
        #expect(response.header("retry-after") == "7")
        #expect(response.header("Other") == nil)
    }

    @Test func retryAfterIsSecondsOrADate() throws {
        let now = Date(timeIntervalSince1970: 1_767_225_600)  // 2026-01-01 00:00:00 UTC, a Thursday
        func wait(_ value: String) -> Duration? { RetryAfter.wait(value, now: now) }
        #expect(wait("120") == .seconds(120))
        #expect(wait(" 0 ") == .zero)
        #expect(wait("Thu, 01 Jan 2026 00:01:30 GMT") == .seconds(90))
        #expect(wait("Wed, 31 Dec 2025 23:59:00 GMT") == .zero)
        for invalid in ["", "-5", "+5", "1.5", "soon", "99999999999999999999999"] { #expect(wait(invalid) == nil) }
    }
}
