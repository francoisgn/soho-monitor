import Foundation
import Synchronization
import Testing

@testable import SohoMonitorCore

@Suite(.timeLimit(.minutes(1))) struct UniFiDevicesFetchTests {
    private final class Clock: Sendable {
        private let offset = Mutex(Duration.zero)
        private let start = ContinuousClock.now

        func advance(_ duration: Duration) { offset.withLock { $0 += duration } }
        var now: ContinuousClock.Instant { start.advanced(by: offset.withLock { $0 }) }
    }

    private let transport = UniFiStubTransport()
    private let clock = Clock()
    private let devicesPath = "/v1/sites/\(UniFiFixtures.id(1))/devices"
    private let pendingPath = "/v1/pending-devices"

    private func statisticsPath(_ id: Int) -> String {
        "\(devicesPath)/\(UniFiFixtures.id(id))/statistics/latest"
    }

    private func fetcher() -> UniFiFetcher {
        let client = UniFiClient(
            baseURL: URL(string: "https://console.example.test")!, apiKey: { .success("KEY") }, transport: transport)
        let clock = clock
        return UniFiFetcher(client: client, trust: { .trusted }, now: { clock.now })
    }

    private func script(_ devices: [(id: Int, name: String, state: String)], total: Int? = nil) throws {
        try transport.on("/v1/sites", fixture: "sites")
        let data = devices.map {
            """
            {"id":"\(UniFiFixtures.id($0.id))","name":"\($0.name)","model":"M","state":"\($0.state)",\
            "features":["switching"]}
            """
        }
        let body = #"{"totalCount":\#(total ?? devices.count),"data":[\#(data.joined(separator: ","))]}"#
        // A second page, for a list that announces more than it gives.
        transport.on(
            devicesPath, .success(HTTPResponse(status: 200, body: Data(body.utf8))))
        transport.on(pendingPath, status: 200, body: #"{"totalCount":0,"data":[]}"#)
        for device in devices { uptime(device.id, seconds: device.id * 100) }
    }

    private func uptime(_ id: Int, seconds: Int) {
        transport.on(statisticsPath(id), status: 200, body: #"{"uptimeSec":\#(seconds)}"#)
    }

    private func devices(_ fetcher: UniFiFetcher) async throws -> UniFiDevices {
        try #require(try await fetcher.fetch().get().devices.value)
    }

    private var statisticsCalls: [String] {
        transport.requests.map(\.url.path).filter { $0.hasSuffix("/statistics/latest") }
            .map { String($0.split(separator: "/").dropLast(2).last!.suffix(2)) }
    }

    @Test func problemsComeFirstAndCountsFollowTheStates() async throws {
        try script([
            (11, "B online", "ONLINE"), (12, "New", "SOME_NEW_STATE"), (13, "Upd", "UPDATING"),
            (14, "Down", "OFFLINE"), (15, "A online", "ONLINE"), (16, "Lost", "CONNECTION_INTERRUPTED"),
        ])
        let found = try await devices(fetcher())
        #expect(found.rows.map(\.name) == ["Down", "Lost", "Upd", "New", "A online", "B online"])
        #expect(found.rows.map(\.level) == [.critical, .critical, .warning, .warning, .normal, .normal])
        #expect(
            found.rows.map(\.statusText) == [
                "Offline", "Connection lost", "Updating", "SOME_NEW_STATE", "25 min", "18 min",
            ])
        #expect(found.adopted == 6)
        #expect(found.pills.map(\.text) == ["6 adopted", "2 online", "1 offline", "3 other"])
        #expect(found.truncationText == nil)
        #expect(!found.isEmpty)
    }

    @Test func onlyOnlineDevicesAreAskedForTheirUptime() async throws {
        try script([(11, "A", "ONLINE"), (12, "B", "OFFLINE"), (13, "C", "SOME_NEW_STATE")])
        uptime(11, seconds: 93_784)
        let found = try await devices(fetcher())
        #expect(statisticsCalls == ["11"])
        #expect(found.rows.last?.statusText == "1 d 2 h")
        #expect(found.rows.first?.uptimeSeconds == nil)
    }

    @Test func aCycleAsksForFourUptimesAtMostAndFillsTheRestLater() async throws {
        try script((11...20).map { ($0, "D\($0)", "ONLINE") })
        let fetcher = fetcher()
        var found = try await devices(fetcher)
        #expect(statisticsCalls == ["11", "12", "13", "14"])
        #expect(found.rows.filter { $0.uptimeSeconds != nil }.count == 4)
        #expect(found.rows.last?.statusText == "Online")
        clock.advance(.seconds(30))
        _ = try await devices(fetcher)
        clock.advance(.seconds(30))
        found = try await devices(fetcher)
        #expect(statisticsCalls.count == 10)
        #expect(found.rows.allSatisfy { $0.uptimeSeconds != nil })
        clock.advance(.seconds(30))
        _ = try await devices(fetcher)
        #expect(statisticsCalls.count == 10)
    }

    @Test func anUptimeIsReadAgainAfterTenMinutesOrWhenTheDeviceCameBack() async throws {
        try script([(11, "A", "ONLINE")])
        let fetcher = fetcher()
        _ = try await devices(fetcher)
        clock.advance(.seconds(599))
        _ = try await devices(fetcher)
        #expect(statisticsCalls.count == 1)
        clock.advance(.seconds(1))
        _ = try await devices(fetcher)
        #expect(statisticsCalls.count == 2)
        try script([(11, "A", "OFFLINE")])
        #expect(try await devices(fetcher).rows.first?.uptimeSeconds == nil)
        try script([(11, "A", "ONLINE")])
        uptime(11, seconds: 7_200)
        #expect(try await devices(fetcher).rows.first?.uptimeSeconds == 7_200)
    }

    @Test func aRefusedUptimeIsSaidAndNotAskedAgainAtOnce() async throws {
        try script([(11, "A", "ONLINE")])
        transport.on(statisticsPath(11), status: 403)
        let fetcher = fetcher()
        #expect(try await devices(fetcher).uptimeNotice == "Uptime: no permission (HTTP 403)")
        let again = try await devices(fetcher)
        #expect(again.uptimeNotice != nil)
        #expect(again.rows.first?.statusText == "Online")
        #expect(statisticsCalls.count == 1)
    }

    @Test(arguments: [404, 500])
    func anyOtherRefusedUptimeIsOnlyMissing(status: Int) async throws {
        try script([(11, "A", "ONLINE")])
        transport.on(statisticsPath(11), status: status)
        let found = try await devices(fetcher())
        #expect(found.uptimeNotice == nil)
        #expect(found.rows.first?.uptimeSeconds == nil)
    }

    @Test func aDeviceThatDoesNotAnswerCostsOnlyItsUptime() async throws {
        try script([(11, "A", "ONLINE"), (12, "B", "ONLINE"), (13, "C", "OFFLINE")])
        transport.on(statisticsPath(11), .failure(.unreachable("timed out")))
        let fetcher = fetcher()
        let first = try await devices(fetcher)
        #expect(first.rows.map(\.name) == ["C", "A", "B"])
        // The other calls of this cycle wait for the next one.
        #expect(statisticsCalls == ["11"])
        let second = try await devices(fetcher)
        #expect(statisticsCalls == ["11", "12"])
        #expect(second.rows.map(\.uptimeSeconds) == [nil, nil, 1200])
    }

    @Test(arguments: [401, 429])
    func aRefusedKeyOrTooManyRequestsDuringTheUptimesEndTheCycle(status: Int) async throws {
        try script([(11, "A", "ONLINE")])
        transport.on(statisticsPath(11), status: status)
        guard case .failure = await fetcher().fetch() else {
            Issue.record("expected a failed cycle")
            return
        }
    }

    @Test func aPassingErrorKeepsTheLastReading() async throws {
        try script([(11, "A", "ONLINE")])
        let fetcher = fetcher()
        _ = try await devices(fetcher)
        clock.advance(.seconds(600))
        transport.on(statisticsPath(11), status: 500)
        #expect(try await devices(fetcher).rows.first?.uptimeSeconds == 1100)
        #expect(try await devices(fetcher).rows.first?.uptimeSeconds == 1100)
        #expect(statisticsCalls.count == 2)
    }

    @Test(arguments: [(500, [1100, 1100, nil]), (403, [nil, nil, nil])] as [(Int, [Int64?])])
    func failuresNeverExtendAReading(status: Int, shown: [Int64?]) async throws {
        try script([(11, "A", "ONLINE")])
        let fetcher = fetcher()
        _ = try await devices(fetcher)
        transport.on(statisticsPath(11), status: status)
        for expected in shown {
            clock.advance(.seconds(600))
            #expect(try await devices(fetcher).rows.first?.uptimeSeconds == expected)
        }
    }

    @Test func aReadingOlderThanThirtyMinutesIsNotShown() async throws {
        try script((11...20).map { ($0, "D\($0)", "ONLINE") })
        let fetcher = fetcher()
        for _ in 1...3 { _ = try await devices(fetcher) }
        clock.advance(.seconds(1_799))
        #expect(try await devices(fetcher).rows.count { $0.uptimeSeconds != nil } == 10)
        // A pause: the panel covered, the Mac asleep.
        clock.advance(.seconds(8 * 3600))
        for id in 11...20 { uptime(id, seconds: 60) }
        let found = try await devices(fetcher)
        #expect(found.rows.count { $0.uptimeSeconds == 60 } == 4)
        #expect(found.rows.count { $0.uptimeSeconds == nil } == 6)
    }

    @Test func theOldestReadingsAreRefreshedFirst() async throws {
        let late = (15...18).map { ($0, "D\($0)", "ONLINE") }
        let early = (11...14).map { ($0, "D\($0)", "ONLINE") }
        let fetcher = fetcher()
        // 15 to 18 are read first, then 11 to 14, listed before them, a minute later.
        try script((11...14).map { ($0, "D\($0)", "OFFLINE") } + late)
        _ = try await devices(fetcher)
        clock.advance(.seconds(60))
        try script(early + late)
        _ = try await devices(fetcher)
        clock.advance(.seconds(600))
        _ = try await devices(fetcher)
        #expect(Array(statisticsCalls.suffix(4)) == ["15", "16", "17", "18"])
    }

    @Test func aNewFirmwareForgetsTheReadingAndTheUpdateMarkFollowsTheList() async throws {
        try script([(11, "A", "ONLINE")])
        func list(_ version: String, updatable: Bool) {
            transport.on(
                devicesPath, status: 200,
                body: """
                    {"totalCount":1,"data":[{"id":"\(UniFiFixtures.id(11))","name":"A","model":"M","state":"ONLINE",\
                    "features":[],"firmwareVersion":"\(version)","firmwareUpdatable":\(updatable)}]}
                    """)
        }
        let fetcher = fetcher()
        list("1", updatable: true)
        #expect(try await devices(fetcher).rows.first?.firmwareUpdatable == true)
        uptime(11, seconds: 60)
        list("2", updatable: false)
        let row = try #require(try await devices(fetcher).rows.first)
        #expect(row.uptimeSeconds == 60)
        #expect(row.firmwareUpdatable == false)
        #expect(row.firmwareVersion == "2")
        #expect(statisticsCalls.count == 2)
    }

    @Test func theDetailNamesAnUnknownStateAndAnAvailableUpdate() {
        func row(_ state: String, updatable: Bool?) -> UniFiDeviceRow {
            UniFiDeviceRow(name: "A", model: "M", state: state, firmwareUpdatable: updatable)
        }
        #expect(row("NEW_ONE", updatable: nil).detail == "A, M, unknown state NEW_ONE")
        #expect(row("OFFLINE", updatable: true).detail == "A, M, Offline, firmware update available")
        #expect(row("OFFLINE", updatable: false).detail == "A, M, Offline")
    }

    @Test func aListThatGivesNoneOfItsDevicesIsNotAnEmptySite() {
        let devices = UniFiDevices(adopted: [], total: 3)
        #expect(!devices.isEmpty)
        #expect(devices.truncationText == "Showing first 0 of 3 devices")
    }

    @Test func aCutPendingListSaysSo() async throws {
        try script([(11, "A", "ONLINE")])
        transport.on(
            pendingPath,
            .success(
                HTTPResponse(
                    status: 200,
                    body: Data(
                        """
                        {"totalCount":2,"data":[{"model":"AP-NEW","state":"PENDING_ADOPTION",\
                        "adoptionTargetSiteIds":["\(UniFiFixtures.id(1))"]}]}
                        """.utf8))),
            .success(HTTPResponse(status: 200, body: Data(#"{"totalCount":2,"data":[]}"#.utf8))))
        let found = try await devices(fetcher())
        #expect(found.pendingNotice == "Pending adoption: list cut short, there may be more")
    }

    @Test func onlyThisSitesPendingDevicesAreListedAfterTheCriticalOnes() async throws {
        try script([(11, "Down", "OFFLINE"), (12, "Fine", "ONLINE")])
        transport.on(
            pendingPath, status: 200,
            body: """
                {"totalCount":2,"data":[
                {"model":"AP-NEW","state":"PENDING_ADOPTION","adoptionTargetSiteIds":["\(UniFiFixtures.id(1))"]},
                {"model":"ELSEWHERE","state":"PENDING_ADOPTION","adoptionTargetSiteIds":["\(UniFiFixtures.id(2))"]}]}
                """)
        let found = try await devices(fetcher())
        #expect(found.rows.map(\.name) == ["Down", "AP-NEW", "Fine"])
        #expect(found.rows[1].statusText == "Pending adoption")
        #expect(found.rows[1].level == .warning)
        #expect(found.adopted == 2)
        #expect(found.pills.map(\.text) == ["2 adopted", "1 online", "1 offline", "1 pending"])
    }

    @Test func aConsoleWithoutPendingDevicesSaysNothing() async throws {
        try script([(11, "A", "ONLINE")])
        transport.on(pendingPath, status: 404)
        let found = try await devices(fetcher())
        #expect(found.pendingNotice == nil)
        #expect(found.pills.map(\.text) == ["1 adopted", "1 online", "0 offline"])
    }

    @Test func aRefusedPendingListIsSaid() async throws {
        try script([(11, "A", "ONLINE")])
        transport.on(pendingPath, status: 403)
        #expect(try await devices(fetcher()).pendingNotice == "Pending adoption: no permission (HTTP 403)")
        transport.on(pendingPath, status: 500)
        #expect(try await devices(fetcher()).pendingNotice?.hasPrefix("Pending adoption: ") == true)
    }

    @Test func anEmptySiteAndACutListSaySo() async throws {
        try script([])
        #expect(try await devices(fetcher()).isEmpty)
        try script([(11, "A", "ONLINE")], total: 3)
        transport.on(
            devicesPath,
            .success(
                HTTPResponse(
                    status: 200,
                    body: Data(
                        #"{"totalCount":3,"data":[{"id":"\#(UniFiFixtures.id(11))","name":"A","model":"M","state":"ONLINE","features":[]}]}"#
                            .utf8))),
            .success(HTTPResponse(status: 200, body: Data(#"{"totalCount":3,"data":[]}"#.utf8))))
        let found = try await devices(fetcher())
        #expect(found.truncationText == "Showing first 1 of 3 devices")
        #expect(found.adopted == 3)
    }

    @Test func theCardShowsEightRowsAndSaysWhatItHides() async throws {
        try script((11...20).map { ($0, "D\($0)", $0 < 20 ? "OFFLINE" : "ONLINE") })
        let found = try await devices(fetcher())
        #expect(found.visibleRows.count == 8)
        #expect(found.hiddenText == "and 2 more, 1 not online")
        try script([(11, "A", "ONLINE")])
        #expect(try await devices(fetcher()).hiddenText == nil)
    }
}
