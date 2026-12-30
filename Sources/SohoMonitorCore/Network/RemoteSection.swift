/// One part of the card of a LAN service (NAS, controller).
public enum RemoteSection<Value: Sendable & Equatable>: Sendable, Equatable {
    /// Turned off in the configuration: never fetched, not shown.
    case off
    /// The service does not have it (no Docker package on the NAS, no gateway in the site): hidden, no error.
    case absent
    case value(Value)
    /// Why it is missing ("no permission for SYNO.Storage.CGI.Storage"); the other sections still show.
    case unavailable(String)

    public var value: Value? {
        if case .value(let value) = self { return value }
        return nil
    }

    public var unavailableReason: String? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}
