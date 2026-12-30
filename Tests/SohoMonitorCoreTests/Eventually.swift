import Testing

/// Waits for a condition reached by another task. It has no deadline of its own, so it does not judge how fast the
/// machine is (#178): the suite's `.timeLimit` cancels the test, and the wait then fails with `what`. Only for tests
/// of a suite that has one. False on failure.
@discardableResult
func eventually(
    _ what: Comment, isolation: isolated (any Actor)? = #isolation, sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () async -> Bool
) async -> Bool {
    while !(await condition()) {
        if Task.isCancelled {
            Issue.record("never happened: \(what)", sourceLocation: sourceLocation)
            return false
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}
