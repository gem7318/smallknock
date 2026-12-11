// The bridge Claude Code runs as a hook. It hands the hook payload to the menu bar app over a local
// socket and, for the two events that wait, turns the app's reply into what Claude Code expects.
// With no app listening it exits silently, so a session behaves as if the hook were not there.
import CoreFoundation
import Foundation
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

/// `ctl list`, `ctl answer <id> <json>` and `ctl key <action>` talk to a running app from a shell.
func runControl(_ arguments: [String]) -> Never {
    func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
    let verb = arguments.first ?? "list"
    var request: [String: Any] = ["ctl": verb]
    if verb == "answer" {
        guard arguments.count == 3, let id = Int(arguments[1]) else {
            fail(#"usage: smallknock-hook ctl answer <id> '{"<question text>":"<answer>"}'"#)
        }
        guard let answers = (try? JSONSerialization.jsonObject(with: Data(arguments[2].utf8))) as? [String: String],
              !answers.isEmpty
        else { fail("answers must be a JSON object of question text to answer text") }
        request["id"] = id
        request["answers"] = answers
    }
    if verb == "key" {
        guard arguments.count == 2 else {
            fail("usage: smallknock-hook ctl key <silence|showAll|skip|next|dismiss|open|reply|back|list|settings|preview|layout|showKeys|expand|sortOrder|jump1-9|1-5>")
        }
        request["arg"] = arguments[1]
    }
    guard let fd = connectSocket(), var line = try? JSONSerialization.data(withJSONObject: request) else {
        fail("SmallKnock is not running")
    }
    line.append(10)
    guard SmallknockSocket.writeAll(fd, line) else {
        fail("Could not send the command to SmallKnock")
    }
    guard let reply = readLine(fd),
          let response = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any]
    else {
        fail("SmallKnock did not confirm the command. Check the session before retrying an answer.")
    }
    let ok: Bool
    if let value = response["ok"] {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            fail("SmallKnock returned an invalid confirmation. Check the session before retrying an answer.")
        }
        ok = number.boolValue
    } else {
        fail("SmallKnock did not confirm the command. Check the session before retrying an answer.")
    }
    FileHandle.standardOutput.write(reply + Data("\n".utf8))
    exit(ok ? 0 : 1)
}

if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "ctl" {
    runControl(Array(CommandLine.arguments.dropFirst(2)))
}

let environment = ProcessInfo.processInfo.environment
// Bot harness sessions ask through Telegram and have nobody at the Mac to answer here.
if environment["BOT_NAME"] != nil || environment["BH_CLAUDE_ACCOUNT"] != nil {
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
