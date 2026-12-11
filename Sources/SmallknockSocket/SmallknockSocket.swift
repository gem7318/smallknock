// The socket contract the app and the hook share. Both sides must agree on it exactly: the hook exits
// silently whenever it cannot connect, so a drifted copy would fail without a word.
import Foundation

public enum SmallknockSocket {
    public static let directory = NSHomeDirectory() + "/Library/Application Support/Smallknock"
    public static let path = directory + "/hook.sock"

    /// Calls `body` with the socket's address, for `bind` or `connect`. Tests pass a path of their own.
    public static func withAddress<T>(path socketPath: String = path, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { _ = strlcpy($0, socketPath, capacity) }
        }
        return withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    /// Writes every byte of `data`, or returns false when the other end has gone.
    @discardableResult
    public static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written <= 0 {
                    return false
                }
                offset += written
            }
            return true
        }
    }
}
