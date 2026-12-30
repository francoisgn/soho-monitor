import Foundation

/// Why a UniFi Network API exchange failed. The API document (v11.0.97) describes the error body but lists no status or
/// code: only the HTTP status is used. Messages never contain the API key, a URL or an id.
public enum UniFiError: Error, Sendable, Equatable {
    /// No API key in the Keychain for this module: nothing was sent.
    case needsSetup
    case keychain(SecretStoreError)
    /// DNS failure, connection refused, timeout, no route: the console cannot be reached from here.
    case unreachable(String)
    /// The certificate was refused by the configured `TLSPolicy`; nothing was sent.
    case tls(TLSFailure)
    /// 401 or 403: the key is invalid, or not allowed to read this.
    case authFailed(status: Int)
    /// 404: the console's Network application is older than the endpoint (`since`: see `UniFiEndpoint`).
    case unsupported(endpoint: String, since: String)
    /// 429. `retryAfter`: what is left of the wait the console asked for, during which the client sends nothing.
    case rateLimited(retryAfter: Duration?)
    /// 5xx.
    case serverError(status: Int)
    /// The configured site is not on the console; nil: no site was named and the console lists none.
    case siteNotFound(String?, available: [String])
    /// Another HTTP status, or not the documented JSON.
    case invalidResponse(String)

    public var message: String {
        switch self {
        case .needsSetup: "no API key saved: set up the credentials"
        case .keychain(let error): error.message
        case .unreachable(let reason): "unreachable (\(reason))"
        case .tls(let failure): failure.message
        case .authFailed(403): "the API key is not allowed to read this (HTTP 403)"
        case .authFailed(let status): "the console refused the API key (HTTP \(status))"
        case .unsupported(let endpoint, let since):
            "the console does not have \(endpoint) (HTTP 404): documented from UniFi Network \(since)"
        case .rateLimited: "the console limits the number of requests (HTTP 429)"
        case .serverError(let status): "the console failed to answer (HTTP \(status))"
        case .siteNotFound(nil, _): "the console lists no site for this API key"
        case .siteNotFound(let name?, let available):
            available.isEmpty
                ? "site \"\(name)\" (unifi.site) not found: the console lists no site for this API key"
                : "site \"\(name)\" (unifi.site) not found on the console; available: "
                    + available.joined(separator: ", ")
        case .invalidResponse(let detail): "unexpected answer from the console (\(detail))"
        }
    }

    /// How the poller treats it: stop on a refused key (or a Keychain that refuses: no prompt storm), back off on the
    /// rest.
    public var remoteFailure: RemoteFailure {
        switch self {
        case .needsSetup: .needsSetup
        case .unreachable(let reason): .unreachable(reason)
        case .authFailed, .keychain: .authFailed(message)
        default: .failed(message)
        }
    }
}
