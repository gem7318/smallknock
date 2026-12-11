import CoreFoundation
import Foundation

/// A stored setting's value in the form the app keeps it.
public enum ConfigValue: Equatable, Sendable {
    /// Width or height not set, so the app's own default applies.
    case unset
    case number(Double)
    case bool(Bool)
    case text(String)
    case list([String])
    /// A timed silence being asked for, as a length of time from now.
    case duration(TimeInterval)
    /// A timed silence the app holds, as the moment it ends.
    case until(Date)
}

/// Where the app keeps its settings: a preferences domain, or a stand-in for tests.
public protocol ConfigStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

/// The app's own preferences domain, written from outside the app. A running app does not watch it, so a
/// change here takes effect the next time the app starts.
public final class PreferencesDomain: ConfigStore {
    public static let appID = "com.mgemlabs.smallknock"
    private let domain: String

    public init(domain: String = PreferencesDomain.appID) {
        self.domain = domain
    }

    public func object(forKey key: String) -> Any? {
        CFPreferencesAppSynchronize(domain as CFString)
        return CFPreferencesCopyAppValue(key as CFString, domain as CFString)
    }

    public func set(_ value: Any?, forKey key: String) {
        CFPreferencesSetAppValue(key as CFString, value as CFPropertyList?, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
    }
}

/// The settings `smallknock config` can read and change, under friendly names. The app stores them under
/// the raw names in `defaultsKey`; this is the one place that knows both.
public enum ConfigKey: String, CaseIterable, Sendable {
    case width
    case maxHeight = "max-height"
    case layout
    case silenced
    case mutedApps = "muted-apps"
    case shortcutModifier = "shortcut-modifier"
    case questionKeysUseControl = "question-keys-use-control"
    case skipSessions = "skip-sessions"

    public struct InvalidValue: Error, CustomStringConvertible, Sendable {
        public let description: String
    }

    /// The pop-up's own limits, so a stored size is always one the panel can show.
    public static let widthRange = 320.0 ... 960.0
    public static let maxHeightRange = 120.0 ... 4000.0
    /// The modifiers Settings offers for the global shortcuts, which `ShortcutModifier.all` mirrors.
    public static let shortcutModifiers = ["⌃⌥", "⌃⌥⇧", "⌃⌥⌘"]
    /// A timed silence runs from a minute to a week.
    public static let silenceRange = 60.0 ... 7 * 24 * 3600.0
    public static let defaultMutedApps = ["com.anthropic.claudefordesktop"]

    public var defaultsKey: String {
        switch self {
        case .width: "panelWidth"
        case .maxHeight: "panelMaxHeight"
        case .layout: "isLandscape"
        case .silenced: "silenced"
        case .mutedApps: "mutedApps"
        case .shortcutModifier: "shortcutModifier"
        case .questionKeysUseControl: "questionKeysUseControl"
        case .skipSessions: "skipSessionsWith"
        }
    }

    public static var names: String {
        allCases.map(\.rawValue).joined(separator: ", ")
    }

    public var usage: String {
        switch self {
        case .width: "a number from 320 to 960, or default"
        case .maxHeight: "a number from 120 to 4000, or none"
        case .layout: "portrait or landscape"
        case .silenced: "true, false, or a time such as 15m, 30m, 1h or 8h"
        case .questionKeysUseControl: "true or false"
        case .mutedApps: "bundle identifiers separated by commas, or none"
        case .skipSessions: "environment variable names separated by commas, or none"
        case .shortcutModifier: "ctrl-opt, ctrl-opt-shift or ctrl-opt-cmd"
        }
    }

    // MARK: Checking values

