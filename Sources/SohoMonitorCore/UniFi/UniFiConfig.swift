import Foundation
import Yams

/// `unifi:` section: one UniFi console reached through the Network integration API, over HTTPS only. The API key is
/// never in the file: it lives in the Keychain under `keychain_item` (`SecretStore`).
public struct UniFiConfig: Sendable, Equatable {
    static let port = 443
    public static let defaultKeychainItem = "unifi"
    /// Polling floor, also the default.
    public static let minimumIntervalSeconds = 30
    public static let maximumIntervalSeconds = 86_400

    public var host: String
    /// Account name of the Keychain item (service `soho-monitor`) that holds the API key.
    public var keychainItem: String
    public var tls: TLSPolicy
    public var intervalSeconds: Int

    public init(
        host: String, keychainItem: String = defaultKeychainItem, tls: TLSPolicy = .systemTrust,
        intervalSeconds: Int = minimumIntervalSeconds
    ) {
        self.host = host
        self.keychainItem = keychainItem
        self.tls = tls
        self.intervalSeconds = intervalSeconds
    }

    /// `https://host:443`; the host was validated when the file was read.
    public var baseURL: URL {
        SynologyConfig.baseURL(host: host, port: Self.port) ?? URL(fileURLWithPath: "/")
    }
}

extension Reader {
    mutating func readUniFi(_ node: Node) -> UniFiConfig? {
        guard case .mapping(let mapping) = node else {
            error(node, "unifi", "expected a mapping (host, keychain_item, tls, interval_seconds)")
            return nil
        }
        refuseSecrets(in: mapping, at: "unifi")
        let keys = entries(
            mapping, at: "unifi",
            known: Self.secretKeys.union(["host", "keychain_item", "tls", "interval_seconds"]))
        let errorCount = errors.count

        let host = nonEmptyString(keys["host"])
        if let host {
            if !Self.isPlainHost(host) {
                error(
                    keys["host"], "unifi.host",
                    "must be a host name or IP address only (no scheme, port or path): the app always uses https")
            }
        } else {
            error(keys["host"] ?? node, "unifi.host", "required: the UniFi console's host name or IP address")
        }
        var config = UniFiConfig(host: host ?? "")
        if let node = keys["keychain_item"] {
            if let value = nonEmptyString(node) {
                config.keychainItem = value
            } else {
                error(node, "unifi.keychain_item", "must be a non-empty string")
            }
        }
        if let node = keys["interval_seconds"] {
            let range = UniFiConfig.minimumIntervalSeconds...UniFiConfig.maximumIntervalSeconds
            if let value = wholeNumber(node), range.contains(value) {
                config.intervalSeconds = value
            } else {
                error(
                    node, "unifi.interval_seconds",
                    "must be a whole number of seconds, at least \(range.lowerBound) (polling floor) and at most "
                        + "\(range.upperBound)")
            }
        }
        if let node = keys["tls"], let tls = readTLS(node, at: "unifi.tls") { config.tls = tls }
        return errors.count == errorCount ? config : nil
    }
}
