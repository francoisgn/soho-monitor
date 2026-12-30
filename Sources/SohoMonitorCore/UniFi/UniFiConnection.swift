import Foundation

/// Glue between the Keychain and `UniFiClient`.
public enum UniFiConnection {
    /// The API key for `UniFiClient`, read through the session cache: no item is `.needsSetup` (and the client sends
    /// nothing), a Keychain error is reported as such.
    public static func apiKey(item: String, secrets: SecretCache) -> @Sendable () async -> Result<String, UniFiError> {
        {
            do throws(SecretStoreError) {
                guard let secret = try secrets.secret(for: item) else { return .failure(.needsSetup) }
                return .success(secret)
            } catch {
                return .failure(.keychain(error))
            }
        }
    }

    /// A transport for this console: its host and TLS policy.
    public static func transport(for config: UniFiConfig) -> URLSessionTransport {
        URLSessionTransport(host: config.host, port: UniFiConfig.port, policy: config.tls)
    }
}
