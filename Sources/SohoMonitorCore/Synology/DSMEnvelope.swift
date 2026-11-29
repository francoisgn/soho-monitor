import Foundation

/// The envelope every DSM web API answers with: `{"success": true, "data": {...}}` or
/// `{"success": false, "error": {"code": n}}`. The one place that decodes it: `DSMClient` checks it on every response,
/// then the parsers read `data` from the same body.
enum DSMEnvelope {
    private struct Header: Decodable {
        struct Failure: Decodable {
            var code: Int
        }

        var success: Bool
        var error: Failure?
    }

    private struct Payload<T: Decodable>: Decodable {
        var data: T
    }

    /// The single decoder of the DSM bodies.
    private static func decode<T: Decodable>(_ type: T.Type, from body: Data) throws -> T {
        try JSONDecoder().decode(type, from: body)
    }

    /// Throws what a body that is not a success envelope means: not JSON or no `success` → `.invalidResponse`,
    /// `success: false` → `.api(name:code:)` (or `.invalidResponse` when no code came with it).
    static func check(_ body: Data, api: String) throws(DSMError) {
        guard let header = try? decode(Header.self, from: body) else {
            throw .invalidResponse("\(api): not JSON")
        }
        guard header.success else {
            guard let code = header.error?.code else { throw .invalidResponse("\(api): failure without a code") }
            throw .api(name: api, code: code)
        }
    }

    /// The `data` object of a body already checked by `check` (`success: true`); `api` names it in the error.
    static func data<T: Decodable>(_ type: T.Type, from body: Data, api: String) throws(DSMError) -> T {
        do {
            return try decode(Payload<T>.self, from: body).data
        } catch {
            throw .invalidResponse("\(api): unexpected data")
        }
    }
}
