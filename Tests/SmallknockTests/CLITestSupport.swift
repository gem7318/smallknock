import Foundation
import SmallknockCLI
import SmallknockShared
import SmallknockSocket

/// A preferences stand-in, so no test reaches the real preferences domain.
final class MemoryConfigStore: ConfigStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    func object(forKey key: String) -> Any? {
        lock.withLock { values[key] }
    }

    func set(_ value: Any?, forKey key: String) {
        lock.withLock { values[key] = value }
    }
}

/// Collects what a command prints.
final class Printed: @unchecked Sendable {
    private let lock = NSLock()
    private var out: [String] = []
    private var err: [String] = []

    var output: String {
        lock.withLock { out.joined(separator: "\n") }
    }

    var errors: String {
        lock.withLock { err.joined(separator: "\n") }
    }

    func addOutput(_ line: String) {
        lock.withLock { out.append(line) }
    }

    func addError(_ line: String) {
        lock.withLock { err.append(line) }
    }
}

/// A disposable directory short enough for a socket path (the limit is about 100 bytes).
final class ShortDirectory {
    let path: String

    init() {
        var template = Array("/tmp/sk-XXXXXX".utf8CString)
        path = mkdtemp(&template).map { String(cString: $0) } ?? "/tmp"
    }

    deinit {
        try? FileManager.default.removeItem(atPath: path)
    }
}

/// A one-connection local server standing in for the app.
final class FakeApp: @unchecked Sendable {
    enum Behavior {
        case reply(Data?)
        /// Closes without reading, so a large request cannot finish writing.
        case closeBeforeRead
    }

    let socketPath: String
    private let listener: Int32
    private let lock = NSLock()
    private var requests: [[String: Any]] = []
    private var thread: Thread?
    private let finished = DispatchSemaphore(value: 0)

    var received: [[String: Any]] {
        lock.withLock { requests }
    }

    /// `behaviors` are used for successive connections.
    init(directory: ShortDirectory, behaviors: [Behavior]) {
        socketPath = directory.path + "/hook.sock"
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var small: Int32 = 1024
        setsockopt(listener, SOL_SOCKET, SO_RCVBUF, &small, socklen_t(MemoryLayout<Int32>.size))
        _ = SmallknockSocket.withAddress(path: socketPath) { bind(listener, $0, $1) }
        listen(listener, 4)
        let thread = Thread { [self] in
            for behavior in behaviors {
                let fd = accept(listener, nil, nil)
                guard fd >= 0 else { break }
                serve(fd, behavior)
                close(fd)
            }
            finished.signal()
        }
        self.thread = thread
        thread.start()
    }

    private func serve(_ fd: Int32, _ behavior: Behavior) {
        switch behavior {
        case .closeBeforeRead:
            shutdown(fd, SHUT_RDWR)
        case let .reply(response):
            var request = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while !request.contains(10) {
                let count = read(fd, &buffer, buffer.count)
                if count <= 0 {
                    return
                }
                request.append(contentsOf: buffer[0 ..< count])
            }
            if let line = request.split(separator: 10, maxSplits: 1).first,
               let json = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any]
            {
                lock.withLock { requests.append(json) }
            }
            if let response {
                SmallknockSocket.writeAll(fd, response)
            }
        }
    }

    /// Waits for every scripted connection to have been served.
    func finish() {
        _ = finished.wait(timeout: .now() + 8)
        close(listener)
        unlink(socketPath)
    }

    static func line(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)).map { $0 + Data("\n".utf8) } ?? Data()
    }
}

/// An environment whose every location is temporary. Nothing here can reach the real settings, home folder,
/// preferences or the running app's socket.
final class Sandbox {
    let directory = ShortDirectory()
    let printed = Printed()
    let config = MemoryConfigStore()

    var settingsPath: String {
        directory.path + "/claude/settings.json"
    }

    var claudeMDPath: String {
        directory.path + "/claude/CLAUDE.md"
    }

    var interactive = false
    /// Typed answers handed to the prompt, in order; the prompts shown are recorded.
    var typed: [String] = []
    let prompts = Printed()

    var hookPath: String {
        directory.path + "/app/Contents/MacOS/smallknock-hook"
    }

    var eventsPath: String {
        directory.path + "/app/Contents/Resources/hook-events.json"
    }

    var socketPath: String {
        directory.path + "/hook.sock"
    }

    var preferredLinkDirectory: String {
        directory.path + "/usr-local-bin"
    }

    var fallbackLinkDirectory: String {
        directory.path + "/home/.local/bin"
    }

    var searchPath = "/usr/bin:/bin"

    func installFakeApp() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(atPath: (hookPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try fileManager.createDirectory(atPath: (eventsPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: URL(fileURLWithPath: hookPath))
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hookPath)
        let events = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/hook-events.json")
        try fileManager.copyItem(at: events, to: URL(fileURLWithPath: eventsPath))
    }

    var environment: CLIEnvironment {
        CLIEnvironment(
            settingsPath: settingsPath, claudeMDPath: claudeMDPath, isInteractive: interactive,
            ask: { [self] prompt in
                prompts.addOutput(prompt)
                return typed.isEmpty ? nil : typed.removeFirst()
            },
            hookPath: hookPath, eventsPath: eventsPath, socketPath: socketPath,
            config: config, executablePath: directory.path + "/app/Contents/MacOS/smallknock-cli",
            linkDirectories: (preferredLinkDirectory, fallbackLinkDirectory), searchPath: searchPath,
            output: printed.addOutput, error: printed.addError
        )
    }

    func run(_ arguments: String...) -> Int32 {
        SmallknockCommand.run(arguments, environment: environment)
    }
}
