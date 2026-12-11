import Foundation
@testable import Smallknock
import Testing

struct SessionLookupTests {
    /// Every lookup is pointed at these Git, transcript and desktop fixtures. No user sessions,
    /// global Git configuration, credentials, or network services participate in the tests.
    private final class Fixture {
        let directory: URL
        let desktopDirectory: URL
        let transcript: URL

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("smallknock-session-\(UUID().uuidString)")
            desktopDirectory = directory.appendingPathComponent("desktop")
            transcript = directory.appendingPathComponent("transcript.jsonl")
            try FileManager.default.createDirectory(at: desktopDirectory, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        func folder(_ path: String) throws -> URL {
            let url = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        @discardableResult
        func git(_ arguments: [String], in folder: URL) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = [
                "--no-pager", "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false",
                "-c", "user.name=SmallKnock Fixture", "-c", "user.email=fixture@example.test",
                "-C", folder.path,
            ] + arguments
            var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
            environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
            environment["GIT_CONFIG_NOSYSTEM"] = "1"
            environment["GIT_TERMINAL_PROMPT"] = "0"
            process.environment = environment
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            process.standardInput = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            guard process.terminationStatus == 0 else {
                throw NSError(domain: "SessionLookupFixture", code: Int(process.terminationStatus), userInfo: [
                    NSLocalizedDescriptionKey: "Local fixture git command failed: \(text)",
                ])
            }
            return text
        }

        func repository(named name: String = "sample", branch: String = "main", commit: Bool = true) throws -> URL {
            let repository = try folder(name)
            try git(["init", "-q", "-b", branch], in: repository)
            if commit {
                try Data("fixture".utf8).write(to: repository.appendingPathComponent("README"))
                try git(["add", "README"], in: repository)
                try git(["commit", "-qm", "Fixture"], in: repository)
            }
            return repository
        }

        func writeTranscript(title: String, branch: String) throws {
            var data = try JSONSerialization.data(withJSONObject: ["customTitle": title])
            data.append(10)
            try data.append(JSONSerialization.data(withJSONObject: ["gitBranch": branch]))
            data.append(10)
            try data.write(to: transcript)
        }

        func writeDesktop(title: String, branch: String) throws {
            let data = try JSONSerialization.data(withJSONObject: [
                "cliSessionId": "fixture-session", "sessionId": "local_fixture",
                "title": title, "branch": branch,
            ])
            try data.write(to: desktopDirectory.appendingPathComponent("local_fixture.json"))
        }

        func info(cwd: URL?, environment: [String: String] = [:]) throws -> SessionInfo {
            var payload: [String: Any] = [
                "hook_event_name": "PermissionRequest", "session_id": "fixture-session",
                "transcript_path": transcript.path,
            ]
            if let cwd {
                payload["cwd"] = cwd.path
            }
            let event = try #require(HookEvent(json: ["payload": payload, "env": environment]))
            return SessionLookup.info(for: event, desktopSessionsPath: desktopDirectory.path)
        }
    }

    @Test func localRepositoryAndBranchStaySeparateFromSessionName() throws {
        let fixture = try Fixture()
        let repository = try fixture.repository(branch: "codex/current")
        let cwd = repository.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        try fixture.writeTranscript(title: "Transcript task", branch: "stale/transcript")
        try fixture.writeDesktop(title: "Refine SmallKnock", branch: "stale/desktop")
        let info = try fixture.info(cwd: cwd)
        #expect(info.title == "Refine SmallKnock")
        #expect(info.repositoryName == "sample")
        #expect(info.locationLabel == "sample")
        #expect(info.compactLocationLabel == "sample")
        #expect(info.branchLabel == "codex/current")
        #expect(info.workspacePath == cwd.path)
        #expect(info.openURL?.absoluteString == "claude://claude.ai/epitaxy/local_fixture")
    }

    @Test func linkedWorktreeUsesPrimaryRepositoryNameAndItsOwnCurrentBranch() throws {
        let fixture = try Fixture()
        let primary = try fixture.repository()
        let worktree = fixture.directory.appendingPathComponent("ticket-42")
        try fixture.git(["worktree", "add", "-qb", "codex/worktree", worktree.path], in: primary)
        // A deliberately credential-shaped fixture URL must never become display identity.
        try fixture.git(["config", "remote.origin.url", "https://fake-user:fake-token@example.invalid/private-name.git"], in: primary)
        let info = try fixture.info(cwd: worktree)
        #expect(info.repositoryName == "sample")
        #expect(info.branchLabel == "codex/worktree")
        #expect(info.workspacePath == worktree.path)
        #expect(info.locationLabel?.contains("fake-token") == false)
    }

