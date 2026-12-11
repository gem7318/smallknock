import Foundation

/// Adds SmallKnock's hooks to a Claude Code settings file, or takes them out again.
///
/// Only direct invocations of smallknock-hook are touched. Other hooks in the same group are preserved.
/// The previous changed file is kept beside it as `<name>.smallknock-backup`.
public enum HookSettings {
    /// A setup failure with a message fit to print.
    public struct SettingsError: Error, CustomStringConvertible, Sendable {
        public let description: String

        public init(_ description: String) {
            self.description = description
        }
    }

    /// Test seams for the two steps that can fail halfway.
    public struct FileOperations {
        /// Moves the finished temporary file over its destination.
        public var replace: (_ source: String, _ destination: String) throws -> Void
        /// Runs after the backup is written and before the settings file is replaced.
        public var beforeWrite: (() -> Void)?

        public init(
            replace: @escaping (String, String) throws -> Void = HookSettings.replaceFile,
            beforeWrite: (() -> Void)? = nil
        ) {
            self.replace = replace
            self.beforeWrite = beforeWrite
        }
    }

    public static let hookName = "smallknock-hook"

    // MARK: What we install

    /// The hook entry for each event in hook-events.json, in the file's order. `why` is documentation only.
    public static func wanted(events: Data, hookPath: String) throws -> [(event: String, entry: JSON)] {
        guard let definitions = (try? JSON(parsing: events))?.objectValue else {
            throw SettingsError("The hook definition file is not a JSON object.")
        }
        return try definitions.map { event, definition in
            guard let options = definition.objectValue else {
                throw SettingsError("The hook definition for \(event) is not a JSON object.")
            }
            var hook: [(key: String, value: JSON)] = [("type", .string("command")), ("command", .string(shellQuote(hookPath)))]
            var group: [(key: String, value: JSON)] = []
            for (key, value) in options {
                switch key {
                case "why": continue
                case "matcher":
                    if let matcher = value.stringValue, !matcher.isEmpty {
                        group.append((key, value))
                    }
                default: hook.append((key, value))
                }
            }
            group.append(("hooks", .array([.object(hook)])))
            return (event, .object(group))
        }
    }

