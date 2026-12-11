import Foundation

/// Finds a session's name, local repository identity, and a way back to it.
/// File and Git reads run in AskStore's detached enrichment task, never its main-actor update.
enum SessionLookup {
    private static let desktopSessions = NSHomeDirectory()
        + "/Library/Application Support/Claude/claude-code-sessions"

    static func info(for event: HookEvent, desktopSessionsPath: String = desktopSessions) -> SessionInfo {
        let folder = nonempty(event.cwd) == nil ? "Claude Code" : event.folderTitle
        var info = SessionInfo(
            title: folder, terminalBundleID: event.environment["__CFBundleIdentifier"], workspacePath: event.cwd
        )
        var metadataBranch: String?
        if let path = event.transcriptPath {
            if let title = transcriptTitle(path: path) {
                info.title = title
            }
            metadataBranch = transcriptBranch(path: path)
        }
        if let bridge = event.environment["CLAUDE_CODE_BRIDGE_SESSION_ID"] {
            info.openURL = URL(string: "https://claude.ai/code/\(bridge)")
        }
        if let desktop = desktopMetadata(cliSessionID: event.sessionID, directory: desktopSessionsPath) {
            if let title = nonempty(desktop["title"] as? String) {
                info.title = title
            }
            if let branch = nonempty(desktop["branch"] as? String) {
                metadataBranch = branch == "HEAD" ? nil : branch
            }
            if let local = desktop["sessionId"] as? String {
                info.openURL = URL(string: "claude://claude.ai/epitaxy/\(local)")
            }
        }
        if let git = localGitInfo(cwd: event.cwd) {
            info.repositoryName = git.repositoryName
            // A detached HEAD is a known absence, not permission to show an old metadata branch.
            info.branch = git.branchIsKnown ? git.branch : metadataBranch
        } else {
            info.branch = metadataBranch
        }
        return info
    }

    private struct GitInfo {
        let repositoryName: String
        let branch: String?
        let branchIsKnown: Bool
    }

    /// Uses only local Git metadata. Repository names come from checkout paths, never remote URLs.
    private static func localGitInfo(cwd: String?) -> GitInfo? {
        guard let cwd, cwd.hasPrefix("/") else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDirectory), isDirectory.boolValue,
              let root = git(["rev-parse", "--show-toplevel"], cwd: cwd), root.status == 0
        else { return nil }
        let rootPath = root.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rootPath.isEmpty else { return nil }
        var repositoryName = URL(fileURLWithPath: rootPath).lastPathComponent
        // The first entry is the primary checkout (or bare repository). A linked worktree's own
        // directory often carries a ticket or branch name, which is not the repository's identity.
        if let worktrees = git(["worktree", "list", "--porcelain", "-z"], cwd: cwd), worktrees.status == 0,
           let primary = worktrees.output.split(separator: "\0").first, primary.hasPrefix("worktree ")
        {
            let primaryPath = String(primary.dropFirst("worktree ".count))
            let primaryName = URL(fileURLWithPath: primaryPath).lastPathComponent
            if !primaryName.isEmpty {
                repositoryName = primaryName
            }
        }
        let branchResult = git(["symbolic-ref", "--quiet", "--short", "HEAD"], cwd: cwd)
        let branch = branchResult.flatMap { result -> String? in
            guard result.status == 0 else { return nil }
            let value = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        return GitInfo(
            repositoryName: repositoryName, branch: branch,
            branchIsKnown: branchResult.map { $0.status == 0 || $0.status == 1 } ?? false
        )
    }

    private static func git(_ arguments: [String], cwd: String) -> (status: Int32, output: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-pager", "--no-optional-locks", "-c", "core.fsmonitor=false", "-C", cwd] + arguments
        // An inherited GIT_DIR or GIT_WORK_TREE must not redirect this session's lookup elsewhere.
        // These metadata reads need neither global config nor an interactive credential helper.
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let timeout = DispatchWorkItem {
            if process.isRunning {
                process.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: timeout)
        defer { timeout.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationReason == .exit else { return nil }
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private static func desktopMetadata(cliSessionID: String, directory: String) -> [String: Any]? {
        guard let files = FileManager.default.enumerator(atPath: directory) else { return nil }
        let needle = Data(cliSessionID.utf8)
        for case let file as String in files where file.hasSuffix(".json") && file.contains("local_") {
            let url = URL(fileURLWithPath: directory).appendingPathComponent(file)
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.range(of: needle) != nil,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  json["cliSessionId"] as? String == cliSessionID
            else { continue }
            return json
        }
        return nil
    }

    private static func tail(path: String, bytes: UInt64 = 512 * 1024) -> [Substring] {
        guard let handle = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > bytes ? size - bytes : 0)
        guard let data = try? handle.readToEnd() else { return [] }
        // The cut can land inside a character, so decode leniently; the partial first line fails to parse.
        return String(decoding: data, as: UTF8.self).split(separator: "\n")
    }

    private static func transcriptBranch(path: String) -> String? {
        for line in tail(path: path, bytes: 64 * 1024).reversed() where line.contains("\"gitBranch\"") {
            if let row = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
               let branch = nonempty(row["gitBranch"] as? String)
            {
                return branch == "HEAD" ? nil : branch
            }
        }
        return nil
    }

    private static func transcriptTitle(path: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return nil }
        for (marker, key) in [("\"customTitle\":", "customTitle"), ("\"aiTitle\":", "aiTitle")] {
            guard let hit = data.range(of: Data(marker.utf8), options: .backwards) else { continue }
            let start = data[..<hit.lowerBound].lastIndex(of: 10).map { $0 + 1 } ?? data.startIndex
            let end = data[hit.upperBound...].firstIndex(of: 10) ?? data.endIndex
            if let row = (try? JSONSerialization.jsonObject(with: data[start ..< end])) as? [String: Any],
               let title = nonempty(row[key] as? String)
            {
                return title
            }
        }
        return nil
    }
}
