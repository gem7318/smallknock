import Foundation
@testable import Smallknock
import SmallknockShared
import Testing

struct ConfigCommandTests {
    @Test func widthIsClampedToThePanelsLimits() throws {
        #expect(try ConfigKey.width.parse("500") == .number(500))
        #expect(try ConfigKey.width.parse("100") == .number(320))
        #expect(try ConfigKey.width.parse("5000") == .number(960))
        #expect(try ConfigKey.width.parse("default") == .unset)
        #expect(ConfigKey(rawValue: "max-height") == nil)
        for bad in ["wide", "nan", "inf", ""] {
            #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.width.parse(bad) }
        }
    }

    @Test func otherKeysAcceptOnlyTheirOwnValues() throws {
        #expect(try ConfigKey.layout.parse("Landscape") == .text("landscape"))
        #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.layout.parse("square") }
        #expect(try ConfigKey.silenced.parse("on") == .bool(true))
        #expect(try ConfigKey.questionKeysUseControl.parse("false") == .bool(false))
        #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.silenced.parse("maybe") }
        #expect(try ConfigKey.shortcutModifier.parse("ctrl-opt-shift") == .text("⌃⌥⇧"))
        #expect(try ConfigKey.shortcutModifier.parse("⌃⌥⌘") == .text("⌃⌥⌘"))
        #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.shortcutModifier.parse("cmd") }
        #expect(try ConfigKey.mutedApps.parse("com.a.b, com.c.d,com.a.b") == .list(["com.a.b", "com.c.d"]))
        #expect(try ConfigKey.mutedApps.parse("none") == .list([]))
        #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.mutedApps.parse("not a bundle id") }
        #expect(try ConfigKey.skipSessions.parse("BOT_NAME, CI,BOT_NAME") == .list(["BOT_NAME", "CI"]))
        #expect(try ConfigKey.skipSessions.parse("none") == .list([]))
        #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.skipSessions.parse("1ABC") }
        #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.skipSessions.parse("A-B") }
    }

    @Test func sessionsOptOutByVariable() {
        #expect(SessionSkip.skips(["SMALLKNOCK_SKIP": "1"], alsoWhenSet: []))
        #expect(!SessionSkip.skips(["SMALLKNOCK_SKIP": "0"], alsoWhenSet: []))
        #expect(!SessionSkip.skips(["SMALLKNOCK_SKIP": ""], alsoWhenSet: []))
        #expect(!SessionSkip.skips(["HOME": "/x"], alsoWhenSet: []))
        #expect(SessionSkip.skips(["BOT_NAME": "a"], alsoWhenSet: ["BOT_NAME"]))
        #expect(!SessionSkip.skips(["BOT_NAME": "a"], alsoWhenSet: ["OTHER"]))
        #expect(ConfigKey.skipSessions.read(from: MemoryConfigStore()) == .list([]))
    }

    @Test func socketValuesAreCheckedLikeTypedOnes() throws {
        #expect(try ConfigKey.width.decode(700) == .number(700))
        #expect(try ConfigKey.width.decode(NSNull()) == .unset)
        #expect(try ConfigKey.silenced.decode(true) == .bool(true))
        #expect(try ConfigKey.mutedApps.decode(["com.a.b"]) == .list(["com.a.b"]))
        #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.width.decode(true) }
        #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.silenced.decode(1) }
        #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.width.decode(nil) }
    }

    @Test func shortcutModifiersMatchTheAppsChoices() {
        #expect(ConfigKey.shortcutModifiers == ShortcutModifier.all.map(\.id))
    }

    @Test func storedKeysAreTheOnesTheAppReads() throws {
        let store = MemoryConfigStore()
        let typed: [(ConfigKey, String)] = [
            (.layout, "landscape"), (.width, "500"), (.silenced, "true"),
            (.mutedApps, "com.a.b"), (.shortcutModifier, "ctrl-opt-cmd"), (.questionKeysUseControl, "false"),
        ]
        for (key, text) in typed {
            try key.write(key.parse(text), to: store)
        }
        // AskStore reads these names with these types, so a store built on them sees the values.
        let defaults = try #require(UserDefaults(suiteName: "SmallKnockTests.\(UUID().uuidString)"))
        for key in ConfigKey.allCases {
            defaults.set(store.object(forKey: key.defaultsKey), forKey: key.defaultsKey)
        }
        #expect(defaults.object(forKey: "panelWidth") as? CGFloat == 500)
        #expect(defaults.bool(forKey: "isLandscape"))
        #expect(defaults.bool(forKey: "silenced"))
        #expect(defaults.stringArray(forKey: "mutedApps") == ["com.a.b"])
        #expect(defaults.string(forKey: "shortcutModifier") == "⌃⌥⌘")
        #expect(defaults.object(forKey: "questionKeysUseControl") as? Bool == false)
        for (key, text) in typed {
            #expect(try key.read(from: store) == key.parse(text))
        }
    }

