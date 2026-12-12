import Foundation

/// Adds one line to the user's global Claude Code instructions file, or takes it out again.
///
/// The line sits between marker comments so removal finds exactly what was added. The previous changed
/// file is kept beside it as `<name>.smallknock-backup`, like the settings file.
public enum ClaudeInstructions {
    public static let beginMarker = "<!-- smallknock:begin -->"
    public static let endMarker = "<!-- smallknock:end -->"
    public static let line = "When you need a decision or a go-ahead from me, ask with AskUserQuestion, not a next-step box or a question at the end of a message. In `mcp__ccd_turn__wrap_up`, leave out `ask` and `actions`."

    static var block: String {
        "\(beginMarker)\n\(line)\n\(endMarker)\n"
    }

    /// Appends the marked block. Returns false, changing nothing, when it is already there.
    public static func add(path: String) throws -> Bool {
        let path = HookSettings.resolvingLink(path)
        let original = try read(path)
        let text = original.map { String(decoding: $0, as: UTF8.self) } ?? ""
        if text.contains(beginMarker) {
            return false
        }
        var updated = text
        if !updated.isEmpty {
            if !updated.hasSuffix("\n") {
                updated += "\n"
            }
            updated += "\n"
        }
        updated += block
        try write(path, original: original, updated: updated)
        return true
    }

    /// Removes every marked block and the blank line before it. Returns false when there is nothing to remove.
    public static func remove(path: String) throws -> Bool {
        let path = HookSettings.resolvingLink(path)
        guard let original = try read(path) else { return false }
        var text = String(decoding: original, as: UTF8.self)
        var changed = false
        while let begin = text.range(of: beginMarker),
              let end = text.range(of: endMarker, range: begin.upperBound ..< text.endIndex)
        {
            var lower = begin.lowerBound
            var upper = end.upperBound
            if upper < text.endIndex, text[upper] == "\n" {
                upper = text.index(after: upper)
            }
            // The blank line that preceded the block: the newline ending the previous line plus one empty line.
            if lower > text.startIndex {
                let before = text.index(before: lower)
                if text[before] == "\n", before > text.startIndex, text[text.index(before: before)] == "\n" {
                    lower = before
                }
            }
            text.removeSubrange(lower ..< upper)
            changed = true
        }
        guard changed else { return false }
        try write(path, original: original, updated: text)
        return true
    }

    private static func read(_ path: String) throws -> Data? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        guard let data = FileManager.default.contents(atPath: path) else {
            throw HookSettings.SettingsError("could not read \(path)")
        }
        return data
    }

    private static func write(_ path: String, original: Data?, updated: String) throws {
        let directory = (path as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        } catch {
            throw HookSettings.SettingsError("could not create \(directory): \(error.localizedDescription)")
        }
        let operations = HookSettings.FileOperations()
        let mode = original == nil ? 0o600 : HookSettings.permissions(of: path)
        if let original {
            try HookSettings.atomicWrite(path + ".smallknock-backup", original, mode: mode, operations: operations)
        }
        try HookSettings.atomicWrite(path, Data(updated.utf8), mode: mode, operations: operations)
    }
}
