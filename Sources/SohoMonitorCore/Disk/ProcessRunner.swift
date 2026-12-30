import Foundation
import Synchronization

/// Runs commands with `Process` at background quality of service, the lowest class: the child gets the lowest CPU
/// priority and its I/O may be throttled (Apple, Energy Efficiency Guide for Mac Apps, "Prioritize Work with Quality
/// of Service Classes"), so a long `du` pass does not slow down the user's work.
public struct ProcessRunner: CommandRunning, EnvironmentCommandRunning {
    private let schedule: @Sendable (@escaping @Sendable () -> Void) -> Void
    private let beforeSpawn: @Sendable () -> Void

    public init() {
        self.init(schedule: { work in DispatchQueue.global(qos: .background).async { work() } })
    }

    /// For the tests, which cancel at a chosen point: `schedule` runs the block that starts the process, `beforeSpawn`
    /// is called in it between the last cancellation check and the spawn.
    init(
        schedule: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void,
        beforeSpawn: @escaping @Sendable () -> Void = {}
    ) {
        self.schedule = schedule
        self.beforeSpawn = beforeSpawn
    }

    /// Stops every command still running (called when the app quits: a child `du` would otherwise outlive it).
    public static func terminateRunning() {
        for process in RunningProcesses.shared.all() where process.isRunning { process.terminate() }
    }

    public func run(_ executable: String, _ arguments: [String]) async throws -> CommandOutput {
        try await start(executable, arguments, environment: nil)
    }

    public func run(_ executable: String, _ arguments: [String], environment: [String: String]) async throws
        -> CommandOutput
    {
        try await start(executable, arguments, environment: environment)
    }

    /// `environment: nil` inherits the app's environment. A task cancelled before its process is spawned (already
    /// cancelled, or while it waits for the queue) starts none and gets `CancellationError`; a task cancelled later
    /// gets the output of the process it stopped.
    private func start(_ executable: String, _ arguments: [String], environment: [String: String]?) async throws
        -> CommandOutput
    {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.qualityOfService = .background
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let cancelled = Flag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Both pipes are drained on their own threads: a full stderr pipe would otherwise block `du`.
                schedule {
                    // Cancelled while waiting for the queue: nothing to start.
                    guard !cancelled.isSet else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    do {
                        beforeSpawn()
                        try process.run()
                        RunningProcesses.shared.insert(process)
                        // Cancelled during the spawn: onCancel found nothing to stop.
                        if cancelled.isSet { process.terminate() }
                    } catch {
                        continuation.resume(throwing: ProbeError.commandFailed("cannot run \(executable): \(error)"))
                        return
                    }
                    let stderr = ReadBox()
                    let group = DispatchGroup()
                    group.enter()
                    DispatchQueue.global(qos: .background).async {
                        stderr.data = err.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    let stdout = out.fileHandleForReading.readDataToEndOfFile()
                    group.wait()
                    process.waitUntilExit()
                    RunningProcesses.shared.remove(process)
                    continuation.resume(
                        returning: CommandOutput(stdout: stdout, stderr: stderr.data, status: process.terminationStatus)
                    )
                }
            }
        } onCancel: {
            cancelled.set()
            if process.isRunning { process.terminate() }
        }
    }
}

/// A one-way flag shared between the cancellation handler and the thread that starts the process.
private final class Flag: Sendable {
    private let value = Mutex(false)
    var isSet: Bool { value.withLock { $0 } }
    func set() { value.withLock { $0 = true } }
}

/// Processes started by `ProcessRunner` and not yet finished.
private final class RunningProcesses: @unchecked Sendable {
    static let shared = RunningProcesses()
    private let lock = NSLock()
    private var byID: [ObjectIdentifier: Process] = [:]

    func insert(_ process: Process) {
        lock.withLock { byID[ObjectIdentifier(process)] = process }
    }

    func remove(_ process: Process) {
        lock.withLock { byID[ObjectIdentifier(process)] = nil }
    }

    func all() -> [Process] {
        lock.withLock { Array(byID.values) }
    }
}

/// Holds the bytes read on the stderr thread until the stdout thread has finished (`DispatchGroup.wait` orders them).
private final class ReadBox: @unchecked Sendable {
    var data = Data()
}