    @Test func layoutGivesTheWidthBackLikeSettingsDoes() throws {
        let store = MemoryConfigStore()
        try ConfigKey.width.write(ConfigKey.width.parse("500"), to: store)
        try ConfigKey.layout.write(ConfigKey.layout.parse("landscape"), to: store)
        #expect(store.object(forKey: "panelWidth") == nil)
        #expect(ConfigKey.width.read(from: store) == .unset)
    }

    @Test func unsetValuesReadAsTheAppsDefaults() {
        let store = MemoryConfigStore()
        #expect(ConfigKey.mutedApps.read(from: store) == .list([]))
        #expect(ConfigKey.questionKeysUseControl.read(from: store) == .bool(true))
        #expect(ConfigKey.layout.read(from: store) == .text("landscape"))
        #expect(ConfigKey.shortcutModifier.read(from: store) == .text("⌃⌥"))
    }

    @Test func realPreferencesDomainStoresTheTypesTheAppExpects() throws {
        let domain = "com.mgemlabs.smallknock.test-\(UUID().uuidString)"
        defer {
            let file = NSHomeDirectory() + "/Library/Preferences/\(domain).plist"
            try? FileManager.default.removeItem(atPath: file)
        }
        let store = PreferencesDomain(domain: domain)
        try ConfigKey.width.write(ConfigKey.width.parse("512"), to: store)
        try ConfigKey.silenced.write(ConfigKey.silenced.parse("true"), to: store)
        try ConfigKey.mutedApps.write(ConfigKey.mutedApps.parse("com.a.b,com.c.d"), to: store)
        #expect((store.object(forKey: "panelWidth") as? CGFloat) == 512)
        #expect(UserDefaults(suiteName: domain)?.bool(forKey: "silenced") == true)
        #expect(UserDefaults(suiteName: domain)?.stringArray(forKey: "mutedApps") == ["com.a.b", "com.c.d"])
        ConfigKey.width.write(.unset, to: store)
        #expect(store.object(forKey: "panelWidth") == nil)
        for key in ConfigKey.allCases {
            store.set(nil, forKey: key.defaultsKey)
        }
    }

    // MARK: The command

    @Test func offlineSetWritesTheDomainAndGetReadsItBack() {
        let box = Sandbox()
        #expect(box.run("config", "set", "width", "9999") == 0)
        #expect(box.printed.output.contains("width = 960"))
        #expect(box.printed.output.contains("applies when it starts"))
        #expect(box.config.object(forKey: "panelWidth") as? Double == 960)
        #expect(box.run("config", "set", "muted-apps", "com.x.y") == 0)
        #expect(box.config.object(forKey: "mutedApps") as? [String] == ["com.x.y"])
        let reader = Sandbox()
        reader.config.set(480.0, forKey: "panelWidth")
        #expect(reader.run("config", "get", "width") == 0)
        #expect(reader.printed.output == "480")
        #expect(reader.run("config", "list") == 0)
        #expect(!reader.printed.output.contains("max-height"))
        #expect(reader.printed.output.contains("muted-apps = none"))
    }

    @Test func invalidSettingsAreRefusedWithoutWriting() {
        let box = Sandbox()
        #expect(box.run("config", "set", "width", "wide") == 2)
        #expect(box.run("config", "set", "layout", "square") == 2)
        #expect(box.run("config", "set", "nonsense", "1") == 2)
        #expect(box.run("config", "get", "nonsense") == 2)
        #expect(box.run("config") == 2)
        #expect(box.run("config", "set", "width") == 2)
        #expect(box.printed.errors.contains("unknown setting"))
        #expect(box.config.object(forKey: "panelWidth") == nil)
        #expect(box.config.object(forKey: "isLandscape") == nil)
    }

    @Test func aRunningAppIsToldInsteadOfTheDomainBeingWritten() throws {
        let box = Sandbox()
        let app = FakeApp(directory: box.directory, behaviors: [.reply(FakeApp.line(["ok": true]))])
        #expect(box.run("config", "set", "silenced", "true") == 0)
        app.finish()
        let sent = try #require(app.received.first)
        #expect(sent["ctl"] as? String == "config")
        #expect(sent["op"] as? String == "set")
        #expect(sent["key"] as? String == "silenced")
        #expect(sent["value"] as? Bool == true)
        #expect(box.printed.output.contains("applied to the running app"))
        #expect(box.config.object(forKey: "silenced") == nil)
    }

    @Test func aDurationIsSentToTheRunningApp() throws {
        let box = Sandbox()
        let app = FakeApp(directory: box.directory, behaviors: [.reply(FakeApp.line(["ok": true]))])
        #expect(box.run("config", "set", "silenced", "30m") == 0)
        app.finish()
        let sent = try #require(app.received.first)
        #expect(sent["value"] as? String == "1800s")
        #expect(box.run("config", "set", "silenced", "soon") == 2)
    }

    @Test func aDurationIsSavedWhenTheAppIsNotRunning() {
        let box = Sandbox()
        #expect(box.run("config", "set", "silenced", "1h") == 0)
        #expect(box.config.object(forKey: "silenced") as? Bool == true)
        #expect(box.config.object(forKey: "silencedUntil") is Date)
        #expect(box.run("config", "get", "silenced") == 0)
        #expect(box.printed.output.contains("until"))
    }

