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

    public struct InvalidValue: Error, CustomStringConvertible, Sendable {
        public let description: String
    }

    /// The pop-up's own limits, so a stored size is always one the panel can show.
    public static let widthRange = 320.0 ... 960.0
    public static let maxHeightRange = 120.0 ... 4000.0
    /// The modifiers Settings offers for the global shortcuts, which `ShortcutModifier.all` mirrors.
    public static let shortcutModifiers = ["⌃⌥", "⌃⌥⇧", "⌃⌥⌘"]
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
        case .silenced, .questionKeysUseControl: "true or false"
        case .mutedApps: "bundle identifiers separated by commas, or none"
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
            switch word {
            case "true", "on", "yes", "1": return .bool(true)
            case "false", "off", "no", "0": return .bool(false)
            default: throw invalid
            }
        case .layout, .shortcutModifier:
            return try validate(.text(text.trimmingCharacters(in: .whitespaces)))
        case .mutedApps:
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
        case (.silenced, .bool), (.questionKeysUseControl, .bool):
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
        default:
            throw invalid
        }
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
            try parse(text)
        case let items as [String]:
            try validate(.list(items))
        default:
            throw invalid
        }
    }

    public func display(_ value: ConfigValue) -> String {
        switch value {
        case .unset: self == .maxHeight ? "none" : "default"
        case let .number(number): number == number.rounded() ? String(Int(number)) : String(number)
        case let .bool(flag): flag ? "true" : "false"
        case let .text(text): text
        case let .list(items): items.isEmpty ? "none" : items.joined(separator: ",")
        }
    }

    // MARK: The stored domain

    /// The value the app would read at launch.
    public func read(from store: any ConfigStore) -> ConfigValue {
        let stored = store.object(forKey: defaultsKey)
        switch self {
        case .width, .maxHeight:
            return (stored as? NSNumber).map { .number($0.doubleValue) } ?? .unset
        case .layout:
            return .text((stored as? NSNumber)?.boolValue == true ? "landscape" : "portrait")
        case .silenced:
            return .bool((stored as? NSNumber)?.boolValue ?? false)
        case .questionKeysUseControl:
            return .bool((stored as? NSNumber)?.boolValue ?? true)
        case .mutedApps:
            return .list(stored as? [String] ?? Self.defaultMutedApps)
        case .shortcutModifier:
            let id = stored as? String
            return .text(id.flatMap { Self.shortcutModifiers.contains($0) ? $0 : nil } ?? Self.shortcutModifiers[0])
        }
    }

    /// Writes a checked value the way the app's own setter would.
    public func write(_ value: ConfigValue, to store: any ConfigStore) {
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
        }
    }
}
