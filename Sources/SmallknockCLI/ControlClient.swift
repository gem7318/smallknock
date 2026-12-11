import CoreFoundation
import Foundation
import SmallknockSocket

/// Why a control request did not get a confirmed reply.
enum ControlError: Error, Equatable {
    case notRunning
    case failed(String)

    var message: String {
        switch self {
        case .notRunning: "SmallKnock is not running"
        case let .failed(text): text
        }
    }
}

/// Sends one request to the running app over its local socket and returns its confirmed reply.
struct ControlClient {
    let socketPath: String

    struct Reply {
        /// The reply line as the app sent it.
        let raw: Data
        let ok: Bool
        let json: [String: Any]
    }

    private static let unconfirmed = "SmallKnock did not confirm the command. Check the session before retrying an answer."
    private static let invalid = "SmallKnock returned an invalid confirmation. Check the session before retrying an answer."

    func send(_ request: [String: Any]) throws -> Reply {
        guard let fd = connectSocket(), var line = try? JSONSerialization.data(withJSONObject: request) else {
            throw ControlError.notRunning
        }
        defer { close(fd) }
        line.append(10)
        guard SmallknockSocket.writeAll(fd, line) else {
            throw ControlError.failed("Could not send the command to SmallKnock")
        }
        guard let raw = Self.readLine(fd),
              let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
              let value = json["ok"] else { throw ControlError.failed(Self.unconfirmed) }
        // A number is not a confirmation: only a real boolean is.
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw ControlError.failed(Self.invalid)
        }
        return Reply(raw: raw, ok: number.boolValue, json: json)
    }

    private func connectSocket() -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        // A stuck app must not hang a shell forever.
        var timeout = timeval(tv_sec: 15, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        if SmallknockSocket.withAddress(path: socketPath, { connect(fd, $0, $1) }) != 0 {
            close(fd)
            return nil
        }
        return fd
    }

    private static func readLine(_ fd: Int32) -> Data? {
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 {
                return nil
            }
            line.append(contentsOf: buffer[0 ..< count])
            if let newline = line.firstIndex(of: 10) {
                return line.prefix(upTo: newline)
            }
        }
    }
}
