import Foundation
import Testing

@testable import SohoMonitorCore

@Suite(.timeLimit(.minutes(1))) struct ProcessRunnerTests {
    @Test func runsACommandAndCapturesBothStreams() async throws {
        let output = try await ProcessRunner().run("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"])
        #expect(String(decoding: output.stdout, as: UTF8.self) == "out\n")
        #expect(String(decoding: output.stderr, as: UTF8.self) == "err\n")
        #expect(output.status == 3)
    }

    /// A task cancelled before the start starts nothing (#73): a process started only to be stopped goes through the
    /// background queue, the spawn and the reap, all at background priority, so how long it takes depends on the load.
    @Test func aTaskCancelledBeforeTheStartStartsNoProcess() async {
        let marker = temporaryFile()
        defer { try? FileManager.default.removeItem(at: marker) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ProcessRunner().run("/usr/bin/touch", [marker.path])
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    /// No bound on the elapsed time: a `sleep` that is not stopped runs to its end and exits with 0.
    @Test func cancellingARunningTaskStopsTheProcess() async throws {
        let started = temporaryFile()
        defer { try? FileManager.default.removeItem(at: started) }
        let task = Task {
            try await ProcessRunner().run("/bin/sh", ["-c", "touch \"$0\"; exec sleep 30", started.path])
        }
        while !FileManager.default.fileExists(atPath: started.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        let output = try await task.value
        #expect(output.status == SIGTERM)
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("soho-monitor-test-\(UUID().uuidString)")
    }
}