    /// Quotes a word the way a POSIX shell reads it back as the same single word.
    public static func shellQuote(_ text: String) -> String {
        let safe = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789@%+=:,./-_")
        if !text.isEmpty, text.allSatisfy({ safe.contains($0) }) {
            return text
        }
        return "'" + text.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    /// Only the hook's own direct executable, never text mentioning it or a shell wrapper.
    public static func isOurs(_ hook: JSON) -> Bool {
        guard hook["type"]?.stringValue == "command", let command = hook["command"]?.stringValue,
              let executable = HookHealth.directExecutable(command)
        else { return false }
        return (executable as NSString).lastPathComponent == hookName
    }

    // MARK: Updating the file

    /// Returns whether the file changed. `wanted` is ignored when removing.
    public static func update(
        path: String,
        remove: Bool = false,
        wanted: [(event: String, entry: JSON)] = [],
        operations: FileOperations = FileOperations()
    ) throws -> Bool {
        // Keep symlink-based settings setups intact by replacing their destination, not the link.
        let path = resolvingLink(path)
        let fileManager = FileManager.default
        if remove, !fileManager.fileExists(atPath: path) {
            return false
        }
        let directory = (path as NSString).deletingLastPathComponent
        do {
            try fileManager.createDirectory(atPath: directory, withIntermediateDirectories: true)
        } catch {
            throw SettingsError("could not create \(directory): \(error.localizedDescription)")
        }
        // Serialize our own installers. The comparison before replacement also detects edits by
        // noncooperating writers that occurred while we prepared the new file.
        let lockDescriptor = open(path + ".smallknock-lock", O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard lockDescriptor >= 0 else { throw posixError("could not open the lock file for", path) }
        defer { close(lockDescriptor) }
        flock(lockDescriptor, LOCK_EX)

        let (original, parsed) = try read(path)
        var settings = parsed
        let previous = settings
        var hooks = settings["hooks"] ?? .object([])
        let wantedByEvent = Dictionary(wanted.map { ($0.event, $0.entry) }, uniquingKeysWith: { $1 })
        let events = Set(hooks.objectValue?.map(\.key) ?? []).union(wantedByEvent.keys).sorted()
        for event in events {
            var groups: [JSON] = []
            for group in hooks[event]?.arrayValue ?? [] {
                let all = group["hooks"]?.arrayValue ?? []
                let remaining = all.filter { !isOurs($0) }
                if remaining.count == all.count {
                    groups.append(group)
                } else if !remaining.isEmpty {
                    var kept = group
                    kept["hooks"] = .array(remaining)
                    groups.append(kept)
                }
            }
            if !remove, let entry = wantedByEvent[event] {
                groups.append(entry)
            }
            hooks[event] = groups.isEmpty ? nil : .array(groups)
        }
        settings["hooks"] = hooks.objectValue?.isEmpty == true ? nil : hooks
        if settings == previous {
            return false
        }
        let updated = Data((settings.pretty() + "\n").utf8)
        let mode = original == nil ? 0o600 : permissions(of: path)

        func unchanged() throws {
            if fileManager.contents(atPath: path) != original {
                throw SettingsError("Settings changed during setup. Settings were not overwritten; run setup again.")
            }
        }
        try unchanged()
        if let original {
            try atomicWrite(path + ".smallknock-backup", original, mode: mode, operations: operations)
        }
        operations.beforeWrite?()
        try atomicWrite(path, updated, mode: mode, operations: operations, beforeReplace: unchanged)
        return true
    }

    /// The settings as JSON, or an empty object when there is no file.
    private static func read(_ path: String) throws -> (original: Data?, settings: JSON) {
        guard FileManager.default.fileExists(atPath: path) else { return (nil, .object([])) }
        guard let original = FileManager.default.contents(atPath: path) else {
            throw SettingsError("could not read \(path)")
        }
        guard let settings = try? JSON(parsing: original) else {
            throw SettingsError("Settings are not valid JSON; repair the file before changing hooks.")
        }
        guard settings.objectValue != nil, settings["hooks"] == nil || settings["hooks"]?.objectValue != nil else {
            throw SettingsError("Settings and their hooks entry must be JSON objects; no settings were changed.")
        }
        for (_, groups) in settings["hooks"]?.objectValue ?? [] {
            guard let groups = groups.arrayValue else {
                throw SettingsError("Each hook event must contain a list of groups; no settings were changed.")
            }
            for group in groups {
                guard let hooks = group["hooks"]?.arrayValue, hooks.allSatisfy({ $0.objectValue != nil }) else {
                    throw SettingsError("A hook group is malformed; no settings were changed.")
                }
            }
        }
        return (original, settings)
    }

    /// Never exposes a partially written file, even if writing or replacement fails.
    private static func atomicWrite(
        _ path: String, _ data: Data, mode: mode_t, operations: FileOperations,
        beforeReplace: (() throws -> Void)? = nil
    ) throws {
        var template = Array(((path as NSString).deletingLastPathComponent + "/.smallknock-XXXXXX").utf8CString)
        let descriptor = mkstemp(&template)
        guard descriptor >= 0 else { throw posixError("could not create a temporary file for", path) }
        let temporary = String(decoding: template.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        var replaced = false
        defer {
            if !replaced {
                unlink(temporary)
            }
        }
        do {
            fchmod(descriptor, mode)
            let written = data.withUnsafeBytes { buffer -> Bool in
                var offset = 0
                while offset < buffer.count {
                    let count = write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                    if count <= 0 {
                        return false
                    }
                    offset += count
                }
                return true
            }
            guard written, fsync(descriptor) == 0 else { throw posixError("could not write", path) }
            close(descriptor)
        } catch {
            close(descriptor)
            throw error
        }
        try beforeReplace?()
        try operations.replace(temporary, path)
        replaced = true
    }

    public static func replaceFile(_ source: String, _ destination: String) throws {
        guard rename(source, destination) == 0 else { throw posixError("could not replace", destination) }
    }

    private static func permissions(of path: String) -> mode_t {
        var info = stat()
        return stat(path, &info) == 0 ? info.st_mode & 0o7777 : 0o600
    }

    private static func posixError(_ action: String, _ path: String) -> SettingsError {
        SettingsError("\(action) \(path): \(String(cString: strerror(errno)))")
    }

    /// Follows a symlink at `path` to the file it names, even if that file does not exist yet.
    private static func resolvingLink(_ path: String) -> String {
        var path = path
        for _ in 0 ..< 16 {
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else { break }
            path = target.hasPrefix("/") ? target : ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(target)
        }
        return path
    }
}
