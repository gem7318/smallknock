import Foundation
import SmallknockShared
import SmallknockSocket

/// Everything the command line tool touches outside its own process, so tests can point each piece at a
/// temporary location and never reach the real settings, preferences or socket.
public struct CLIEnvironment {
    public var settingsPath: String
    /// The user's global Claude Code instructions file.
    public var claudeMDPath: String
    /// Whether stdin is a terminal a person can answer at.
    public var isInteractive: Bool
    /// Shows a prompt without a newline and returns the typed line, or nil at end of input.
    public var ask: (String) -> String?
    public var hookPath: String
    public var eventsPath: String
    public var socketPath: String
    public var config: any ConfigStore
    /// The program `link` points at.
    public var executablePath: String
    /// `link` uses the first directory when it already exists and can be written, else creates the second.
    public var linkDirectories: (preferred: String, fallback: String)
    /// The PATH, to tell whether the link's directory is on it.
    public var searchPath: String
    public var output: (String) -> Void
    public var error: (String) -> Void

    public init(
        settingsPath: String, claudeMDPath: String, isInteractive: Bool, ask: @escaping (String) -> String?,
        hookPath: String, eventsPath: String, socketPath: String,
        config: any ConfigStore, executablePath: String,
        linkDirectories: (preferred: String, fallback: String), searchPath: String,
        output: @escaping (String) -> Void, error: @escaping (String) -> Void
    ) {
        self.settingsPath = settingsPath
        self.claudeMDPath = claudeMDPath
        self.isInteractive = isInteractive
        self.ask = ask
        self.hookPath = hookPath
        self.eventsPath = eventsPath
        self.socketPath = socketPath
        self.config = config
        self.executablePath = executablePath
        self.linkDirectories = linkDirectories
        self.searchPath = searchPath
        self.output = output
        self.error = error
    }

    /// The real locations, derived from where this program runs: the hook is its neighbour and the hook
    /// definitions sit in the app's Resources.
    public static func live() -> CLIEnvironment {
        let executable = runningExecutable()
        let directory = (executable as NSString).deletingLastPathComponent
        return CLIEnvironment(
            settingsPath: NSHomeDirectory() + "/.claude/settings.json",
            claudeMDPath: NSHomeDirectory() + "/.claude/CLAUDE.md",
            isInteractive: isatty(STDIN_FILENO) != 0,
            ask: { prompt in
                FileHandle.standardOutput.write(Data(prompt.utf8))
                return readLine()
            },
            hookPath: directory + "/" + HookSettings.hookName,
            eventsPath: ((directory as NSString).deletingLastPathComponent as NSString)
                .appendingPathComponent("Resources/hook-events.json"),
            socketPath: SmallknockSocket.path,
            config: PreferencesDomain(),
            executablePath: executable,
            linkDirectories: ("/usr/local/bin", NSHomeDirectory() + "/.local/bin"),
            searchPath: ProcessInfo.processInfo.environment["PATH"] ?? "",
            output: { FileHandle.standardOutput.write(Data(($0 + "\n").utf8)) },
            error: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
        )
    }

    /// This program's own path with symlinks resolved, so a PATH link still finds the app's neighbours.
    static func runningExecutable() -> String {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return CommandLine.arguments[0] }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
