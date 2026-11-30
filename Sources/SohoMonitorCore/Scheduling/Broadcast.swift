import Synchronization

/// A current value and its readers: the one observer registry of the modules (ADR 0002). `updates()` yields the
/// current value at once, then every change; only the newest is buffered, so a slow reader skips intermediate values
/// rather than accumulating them; a reader that stops iterating is removed at once.
public final class Broadcast<Value: Sendable>: Sendable {
    private struct State {
        var value: Value
        var nextReader = 0
        var readers: [Int: AsyncStream<Value>.Continuation] = [:]
    }

    private let state: Mutex<State>

    public init(_ initial: Value) {
        state = Mutex(State(value: initial))
    }

    public var value: Value { state.withLock { $0.value } }

    /// Readers still iterating (tests).
    var readerCount: Int { state.withLock { $0.readers.count } }

    /// The current value at once, then every change, until the reader stops iterating.
    public func updates() -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self, bufferingPolicy: .bufferingNewest(1))
        let id = state.withLock { state in
            state.nextReader += 1
            state.readers[state.nextReader] = continuation
            continuation.yield(state.value)
            return state.nextReader
        }
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.readers.removeValue(forKey: id) }
        }
        return stream
    }

    /// Sets the value and hands it to every reader.
    public func publish(_ value: Value) {
        state.withLock { state in
            state.value = value
            for reader in state.readers.values { reader.yield(value) }
        }
    }
}
