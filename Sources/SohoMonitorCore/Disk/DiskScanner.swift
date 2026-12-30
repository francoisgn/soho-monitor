import Darwin
import Foundation

/// What a configured pattern names, and what the file system refused while looking for it: without the latter, a
/// category whose folder cannot be read would show 0 as if it were complete.
public struct PathResolution: Sendable, Equatable {
    public var paths: [String]
    /// macOS privacy refused a folder on the way (EPERM).
    public var fullDiskAccessDenied: Bool
    /// Folders refused by permissions (EACCES).
    public var unreadable: [String]

    public init(paths: [String] = [], fullDiskAccessDenied: Bool = false, unreadable: [String] = []) {
        self.paths = paths
        self.fullDiskAccessDenied = fullDiskAccessDenied
        self.unreadable = unreadable
    }

    /// Records the `errno` met on `folder`. Anything but a refusal (nothing there, a file in the middle of the
    /// pattern) is an ordinary absence of match and stays silent.
    mutating func refuse(_ folder: String, code: Int32) {
        switch code {
        case EPERM: fullDiskAccessDenied = true
        case EACCES: if !unreadable.contains(folder) { unreadable.append(folder) }
        default: break
        }
    }
}

/// Expands a configured path pattern (`~`, globs) to the existing paths it names.
public protocol PathResolving: Sendable {
    func resolve(_ pattern: String) -> PathResolution
}

/// `~` expansion then `glob(3)`: only existing paths come back, sorted, without a trailing slash.
public struct GlobPathResolver: PathResolving {
    public let home: String

    public init(home: String) {
        self.home = home
    }

    public func resolve(_ pattern: String) -> PathResolution {
        let expanded = PathDisplay.expandingTilde(pattern, home: home)
        var resolution = PathResolution()
        for path in matches(expanded, refused: { resolution.refuse($0, code: $1) }) {
            // glob returns a pattern without wildcards as is: check that it exists (without following a final
            // symbolic link, as du does not either).
            var info = stat()
            if lstat(path, &info) == 0 { resolution.paths.append(path) }
        }
        resolution.paths.sort()
        // `glob` reports the folders it cannot list, not those it cannot search (no `x` permission): their entries
        // just do not match. So every folder the pattern goes through is looked into.
        for prefix in Self.parents(of: expanded) {
            for folder in matches(prefix) {
                var info = stat()
                if stat(folder + "/.", &info) != 0 { resolution.refuse(folder, code: errno) }
            }
        }
        return resolution
    }

    /// `glob(3)`; `refused` receives each folder it could not list, with its `errno`.
    private func matches(_ pattern: String, refused: (String, Int32) -> Void = { _, _ in }) -> [String] {
        var result = glob_t()
        defer { globfree(&result) }
        var errors: [(String, Int32)] = []
        _ = glob_b(
            pattern, 0,
            { folder, code in
                if let folder { errors.append((String(cString: folder), code)) }
                return 0  // go on with the other folders
            }, &result)
        for (folder, code) in errors { refused(PathDisplay.expandingTilde(folder, home: home), code) }
        // A failed or empty glob leaves no path.
        return (0..<Int(result.gl_pathc)).compactMap { index in
            result.gl_pathv[index].map { PathDisplay.expandingTilde(String(cString: $0), home: home) }
        }
    }

    /// The proper prefixes of `pattern`, shortest first: `/a/*/c` → `/a`, `/a/*`.
    static func parents(of pattern: String) -> [String] {
        let parts = pattern.split(separator: "/", omittingEmptySubsequences: true)
        let root = pattern.hasPrefix("/") ? "/" : ""
        return (1..<max(1, parts.count)).map { root + parts.prefix($0).joined(separator: "/") }
    }
}

/// Performs one full scan. A protocol so the scheduling logic is tested without running `du`.
public protocol DiskScanning: Sendable {
    func scan(_ config: DiskConfig) async throws -> DiskSnapshot
}

/// Measures every configured category with `du -k -d 1` (one pass per path gives its total and its direct
/// sub-folders), the iOS runtimes with `simctl`, and the container with `diskutil`.
public struct DiskScanner: DiskScanning {
    static let du = "/usr/bin/du"
    static let xcrun = "/usr/bin/xcrun"
    static let diskutil = "/usr/sbin/diskutil"

    let runner: any CommandRunning
    let paths: any PathResolving
    let now: @Sendable () -> Date

