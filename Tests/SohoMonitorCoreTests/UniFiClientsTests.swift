import Foundation
import Testing

@testable import SohoMonitorCore

@Suite struct UniFiClientsTests {
    private func types(wired: Int = 0, wireless: Int = 0, vpn: Int = 0, teleport: Int = 0, other: Int = 0) -> [String] {
        [("WIRED", wired), ("WIRELESS", wireless), ("VPN", vpn), ("TELEPORT", teleport), ("SOMETHING_NEW", other)]
            .flatMap { Array(repeating: $0.0, count: $0.1) }
    }

    @Test func threeWiredAndFiveWirelessReadEightThreeFive() {
        let clients = UniFiClients(types: types(wired: 3, wireless: 5), total: 8)
        #expect(clients.pills.map(\.text) == ["8 clients", "3 wired", "5 wireless"])
        #expect(clients.pills[0].help == "All connected clients")
        #expect(clients.note == nil)
    }

    @Test func vpnHasItsPillAndTheTooltipSaysWhatTheTotalHoldsBesides() {
        let clients = UniFiClients(types: types(wired: 1, wireless: 1, vpn: 2, teleport: 1, other: 3), total: 8)
        #expect(clients.pills.map(\.text) == ["8 clients", "1 wired", "1 wireless", "2 VPN"])
        #expect(clients.pills[0].help == "All connected clients, including 2 VPN, 1 Teleport, 3 of another type")
    }

    @Test func oneClientAndNone() {
        #expect(UniFiClients(types: ["WIRED"], total: 1).pills.first?.text == "1 client")
        #expect(
            UniFiClients(types: [], total: 0).pills.map(\.text) == ["0 clients", "0 wired", "0 wireless"])
    }

    @Test func aCutListKeepsTheTotalAndMarksTheSplitAsALowerBound() {
        let clients = UniFiClients(types: types(wired: 3, wireless: 5, vpn: 1), total: 40)
        #expect(clients.pills.map(\.text) == ["40 clients", "≥ 3 wired", "≥ 5 wireless", "≥ 1 VPN"])
        #expect(clients.pills[1].spoken == "at least 3 wired")
        #expect(clients.pills[0].help == "All connected clients, including at least 1 VPN")
        #expect(clients.note == "Split counted on the first 9 of 40 clients")
    }

    /// The list grew while it was read: the pills still add up.
    @Test func aListLongerThanItsAnnouncedTotalCountsWhatWasRead() {
        let clients = UniFiClients(types: types(wired: 3), total: 2)
        #expect(clients.total == 3)
        #expect(clients.note == nil)
    }
}

@Suite(.timeLimit(.minutes(1))) struct UniFiClientsFetchTests {
    private let transport = UniFiStubTransport()
    private let devices = "/v1/sites/\(UniFiFixtures.id(1))/devices"
    private let clients = "/v1/sites/\(UniFiFixtures.id(1))/clients"

    private func fetcher(maxPages: Int = UniFiClient.defaultMaxPages, historyCapacity: Int = 120) throws
        -> UniFiFetcher
    {
        try transport.on("/v1/sites", fixture: "sites")
        transport.on(devices, status: 200, body: #"{"totalCount":0,"data":[]}"#)
        let client = UniFiClient(
            baseURL: URL(string: "https://console.example.test")!, apiKey: { .success("KEY") }, transport: transport,
            maxPages: maxPages)
        return UniFiFetcher(client: client, trust: { nil }, historyCapacity: historyCapacity)
    }

    private static func list(_ types: [String]) -> Result<HTTPResponse, TransportError> {
        let items = types.map { #"{"type":"\#($0)"}"# }.joined(separator: ",")
        let body = #"{"totalCount":\#(types.count),"data":[\#(items)]}"#
        return .success(HTTPResponse(status: 200, body: Data(body.utf8)))
    }

    private var clientRequests: [HTTPRequest] { transport.requests.filter { $0.url.path.hasSuffix("/clients") } }

    private func section(_ fetcher: UniFiFetcher) async throws -> UniFiClients {
        let snapshot = try await fetcher.fetch().get()
        guard case .value(let value) = snapshot.clients else {
            Issue.record("no client section: \(snapshot)")
            throw UniFiError.needsSetup
        }
        return value
    }

    @Test func oneUnfilteredRequestGivesEveryCount() async throws {
        let fetcher = try fetcher()
        transport.on(clients, Self.list(["WIRED", "WIRELESS", "WIRELESS", "VPN", "TELEPORT"]))
        let counts = try await section(fetcher)
        #expect(counts.total == 5)
        #expect(counts.wired == 1)
        #expect(counts.wireless == 2)
        #expect(counts.history == [5])
        #expect(clientRequests.count == 1)
        #expect(clientRequests.first?.url.query()?.contains("filter") == false)
    }

    @Test func thePageCapLeavesAnExactTotal() async throws {
        let fetcher = try fetcher(maxPages: 2)
        transport.on(clients, UniFiFixtures.clientPage(count: 200, offset: 0, total: 1000))
        let counts = try await section(fetcher)
        #expect(counts.total == 1000)
        #expect(counts.wired == 400)
        #expect(counts.history == [1000])
        #expect(counts.note == "Split counted on the first 400 of 1000 clients")
        #expect(clientRequests.count == 2)
    }

    @Test func theHistoryOfTheTotalKeepsTheLastSamples() async throws {
        let fetcher = try fetcher(historyCapacity: 2)
        transport.on(clients, Self.list(["WIRED"]), Self.list([]), Self.list(["WIRED", "VPN"]))
        _ = await fetcher.fetch()
        _ = await fetcher.fetch()
        #expect(try await section(fetcher).history == [0, 2])
    }

    @Test(arguments: [403, 404, 500])
    func aRefusedListCostsOnlyTheSection(status: Int) async throws {
        let fetcher = try fetcher()
        transport.on(clients, status: status)
        let snapshot = try await fetcher.fetch().get()
        guard case .unavailable(let reason) = snapshot.clients else {
            Issue.record("expected an unavailable section: \(snapshot)")
            return
        }
        #expect(reason.contains("\(status)"))
        #expect(snapshot.devices.value != nil)
    }

    @Test func aRefusedKeyOrAGoneConsoleEndsTheCycle() async throws {
        let fetcher = try fetcher()
        transport.on(clients, status: 401)
        #expect(await fetcher.fetch() == .failure(.authFailed(UniFiError.authFailed(status: 401).message)))
        transport.on(clients, .failure(.unreachable("timed out")))
        #expect(await fetcher.fetch() == .failure(.unreachable("timed out")))
    }
}
