import CoreFoundation
import Foundation

/// Checks the user settings file, not whether a running session has connected. Project, managed and
/// command-line settings can override this file, so configuration alone is never a connection check.
public enum HookHealth {
    public struct Requirement: Decodable, Equatable, Sendable {
        public let matcher: String?
        public let timeout: Double
        public let asynchronous: Bool?
        public let asyncRewake: Bool?

        enum CodingKeys: String, CodingKey {
            case matcher, timeout, asyncRewake
            case asynchronous = "async"
        }
    }

    public struct EventStatus: Equatable, Identifiable, Sendable {
        public let event: String
        public let issue: String?
        public init(event: String, issue: String?) {
            self.event = event
            self.issue = issue
        }

        public var id: String {
            event
        }

        public var isConfigured: Bool {
            issue == nil
        }
    }

    public struct Report: Equatable, Sendable {
        public let statuses: [EventStatus]
        public let issue: String?

        public init(statuses: [EventStatus], issue: String?) {
            self.statuses = statuses
            self.issue = issue
        }

        public var isConfigured: Bool {
            issue == nil && !statuses.isEmpty && statuses.allSatisfy(\.isConfigured)
        }

        public var missingEvents: [String] {
            if statuses.isEmpty {
                return ["the hook list"]
            }
            return statuses.filter { !$0.isConfigured }.map(\.event)
        }

        public var summary: String {
            if isConfigured {
                return "Configured"
            }
            return issue == nil ? "\(missingEvents.count) need attention" : "Needs attention"
        }

        /// Safe to copy: no paths, commands, session IDs, question text or other settings values.
        public var diagnosticText: String {
            var lines = ["Hook configuration: \(summary)", "Connection: not tested by this settings check"]
            if let issue {
                lines.append(issue)
            }
            lines += statuses.map { "\($0.event): \($0.issue ?? "Configured")" }
            lines.append("Scope: user settings only; session or managed settings may override them.")
            return lines.joined(separator: "\n")
        }
    }

    /// Read from the app bundle. The command line tool reads the same file by path with `load(from:)`, so
    /// installation and validation use the same requirements.
    public static let requirements: [String: Requirement] = {
        guard let url = Bundle.main.url(forResource: "hook-events", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return [:] }
        return (try? JSONDecoder().decode([String: Requirement].self, from: data)) ?? [:]
    }()

    public static var events: [String] {
        requirements.keys.sorted()
    }

