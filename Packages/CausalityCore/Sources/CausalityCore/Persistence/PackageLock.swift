import Darwin
import Foundation

/// 同一工程包的跨进程写锁。
///
/// App、`causal` 与 MCP 都可能同时写同一个包；落盘本身是原子的，但
/// 「备份上一版 → 写新一版」这一串需要串起来，否则两个进程会互相覆盖备份。
/// 锁文件在包外，替换整个工程包时仍用同一把锁。
enum PackageLock {
    static func withExclusiveLock<T>(at packageURL: URL, _ body: () throws -> T) throws -> T {
        let package = packageURL.resolvingSymlinksInPath().standardizedFileURL
        let parent = package.deletingLastPathComponent()
        let directory = parent.appendingPathComponent(".causal-locks", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lockURL = directory.appendingPathComponent(package.lastPathComponent)
        let fd = open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            guard errno == EINTR else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        return try body()
    }
}
