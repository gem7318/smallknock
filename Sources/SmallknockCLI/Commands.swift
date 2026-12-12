import Foundation
import SmallknockShared

/// The `smallknock` command line tool. `run` returns the exit status, so tests can call it directly.
public enum SmallknockCommand {
    public static let usage = """
    usage: smallknock <command>

      hooks install|remove|status   add, remove or check the Claude Code hooks; install and
                                    remove also add or remove a line in ~/.claude/CLAUDE.md
                                    (install asks first; --claude-md or --no-claude-md skips
                                    the question)
      list                          show the open questions as JSON
      answer <id> <answer>          answer a question; <answer> is a JSON object of
                                    question text to answer text, or for a one-question
                                    ask an option number, an option label or free text
      key <action>                  do what a shortcut does (silence, showAll, skip, next,
                                    dismiss, open, reply, back, list, settings, preview,
                                    layout, showKeys, expand, sortOrder, jump1-9, 1-5)
      open                          open the current question's chat
      settings                      open SmallKnock's Settings
      config list                   show the stored settings
      config get <key>              show one setting
      config set <key> <value>      change one setting
      link                          put smallknock on your PATH
      help                          show this text

    config keys: \(ConfigKey.names)
    """

    public static func run(_ arguments: [String], environment: CLIEnvironment) -> Int32 {
        guard let command = arguments.first else {
            environment.output(usage)
            return 0
        }
        let rest = Array(arguments.dropFirst())
        switch command {
        case "help", "-h", "--help":
            environment.output(usage)
            return 0
        case "hooks":
            return hooks(rest, environment)
        case "list":
            guard rest.isEmpty else { return usageError("usage: smallknock list", environment) }
            return control(["ctl": "list"], environment)
        case "answer":
            return answer(rest, environment)
        case "key":
            guard rest.count == 1 else {
                return usageError("usage: smallknock key <silence|showAll|skip|next|dismiss|open|reply|back|list|settings|preview|layout|showKeys|expand|sortOrder|jump1-9|1-5>", environment)
            }
            return control(["ctl": "key", "arg": rest[0]], environment)
        case "open", "settings":
            guard rest.isEmpty else { return usageError("usage: smallknock \(command)", environment) }
            return control(["ctl": "key", "arg": command], environment)
        case "config":
            return config(rest, environment)
        case "link":
            guard rest.isEmpty else { return usageError("usage: smallknock link", environment) }
            return link(environment)
        default:
            return usageError("smallknock: unknown command \"\(command)\"\n\n" + usage, environment)
        }
    }

    private static func usageError(_ message: String, _ environment: CLIEnvironment) -> Int32 {
        environment.error(message)
        return 2
    }

    // MARK: Hooks

    private static func hooks(_ arguments: [String], _ environment: CLIEnvironment) -> Int32 {
        let flags = arguments.dropFirst()
        guard let verb = arguments.first, ["install", "remove", "status"].contains(verb),
              flags.isEmpty || (verb == "install" && flags.count == 1 && ["--claude-md", "--no-claude-md"].contains(flags[flags.startIndex]))
        else {
            return usageError("usage: smallknock hooks install [--claude-md|--no-claude-md] | remove | status", environment)
        }
        let settingsPath = environment.settingsPath
        if arguments[0] == "status" {
            guard let requirements = HookHealth.load(from: environment.eventsPath) else {
                environment.error("SmallKnock could not read its hook list at \(environment.eventsPath). Reinstall SmallKnock.")
                return 1
            }
            let report = HookHealth.inspect(
                settingsPath: settingsPath, hookPath: environment.hookPath, requirements: requirements
            )
            environment.output("Settings: \(settingsPath)")
            environment.output(report.diagnosticText)
            return report.isConfigured ? 0 : 1
        }
        let remove = arguments[0] == "remove"
        do {
            var wanted: [(event: String, entry: JSON)] = []
            if !remove {
                guard FileManager.default.isExecutableFile(atPath: environment.hookPath) else {
                    throw HookSettings.SettingsError("the hook program was not found at \(environment.hookPath). Run this from the installed app.")
                }
                guard let events = FileManager.default.contents(atPath: environment.eventsPath) else {
                    throw HookSettings.SettingsError("the hook list was not found at \(environment.eventsPath). Reinstall SmallKnock.")
                }
                wanted = try HookSettings.wanted(events: events, hookPath: environment.hookPath)
            }
            let changed = try HookSettings.update(path: settingsPath, remove: remove, wanted: wanted)
            if changed {
                environment.output("\(remove ? "Removed" : "Added") SmallKnock hooks in \(settingsPath)")
            } else {
                environment.output("\(remove ? "No SmallKnock hooks to remove" : "SmallKnock hooks are already configured") in \(settingsPath)")
            }
            if remove {
                return removeInstructionLine(environment)
            }
            return addInstructionLine(flags.first, environment)
        } catch {
            environment.error("SmallKnock could not update hooks: \(error)")
            return 1
        }
    }