    @Test func aRefusalFromTheAppIsAFailure() {
        let box = Sandbox()
        let app = FakeApp(directory: box.directory, behaviors: [.reply(FakeApp.line(["ok": false, "error": "nope"]))])
        #expect(box.run("config", "set", "silenced", "true") == 1)
        app.finish()
        #expect(box.printed.errors == "nope")
    }

    @Test func getAsksARunningAppForItsRealWidth() {
        let box = Sandbox()
        let values: [String: Any] = ["width": 400, "layout": "portrait"]
        let app = FakeApp(directory: box.directory, behaviors: [.reply(FakeApp.line(["ok": true, "values": values]))])
        #expect(box.run("config", "get", "width") == 0)
        app.finish()
        #expect(box.printed.output == "400")
    }

    // MARK: The app's side

    @MainActor
    @Test func launchDeletesAStalePanelMaxHeight() throws {
        let defaults = try #require(UserDefaults(suiteName: "SmallKnockTests.\(UUID().uuidString)"))
        defaults.set(600.0, forKey: "panelMaxHeight")
        _ = AskStore(defaults: defaults, enrichSessions: false, checkHooks: { HookHealth.Report(statuses: [], issue: nil) })
        #expect(defaults.object(forKey: "panelMaxHeight") == nil)
    }

    @MainActor
    private func store() -> AskStore {
        let defaults = UserDefaults(suiteName: "SmallKnockTests.\(UUID().uuidString)")!
        return AskStore(defaults: defaults, enrichSessions: false, checkHooks: { HookHealth.Report(statuses: [], issue: nil) })
    }

    private final class Recorder: AskConnection, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [[String: Any]] = []
        var messages: [[String: Any]] {
            lock.withLock { recorded }
        }

        func send(_ message: [String: Any]) -> Bool {
            lock.withLock { recorded.append(message) }
            return true
        }
    }

    @MainActor
    @Test func theAppAppliesAConfigRequestLiveAndStoresIt() {
        let store = store()
        var changes = 0
        store.onChange = { changes += 1 }
        let reply = Recorder()
        store.control(["ctl": "config", "op": "set", "key": "width", "value": 5000], connection: reply)
        #expect(reply.messages[0]["ok"] as? Bool == true)
        #expect(store.panelWidth == 960)
        #expect(changes > 0)
        store.control(["ctl": "config", "op": "set", "key": "layout", "value": "portrait"], connection: reply)
        #expect(!store.isLandscape)
        #expect(store.panelWidth == Look.width)
        store.control(["ctl": "config", "op": "set", "key": "layout", "value": "landscape"], connection: reply)
        #expect(store.isLandscape)
        #expect(store.panelWidth == Look.width * 1.5)
        store.control(["ctl": "config", "op": "set", "key": "silenced", "value": true], connection: reply)
        #expect(store.silenced)
        store.control(["ctl": "config", "op": "set", "key": "muted-apps", "value": ["com.a.b"]], connection: reply)
        #expect(store.mutedApps == ["com.a.b"])
        store.control(["ctl": "config", "op": "set", "key": "shortcut-modifier", "value": "ctrl-opt-shift"], connection: reply)
        #expect(store.shortcutModifier.id == "⌃⌥⇧")
        store.control(["ctl": "config", "op": "set", "key": "question-keys-use-control", "value": false], connection: reply)
        #expect(!store.questionKeysUseControl)
        store.control(["ctl": "config", "op": "set", "key": "width", "value": NSNull()], connection: reply)
        #expect(store.rememberedPanelWidth == nil)
        #expect(reply.messages.allSatisfy { $0["ok"] as? Bool == true })
    }

    @MainActor
    @Test func theAppRefusesBadConfigRequests() {
        let store = store()
        let reply = Recorder()
        store.control(["ctl": "config", "op": "set", "key": "width", "value": "huge"], connection: reply)
        store.control(["ctl": "config", "op": "set", "key": "nope", "value": 1], connection: reply)
        store.control(["ctl": "config", "op": "set", "key": "max-height", "value": 700], connection: reply)
        store.control(["ctl": "config", "op": "frobnicate"], connection: reply)
        #expect(reply.messages.count == 4)
        #expect(reply.messages.allSatisfy { $0["ok"] as? Bool == false })
        #expect(store.panelWidth == Look.width * 1.5)
    }

    @MainActor
    @Test func theAppListsEverySetting() throws {
        let store = store()
        let reply = Recorder()
        store.control(["ctl": "config", "op": "list"], connection: reply)
        let values = try #require(reply.messages.first?["values"] as? [String: Any])
        #expect(Set(values.keys) == Set(ConfigKey.allCases.map(\.rawValue)))
        #expect(values["width"] as? Double == 600)
        #expect(values["layout"] as? String == "landscape")
        #expect(values["muted-apps"] as? [String] == [])
    }
}