    /// Reads a hook-events.json file, or nil when it is missing or malformed.
    public static func load(from path: String) -> [String: Requirement]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONDecoder().decode([String: Requirement].self, from: data)
    }

    public static func inspect(
        settingsPath: String = NSHomeDirectory() + "/.claude/settings.json",
        hookPath: String = Bundle.main.bundlePath + "/Contents/MacOS/smallknock-hook",
        requirements: [String: Requirement] = HookHealth.requirements
    ) -> Report {
        let events = requirements.keys.sorted()
        func unavailable(_ issue: String) -> Report {
            Report(statuses: events.map { EventStatus(event: $0, issue: issue) }, issue: issue)
        }
        guard !events.isEmpty else {
            return unavailable("The app's hook definition is unavailable. Reinstall SmallKnock.")
        }
        guard FileManager.default.isExecutableFile(atPath: hookPath) else {
            return unavailable("This copy's hook executable is unavailable. Reinstall SmallKnock.")
        }
        guard let data = FileManager.default.contents(atPath: settingsPath) else {
            return unavailable("Claude Code settings could not be read. Install the hooks or check file access.")
        }
        guard let settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return unavailable("Claude Code settings are not a JSON object. Repair the file, then check again.")
        }
        if let disabled = settings["disableAllHooks"] {
            guard let value = boolean(disabled) else {
                return unavailable("disableAllHooks must be true or false. Repair the setting, then check again.")
            }
            if value {
                return unavailable("Hooks are disabled in these settings. Enable hooks in Claude Code, then check again.")
            }
        }
        guard let hooks = settings["hooks"] as? [String: Any] else {
            return unavailable("No valid hooks configuration was found. Install the SmallKnock hooks.")
        }
        let statuses = events.map { event -> EventStatus in
            guard let requirement = requirements[event], let groups = hooks[event] as? [[String: Any]] else {
                return EventStatus(event: event, issue: "Missing hook. Install the SmallKnock hooks.")
            }
            var issues: [String] = []
            for group in groups {
                for hook in group["hooks"] as? [[String: Any]] ?? [] {
                    guard hook["type"] as? String == "command",
                          let command = hook["command"] as? String,
                          directExecutable(command) == hookPath
                    else { continue }
                    if let issue = configurationIssue(group: group, hook: hook, requirement: requirement) {
                        issues.append(issue)
                    } else {
                        return EventStatus(event: event, issue: nil)
                    }
                }
            }
            return EventStatus(
                event: event,
                issue: issues.first ?? "No direct command for this copy of SmallKnock. Reinstall the hooks."
            )
        }
        return Report(statuses: statuses, issue: nil)
    }

    private static func configurationIssue(
        group: [String: Any], hook: [String: Any], requirement: Requirement
    ) -> String? {
        guard matcherCovers(group["matcher"], required: requirement.matcher) else {
            return "The matcher does not cover the required events. Reinstall the hooks."
        }
        guard let timeout = number(hook["timeout"]), timeout >= requirement.timeout else {
            return "The timeout is missing or too short. Reinstall the hooks."
        }
        for (key, expected) in [("async", requirement.asynchronous ?? false), ("asyncRewake", requirement.asyncRewake ?? false)] {
            let actual = hook[key].map(boolean) ?? false
            guard actual == expected else {
                return "The \(key) option is incorrect. Reinstall the hooks."
            }
        }
        return nil
    }

    private static func boolean(_ value: Any) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    private static func matcherCovers(_ value: Any?, required: String?) -> Bool {
        if value != nil, !(value is String) {
            return false
        }
        let matcher = value as? String ?? ""
        let universal = ["", "*", ".*", "^.*$"].contains(matcher)
        guard let required else { return universal }
        if universal {
            return true
        }
        // PreToolUse must cover every tool, not merely today's known tool names.
        guard required != "*", let regex = try? NSRegularExpression(pattern: matcher) else { return false }
        return required.components(separatedBy: "|").allSatisfy { tool in
            regex.firstMatch(in: tool, range: NSRange(tool.startIndex..., in: tool)) != nil
        }
    }

    /// Parses one literal shell word without executing it. Shell wrappers, extra arguments,
    /// expansions and operators cannot count as the configured hook executable.
    public static func directExecutable(_ command: String) -> String? {
        let characters = Array(command.trimmingCharacters(in: .whitespacesAndNewlines))
        var result = ""
        var quote: Character?
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "\n" || character == "\r" {
                return nil
            }
            if quote == "'" {
                if character == "'" {
                    quote = nil
                } else {
                    result.append(character)
                }
            } else if character == "\\" {
                index += 1
                guard index < characters.count else { return nil }
                let next = characters[index]
                if next == "\n" || next == "\r" {
                    return nil
                }
                if quote == "\"", !["$", "`", "\"", "\\"].contains(next) {
                    result.append("\\")
                }
                result.append(next)
            } else if character == quote {
                quote = nil
            } else if quote == nil, character == "'" || character == "\"" {
                quote = character
            } else if quote == "\"", "$`".contains(character) {
                return nil
            } else if quote == nil, character.isWhitespace {
                guard characters[index...].allSatisfy(\.isWhitespace) else { return nil }
                break
            } else if quote == nil, ";&|<>$`*?[](){}~".contains(character) {
                return nil
            } else {
                result.append(character)
            }
            index += 1
        }
        return quote == nil && result.hasPrefix("/") ? result : nil
    }
}