    private static func addInstructionLine(_ flag: String?, _ environment: CLIEnvironment) -> Int32 {
        let path = environment.claudeMDPath
        switch flag {
        case "--no-claude-md":
            return 0
        case "--claude-md":
            break
        default:
            guard environment.isInteractive else {
                environment.output("Not adding the AskUserQuestion line to \(path) (no terminal to ask). To add it, run: smallknock hooks install --claude-md")
                return 0
            }
            let answer = environment.ask("Add a line to ~/.claude/CLAUDE.md asking sessions to use AskUserQuestion? [Y/n] ")?
                .trimmingCharacters(in: .whitespaces).lowercased()
            guard answer == "" || answer == "y" || answer == "yes" else { return 0 }
        }
        do {
            let changed = try ClaudeInstructions.add(path: path)
            environment.output(changed ? "Added the AskUserQuestion line to \(path)" : "The AskUserQuestion line is already in \(path)")
            return 0
        } catch {
            environment.error("SmallKnock could not update \(path): \(error)")
            return 1
        }
    }

    private static func removeInstructionLine(_ environment: CLIEnvironment) -> Int32 {
        let path = environment.claudeMDPath
        do {
            let changed = try ClaudeInstructions.remove(path: path)
            environment.output(changed ? "Removed the AskUserQuestion line from \(path)" : "No AskUserQuestion line to remove in \(path)")
            return 0
        } catch {
            environment.error("SmallKnock could not update \(path): \(error)")
            return 1
        }
    }

    // MARK: Talking to the app

    /// Sends a request, prints the app's reply and returns 0 only for a confirmed success.
    private static func control(_ request: [String: Any], _ environment: CLIEnvironment) -> Int32 {
        do {
            let reply = try ControlClient(socketPath: environment.socketPath).send(request)
            environment.output(String(decoding: reply.raw, as: UTF8.self))
            return reply.ok ? 0 : 1
        } catch let failure as ControlError {
            environment.error(failure.message)
            return 1
        } catch {
            environment.error("\(error)")
            return 1
        }
    }