    /// Reads what was typed on the command line.
    public func parse(_ text: String) throws -> ConfigValue {
        let word = text.trimmingCharacters(in: .whitespaces).lowercased()
        switch self {
        case .width, .maxHeight:
            if ["default", "auto", "none"].contains(word) {
                return try validate(.unset)
            }
            guard let number = Double(word) else { throw invalid }
            return try validate(.number(number))
        case .silenced, .questionKeysUseControl:
            if self == .silenced, let seconds = Self.duration(word) {
                return try validate(.duration(seconds))
            }
            switch word {
            case "true", "on", "yes", "1": return .bool(true)
            case "false", "off", "no", "0": return .bool(false)
            default: throw invalid
            }
        case .layout, .shortcutModifier:
            return try validate(.text(text.trimmingCharacters(in: .whitespaces)))
        case .mutedApps, .skipSessions:
            if ["", "none"].contains(word) {
                return .list([])
            }
            return try validate(.list(text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }))
        }
    }

    /// Checks a value from any source and returns it in the form the app stores, clamping sizes.
    public func validate(_ value: ConfigValue) throws -> ConfigValue {
        switch (self, value) {
        case (.width, .unset), (.maxHeight, .unset):
            return value
        case let (.width, .number(number)):
            return try .number(clamp(number, to: Self.widthRange))
        case let (.maxHeight, .number(number)):
            return try .number(clamp(number, to: Self.maxHeightRange))
        case (.silenced, .bool), (.questionKeysUseControl, .bool), (.silenced, .until):
            return value
        case let (.silenced, .duration(seconds)):
            guard seconds.isFinite, Self.silenceRange.contains(seconds) else { throw invalid }
            return value
        case let (.layout, .text(text)):
            guard ["portrait", "landscape"].contains(text.lowercased()) else { throw invalid }
            return .text(text.lowercased())
        case let (.shortcutModifier, .text(text)):
            let names = ["ctrl-opt": "⌃⌥", "ctrl-opt-shift": "⌃⌥⇧", "ctrl-opt-cmd": "⌃⌥⌘"]
            guard let id = names[text.lowercased()] ?? (Self.shortcutModifiers.contains(text) ? text : nil) else {
                throw invalid
            }
            return .text(id)
        case let (.mutedApps, .list(apps)):
            let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_")
            guard apps.allSatisfy({ !$0.isEmpty && $0.allSatisfy { allowed.contains($0) } }) else { throw invalid }
            var seen = Set<String>()
            return .list(apps.filter { seen.insert($0).inserted })
        case let (.skipSessions, .list(names)):
            guard names.allSatisfy(SessionSkip.isVariableName) else { throw invalid }
            var seen = Set<String>()
            return .list(names.filter { seen.insert($0).inserted })
        default:
            throw invalid
        }
    }

    /// A length of time such as 15m, 1h or 2d, in seconds. Nil when the text is not one.
    public static func duration(_ text: String) -> TimeInterval? {
        guard let unit = text.last, let scale = ["m": 60.0, "h": 3600.0, "d": 86400.0][unit],
              let count = Double(text.dropLast()), count.isFinite, count > 0
        else { return nil }
        return count * scale
    }

    private var invalid: InvalidValue {
        InvalidValue(description: "\(rawValue) must be \(usage)")
    }

    private func clamp(_ number: Double, to range: ClosedRange<Double>) throws -> Double {
        guard number.isFinite else { throw invalid }
        return min(max(number.rounded(), range.lowerBound), range.upperBound)
    }

    // MARK: Moving values

    /// A value as JSON, for the socket.
    public func json(_ value: ConfigValue) -> Any {
        switch value {
        case .unset: NSNull()
        case let .number(number): number
        case let .bool(flag): flag
        case let .text(text): text
        case let .list(items): items
        case let .duration(seconds): "\(Int(seconds.rounded()))s"
        case let .until(date): ["silenced": true, "until": date.timeIntervalSince1970]
        }
    }

