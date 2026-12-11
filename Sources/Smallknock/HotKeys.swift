import Carbon.HIToolbox
import Foundation

enum HotKeyAction: Hashable, Sendable {
    case silence, showAll, choose(Int), skip, next, dismiss, open, reply, back, list, settings, preview, layout, showKeys, expand
    case sortOrder, jumpToQuestion(Int)

    /// The keys that choose an option, in order. Everything about how many there are comes from this.
    static let choiceKeyCodes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5]
    static let navigationKeyCodes = choiceKeyCodes + [kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    init?(name: String) {
        switch name {
        case "silence": self = .silence
        case "showAll": self = .showAll
        case "skip": self = .skip
        case "next": self = .next
        case "dismiss": self = .dismiss
        case "open": self = .open
        case "reply": self = .reply
        case "back": self = .back
        case "list": self = .list
        case "settings": self = .settings
        case "preview": self = .preview
        case "layout": self = .layout
        case "showKeys": self = .showKeys
        case "expand": self = .expand
        case "sortOrder": self = .sortOrder
        default:
            if name.hasPrefix("jump"), let number = Int(name.dropFirst(4)), (1 ... 9).contains(number) {
                self = .jumpToQuestion(number)
                return
            }
            guard let number = Int(name), (1 ... Self.choiceKeyCodes.count).contains(number) else { return nil }
            self = .choose(number)
        }
    }
}

struct ShortcutModifier: Identifiable, Hashable, Sendable {
    let id: String
    let carbon: UInt32

    static let all = [
        ShortcutModifier(id: "⌃⌥", carbon: UInt32(controlKey | optionKey)),
        ShortcutModifier(id: "⌃⌥⇧", carbon: UInt32(controlKey | optionKey | shiftKey)),
        ShortcutModifier(id: "⌃⌥⌘", carbon: UInt32(controlKey | optionKey | cmdKey)),
    ]

    /// What the question keys use by default, because they are what you press most.
    static let control = ShortcutModifier(id: "⌃", carbon: UInt32(controlKey))
    static let controlShift = ShortcutModifier(id: "⌃⇧", carbon: UInt32(controlKey | shiftKey))
    /// What Settings answers to, as in every Mac app.
    static let command = ShortcutModifier(id: "⌘", carbon: UInt32(cmdKey))
    static let commandShift = ShortcutModifier(id: "⌘⇧", carbon: UInt32(cmdKey | shiftKey))
}

/// The combination actually held by the app. Inactive bindings show their preference without
/// claiming that a system registration has succeeded.
struct ShortcutDisplay: Equatable {
    enum Status { case registered, shared, unavailable, inactive }

    let label: String?
    let status: Status

    var usableLabel: String? {
        status == .registered || status == .shared ? label : nil
    }

    static func resolve(choices: [String], active: Bool, taken: [String], shared: [String]) -> Self {
        guard active else { return Self(label: choices.first, status: .inactive) }
        guard let label = choices.first(where: { !taken.contains($0) }) else {
            return Self(label: nil, status: .unavailable)
        }
        return Self(label: label, status: shared.contains(label) ? .shared : .registered)
    }
}

/// System-wide shortcuts, because the pop-up never takes focus. Those that act on a question exist only
/// while a pop-up or the list is on screen, so the combinations stay free for other apps the rest of the time.
@MainActor
final class HotKeys {
    struct Binding {
        let action: HotKeyAction
        let keyCode: Int
        let key: String
        let isAlwaysOn: Bool
        /// A combination of its own, whatever the modifier settings say, held only while the list or a pop-up
        /// open into its card is on screen. That is when it is ours to take from the app in front. A bubble can
        /// stay up for a long time, so it leaves the app in front its own shortcut.
        var fixedModifier: ShortcutModifier?

        var isChoice: Bool {
            if case .choose = action {
                return true
            }
            return false
        }

        /// The keys that act on a question all share one modifier. The rest work any time, so they use a
        /// rarer combination.
        var isQuestionKey: Bool {
            !isAlwaysOn
        }

        @MainActor func isActive(in store: AskStore) -> Bool {
            switch action {
            case let .jumpToQuestion(number):
                return store.canJumpToQuestion(number)
            case .sortOrder:
                return store.canReverseQuestionOrder
            default:
                if fixedModifier != nil {
                    return store.isListOpen || (!store.panelAsks.isEmpty && store.panelExpanded)
                }
                return isAlwaysOn || !store.keyedAsks.isEmpty
            }
        }

        @MainActor func display(in store: AskStore) -> ShortcutDisplay {
            let choices: [ShortcutModifier] = if let fixedModifier {
                [fixedModifier]
            } else {
                isQuestionKey && store.questionModifier != store.shortcutModifier
                    ? [store.questionModifier, store.shortcutModifier] : [store.shortcutModifier]
            }
            return ShortcutDisplay.resolve(
                choices: choices.map { $0.id + key }, active: isActive(in: store),
                taken: store.takenShortcuts, shared: store.sharedShortcuts
            )
        }
    }

