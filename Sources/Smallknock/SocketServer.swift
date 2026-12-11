import Foundation
import SmallknockSocket

protocol AskConnection: AnyObject, Sendable {
    @discardableResult func send(_ message: [String: Any]) -> Bool
}

/// One hook process on the other end of the socket. A closed descriptor's number can go straight to the
/// next hook, and a question can still hold this connection until the main thread catches up, so sending
/// and closing share a lock: a reply can never reach a different session's hook.
final class HookConnection: AskConnection, @unchecked Sendable {
    fileprivate let fd: Int32
    private let lock = NSLock()
    private var isClosed = false

    fileprivate init(fd: Int32) {
        self.fd = fd
    }

    @discardableResult
    func send(_ message: [String: Any]) -> Bool {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return false }
        data.append(10)
        return lock.withLock {
            guard !isClosed else { return false }
            return SmallknockSocket.writeAll(fd, data)
        }
    }

    fileprivate func close() {
        lock.withLock {
            isClosed = true
            Darwin.close(fd)
        }
    }
}

final class SocketServer: @unchecked Sendable {
    private let onMessage: @Sendable ([String: Any], HookConnection) -> Void
    private let onClose: @Sendable (HookConnection) -> Void

    init(
        onMessage: @escaping @Sendable ([String: Any], HookConnection) -> Void,
        onClose: @escaping @Sendable (HookConnection) -> Void
    ) {
        self.onMessage = onMessage
        self.onClose = onClose
    }

    /// True when another copy of the app already answers on the socket.
    static func isAlreadyRunning() -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return SmallknockSocket.withAddress { connect(fd, $0, $1) } == 0
    }

    func start() -> Bool {
        signal(SIGPIPE, SIG_IGN)
        try? FileManager.default.createDirectory(
            atPath: SmallknockSocket.directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        unlink(SmallknockSocket.path)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0,
              SmallknockSocket.withAddress({ bind(listener, $0, $1) }) == 0,
              chmod(SmallknockSocket.path, 0o600) == 0,
              listen(listener, 32) == 0
        else { return false }
        Thread.detachNewThread { [self] in
            while true {
                let client = accept(listener, nil, nil)
                if client < 0 {
                    continue
                }
                var noSigPipe: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
                Thread.detachNewThread { [self] in serve(client) }
            }
        }
        return true
    }

    /// Reads the one message a hook sends, then waits for it to go away: that end of file is how a
    /// question held by a killed hook (Esc in the terminal, a session closing) leaves the list.
    private func serve(_ fd: Int32) {
        let connection = HookConnection(fd: fd)
        var line = Data()
        var delivered = false
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 {
                break
            }
            guard !delivered else { continue }
            line.append(contentsOf: buffer[0 ..< count])
            if let newline = line.firstIndex(of: 10) {
                delivered = true
                if let json = (try? JSONSerialization.jsonObject(with: line.prefix(upTo: newline))) as? [String: Any] {
                    onMessage(json, connection)
                }
            }
        }
        connection.close()
        onClose(connection)
    }
}