    private static func answer(_ arguments: [String], _ environment: CLIEnvironment) -> Int32 {
        guard arguments.count == 2, let id = Int(arguments[0]) else {
            return usageError(#"usage: smallknock answer <id> '{"<question text>":"<answer>"}'  (or an option number or label)"#, environment)
        }
        let client = ControlClient(socketPath: environment.socketPath)
        var answers: [String: String]
        if let object = (try? JSONSerialization.jsonObject(with: Data(arguments[1].utf8))) as? [String: Any] {
            guard let strings = object as? [String: String], !strings.isEmpty else {
                return usageError("answers must be a JSON object of question text to answer text", environment)
            }
            answers = strings
        } else {
            // A bare answer needs the question it belongs to, so look the ask up first.
            do {
                let list = try client.send(["ctl": "list"]).json
                let ask = (list["asks"] as? [[String: Any]])?.first { $0["id"] as? Int == id }
                guard let ask, let questions = ask["questions"] as? [String], let options = ask["options"] as? [[String]] else {
                    environment.error("no question with that id")
                    return 1
                }
                guard questions.count == 1, options.count == 1 else {
                    environment.error("that ask has \(questions.count) questions; pass a JSON object with an answer for each")
                    return 1
                }
                let text = arguments[1]
                if let number = Int(text), options[0].indices.contains(number - 1) {
                    answers = [questions[0]: options[0][number - 1]]
                } else {
                    answers = [questions[0]: options[0].first { $0.caseInsensitiveCompare(text) == .orderedSame } ?? text]
                }
            } catch let failure as ControlError {
                environment.error(failure.message)
                return 1
            } catch {
                environment.error("\(error)")
                return 1
            }
        }
        return control(["ctl": "answer", "id": id, "answers": answers], environment)
    }

    // MARK: Stored settings

    private static func config(_ arguments: [String], _ environment: CLIEnvironment) -> Int32 {
        let usage = "usage: smallknock config list | get <key> | set <key> <value>"
        guard let verb = arguments.first else { return usageError(usage, environment) }
        func key(at index: Int) -> ConfigKey? {
            guard arguments.indices.contains(index) else { return nil }
            guard let key = ConfigKey(rawValue: arguments[index]) else {
                environment.error("unknown setting \"\(arguments[index])\"; the settings are \(ConfigKey.names)")
                return nil
            }
            return key
        }
        switch verb {
        case "list" where arguments.count == 1:
            let values = currentValues(environment)
            for key in ConfigKey.allCases {
                environment.output("\(key.rawValue) = \(key.display(values[key] ?? key.read(from: environment.config)))")
            }
            return 0
        case "get" where arguments.count == 2:
            guard let key = key(at: 1) else { return 2 }
            environment.output(key.display(currentValues(environment)[key] ?? key.read(from: environment.config)))
            return 0
        case "set" where arguments.count == 3:
            guard let key = key(at: 1) else { return 2 }
            let value: ConfigValue
            do {
                value = try key.parse(arguments[2])
            } catch {
                environment.error("\(error)")
                return 2
            }
            do {
                let reply = try ControlClient(socketPath: environment.socketPath)
                    .send(["ctl": "config", "op": "set", "key": key.rawValue, "value": key.json(value)])
                guard reply.ok else {
                    environment.error(reply.json["error"] as? String ?? "SmallKnock refused the setting")
                    return 1
                }
                environment.output("\(key.rawValue) = \(key.display(value)) (applied to the running app)")
            } catch ControlError.notRunning {
                key.write(value, to: environment.config)
                environment.output("\(key.rawValue) = \(key.display(value)) (saved; SmallKnock is not running, so it applies when it starts)")
            } catch let failure as ControlError {
                environment.error(failure.message)
                return 1
            } catch {
                environment.error("\(error)")
                return 1
            }
            return 0
        default:
            return usageError(usage, environment)
        }
    }

    /// What the running app holds right now, or nothing when it is not running: its panel's real width, for
    /// one, is not stored until someone resizes it.
    private static func currentValues(_ environment: CLIEnvironment) -> [ConfigKey: ConfigValue] {
        guard let reply = try? ControlClient(socketPath: environment.socketPath).send(["ctl": "config", "op": "list"]),
              reply.ok, let values = reply.json["values"] as? [String: Any]
        else { return [:] }
        var result: [ConfigKey: ConfigValue] = [:]
        for key in ConfigKey.allCases {
            if let json = values[key.rawValue], let value = try? key.decode(json) {
                result[key] = value
            }
        }
        return result
    }

    // MARK: Link

    private static func link(_ environment: CLIEnvironment) -> Int32 {
        let fileManager = FileManager.default
        var directory = environment.linkDirectories.preferred
        var isDirectory: ObjCBool = false
        if !(fileManager.fileExists(atPath: directory, isDirectory: &isDirectory) && isDirectory.boolValue
            && fileManager.isWritableFile(atPath: directory))
        {
            directory = environment.linkDirectories.fallback
        }
        let linkPath = directory + "/smallknock"
        let target = environment.executablePath
        do {
            try fileManager.createDirectory(atPath: directory, withIntermediateDirectories: true)
            if let existing = try? fileManager.destinationOfSymbolicLink(atPath: linkPath) {
                if existing == target {
                    environment.output("\(linkPath) already points at \(target)")
                    return pathHint(directory, environment)
                }
                try fileManager.removeItem(atPath: linkPath)
            } else if fileManager.fileExists(atPath: linkPath) {
                environment.error("\(linkPath) already exists and is not a link; remove it first")
                return 1
            }
            try fileManager.createSymbolicLink(atPath: linkPath, withDestinationPath: target)
        } catch {
            environment.error("Could not link smallknock into \(directory): \(error.localizedDescription)")
            return 1
        }
        environment.output("Linked \(linkPath) -> \(target)")
        return pathHint(directory, environment)
    }

    private static func pathHint(_ directory: String, _ environment: CLIEnvironment) -> Int32 {
        let entries = environment.searchPath.split(separator: ":").map { ($0 as NSString).standardizingPath }
        if !entries.contains((directory as NSString).standardizingPath) {
            environment.output("\(directory) is not on your PATH. Add this line to your shell profile (for zsh, ~/.zshrc):")
            environment.output("  export PATH=\"\(directory):$PATH\"")
        }
        return 0
    }
}