    static let bindings: [Binding] = [
        Binding(action: .silence, keyCode: kVK_ANSI_M, key: "M", isAlwaysOn: true),
        Binding(action: .showAll, keyCode: kVK_ANSI_Q, key: "Q", isAlwaysOn: true),
        Binding(action: .list, keyCode: kVK_ANSI_L, key: "L", isAlwaysOn: true),
        Binding(action: .preview, keyCode: kVK_ANSI_P, key: "P", isAlwaysOn: true),
        Binding(action: .next, keyCode: kVK_ANSI_N, key: "N", isAlwaysOn: false),
        Binding(action: .skip, keyCode: kVK_ANSI_S, key: "S", isAlwaysOn: false),
        Binding(action: .dismiss, keyCode: kVK_ANSI_X, key: "X", isAlwaysOn: false),
        Binding(action: .open, keyCode: kVK_ANSI_O, key: "O", isAlwaysOn: false),
        Binding(action: .back, keyCode: kVK_ANSI_B, key: "B", isAlwaysOn: false),
        Binding(action: .reply, keyCode: kVK_ANSI_T, key: "T", isAlwaysOn: false),
        Binding(action: .expand, keyCode: kVK_Return, key: "↩", isAlwaysOn: false),
    ] + HotKeyAction.choiceKeyCodes.enumerated().map { index, code in
        Binding(action: .choose(index + 1), keyCode: code, key: "\(index + 1)", isAlwaysOn: false)
    } + HotKeyAction.navigationKeyCodes.enumerated().map { index, code in
        Binding(action: .jumpToQuestion(index + 1), keyCode: code, key: "\(index + 1)", isAlwaysOn: false, fixedModifier: .command)
    } + [
        Binding(action: .sortOrder, keyCode: kVK_ANSI_R, key: "R", isAlwaysOn: false, fixedModifier: .controlShift),
        Binding(action: .settings, keyCode: kVK_ANSI_Comma, key: ",", isAlwaysOn: false, fixedModifier: .command),
        Binding(action: .settings, keyCode: kVK_ANSI_Comma, key: ",", isAlwaysOn: false, fixedModifier: .commandShift),
    ]

    private static var shared: HotKeys?

    private let store: AskStore
    private var refs: [Int: EventHotKeyRef] = [:]
    private var modifiers: ShortcutModifier?
    private var questionModifiers: ShortcutModifier?
    private var activeBindings: Set<Int> = []

    init(store: AskStore) {
        self.store = store
        Self.shared = self
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKey = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &hotKey
            )
            let index = Int(hotKey.id)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { HotKeys.shared?.fire(index) }
            }
            return noErr
        }, 1, &pressed, nil, nil)
    }

    private func fire(_ index: Int) {
        guard HotKeys.bindings.indices.contains(index) else { return }
        store.perform(HotKeys.bindings[index].action)
    }

    /// Brings the registered set in line with the chosen modifier and whether a pop-up is showing.
    func sync() {
        let wantedModifier = store.shortcutModifier
        let wantedQuestionModifier = store.questionModifier
        let wantedBindings = Set(Self.bindings.indices.filter { Self.bindings[$0].isActive(in: store) })
        guard wantedModifier != modifiers || wantedQuestionModifier != questionModifiers
            || wantedBindings != activeBindings
        else { return }
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        modifiers = wantedModifier
        questionModifiers = wantedQuestionModifier
        activeBindings = wantedBindings
        var taken: [String] = []
        var shared: [String] = []
        for (index, binding) in Self.bindings.enumerated() where wantedBindings.contains(index) {
            let choices: [ShortcutModifier] = if let fixed = binding.fixedModifier {
                [fixed]
            } else {
                binding.isQuestionKey && wantedQuestionModifier != wantedModifier
                    ? [wantedQuestionModifier, wantedModifier] : [wantedModifier]
            }
            for modifier in choices {
                if let ref = register(binding, modifier, index: index, options: OptionBits(kEventHotKeyExclusive)) {
                    refs[index] = ref
                    break
                }
                // Another app has it. If that app did not claim it exclusively, both can hold it.
                if let ref = register(binding, modifier, index: index, options: 0) {
                    refs[index] = ref
                    shared.append(modifier.id + binding.key)
                    break
                }
                taken.append(modifier.id + binding.key)
            }
        }
        store.setShortcutClashes(taken: taken, shared: shared)
    }

    private func register(_ binding: Binding, _ modifier: ShortcutModifier, index: Int, options: OptionBits) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(binding.keyCode), modifier.carbon,
            EventHotKeyID(signature: OSType(0x5142_6172), id: UInt32(index)),
            GetApplicationEventTarget(), options, &ref
        )
        return status == noErr ? ref : nil
    }
}
