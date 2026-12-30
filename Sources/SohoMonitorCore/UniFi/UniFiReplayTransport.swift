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
        let names =
            resource == "latest"
            // `.../devices/<id>/statistics/latest`: the device's own file when there is one.
            ? ["device-statistics-\(request.url.pathComponents.dropLast(2).last ?? "")", "device-statistics"]
            : [resource]
        let files = names.lazy.compactMap { try? Data(contentsOf: self.directory.appending(path: "\($0).json")) }
        guard let data = files.first else {
            return HTTPResponse(status: 404, body: Data())
        }
        return HTTPResponse(status: 200, body: data)
    }
}
