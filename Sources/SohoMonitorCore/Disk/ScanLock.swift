import Darwin
import Foundation

/// An exclusive, non-blocking `flock(2)` on a lock file. Released by `release()`, or by the kernel if the process
/// dies, so a crash never leaves a stale lock (unlike a lock directory).
final class ScanLock: Sendable {
    enum Attempt {
        case acquired(ScanLock)
        case busy
        case failed(String)
    }

    private let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    static func acquire(_ url: URL) -> Attempt {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            return .failed("cannot create \(url.deletingLastPathComponent().path): \(error)")
        }
        let fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return .failed("cannot open \(url.path): \(String(cString: strerror(errno)))") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let busy = errno == EWOULDBLOCK
            let message = String(cString: strerror(errno))
            close(fd)
            return busy ? .busy : .failed("cannot lock \(url.path): \(message)")
        }
        return .acquired(ScanLock(descriptor: fd))
    }

    func release() {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}
