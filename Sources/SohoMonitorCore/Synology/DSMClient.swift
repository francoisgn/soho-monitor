import Foundation

/// One API as `SYNO.API.Info` describes it.
public struct DSMAPI: Sendable, Equatable, Decodable {
    public var path: String
    public var minVersion: Int
    public var maxVersion: Int
    /// `"JSON"`: every parameter value is sent JSON-encoded (guide p. 4, 14).
    public var requestFormat: String?

    public init(path: String, minVersion: Int, maxVersion: Int, requestFormat: String?) {
        self.path = path
        self.minVersion = minVersion
        self.maxVersion = maxVersion
        self.requestFormat = requestFormat
    }
}

/// A parameter value; encoded raw or as JSON depending on the API's `requestFormat`.
public enum DSMParameter: Sendable, Equatable {
    case string(String)
    case int(Int)
    case bool(Bool)
    case strings([String])

    func encoded(json: Bool) -> String {
        switch self {
        case .string(let value):
            guard json else { return value }
            return Self.json(value)
        case .int(let value): return String(value)
        case .bool(let value): return value ? "true" : "false"
        case .strings(let values):
            guard json else { return values.joined(separator: ",") }
            return "[" + values.map(Self.json).joined(separator: ",") + "]"
        }
    }

    private static func json(_ text: String) -> String {
        let data = (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

/// A read-only client of the DSM Web API, after Synology's "DSM Login Web API Guide" (2023-04-19): discovery with
/// `SYNO.API.Info` (always at `/webapi/entry.cgi`, p. 5), login with `SYNO.API.Auth` (`format=sid`, p. 15-16), every
/// call with `_sid` and, when the login returned one, the CSRF token (p. 4, 11, 17). Everything is a form POST: the
/// password and the session id travel in the encrypted body, never in a URL (which servers and proxies log).
///
/// The token goes in the `X-SYNO-TOKEN` header, not in the body. The guide calls it a "request parameter" and shows
/// it only in GET query strings (p. 11, 17); a DSM 7 NAS measured on 2026-11-27 (curl, same session,
/// `SYNO.Core.System` info) answered error 119 to `SynoToken` in a POST body, and success to the header (or to a query
/// string, which would put the secrets in the URL).
///
/// The session lives in memory only. A session error (105, 106, 107, 119) gets one fresh login and one retry; an
/// auth error never retries. Concurrent calls share one login. The discovery is shared through `DSMSessionStore`; an
/// error it could explain gets one new discovery and one retry.
public actor DSMClient {
    public static let infoPath = "entry.cgi"
    /// The version the guide recommends (p. 15), used when the NAS supports it.
    static let preferredAuthVersion = 6
    static let minimumAuthVersion = 3
    /// Seconds a login may take: the recorded NAS answered a v6 login in 3.8 s (a v7 one in 29 s), above what
    /// other calls need.
    public static let loginTimeout: TimeInterval = 30

    private struct Session: Equatable {
        var sid: String
        var synoToken: String?
        /// Where it was opened, for the logout: it must not need a discovery.
        var authPath: String
        var authVersion: Int
    }

    private let baseURL: URL
    private let account: String
    private let password: @Sendable () async -> Result<String, DSMError>
    private let transport: any HTTPTransport
    private let sessionName: String

    private let store: DSMSessionStore
    /// APIs already discovered again after an error, until a call succeeds: a persistent error costs one discovery.
    private var rediscovered: Set<String> = []
    private var session: Session?
    private var loginTask: Task<Session, any Error>?
    /// Set by `close()`: no call, discovery or login is sent any more, and a login that was in flight is logged out.
    private var closed = false
    /// Closed, or quitting started (also covers a client made while it does).
    private var isClosed: Bool { closed || store.isQuitting }
    /// True while the login request is on the wire: the NAS may be opening a session.
    private var loginSent = false
    /// The logouts running, chained.
    private var ending: Task<Void, Never>?

    /// `password` is asked for at each login only (lazily: no Keychain read before a request is needed).
    public init(
        baseURL: URL, account: String, password: @escaping @Sendable () async -> Result<String, DSMError>,
        transport: any HTTPTransport, sessionName: String = "soho-monitor", store: DSMSessionStore = DSMSessionStore()
    ) {
        self.baseURL = baseURL
        self.account = account
        self.password = password
        self.transport = transport
        self.sessionName = sessionName
        self.store = store
        store.register(self)
    }

    /// The descriptions of these APIs, from the cache or one `SYNO.API.Info` query for the missing ones. An API the
    /// NAS does not list is absent from the result.
    public func apis(_ names: [String]) async throws(DSMError) -> [String: DSMAPI] {
        var known = store.apis(of: baseURL)
        let missing = names.filter { known[$0] == nil }
        if !missing.isEmpty {
            let request = HTTPRequest(
                url: url(path: Self.infoPath),
                fields: [
                    ("api", "SYNO.API.Info"), ("version", "1"), ("method", "query"),
                    ("query", missing.joined(separator: ",")),
                ])
            let data = try await send(request, api: "SYNO.API.Info")
            let found = try DSMEnvelope.data([String: DSMAPI].self, from: data, api: "SYNO.API.Info")
            store.remember(found, of: baseURL)
            known.merge(found) { _, new in new }
        }
        return known.filter { names.contains($0.key) }
    }

    /// Logs in now if there is no session (`Test connection`).
    public func login() async throws(DSMError) {
        _ = try await currentSession()
    }

    /// For good: logs out and refuses every later call (`.closed`). A call already running when it is closed cannot
    /// leave a session open: a login that completes afterwards is logged out at once (a replaced poller's last cycle).
    public func close() async {
        closed = true
        await logout()
    }

    /// `close`, then waits for a login already sent, so that its session is logged out too (quitting). A login not
    /// sent yet is not waited for: it never is.
    func closeAndWait() async {
        closed = true
        if loginSent, let loginTask { _ = await loginTask.result }
        // Off the LAN, say: the logout would only hold the exit, and DSM expires the session.
        if store.isSilent(baseURL) { session = nil }
        await logout()
    }

    /// Ends the session on the NAS (best effort) and forgets it. Returns once that logout, and any already running,
    /// ended.
    public func logout() async {
        let previous = ending
        guard let ended = session else {
            await previous?.value
            return
        }
        session = nil
        let request = sessionRequest(
            url: url(path: ended.authPath),
            fields: [("api", "SYNO.API.Auth"), ("version", String(ended.authVersion)), ("method", "logout")], ended)
        let task = Task {
            await previous?.value
            _ = try? await self.send(request, api: "SYNO.API.Auth")
        }
        ending = task
        await task.value
    }

    /// Calls a method and returns the raw response body (the documented envelope, `success: true`).
    public func call(_ api: String, version: Int, method: String, parameters: [String: DSMParameter] = [:])
        async throws(DSMError) -> Data
    {
        // The session first: without a saved password nothing at all is sent, not even the discovery.
        _ = try await currentSession()
        do throws(DSMError) {
            let data = try await attempt(api, version: version, method: method, parameters)
            rediscovered.remove(api)
            return data
        } catch  where Self.mayBeStaleDiscovery(error) && !rediscovered.contains(api) {
            rediscovered.insert(api)
            store.forgetDiscovery(of: baseURL)
            let data = try await attempt(api, version: version, method: method, parameters)
            rediscovered.remove(api)
            return data
        }
    }

    /// One call, with one fresh login and one retry on a session error.
    private func attempt(_ api: String, version: Int, method: String, _ parameters: [String: DSMParameter])
        async throws(DSMError) -> Data
    {
        let first = try await currentSession()
        let description = try await resolve(api, version: version)
        do throws(DSMError) {
            return try await send(api, description, version: version, method: method, parameters, first)
        } catch .api(_, let code) where DSMError.sessionCodes.contains(code) {
            // A session lost (not 105, a permission): the NAS may have restarted on another DSM.
            if code != 105 { store.forgetDiscovery(of: baseURL) }
            let fresh = try await renewSession(replacing: first)
            let again = try await resolve(api, version: version)
            do throws(DSMError) {
                return try await send(api, again, version: version, method: method, parameters, fresh)
            } catch .api(_, let code) where DSMError.sessionCodes.contains(code) {
                throw code == 105 ? .permissionDenied : .sessionLost(code: code)
            }
        }
    }

    /// Errors a discovery gone stale (another path or version since a DSM update) could explain: 102 no such API, 103
    /// no such method, 104 version not supported (guide p. 8-9), or nothing at the path (HTTP 404).
    static func mayBeStaleDiscovery(_ error: DSMError) -> Bool {
        switch error {
        case .api(_, let code): (102...104).contains(code)
        case .invalidResponse(let detail): detail == "HTTP 404"
        default: false
        }
    }

    /// Calls a method and decodes its `data` object.
    public func call<T: Decodable>(
        _ api: String, version: Int, method: String, parameters: [String: DSMParameter] = [:], as type: T.Type
    ) async throws(DSMError) -> T {
        let body = try await call(api, version: version, method: method, parameters: parameters)
        return try DSMEnvelope.data(type, from: body, api: "\(api) \(method)")
    }

    // MARK: Session

    private func currentSession() async throws(DSMError) -> Session {
        if isClosed { throw .closed }
        if let session { return session }
        return try await renewSession(replacing: nil)
    }

    /// A new session, unless another call already replaced `stale` (compare-and-set, L35): then that one.
    private func renewSession(replacing stale: Session?) async throws(DSMError) -> Session {
        if isClosed { throw .closed }
        if let session, session != stale { return session }
        session = nil
        let task: Task<Session, any Error>
        if let loginTask {
            task = loginTask
        } else {
            task = Task { try await self.openSession() }
            loginTask = task
        }
        let result = await task.result
        if loginTask == task { loginTask = nil }
        switch result {
        case .success(let fresh):
            if isClosed { throw .closed }
            return fresh
        case .failure(let error):
            throw (error as? DSMError) ?? .invalidResponse("login failed")
        }
    }

    /// The login task's work: the session is stored once, here, and logged out at once if the client was closed.
    private func openSession() async throws -> Session {
        defer { loginSent = false }
        let fresh = try await performLogin()
        session = fresh
        if isClosed {
            await logout()
            throw DSMError.closed
        }
        return fresh
    }

    private func performLogin() async throws(DSMError) -> Session {
        let password = try await self.password().get()
        do throws(DSMError) {
            do throws(DSMError) {
                return try await sendLogin(password: password)
            } catch  where Self.mayBeStaleDiscovery(error) {
                store.forgetDiscovery(of: baseURL)
                return try await sendLogin(password: password)
            }
        } catch .api(_, let code) {
            throw DSMError.login(code: code)
        }
    }

    private func sendLogin(password: String) async throws(DSMError) -> Session {
        // Also before the discovery: the retry of a refused login must not ask for one once quitting.
        if isClosed { throw .closed }
        let auth = try await authAPI()
        var fields = [
            ("api", "SYNO.API.Auth"), ("version", String(auth.version)), ("method", "login"), ("account", account),
            ("passwd", password), ("session", sessionName), ("format", "sid"),
        ]
        if auth.version >= 6 { fields.append(("enable_syno_token", "yes")) }
        var request = HTTPRequest(url: url(path: auth.path), fields: fields)
        request.timeout = Self.loginTimeout
        if isClosed { throw .closed }
        loginSent = true
        let data = try await send(request, api: "SYNO.API.Auth")
        struct LoginData: Decodable {
            var sid: String
            var synotoken: String?
        }
        guard let login = try? DSMEnvelope.data(LoginData.self, from: data, api: "SYNO.API.Auth"),
            !login.sid.isEmpty
        else { throw .invalidResponse("SYNO.API.Auth login: no session id") }
        return Session(
            sid: login.sid, synoToken: login.synotoken.flatMap { $0.isEmpty ? nil : $0 }, authPath: auth.path,
            authVersion: auth.version)
    }

    private func authAPI() async throws(DSMError) -> (path: String, version: Int) {
        guard let auth = try await apis(["SYNO.API.Auth"])["SYNO.API.Auth"] else {
            throw .apiUnavailable("SYNO.API.Auth")
        }
        let range = auth.minVersion...auth.maxVersion
        if range.contains(Self.preferredAuthVersion) { return (auth.path, Self.preferredAuthVersion) }
        guard auth.maxVersion >= Self.minimumAuthVersion else { throw .apiUnavailable("SYNO.API.Auth v3+") }
        return (auth.path, auth.maxVersion)
    }

    /// `_sid` in the body, the token in its header: DSM 7 answers 119 to a body `SynoToken` (see the `DSMClient` doc).
    private func sessionRequest(url: URL, fields: [(String, String)], _ session: Session) -> HTTPRequest {
        var request = HTTPRequest(url: url, fields: fields + [("_sid", session.sid)])
        if let token = session.synoToken { request.headers = [(name: Self.tokenHeader, value: token)] }
        return request
    }

    static let tokenHeader = "X-SYNO-TOKEN"

    // MARK: Requests

    private func resolve(_ api: String, version: Int) async throws(DSMError) -> DSMAPI {
        guard let description = try await apis([api])[api] else { throw .apiUnavailable(api) }
        guard (description.minVersion...description.maxVersion).contains(version) else {
            throw .apiUnavailable("\(api) v\(version)")
        }
        return description
    }

    private func send(
        _ api: String, _ description: DSMAPI, version: Int, method: String, _ parameters: [String: DSMParameter],
        _ session: Session
    ) async throws(DSMError) -> Data {
        let json = description.requestFormat?.uppercased() == "JSON"
        let encoded = parameters.sorted { $0.key < $1.key }.map { ($0.key, $0.value.encoded(json: json)) }
        let request = sessionRequest(
            url: url(path: description.path),
            fields: [("api", api), ("version", String(version)), ("method", method)] + encoded, session)
        return try await send(request, api: api)
    }

    /// Sends and checks the envelope; returns the whole body. `success: false` becomes `.api(name, code)`.
    private func send(_ request: HTTPRequest, api: String) async throws(DSMError) -> Data {
        let response: HTTPResponse
        do throws(TransportError) {
            response = try await transport.send(request)
            store.record(answered: true, by: baseURL)
        } catch {
            // Gone or restarting: what it serves may differ when it is back.
            if case .unreachable = error {
                store.record(answered: false, by: baseURL)
                store.forgetDiscovery(of: baseURL)
            }
            switch error {
            case .unreachable(let reason): throw .unreachable(reason)
            case .tls(let failure): throw .tls(failure)
            case .failed(let reason): throw .unreachable(reason)
            }
        }
        guard response.status == 200 else { throw .invalidResponse("HTTP \(response.status)") }
        try DSMEnvelope.check(response.body, api: api)
        return response.body
    }

    private func url(path: String) -> URL {
        baseURL.appending(path: "webapi").appending(path: path)
    }
}

extension DSMError {
    /// How the poller treats it: stop on credentials (or a Keychain that refuses: no prompt storm), back off on the
    /// rest.
    public var remoteFailure: RemoteFailure {
        switch self {
        case .needsSetup: return .needsSetup
        case .unreachable(let reason): return .unreachable(reason)
        case .keychain: return .authFailed(message)
        default: return isAuthFailure ? .authFailed(message) : .failed(message)
        }
    }
}
