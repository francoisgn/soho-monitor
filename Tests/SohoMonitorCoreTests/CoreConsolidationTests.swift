import Foundation
import Testing

@testable import SohoMonitorCore

/// The merged implementations of #112: one level type, one duration split, one DSM envelope.
@Suite struct CoreConsolidationTests {
    @Test func levelsOrderFromNormalToCritical() {
        #expect(MetricLevel.normal < .warning)
        #expect(MetricLevel.warning < .critical)
        #expect(MetricLevel.critical > .normal)
        #expect([MetricLevel.critical, .normal, .warning].sorted() == [.normal, .warning, .critical])
        #expect(max(UsageSeverity.warning, FreeSpaceLevel.critical) == .critical)
    }

    @Test func theDomainNamesAreTheSameType() {
        #expect(UsageSeverity(server: "critical") == MetricLevel.critical)
        #expect(UsageSeverity(server: "unknown") == MetricLevel.normal)
        #expect(FreeSpaceLevel(free: 5, total: 100, warningPercent: 20, criticalPercent: 10) == MetricLevel.critical)
    }

    @Test func byteBaseDecidesTheUnit() {
        #expect(ByteFormat.short(1_073_741_824, base: .binary) == "1.0 GB")
        #expect(ByteFormat.short(1_073_741_824, base: .decimal) == "1.1 GB")
        #expect(ByteFormat.short(-1, base: .binary) == "0 MB")
    }

    @Test func durationPartsSplitMinutes() {
        #expect(DurationParts(minutes: 0) == DurationParts(minutes: -4))
        let parts = DurationParts(minutes: 2 * 1440 + 3 * 60 + 5)
        #expect((parts.days, parts.hours, parts.minutes) == (2, 3, 5))
        #expect(DurationParts(minutes: 59).hours == 0)
        #expect(DurationParts(minutes: 60).hours == 1)
    }

    @Test func envelopeErrorsKeepTheirMapping() {
        func check(_ json: String) -> DSMError? {
            do throws(DSMError) {
                try DSMEnvelope.check(Data(json.utf8), api: "SYNO.Test")
                return nil
            } catch {
                return error
            }
        }
        #expect(check(#"{"success":true,"data":{}}"#) == nil)
        #expect(check("not json") == .invalidResponse("SYNO.Test: not JSON"))
        #expect(check(#"{"data":{}}"#) == .invalidResponse("SYNO.Test: not JSON"))
        #expect(check(#"{"success":false}"#) == .invalidResponse("SYNO.Test: failure without a code"))
        #expect(check(#"{"success":false,"error":{"code":119}}"#) == .api(name: "SYNO.Test", code: 119))
    }

    @Test func envelopeDataIsDecodedFromTheSameBody() throws {
        struct Payload: Decodable { var value: Int }
        let body = Data(#"{"success":true,"data":{"value":7}}"#.utf8)
        #expect(try DSMEnvelope.data(Payload.self, from: body, api: "SYNO.Test").value == 7)
        #expect(throws: DSMError.invalidResponse("SYNO.Test: unexpected data")) {
            try DSMEnvelope.data(Payload.self, from: Data(#"{"success":true,"data":[]}"#.utf8), api: "SYNO.Test")
        }
    }
}
