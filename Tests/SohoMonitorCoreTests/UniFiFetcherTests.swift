import Foundation
import Testing

@testable import SohoMonitorCore

@Suite(.timeLimit(.minutes(1))) struct UniFiFetcherTests {
    private let transport = UniFiStubTransport()
    private let sites = "/v1/sites"
    private let devices = "/v1/sites/\(UniFiFixtures.id(1))/devices"
    private let statistics = "/v1/sites/\(UniFiFixtures.id(1))/devices/\(UniFiFixtures.id(11))/statistics/latest"

    private func fetcher(
        apiKey: Result<String, UniFiError> = .success("KEY"), historyCapacity: Int = 120,
        site: String? = nil, sections: Set<UniFiSectionKind> = Set(UniFiSectionKind.allCases)
    ) -> UniFiFetcher {
        let client = UniFiClient(
            baseURL: URL(string: "https://console.example.test")!, apiKey: { apiKey }, transport: transport)
        return UniFiFetcher(
            client: client, trust: { .trusted }, site: site, sections: sections, historyCapacity: historyCapacity)
    }

    private func scriptFixtures() throws {
        try transport.on(sites, fixture: "sites")
        try transport.on(devices, fixture: "devices")
        try transport.on(statistics, fixture: "device-statistics")
        try transport.on("/v1/sites/\(UniFiFixtures.id(1))/clients", fixture: "clients")
    }

    private func scriptDevices(_ items: [(id: Int, state: String, feature: String)], total: Int? = nil) {
        let data = items.map {
            """
            {"id":"\(UniFiFixtures.id($0.id))","name":"Device","model":"M","state":"\($0.state)",\
            "features":["\($0.feature)"]}
            """
        }
        transport.on(
            devices, status: 200,
            body: #"{"totalCount":\#(total ?? items.count),"data":[\#(data.joined(separator: ","))]}"#)
    }

    private static func rates(_ body: String) -> Result<HTTPResponse, TransportError> {
        .success(HTTPResponse(status: 200, body: Data(body.utf8)))
    }

    private var paths: [String] {
        transport.requests.map { String($0.url.path.dropFirst(UniFiStubTransport.prefix.count)) }
    }

    private func internet(_ fetcher: UniFiFetcher) async throws -> UniFiInternet {
        let snapshot = try await fetcher.fetch().get()
        guard case .value(let internet) = snapshot.internet else {
            Issue.record("no Internet section: \(snapshot)")
            throw UniFiError.needsSetup
        }
        return internet
    }

    // MARK: Data

    @Test func theGatewaysUplinkGivesTheThroughput() async throws {
        try scriptFixtures()
        let fetcher = fetcher()
        let snapshot = try await fetcher.fetch().get()
        #expect(snapshot.devices.value?.adopted == 4)
        #expect(
            UniFiSnapshot(internet: snapshot.internet, trust: snapshot.trust)
                == UniFiSnapshot(
                    internet: .value(
                        UniFiInternet(
                            gatewayState: "ONLINE",
                            download: UniFiThroughput(bitsPerSecond: 34_000_000, history: [34_000_000]),
                            upload: UniFiThroughput(bitsPerSecond: 1_200_000, history: [1_200_000]))),
                    trust: .trusted))
    }

    @Test func theSiteIsAskedForOnceAndNoCycleReadsWans() async throws {
        try scriptFixtures()
        let fetcher = fetcher()
        _ = await fetcher.fetch()
        _ = await fetcher.fetch()
        let office = statistics.replacingOccurrences(of: UniFiFixtures.id(11), with: UniFiFixtures.id(14))
        let pending = "/v1/pending-devices"
        let clients = "/v1/sites/\(UniFiFixtures.id(1))/clients"
        #expect(paths == [sites, devices, statistics, pending, office, clients, devices, statistics, pending, clients])
    }

    @Test func theHistoryKeepsTheLastSamplesInOrder() async throws {
        try scriptFixtures()
        transport.on(
            statistics, Self.rates(#"{"uplink":{"rxRateBps":1,"txRateBps":10}}"#),
            Self.rates(#"{"uplink":{"rxRateBps":2}}"#), Self.rates(#"{"uplink":{"rxRateBps":3,"txRateBps":30}}"#))
        let fetcher = fetcher(historyCapacity: 2)
        _ = await fetcher.fetch()
        #expect(try await internet(fetcher).upload == nil)
        let last = try await internet(fetcher)
        #expect(last.download?.history == [2, 3])
        #expect(last.upload?.history == [10, 30])
    }

    // MARK: Missing parts

    @Test func aSiteWithoutGatewayHidesTheSection() async throws {
        try scriptFixtures()
        scriptDevices([(12, "ONLINE", "accessPoint")])
        #expect(try await fetcher().fetch().get().internet == .absent)
        // No gateway statistics: the access point is only asked for its uptime, like any other device.
        #expect(!paths.contains(statistics))
    }

    /// Only the Internet section asked for, and no gateway: the card needs a line of its own.
    @Test func aSnapshotWithNothingToShowSaysSo() async throws {
        try scriptFixtures()
        scriptDevices([(12, "ONLINE", "accessPoint")])
        #expect(try await fetcher(sections: [.wan]).fetch().get().showsNothing)
        #expect(try await !fetcher(sections: [.wan, .clients]).fetch().get().showsNothing)
        #expect(!UniFiSnapshot(internet: .unavailable("HTTP 500")).showsNothing)
    }

    @Test func aCutDeviceListWithoutGatewayIsNotASiteWithoutGateway() async throws {
        try scriptFixtures()
        // The console announces two devices but its second page is empty.
        let first = """
            {"totalCount":2,"data":[{"id":"\(UniFiFixtures.id(12))","name":"D","model":"M","state":"ONLINE",\
            "features":["accessPoint"]}]}
            """
        transport.on(devices, Self.rates(first), Self.rates(#"{"totalCount":2,"data":[]}"#))
        guard case .unavailable = try await fetcher().fetch().get().internet else {
            Issue.record("expected an unavailable section")
            return
        }
    }

    @Test(arguments: [
        #"{}"#, #"{"uplink":{}}"#, #"{"uplink":null}"#, #"{"uplink":{"rxRateBps":-1,"txRateBps":-5}}"#,
    ])
    func ratesTheGatewayDoesNotGiveAreOmitted(body: String) async throws {
        try scriptFixtures()
        transport.on(statistics, status: 200, body: body)
        let internet = try await internet(fetcher())
        #expect(internet.download == nil)
        #expect(internet.upload == nil)
        #expect(internet.gatewayPill == nil)
    }

    @Test func aGatewayThatIsNotOnlineHasAPillAndNoThroughput() async throws {
        try scriptFixtures()
        scriptDevices([(11, "OFFLINE", "gateway")])
        let internet = try await internet(fetcher())
        #expect(internet == UniFiInternet(gatewayState: "OFFLINE", download: nil, upload: nil))
        #expect(internet.gatewayPill?.text == "Gateway offline")
        #expect(internet.gatewayPill?.tint == .level(.critical))
        #expect(paths == [sites, devices, "/v1/pending-devices", "/v1/sites/\(UniFiFixtures.id(1))/clients"])
    }

    @Test func anotherGatewayStateIsShownAsSent() {
        let pill = UniFiInternet(gatewayState: "SOME_NEW_STATE", download: nil, upload: nil).gatewayPill
        #expect(pill?.text == "Gateway: SOME_NEW_STATE")
        #expect(pill?.tint == .level(.warning))
    }

    @Test func theOnlineGatewayWinsOverASpareOne() async throws {
        try scriptFixtures()
        scriptDevices([(14, "OFFLINE", "gateway"), (11, "ONLINE", "gateway")])
        #expect(try await internet(fetcher()).download?.bitsPerSecond == 34_000_000)
    }

    // MARK: Failures

    @Test(arguments: [403, 404, 500])
    func aRefusedStatisticsCallCostsOnlyTheSection(status: Int) async throws {
        try scriptFixtures()
        transport.on(statistics, status: status)
        guard case .unavailable(let reason) = try await fetcher().fetch().get().internet else {
            Issue.record("expected an unavailable section")
            return
        }
        #expect(reason.contains("\(status)"))
    }

    @Test func aRefusedKeyStopsPollingFromAnyCall() async throws {
        try scriptFixtures()
        let refused = RemoteFailure.authFailed(UniFiError.authFailed(status: 401).message)
        for path in [statistics, devices, sites] {
            transport.on(path, status: 401)
            #expect(await fetcher().fetch() == .failure(refused))
        }
    }

    @Test func aConsoleGoneDuringTheCycleEndsIt() async throws {
        try scriptFixtures()
        transport.on(statistics, .failure(.unreachable("timed out")))
        #expect(await fetcher().fetch() == .failure(.unreachable("timed out")))
        transport.on(statistics, status: 429)
        #expect(await fetcher().fetch() == .failure(.failed(UniFiError.rateLimited(retryAfter: nil).message)))
    }

    @Test func withoutAKeyNothingIsSent() async {
        #expect(await fetcher(apiKey: .failure(.needsSetup)).fetch() == .failure(.needsSetup))
        #expect(transport.requests.isEmpty)
    }

    @Test func aFailedDeviceListAsksForTheSiteAgain() async throws {
        try scriptFixtures()
        let list = Result<HTTPResponse, TransportError>.success(
            HTTPResponse(status: 200, body: try UniFiFixtures.data("devices")))
        transport.on(devices, list, .success(HTTPResponse(status: 404, body: Data())), list)
        let fetcher = fetcher(sections: [.wan, .devices])
        _ = try await fetcher.fetch().get()
        guard case .failure(.failed) = await fetcher.fetch() else {
            Issue.record("expected a failed cycle")
            return
        }
        _ = try await fetcher.fetch().get()
        // The other devices' calls are left out: this test is about the site and the list.
        #expect(paths.filter { [sites, devices].contains($0) } == [sites, devices, devices, sites, devices])
    }

    // MARK: Sections and site

    private var pending: String { "/v1/pending-devices" }
    private var clients: String { "/v1/sites/\(UniFiFixtures.id(1))/clients" }

    @Test func theInternetSectionAloneReadsTheDeviceListAndTheGateway() async throws {
        try scriptFixtures()
        let snapshot = try await fetcher(sections: [.wan]).fetch().get()
        #expect(paths == [sites, devices, statistics])
        #expect(snapshot.internet.value?.download?.bitsPerSecond == 34_000_000)
        #expect(snapshot.devices == .off)
        #expect(snapshot.clients == .off)
    }

    @Test func theClientsSectionAloneCostsOneCallPerCycle() async throws {
        try scriptFixtures()
        let fetcher = fetcher(sections: [.clients])
        _ = await fetcher.fetch()
        let snapshot = try await fetcher.fetch().get()
        #expect(paths == [sites, clients, clients])
        #expect(snapshot.clients.value?.total == 5)
        #expect(snapshot.internet == .off)
        #expect(snapshot.devices == .off)
    }

    /// The gateway is then asked for its uptime, like any other device, and its rates are not shown.
    @Test func theDevicesSectionAloneShowsEveryUptime() async throws {
        try scriptFixtures()
        let snapshot = try await fetcher(sections: [.devices]).fetch().get()
        #expect(!paths.contains(clients))
        #expect(paths.filter { $0.hasSuffix("/statistics/latest") }.count == 2)
        #expect(snapshot.internet == .off)
        #expect(snapshot.devices.value?.rows.last { $0.name == "Gateway" }?.uptimeSeconds != nil)
    }

    @Test(arguments: [403, 404, 500])
    func aRefusedDeviceListLeavesTheClients(status: Int) async throws {
        try scriptFixtures()
        transport.on(devices, status: status)
        let snapshot = try await fetcher().fetch().get()
        #expect(snapshot.internet.unavailableReason?.contains("\(status)") == true)
        #expect(snapshot.devices.unavailableReason?.contains("\(status)") == true)
        #expect(snapshot.clients.value?.total == 5)
        #expect(paths == [sites, devices, clients])
    }

    /// Nothing to show: the poller must back off (or stop, on a key that may read nothing), not ask at full speed.
    @Test func aCycleThatReadsNothingIsAFailure() async throws {
        try scriptFixtures()
        for path in [devices, clients] { transport.on(path, status: 500) }
        #expect(await fetcher().fetch() == .failure(.failed(UniFiError.serverError(status: 500).message)))
        #expect(
            await fetcher(sections: [.clients]).fetch()
                == .failure(.failed(UniFiError.serverError(status: 500).message)))
        for path in [devices, clients] { transport.on(path, status: 403) }
        #expect(await fetcher().fetch() == .failure(.authFailed(UniFiError.authFailed(status: 403).message)))
    }

    @Test func aFailedClientListAloneAsksForTheSiteAgain() async throws {
        try scriptFixtures()
        let list = Result<HTTPResponse, TransportError>.success(
            HTTPResponse(status: 200, body: try UniFiFixtures.data("clients")))
        transport.on(clients, .success(HTTPResponse(status: 404, body: Data())), list)
        let fetcher = fetcher(sections: [.clients])
        _ = await fetcher.fetch()
        _ = try await fetcher.fetch().get()
        #expect(paths == [sites, clients, sites, clients])
    }

    @Test func theConfiguredSiteIsTheOneRead() async throws {
        try scriptFixtures()
        transport.on(
            sites, status: 200,
            body: """
                {"totalCount":2,"data":[{"id":"\(UniFiFixtures.id(9))","name":"Cabin","internalReference":"c"},\
                {"id":"\(UniFiFixtures.id(1))","name":"Main Office","internalReference":"default"}]}
                """)
        for site in ["Main Office", UniFiFixtures.id(1)] {
            _ = try await fetcher(site: site, sections: [.clients]).fetch().get()
        }
        #expect(paths == [sites, clients, sites, clients])
    }

    @Test func anUnknownSiteFailsWithTheAvailableOnesAndReadsNothingElse() async throws {
        try scriptFixtures()
        transport.on(
            sites, status: 200,
            body: """
                {"totalCount":1,"data":[{"id":"\(UniFiFixtures.id(9))","name":"Cabin","internalReference":"c"}]}
                """)
        #expect(
            await fetcher(site: "Main Office").fetch()
                == .failure(.failed("site \"Main Office\" (unifi.site) not found on the console; available: Cabin")))
        #expect(paths == [sites])
        #expect(
            UniFiError.siteNotFound("Main Office", available: []).message
                == "site \"Main Office\" (unifi.site) not found: the console lists no site for this API key")
    }

    /// Off the LAN: one request per cycle, spaced by the shared backoff.
    @Test func timeoutsFollowTheBackoffWithOneRequestEach() async throws {
        transport.on(sites, .failure(.unreachable("timed out")))
        let clock = ManualClock()
        let fetcher = fetcher()
        let poller = RemotePoller<UniFiSnapshot, ManualClock>(
            policy: RemotePollPolicy(interval: .seconds(30)), clock: clock,
            now: { Date(timeIntervalSince1970: clock.now.offset.seconds) }, random: { 0 },
            fetch: { await fetcher.fetch() })
        let token = await poller.acquire()
        var waits: [Duration] = []
        for _ in 1...6 {
            await clock.waitForSleeper()
            let due = try #require(await poller.nextAttempt)
            waits.append(clock.now.duration(to: due))
            #expect(transport.requests.count == waits.count)
            clock.advance(by: waits[waits.count - 1])
        }
        #expect(waits == [30, 60, 120, 240, 480, 600].map { Duration.seconds($0) })
        #expect(await poller.state == .unreachable(since: Date(timeIntervalSince1970: 0), reason: "timed out"))
        await poller.release(token)
    }

    // MARK: TLS

    @Test func theTLSRefusalIsKeptUntilTheNextOutcome() async throws {
        try scriptFixtures()
        let failure = TLSFailure.certificateMismatch(presented: CertificateFingerprint(sha256Of: Data("new".utf8)))
        transport.on(
            devices, .failure(.tls(failure)), .failure(.unreachable("timed out")), .failure(.tls(failure)),
            .success(HTTPResponse(status: 200, body: try UniFiFixtures.data("devices"))))
        let fetcher = fetcher()
        #expect(await fetcher.fetch() == .failure(.failed(failure.message)))
        #expect(await fetcher.lastTLSFailure == failure)
        _ = await fetcher.fetch()
        #expect(await fetcher.lastTLSFailure == nil)
        _ = await fetcher.fetch()
        #expect(await fetcher.lastTLSFailure == failure)
        _ = try await fetcher.fetch().get()
        #expect(await fetcher.lastTLSFailure == nil)
    }
}

@Suite struct UniFiThroughputTests {
    @Test func pillsNameTheirDirection() {
        let internet = UniFiInternet(
            gatewayState: "ONLINE", download: UniFiThroughput(bitsPerSecond: 34_000_000, history: []),
            upload: UniFiThroughput(bitsPerSecond: 1_200_000, history: []))
        #expect(internet.download?.pill(.download).text == "↓ 34.0 Mbps")
        #expect(internet.download?.pill(.download).spoken == "Download 34.0 Mbps")
        #expect(internet.upload?.pill(.upload).text == "↑ 1.2 Mbps")
        #expect(internet.upload?.pill(.upload).spoken == "Upload 1.2 Mbps")
    }

    @Test(
        arguments: [
            (0, "0 kbps"), (1_499, "1 kbps"), (999_499, "999 kbps"), (999_500, "1.0 Mbps"), (34_000_000, "34.0 Mbps"),
            (999_949_999, "999.9 Mbps"), (999_950_000, "1.00 Gbps"), (2_500_000_000, "2.50 Gbps"), (-5, "0 kbps"),
        ] as [(Double, String)])
    func bitRates(rate: Double, expected: String) {
        #expect(BitRateFormat.short(rate) == expected)
    }

    /// The one place to change if the operator's console proves to report bytes.
    @Test func reportedRatesAreReadAsBits() {
        #expect(UniFiRate.bitsPerSecond(reported: 1_000) == 1_000)
        #expect(UniFiRate.bitsPerSecond(reported: 0) == 0)
        #expect(UniFiRate.bitsPerSecond(reported: -1) == nil)
        #expect(UniFiRate.bitsPerSecond(reported: nil) == nil)
    }
}

@Suite(.timeLimit(.minutes(1))) struct UniFiReplayTests {
    @Test func aWholeCycleRunsFromRecordedFilesWithoutNetwork() async throws {
        let directory = try #require(Bundle.module.url(forResource: "Fixtures/UniFi", withExtension: nil))
        let transport = UniFiReplayTransport(directory: directory)
        let client = UniFiClient(
            baseURL: UniFiConfig(host: "console.example.test").baseURL, apiKey: { .success("demo") },
            transport: transport)
        let snapshot = try await UniFiFetcher(client: client, trust: { transport.trustState }).fetch().get()
        guard case .value(let internet) = snapshot.internet else {
            Issue.record("no Internet section: \(snapshot)")
            return
        }
        #expect(internet.download?.bitsPerSecond == 34_000_000)
    }

    @Test func theDemoShowsTheDevicesWithTheirOwnUptimes() async throws {
        let directory = try #require(Bundle.module.url(forResource: "Fixtures/UniFi", withExtension: nil))
        let transport = UniFiReplayTransport(directory: directory)
        let client = UniFiClient(
            baseURL: UniFiConfig(host: "console.example.test").baseURL, apiKey: { .success("demo") },
            transport: transport)
        let devices = try #require(
            try await UniFiFetcher(client: client, trust: { nil }).fetch().get().devices.value)
        #expect(devices.rows.map(\.name) == ["Access Point", "AP-TEST", "Old Switch", "Gateway", "Office AP"])
        #expect(devices.rows.suffix(2).map(\.statusText) == ["1 d 2 h", "14 d 7 h"])
    }

    @Test func theDemoShowsTheClientCounts() async throws {
        let directory = try #require(Bundle.module.url(forResource: "Fixtures/UniFi", withExtension: nil))
        let transport = UniFiReplayTransport(directory: directory)
        let client = UniFiClient(
            baseURL: UniFiConfig(host: "console.example.test").baseURL, apiKey: { .success("demo") },
            transport: transport)
        let snapshot = try await UniFiFetcher(client: client, trust: { nil }).fetch().get()
        guard case .value(let clients) = snapshot.clients else {
            Issue.record("no client section: \(snapshot)")
            return
        }
        #expect(clients.pills.map(\.text) == ["5 clients", "1 wired", "2 wireless", "1 VPN"])
    }

    @Test func aMissingFileIsA404() async throws {
        let empty = FileManager.default.temporaryDirectory.appending(path: "unifi-replay-\(UUID().uuidString)")
        let url = try #require(URL(string: "https://console.example.test/proxy/network/integration/v1/sites"))
        let response = try await UniFiReplayTransport(directory: empty).send(HTTPRequest(get: url, headers: []))
        #expect(response.status == 404)
    }
}