    public init(runner: any CommandRunning, paths: any PathResolving, now: @escaping @Sendable () -> Date = Date.init) {
        self.runner = runner
        self.paths = paths
        self.now = now
    }

    public func scan(_ config: DiskConfig) async throws -> DiskSnapshot {
        let start = now()
        var tally = DiskTally()
        for category in config.categories {
            try Task.checkCancellation()
            tally.startCategory(group: category.group, label: category.label)
            switch category.source {
            case .iosRuntimes:
                let bytes = await runtimeBytes()
                tally.addBytes(bytes ?? 0, partial: bytes == nil)
            case .paths(let patterns):
                for pattern in patterns {
                    let resolution = paths.resolve(pattern)
                    tally.addRefusals(
                        fullDiskAccessDenied: resolution.fullDiskAccessDenied, unreadable: resolution.unreadable)
                    for path in resolution.paths where !tally.isCounted(path) {
                        try Task.checkCancellation()
                        tally.add(try await measure(path))
                    }
                }
            }
        }
        try Task.checkCancellation()
        let volume = try await volumeInfo()
        let macOS = try await macOSBytes(container: volume.containerReference)
        let (categories, tops) = tally.finish()
        let end = now()
        return DiskSnapshot.assemble(
            categories: categories, tops: tops, volume: volume, macOSBytes: macOS, updated: end,
            duration: max(0, end.timeIntervalSince(start)))
    }

    /// `du` exits with 1 when part of the tree is unreadable: its output is still used (the partial flag says so).
    private func measure(_ path: String) async throws -> DuMeasurement {
        let output = try await runner.run(Self.du, ["-k", "-d", "1", path])
        return DuOutput.parse(
            path: path, stdout: String(decoding: output.stdout, as: UTF8.self),
            stderr: String(decoding: output.stderr, as: UTF8.self))
    }

    /// Nil when simctl is unavailable (no Xcode): the category then shows 0 and is flagged partial.
    private func runtimeBytes() async -> Int64? {
        guard let output = try? await runner.run(Self.xcrun, ["simctl", "runtime", "list", "-j"]),
            output.status == 0
        else { return nil }
        return try? SystemProbeParser.runtimeBytes(fromSimctlJSON: output.stdout)
    }

    private func volumeInfo() async throws -> VolumeInfo {
        let output = try await runner.run(Self.diskutil, ["info", "-plist", "/"])
        guard output.status == 0 else { throw ProbeError.commandFailed("diskutil info exited with \(output.status)") }
        return try SystemProbeParser.volume(fromInfoPlist: output.stdout)
    }

    private func macOSBytes(container: String) async throws -> Int64 {
        let output = try await runner.run(Self.diskutil, ["apfs", "list", "-plist", container])
        guard output.status == 0 else {
            throw ProbeError.commandFailed("diskutil apfs list exited with \(output.status)")
        }
        return try SystemProbeParser.macOSBytes(fromApfsListPlist: output.stdout)
    }
}

/// Outcome of a scan request.
public enum ScanOutcome: Sendable, Equatable {
    case completed(DiskSnapshot)
    case failed(String)
    /// Another scan was in flight: never two at once (a full pass takes many minutes).
    case alreadyRunning
}

/// Serialises scans: a request while one runs is refused, not queued. With a lock file, the refusal also covers
/// another process (the app and `SohoMonitor --scan`).
public actor ScanCoordinator {
    private let scanner: any DiskScanning
    private let lockURL: URL?
    public private(set) var isScanning = false

    public init(scanner: any DiskScanning, lockURL: URL? = nil) {
        self.scanner = scanner
        self.lockURL = lockURL
    }

    public func scanIfIdle(_ config: DiskConfig) async -> ScanOutcome {
        guard !isScanning else { return .alreadyRunning }
        let lock: ScanLock?
        if let lockURL {
            switch ScanLock.acquire(lockURL) {
            case .acquired(let held): lock = held
            case .busy: return .alreadyRunning
            case .failed(let message): return .failed(message)
            }
        } else {
            lock = nil
        }
        // Set before the first suspension point: a re-entrant call sees it.
        isScanning = true
        defer {
            isScanning = false
            lock?.release()
        }
        do {
            return .completed(try await scanner.scan(config))
        } catch is CancellationError {
            return .failed("scan cancelled")
        } catch {
            return .failed(String(describing: error))
        }
    }
}
