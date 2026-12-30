import Foundation
import Testing

@testable import SohoMonitorCore

@Suite struct UniFiConfigTests {
    private static let disk = """
        disk:
          categories:
            - group: Apps
              paths: [/Applications]

        """

    private func parse(_ unifi: String) throws(ConfigError) -> ConfigLoadResult {
        try ConfigParser.parse(Self.disk + unifi, home: "/Users/me", directoryExists: { _ in true })
    }

    private func issues(_ unifi: String) -> [ConfigIssue] {
        do {
            _ = try parse(unifi)
            return []
        } catch {
            return error.issues
        }
    }

    @Test func noSectionLeavesTheModuleOff() throws {
        #expect(try parse("").config.unifi == nil)
    }

    @Test func minimalSectionGetsDefaults() throws {
        let result = try parse("unifi:\n  host: console.example.test")
        #expect(result.warnings.isEmpty)
        let config = try #require(result.config.unifi)
        #expect(config == UniFiConfig(host: "console.example.test"))
        #expect(config.keychainItem == "unifi")
        #expect(config.tls == .systemTrust)
        #expect(config.intervalSeconds == 30)
        #expect(config.baseURL.absoluteString == "https://console.example.test:443")
    }

    @Test func everyKeyIsRead() throws {
        let result = try parse(
            """
            unifi:
              host: 192.0.2.1
              keychain_item: console-home
              interval_seconds: 120
              tls:
                allow_self_signed: true
            """)
        #expect(result.warnings.isEmpty)
        #expect(
            result.config.unifi
                == UniFiConfig(
                    host: "192.0.2.1", keychainItem: "console-home", tls: .allowSelfSigned, intervalSeconds: 120))
    }

    @Test(arguments: [
        ("unifi: 3", "unifi"), ("unifi:\n  interval_seconds: 60", "unifi.host"),
        ("unifi:\n  host: https://console.example.test", "unifi.host"),
        ("unifi:\n  host: a.test\n  interval_seconds: 29", "unifi.interval_seconds"),
        ("unifi:\n  host: a.test\n  interval_seconds: 86401", "unifi.interval_seconds"),
        ("unifi:\n  host: a.test\n  keychain_item: \"\"", "unifi.keychain_item"),
        ("unifi:\n  host: a.test\n  tls:\n    allow_self_signed: maybe", "unifi.tls.allow_self_signed"),
    ])
    func invalidValuesAreReportedAtTheirKey(yaml: String, keyPath: String) {
        #expect(issues(yaml).map(\.keyPath) == [keyPath])
    }

    @Test func aKeyInTheFileIsRefusedWithoutEchoingIt() {
        let found = issues("unifi:\n  host: a.test\n  api_key: VERY-SECRET")
        #expect(found.map(\.keyPath) == ["unifi.api_key"])
        #expect(!found.contains { $0.description.contains("VERY-SECRET") })
    }

    @Test func anUnknownKeyIsAWarning() throws {
        #expect(try parse("unifi:\n  host: a.test\n  colour: red").warnings.map(\.keyPath) == ["unifi.colour"])
    }
}