    @Test func detachedHEADDoesNotResurrectMetadataBranch() throws {
        let fixture = try Fixture()
        let repository = try fixture.repository()
        try fixture.git(["checkout", "--detach", "-q", "HEAD"], in: repository)
        try fixture.writeTranscript(title: "Detached task", branch: "stale/transcript")
        try fixture.writeDesktop(title: "Detached task", branch: "stale/desktop")
        let info = try fixture.info(cwd: repository)
        #expect(info.repositoryName == "sample")
        #expect(info.branch == nil)
        #expect(info.branchLabel == nil)
    }

    @Test func unbornRepositoryStillHasItsSymbolicBranch() throws {
        let fixture = try Fixture()
        let repository = try fixture.repository(branch: "fresh", commit: false)
        let info = try fixture.info(cwd: repository)
        #expect(info.repositoryName == "sample")
        #expect(info.branchLabel == "fresh")
    }

    @Test func nonRepositoryFallsBackToWorkingDirectoryAndMetadata() throws {
        let fixture = try Fixture()
        let cwd = try fixture.folder("notes with spaces")
        try fixture.writeTranscript(title: "Review the notes", branch: "metadata/fallback")
        let info = try fixture.info(cwd: cwd)
        #expect(info.title == "Review the notes")
        #expect(info.repositoryName == nil)
        #expect(info.locationLabel == cwd.path)
        #expect(info.compactLocationLabel == "notes with spaces")
        #expect(info.branchLabel == "metadata/fallback")
    }

    @Test func missingPathsAndMetadataHaveUsefulFolderFallbacks() throws {
        let fixture = try Fixture()
        let cwd = fixture.directory.appendingPathComponent("missing-folder")
        let info = try fixture.info(cwd: cwd)
        #expect(info.title == "missing-folder")
        #expect(info.locationLabel == cwd.path)
        #expect(info.compactLocationLabel == "missing-folder")
        #expect(info.repositoryName == nil)
        #expect(info.branchLabel == nil)
        let noPath = try fixture.info(cwd: nil)
        #expect(noPath.title == "Claude Code")
        #expect(noPath.locationLabel == nil)
        #expect(noPath.compactLocationLabel == nil)
        #expect(noPath.branchLabel == nil)
    }

    @Test func labelHelpersUsePlainFragmentsAndAbbreviateHome() {
        let info = SessionInfo(
            title: "Task", workspacePath: NSHomeDirectory() + "/Projects/example",
            repositoryName: "  ", branch: " HEAD "
        )
        #expect(info.locationLabel == "~/Projects/example")
        #expect(info.compactLocationLabel == "example")
        #expect(info.branchLabel == nil)
        #expect(SessionInfo(title: "Root", workspacePath: "/").compactLocationLabel == "/")
        let blank = SessionInfo(title: "Task", workspacePath: " \n ", repositoryName: "\t", branch: " ")
        #expect(blank.locationLabel == nil)
        #expect(blank.compactLocationLabel == nil)
        #expect(blank.branchLabel == nil)
    }

    @Test func blankDesktopFieldsDoNotHideTranscriptIdentity() throws {
        let fixture = try Fixture()
        let cwd = try fixture.folder("notes")
        try fixture.writeTranscript(title: "Transcript task", branch: "metadata/branch")
        try fixture.writeDesktop(title: " \n ", branch: "\t")
        let info = try fixture.info(cwd: cwd)
        #expect(info.title == "Transcript task")
        #expect(info.branchLabel == "metadata/branch")
    }

    @Test func bridgeURLAndTerminalIdentityKeepTheirExistingBehavior() throws {
        let fixture = try Fixture()
        let info = try fixture.info(cwd: nil, environment: [
            "CLAUDE_CODE_BRIDGE_SESSION_ID": "bridge-fixture", "__CFBundleIdentifier": "com.example.terminal",
        ])
        #expect(info.openURL?.absoluteString == "https://claude.ai/code/bridge-fixture")
        #expect(info.terminalBundleID == "com.example.terminal")
    }
}
