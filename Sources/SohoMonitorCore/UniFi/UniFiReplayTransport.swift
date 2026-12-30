import Foundation

/// Answers the UniFi card's calls from recorded response files, never from the network: for screenshots and demos of
/// the card (`SOHO_MONITOR_UNIFI_DEMO`, README), with the anonymised fixtures of the tests. A call without its file
/// gets a 404, as from a console that lacks the endpoint.
public final class UniFiReplayTransport: HTTPTransport {
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public var trustState: TLSTrustState? { .trusted }

    public func send(_ request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
        // The last part of the path names the resource: "sites", "devices", "latest" (a device's statistics).
        let resource = request.url.lastPathComponent
        let name = resource == "latest" ? "device-statistics" : resource
        guard let data = try? Data(contentsOf: directory.appending(path: "\(name).json")) else {
            return HTTPResponse(status: 404, body: Data())
        }
        return HTTPResponse(status: 200, body: data)
    }
}
