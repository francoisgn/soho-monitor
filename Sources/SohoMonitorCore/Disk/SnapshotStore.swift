import Foundation

/// The last snapshot, cached under `~/Library/Caches/soho-monitor/` so the card shows figures at launch.
public struct SnapshotStore: Sendable {
    public let url: URL

    public init(directory: URL) {
        url = directory.appendingPathComponent("disk-snapshot.json")
    }

    /// Lock file shared by every process that scans, next to the cache.
    public static var defaultLockURL: URL {
        defaultDirectory.appendingPathComponent("scan.lock")
    }

    public static var defaultDirectory: URL {
        URL.cachesDirectory.appendingPathComponent("soho-monitor", isDirectory: true)
    }

    /// Nil when there is no cache yet or it cannot be read (it is rebuilt by the next scan).
    public func load() -> DiskSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? DiskSnapshot.decoder.decode(DiskSnapshot.self, from: data)
    }

    /// Atomic write: a reader never sees a half-written file.
    public func save(_ snapshot: DiskSnapshot) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try DiskSnapshot.encoder.encode(snapshot).write(to: url, options: .atomic)
    }
}
