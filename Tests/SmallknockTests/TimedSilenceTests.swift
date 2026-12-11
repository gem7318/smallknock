import Foundation
@testable import Smallknock
import SmallknockShared
import Testing

private final class Clock: @unchecked Sendable {
    var time = Date(timeIntervalSince1970: 1_000_000)
    func advance(_ seconds: TimeInterval) {
        time = time.addingTimeInterval(seconds)
    }
}

private final class Reply: AskConnection, @unchecked Sendable {
    var messages: [[String: Any]] = []
    func send(_ message: [String: Any]) -> Bool {
        messages.append(message)
        return true
    }
}

private final class MemoryStore: ConfigStore {
    var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? {
        values[key]
    }

    func set(_ value: Any?, forKey key: String) {
        values[key] = value
    }
}

@MainActor
struct TimedSilenceTests {
    private let clock = Clock()
    private let defaults = UserDefaults(suiteName: "SmallKnockTests.\(UUID().uuidString)")!

    private func store() -> AskStore {
        AskStore(defaults: defaults, enrichSessions: false, checkHooks: { HookHealth.Report(statuses: [], issue: nil) },
                 now: { [clock] in clock.time })
    }

    @Test func aTimedSilenceIsSavedWithItsEndTime() {
        let store = store()
        store.silence(for: 900)
        #expect(store.silenced)
        #expect(store.silencedUntil == clock.time.addingTimeInterval(900))
        #expect(defaults.bool(forKey: "silenced"))
        #expect(defaults.object(forKey: "silencedUntil") as? Date == clock.time.addingTimeInterval(900))
    }

    @Test func anOpenEndedSilenceHasNoEndTime() {
        let store = store()
        store.silence(for: 900)
        store.silence(for: nil)
        #expect(store.silenced)
        #expect(store.silencedUntil == nil)
        #expect(defaults.object(forKey: "silencedUntil") == nil)
    }

    @Test func theSilenceEndsOnceTheClockPassesItsEndTime() {
        let store = store()
        store.silence(for: 900)
        clock.advance(899)
        store.reconcileSilence()
        #expect(store.silenced)
        clock.advance(1)
        store.reconcileSilence()
        #expect(!store.silenced)
        #expect(store.silencedUntil == nil)
        #expect(!defaults.bool(forKey: "silenced"))
        #expect(defaults.object(forKey: "silencedUntil") == nil)
    }

    @Test func turningSilenceOffByHandEndsTheTimer() {
        let store = store()
        store.silence(for: 900)
        store.perform(.silence)
        #expect(!store.silenced)
        #expect(store.silencedUntil == nil)
        store.silence(for: 900)
        store.silenced = false
        #expect(store.silencedUntil == nil)
        #expect(defaults.object(forKey: "silencedUntil") == nil)
    }

    @Test func theShortcutSilencesWithoutAnEndTime() {
        let store = store()
        store.perform(.silence)
        #expect(store.silenced)
        #expect(store.silencedUntil == nil)
    }

    @Test func launchingAfterTheEndTimeTurnsSilenceOff() {
        let first = store()
        first.silence(for: 900)
        clock.advance(901)
        let relaunched = store()
        #expect(!relaunched.silenced)
        #expect(relaunched.silencedUntil == nil)
        #expect(!defaults.bool(forKey: "silenced"))
        #expect(defaults.object(forKey: "silencedUntil") == nil)
    }

    @Test func launchingBeforeTheEndTimeKeepsSilenceAndEndsItLater() {
        let first = store()
        first.silence(for: 900)
        clock.advance(300)
        let relaunched = store()
        #expect(relaunched.silenced)
        #expect(relaunched.silencedUntil == first.silencedUntil)
        clock.advance(600)
        relaunched.reconcileSilence()
        #expect(!relaunched.silenced)
    }

