import Foundation

/// The `data` object of a body whose envelope `DSMClient.call` already checked (`success: true`).
enum DSMEnvelope {
    private struct Envelope<T: Decodable>: Decodable {
        var data: T
    }

    static func data<T: Decodable>(_ type: T.Type, from body: Data, api: String) throws(DSMError) -> T {
        do {
            return try JSONDecoder().decode(Envelope<T>.self, from: body).data
        } catch {
            throw .invalidResponse("\(api): unexpected data")
        }
    }
}
