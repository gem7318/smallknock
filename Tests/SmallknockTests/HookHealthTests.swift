import Foundation
@testable import Smallknock
import SmallknockShared
import Testing

struct HookHealthTests {
    private final class Fixture {
        let directory: URL
        let settingsURL: URL
        let hookURL: URL
        let requirements: [String: HookHealth.Requirement]
        var settings: [String: Any]

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("smallknock-health-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            settingsURL = directory.appendingPathComponent("settings.json")
            hookURL = directory.appendingPathComponent("a path with spaces/smallknock-hook")
            try FileManager.default.createDirectory(at: hookURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture executable, never run".utf8).write(to: hookURL)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hookURL.path)
            let resource = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources/hook-events.json")
            let data = try Data(contentsOf: resource)
            requirements = try JSONDecoder().decode([String: HookHealth.Requirement].self, from: data)
            let definitions = try #require(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
            var hooks: [String: Any] = [:]
            for (event, definition) in definitions {
                var command = definition
                let matcher = command.removeValue(forKey: "matcher")
                command.removeValue(forKey: "why")
                command["type"] = "command"
                command["command"] = "'\(hookURL.path)'"
                var group: [String: Any] = ["hooks": [command]]
                if let matcher {
                    group["matcher"] = matcher
                }
                hooks[event] = [group]
            }
            settings = ["hooks": hooks]
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        func change(_ event: String, _ body: (inout [String: Any], inout [String: Any]) -> Void) {
            var hooks = settings["hooks"] as! [String: Any]
            var groups = hooks[event] as! [[String: Any]]
            var commands = groups[0]["hooks"] as! [[String: Any]]
            body(&groups[0], &commands[0])
            groups[0]["hooks"] = commands
            hooks[event] = groups
            settings["hooks"] = hooks
        }

        func inspect() throws -> HookHealth.Report {
            try JSONSerialization.data(withJSONObject: settings).write(to: settingsURL)
            return HookHealth.inspect(settingsPath: settingsURL.path, hookPath: hookURL.path, requirements: requirements)
        }
    }

    @Test func canonicalManifestIsConfiguredWithoutClaimingConnection() throws {
        let fixture = try Fixture()
        let report = try fixture.inspect()
        #expect(report.statuses.count == 7)
        #expect(report.isConfigured)
        #expect(report.summary == "Configured")
        #expect(report.missingEvents.isEmpty)
        #expect(report.diagnosticText.contains("Connection: not tested"))
        #expect(!report.diagnosticText.contains(fixture.directory.path))
    }

    @Test func disabledHooksCannotLookConfigured() throws {
        let fixture = try Fixture()
        fixture.settings["disableAllHooks"] = true
        let report = try fixture.inspect()
        #expect(!report.isConfigured)
        #expect(report.missingEvents.count == 7)
        #expect(try #require(report.issue).contains("disabled"))
        fixture.settings["disableAllHooks"] = false
        #expect(try fixture.inspect().isConfigured)
    }

    @Test func wrongMatchersAndPartialPostToolMatcherAreRejected() throws {
        let fixture = try Fixture()
        fixture.change("PermissionRequest") { group, _ in group["matcher"] = "NeverMatches" }
        fixture.change("PostToolUse") { group, _ in group["matcher"] = "AskUserQuestion" }
        fixture.change("PreToolUse") { group, _ in group["matcher"] = "Bash" }
        #expect(try fixture.inspect().missingEvents == ["PermissionRequest", "PostToolUse", "PreToolUse"])
        fixture.change("PermissionRequest") { group, _ in group["matcher"] = "^AskUserQuestion$" }
        fixture.change("PostToolUse") { group, _ in group["matcher"] = ".*" }
        fixture.change("PreToolUse") { group, _ in group.removeValue(forKey: "matcher") }
        #expect(try fixture.inspect().isConfigured)
    }

    @Test func mentioningPathIsNotAnExecutableInvocation() throws {
        let fixture = try Fixture()
        for command in ["echo '\(fixture.hookURL.path)'", "'\(fixture.hookURL.path)' ctl list", "'\(fixture.hookURL.path)' && echo after"] {
            fixture.change("Stop") { _, hook in hook["command"] = command }
            #expect(try fixture.inspect().missingEvents == ["Stop"], "\(command)")
        }
    }

    @Test func timeoutAndAsyncOptionsMustSupportRequiredBehavior() throws {
        let fixture = try Fixture()
        fixture.change("PermissionRequest") { _, hook in hook["timeout"] = 60 }
        fixture.change("PreToolUse") { _, hook in hook.removeValue(forKey: "async") }
        fixture.change("Stop") { _, hook in hook["asyncRewake"] = false }
        fixture.change("PostToolUse") { _, hook in hook["async"] = true }
        #expect(try fixture.inspect().missingEvents == ["PermissionRequest", "PostToolUse", "PreToolUse", "Stop"])
    }

    @Test func mistypedOptionsDoNotCountAsConfigured() throws {
        let fixture = try Fixture()
        fixture.change("SessionEnd") { _, hook in hook["timeout"] = true }
        fixture.change("Stop") { _, hook in hook["asyncRewake"] = 1 }
        fixture.change("PostToolUse") { _, hook in hook["async"] = "false" }
        #expect(try fixture.inspect().missingEvents == ["PostToolUse", "SessionEnd", "Stop"])
        fixture.settings["disableAllHooks"] = "false"
        #expect(try fixture.inspect().issue != nil)
    }

    @Test func invalidMissingSettingsAndExecutableAreActionable() throws {
        let fixture = try Fixture()
        let missing = HookHealth.inspect(settingsPath: fixture.settingsURL.path, hookPath: fixture.hookURL.path, requirements: fixture.requirements)
        #expect(!missing.isConfigured)
        #expect(missing.issue != nil)
        try Data("invalid JSON".utf8).write(to: fixture.settingsURL)
        let invalid = HookHealth.inspect(settingsPath: fixture.settingsURL.path, hookPath: fixture.hookURL.path, requirements: fixture.requirements)
        #expect(try #require(invalid.issue).contains("JSON"))
        try FileManager.default.removeItem(at: fixture.hookURL)
        #expect(try #require(fixture.inspect().issue).contains("executable"))
    }

    @Test func missingManifestNeverProducesEmptyHealthyResult() throws {
        let fixture = try Fixture()
        let report = HookHealth.inspect(settingsPath: fixture.settingsURL.path, hookPath: fixture.hookURL.path, requirements: [:])
        #expect(!report.isConfigured)
        #expect(report.missingEvents == ["the hook list"])
        #expect(report.issue != nil)
    }

    @Test func literalShellWordsSupportPathsWithoutExecutingExpansions() {
        #expect(HookHealth.directExecutable("'/tmp/a b/smallknock-hook'") == "/tmp/a b/smallknock-hook")
        #expect(HookHealth.directExecutable("\"/tmp/a b/smallknock-hook\"") == "/tmp/a b/smallknock-hook")
        #expect(HookHealth.directExecutable("'/tmp/it'\"'\"'s $literal/smallknock-hook'") == "/tmp/it's $literal/smallknock-hook")
        #expect(HookHealth.directExecutable("/tmp/a\\ b/smallknock-hook") == "/tmp/a b/smallknock-hook")
        for command in ["/tmp/smallknock-hook;echo", "/tmp/*/smallknock-hook", "$(echo /tmp)/smallknock-hook", "\"$TOOLS/smallknock-hook\"", "'/tmp/smallknock-hook", "/tmp/smallknock-hook\nwhoami"] {
            #expect(HookHealth.directExecutable(command) == nil, "\(command)")
        }
    }
}
