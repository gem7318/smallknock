import Foundation
import SmallknockShared
import Testing

/// Temporary-file tests; nothing here reads or changes the user's Claude configuration.
struct HookSettingsTests {
    private final class Fixture {
        let directory: URL
        let path: String
        let hookPath = "/Applications/SmallKnock.app/Contents/MacOS/smallknock-hook"
        let other: [String: Any] = ["type": "command", "command": "echo unrelated-hook"]
        let ours: [String: Any] = ["type": "command", "command": "\"/Applications/SmallKnock.app/Contents/MacOS/smallknock-hook\""]

        init() {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("smallknock-settings-test-\(UUID().uuidString)")
            path = directory.appendingPathComponent("new-directory/settings.json").path
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        var backupPath: String {
            path + ".smallknock-backup"
        }

        var wanted: [(event: String, entry: JSON)] {
            let events = try! Data(contentsOf: Self.eventsURL)
            return try! HookSettings.wanted(events: events, hookPath: hookPath)
        }

        static var eventsURL: URL {
            URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources/hook-events.json")
        }

        func write(_ value: Any) throws -> Data {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: value)
            try data.write(to: URL(fileURLWithPath: path))
            return data
        }

        func read() throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        }

        func update(remove: Bool = false, path: String? = nil, operations: HookSettings.FileOperations = .init()) throws -> Bool {
            try HookSettings.update(path: path ?? self.path, remove: remove, wanted: wanted, operations: operations)
        }

