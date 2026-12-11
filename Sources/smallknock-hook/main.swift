// The bridge Claude Code runs as a hook. It hands the hook payload to the menu bar app over a local
// socket and, for the two events that wait, turns the app's reply into what Claude Code expects.
// With no app listening it exits silently, so a session behaves as if the hook were not there.
import Foundation
import SmallknockShared
import SmallknockSocket

func connectSocket() -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var noSigPipe: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
    if SmallknockSocket.withAddress({ connect(fd, $0, $1) }) != 0 {
        close(fd)
        return nil
    }
    return fd
}

func readLine(_ fd: Int32) -> Data? {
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

let environment = ProcessInfo.processInfo.environment
// Sessions nobody answers at this Mac opt out, by SMALLKNOCK_SKIP or a variable named in skip-sessions.
if case let .list(names) = ConfigKey.skipSessions.read(from: PreferencesDomain()),
   SessionSkip.skips(environment, alsoWhenSet: names)
{
    exit(0)
}

let input = FileHandle.standardInput.readDataToEndOfFile()
guard let payload = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
      let eventName = payload["hook_event_name"] as? String
else { exit(0) }

let forwarded = ["CLAUDE_CODE_BRIDGE_SESSION_ID", "CLAUDE_CODE_ENTRYPOINT", "__CFBundleIdentifier"]
let envelope: [String: Any] = [
    "payload": payload,
    "env": environment.filter { forwarded.contains($0.key) },
    // Fixed for this invocation, including reconnects, so a delayed event cannot revive a completion.
    "event_id": UUID().uuidString,
    "emitted_at": Date().timeIntervalSince1970,
]
guard var message = try? JSONSerialization.data(withJSONObject: envelope) else { exit(0) }
message.append(10)

let holds = eventName == "PermissionRequest" || eventName == "Stop"

guard var fd = connectSocket(), SmallknockSocket.writeAll(fd, message), holds else { exit(0) }

// Holding: the chat dialog stays open beside this process, and the first answer wins. A reply without
// `do` never happens; end of file means the app went away, so wait briefly for a relaunch to pick it up.
while true {
    if let line = readLine(fd),
       let reply = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
       let action = reply["do"] as? String
    {
        switch action {
        case "answer":
            let toolInput = payload["tool_input"] as? [String: Any] ?? [:]
            let output: [String: Any] = ["hookSpecificOutput": [
                "hookEventName": "PermissionRequest",
                "decision": [
                    "behavior": "allow",
                    "updatedInput": [
                        "questions": toolInput["questions"] ?? [],
                        "answers": reply["answers"] ?? [:],
                    ],
                ],
            ]]
            if let data = try? JSONSerialization.data(withJSONObject: output) {
                FileHandle.standardOutput.write(data)
            }
            exit(0)
        case "wake":
            FileHandle.standardError.write(Data((reply["text"] as? String ?? "").utf8))
            exit(2)
        default:
            exit(0)
        }
    }
    close(fd)
    // Each drop gets its own window, so a relaunch hours into a long hold is still picked up.
    let giveUp = Date().addingTimeInterval(30)
    var reconnected: Int32?
    while reconnected == nil, Date() < giveUp {
        Thread.sleep(forTimeInterval: 2)
        reconnected = connectSocket()
    }
    guard let next = reconnected, SmallknockSocket.writeAll(next, message) else { exit(0) }
    fd = next
}