    /// Reads a value from the socket's JSON, then checks it like any other.
    public func decode(_ json: Any?) throws -> ConfigValue {
        switch json {
        case is NSNull:
            try validate(.unset)
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID():
            try validate(.bool(number.boolValue))
        case let number as NSNumber:
            try validate(.number(number.doubleValue))
        case let text as String:
            if self == .silenced, text.hasSuffix("s"), let seconds = Double(text.dropLast()) {
                try validate(.duration(seconds))
            } else {
                try parse(text)
            }
        case let object as [String: Any]:
            try decodeTimedSilence(object)
        case let items as [String]:
            try validate(.list(items))
        default:
            throw invalid
        }
    }

    private func decodeTimedSilence(_ object: [String: Any]) throws -> ConfigValue {
        guard self == .silenced, object["silenced"] as? Bool == true else { throw invalid }
        guard let epoch = (object["until"] as? NSNumber)?.doubleValue else { return .bool(true) }
        return try validate(.until(Date(timeIntervalSince1970: epoch)))
    }

    public func display(_ value: ConfigValue) -> String {
        switch value {
        case .unset: self == .maxHeight ? "none" : "default"
        case let .number(number): number == number.rounded() ? String(Int(number)) : String(number)
        case let .bool(flag): flag ? "true" : "false"
        case let .text(text): text
        case let .list(items): items.isEmpty ? "none" : items.joined(separator: ",")
        case let .duration(seconds): "true (for \(Self.spoken(seconds)))"
        case let .until(date): "true (until \(date.formatted(date: .omitted, time: .shortened)))"
        }
    }

    private static func spoken(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes % 60 == 0 {
            return minutes == 60 ? "1 hour" : "\(minutes / 60) hours"
        }
        return "\(minutes) minutes"
    }

    // MARK: The stored domain

    /// The value the app would read at launch.
    public func read(from store: any ConfigStore, now: Date = Date()) -> ConfigValue {
        let stored = store.object(forKey: defaultsKey)
        switch self {
        case .width, .maxHeight:
            return (stored as? NSNumber).map { .number($0.doubleValue) } ?? .unset
        case .layout:
            return .text((stored as? NSNumber)?.boolValue == true ? "landscape" : "portrait")
        case .silenced:
            let on = (stored as? NSNumber)?.boolValue ?? false
            if on, let until = store.object(forKey: "silencedUntil") as? Date, until > now {
                return .until(until)
            }
            if on, store.object(forKey: "silencedUntil") is Date {
                return .bool(false)
            }
            return .bool(on)
        case .questionKeysUseControl:
            return .bool((stored as? NSNumber)?.boolValue ?? true)
        case .mutedApps:
            return .list(stored as? [String] ?? Self.defaultMutedApps)
        case .skipSessions:
            return .list(stored as? [String] ?? [])
        case .shortcutModifier:
            let id = stored as? String
            return .text(id.flatMap { Self.shortcutModifiers.contains($0) ? $0 : nil } ?? Self.shortcutModifiers[0])
        }
    }

    /// Writes a checked value the way the app's own setter would.
    public func write(_ value: ConfigValue, to store: any ConfigStore, now: Date = Date()) {
        if self == .silenced {
            switch value {
            case let .duration(seconds):
                store.set(true, forKey: defaultsKey)
                store.set(now.addingTimeInterval(seconds), forKey: "silencedUntil")
                return
            case let .until(date):
                store.set(true, forKey: defaultsKey)
                store.set(date, forKey: "silencedUntil")
                return
            default:
                store.set(nil, forKey: "silencedUntil")
            }
        }
        switch value {
        case .unset:
            store.set(nil, forKey: defaultsKey)
        case let .number(number):
            store.set(number, forKey: defaultsKey)
        case let .bool(flag):
            store.set(flag, forKey: defaultsKey)
        case let .text(text):
            if self == .layout {
                store.set(text == "landscape", forKey: defaultsKey)
                // The layout gives the width back, as choosing one in Settings does.
                store.set(nil, forKey: ConfigKey.width.defaultsKey)
            } else {
                store.set(text, forKey: defaultsKey)
            }
        case let .list(items):
            store.set(items, forKey: defaultsKey)
        case .duration, .until:
            break
        }
    }
}