        func temporaryFiles() -> [String] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: (path as NSString).deletingLastPathComponent)) ?? []
            return names.filter { $0.hasPrefix(".smallknock-") && !$0.hasSuffix("-lock") }
        }
    }

    private func groups(_ settings: [String: Any], _ event: String) -> [[String: Any]] {
        ((settings["hooks"] as? [String: Any])?[event] as? [[String: Any]]) ?? []
    }

    @Test(arguments: [false, true])
    func mixedGroupPreservesOtherHooksAndMetadata(remove: Bool) throws {
        let fixture = Fixture()
        let group: [String: Any] = ["matcher": "*", "description": "keep me", "hooks": [fixture.other, fixture.ours]]
        _ = try fixture.write(["env": ["KEEP": "yes"], "hooks": ["Stop": [group]]])
        _ = try fixture.update(remove: remove)
        let actual = try fixture.read()
        #expect((actual["env"] as? [String: String]) == ["KEEP": "yes"])
        let stop = groups(actual, "Stop")
        #expect(stop.count == (remove ? 1 : 2))
        #expect(stop[0]["description"] as? String == "keep me")
        #expect((stop[0]["hooks"] as? [[String: String]]) == [fixture.other as? [String: String] ?? [:]])
    }

    @Test func lookalikesWrappersAndNoncommandHooksAreNotOwned() throws {
        let fixture = Fixture()
        let commands = [
            "echo smallknock-hook", "echo /tmp/smallknock-hook", "/tmp/smallknock-hook-debug",
            "/tmp/smallknock-hook ctl list", "/tmp/smallknock-hook; echo after",
            "$(echo /tmp)/smallknock-hook", "\"$TOOLS/smallknock-hook\"",
            "/tmp/*/smallknock-hook", "\"/tmp/smallknock-hook",
        ]
        var hooks: [[String: Any]] = commands.map { ["type": "command", "command": $0] }
        hooks.append(["type": "prompt", "prompt": "Discuss smallknock-hook"])
        let value: [String: Any] = ["hooks": ["Stop": [["hooks": hooks], ["hooks": [Any]()]]]]
        let original = try fixture.write(value)
        #expect(try !fixture.update(remove: true))
        #expect(try Data(contentsOf: URL(fileURLWithPath: fixture.path)) == original)
    }

    @Test func ownedCommandQuotesAndLiteralSpecialCharacters() {
        for path in ["/tmp/smallknock-hook", "/tmp/a b/smallknock-hook", "/tmp/it's $literal/smallknock-hook"] {
            let hook = JSON.object([("type", .string("command")), ("command", .string(HookSettings.shellQuote(path)))])
            #expect(HookSettings.isOurs(hook), "\(path)")
            #expect(HookHealth.directExecutable(HookSettings.shellQuote(path)) == path)
        }
        #expect(HookSettings.shellQuote("/tmp/smallknock-hook") == "/tmp/smallknock-hook")
        #expect(HookSettings.shellQuote("/tmp/a b/x") == "'/tmp/a b/x'")
        #expect(HookSettings.shellQuote("/tmp/it's") == "'/tmp/it'\"'\"'s'")
    }

    @Test func wantedEntriesFollowTheEventsFile() throws {
        let fixture = Fixture()
        let entries = Dictionary(uniqueKeysWithValues: fixture.wanted.map { ($0.event, $0.entry) })
        let requirements = try #require(HookHealth.load(from: Fixture.eventsURL.path))
        #expect(Set(entries.keys) == Set(requirements.keys))
        let permission = try #require(entries["PermissionRequest"])
        #expect(permission["matcher"]?.stringValue == "AskUserQuestion")
        let hook = try #require(permission["hooks"]?.arrayValue?.first)
        #expect(hook["timeout"] == .number("86400"))
        #expect(hook["why"] == nil)
        #expect(entries["UserPromptSubmit"]?["matcher"] == nil)
        #expect(entries["PreToolUse"]?["hooks"]?.arrayValue?.first?["async"] == .bool(true))
    }

    @Test func freshDirectoryInstallAndAbsentRemoval() throws {
        let fixture = Fixture()
        #expect(try !fixture.update(remove: true))
        #expect(!FileManager.default.fileExists(atPath: (fixture.path as NSString).deletingLastPathComponent))
        #expect(try fixture.update())
        #expect(try Set((fixture.read()["hooks"] as? [String: Any] ?? [:]).keys) == Set(fixture.wanted.map(\.event)))
        let mode = try FileManager.default.attributesOfItem(atPath: fixture.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func repeatInstallKeepsOriginalBackupAndRemovePreservesUnrelatedSettings() throws {
        let fixture = Fixture()
        let original: [String: Any] = ["env": ["KEEP": "yes"], "hooks": ["Stop": [["hooks": [fixture.other]]]]]
        let originalBytes = try fixture.write(original)
        #expect(try fixture.update())
        let installed = try Data(contentsOf: URL(fileURLWithPath: fixture.path))
        #expect(try Data(contentsOf: URL(fileURLWithPath: fixture.backupPath)) == originalBytes)
        #expect(try !fixture.update())
        #expect(try Data(contentsOf: URL(fileURLWithPath: fixture.path)) == installed)
        #expect(try Data(contentsOf: URL(fileURLWithPath: fixture.backupPath)) == originalBytes)
        #expect(try fixture.update(remove: true))
        #expect(try NSDictionary(dictionary: fixture.read()).isEqual(to: original))
        #expect(try Data(contentsOf: URL(fileURLWithPath: fixture.backupPath)) == installed)
    }

    @Test func keyOrderAndOtherContentSurviveARewrite() throws {
        let fixture = Fixture()
        try FileManager.default.createDirectory(atPath: (fixture.path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data("""
        {"zebra": 1.50, "apple": "caf\u{e9} \\u00e9", "nested": {"b": [], "a": {}}}
        """.utf8).write(to: URL(fileURLWithPath: fixture.path))
        #expect(try fixture.update())
        let text = try String(contentsOfFile: fixture.path, encoding: .utf8)
        let zebra = try #require(text.range(of: "\"zebra\": 1.50"))
        let apple = try #require(text.range(of: "\"apple\": \"caf\u{e9} \u{e9}\""))
        let hooks = try #require(text.range(of: "\"hooks\""))
        #expect(zebra.lowerBound < apple.lowerBound)
        #expect(apple.lowerBound < hooks.lowerBound)
        #expect(text.contains("\"b\": [],"))
        #expect(text.hasSuffix("}\n"))
    }

    @Test func invalidSettingsAreLeftUntouched() throws {
        let fixture = Fixture()
        try FileManager.default.createDirectory(atPath: (fixture.path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        for text in ["not JSON", "[]", #"{"hooks":[]}"#, #"{"hooks":{"Stop":[{"hooks":null}]}}"#, #"{"hooks":{"Stop":{}}}"#] {
            let data = Data(text.utf8)
            try data.write(to: URL(fileURLWithPath: fixture.path))
            #expect(throws: HookSettings.SettingsError.self) { try fixture.update() }
            #expect(try Data(contentsOf: URL(fileURLWithPath: fixture.path)) == data)
            #expect(!FileManager.default.fileExists(atPath: fixture.backupPath))
        }
    }

    @Test func failedReplacementNeverTruncatesOriginalAndCleansTemporaryFile() throws {
        let fixture = Fixture()
        let original = try fixture.write(["env": ["KEEP": "yes"]])
        let path = fixture.path
        let operations = HookSettings.FileOperations(replace: { source, destination in
            if destination == path {
                throw HookSettings.SettingsError("simulated full disk")
            }
            try HookSettings.replaceFile(source, destination)
        })
        #expect(throws: HookSettings.SettingsError.self) { try fixture.update(operations: operations) }
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == original)
        #expect(try Data(contentsOf: URL(fileURLWithPath: fixture.backupPath)) == original)
        #expect(fixture.temporaryFiles().isEmpty)
    }

    @Test func concurrentEditIsPreservedAndReported() throws {
        let fixture = Fixture()
        _ = try fixture.write(["env": ["KEEP": "yes"]])
        let external = Data(#"{"env":{"EXTERNAL":"new"}}"#.utf8)
        let path = fixture.path
        let operations = HookSettings.FileOperations(beforeWrite: {
            try? external.write(to: URL(fileURLWithPath: path))
        })
        #expect {
            try fixture.update(operations: operations)
        } throws: { error in
            "\(error)".contains("changed during setup")
        }
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == external)
        #expect(fixture.temporaryFiles().isEmpty)
    }

    @Test func filePermissionsAndSettingsSymlinkSurvive() throws {
        let fixture = Fixture()
        _ = try fixture.write(["env": ["KEEP": "yes"]])
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: fixture.path)
        let link = (fixture.path as NSString).deletingLastPathComponent + "/linked-settings.json"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: fixture.path)
        #expect(try fixture.update(path: link))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link)) == fixture.path)
        let mode = try FileManager.default.attributesOfItem(atPath: fixture.path)[.posixPermissions] as? Int
        #expect(mode == 0o640)
        #expect(try fixture.read()["hooks"] != nil)
    }

    @Test func installedHooksPassTheAppsOwnHealthCheck() throws {
        let fixture = Fixture()
        _ = try fixture.update()
        let hook = (fixture.path as NSString).deletingLastPathComponent + "/a dir/smallknock-hook"
        try FileManager.default.createDirectory(atPath: (hook as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        // The fixture's hook path is /Applications/...; reinstall with one that exists here.
        let events = try Data(contentsOf: Fixture.eventsURL)
        try Data("#!/bin/sh\n".utf8).write(to: URL(fileURLWithPath: hook))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hook)
        _ = try HookSettings.update(path: fixture.path, remove: true)
        _ = try HookSettings.update(path: fixture.path, wanted: HookSettings.wanted(events: events, hookPath: hook))
        let requirements = try #require(HookHealth.load(from: Fixture.eventsURL.path))
        let report = HookHealth.inspect(settingsPath: fixture.path, hookPath: hook, requirements: requirements)
        #expect(report.isConfigured, "\(report.diagnosticText)")
    }
}