    @Test func aLeftoverEndTimeWithoutSilenceIsDropped() {
        defaults.set(clock.time.addingTimeInterval(900), forKey: "silencedUntil")
        let store = store()
        #expect(!store.silenced)
        #expect(store.silencedUntil == nil)
    }

    @Test func theAppAppliesADurationFromTheShellTool() {
        let store = store()
        let reply = Reply()
        store.control(["ctl": "config", "op": "set", "key": "silenced", "value": "30m"], connection: reply)
        #expect(reply.messages[0]["ok"] as? Bool == true)
        #expect(store.silencedUntil == clock.time.addingTimeInterval(1800))
        store.control(["ctl": "config", "op": "set", "key": "silenced", "value": "900s"], connection: reply)
        #expect(store.silencedUntil == clock.time.addingTimeInterval(900))
        #expect(store.configValue(.silenced) == .until(clock.time.addingTimeInterval(900)))
        store.control(["ctl": "config", "op": "set", "key": "silenced", "value": true], connection: reply)
        #expect(store.silenced)
        #expect(store.silencedUntil == nil)
        store.control(["ctl": "config", "op": "set", "key": "silenced", "value": "false"], connection: reply)
        #expect(!store.silenced)
    }

    @Test func listingSilenceCarriesTheEndTimeBackToTheShellTool() throws {
        let store = store()
        store.silence(for: 3600)
        let reply = Reply()
        store.control(["ctl": "config", "op": "list"], connection: reply)
        let values = try #require(reply.messages.first?["values"] as? [String: Any])
        let decoded = try ConfigKey.silenced.decode(values["silenced"])
        #expect(decoded == .until(clock.time.addingTimeInterval(3600)))
        #expect(ConfigKey.silenced.display(decoded).hasPrefix("true (until "))
    }

    @Test func durationsAreParsedAndChecked() throws {
        #expect(try ConfigKey.silenced.parse("15m") == .duration(900))
        #expect(try ConfigKey.silenced.parse("30m") == .duration(1800))
        #expect(try ConfigKey.silenced.parse("1h") == .duration(3600))
        #expect(try ConfigKey.silenced.parse("8H") == .duration(28800))
        #expect(try ConfigKey.silenced.parse("1.5h") == .duration(5400))
        #expect(try ConfigKey.silenced.parse("true") == .bool(true))
        #expect(try ConfigKey.silenced.parse("off") == .bool(false))
        for bad in ["0m", "-5m", "30", "m", "10x", "nanh", "30 minutes", "8d", "999d", "30s"] {
            #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.silenced.parse(bad) }
        }
        #expect(throws: ConfigKey.InvalidValue.self) { try ConfigKey.width.parse("15m") }
        #expect(ConfigKey.silenced.display(.duration(900)) == "true (for 15 minutes)")
        #expect(ConfigKey.silenced.display(.duration(3600)) == "true (for 1 hour)")
    }

    @Test func theStoredDomainKeepsTimedSilenceAndClearsItWhenOff() {
        let store = MemoryStore()
        let now = Date(timeIntervalSince1970: 5000)
        ConfigKey.silenced.write(.duration(900), to: store, now: now)
        #expect(store.values["silenced"] as? Bool == true)
        #expect(store.values["silencedUntil"] as? Date == now.addingTimeInterval(900))
        #expect(ConfigKey.silenced.read(from: store, now: now) == .until(now.addingTimeInterval(900)))
        #expect(ConfigKey.silenced.read(from: store, now: now.addingTimeInterval(901)) == .bool(false))
        ConfigKey.silenced.write(.bool(true), to: store, now: now)
        #expect(store.values["silencedUntil"] == nil)
        #expect(ConfigKey.silenced.read(from: store, now: now) == .bool(true))
        ConfigKey.silenced.write(.duration(900), to: store, now: now)
        ConfigKey.silenced.write(.bool(false), to: store, now: now)
        #expect(store.values["silencedUntil"] == nil)
        #expect(store.values["silenced"] as? Bool == false)
    }
}
