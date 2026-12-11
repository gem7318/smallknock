import AppKit
import Foundation
import Observation
import SmallknockShared

/// Every outstanding question on this Mac. A question stays here while the session still needs it,
/// and leaves as soon as the session shows it moved on, whichever surface answered it.
@MainActor
@Observable
final class AskStore {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let enrichSessions: Bool
    @ObservationIgnored private let checkHooks: () -> HookHealth.Report
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var silenceTimer: Task<Void, Never>?
    @ObservationIgnored private nonisolated(unsafe) var wakeObserver: NSObjectProtocol?

    init(
        defaults: UserDefaults = .standard,
        enrichSessions: Bool = true,
        checkHooks: @escaping () -> HookHealth.Report = { HookHealth.inspect() },
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.enrichSessions = enrichSessions
        self.checkHooks = checkHooks
        self.now = now
        silenced = defaults.bool(forKey: "silenced")
        silencedUntil = defaults.object(forKey: "silencedUntil") as? Date
        mutedApps = defaults.stringArray(forKey: "mutedApps") ?? ["com.anthropic.claudefordesktop"]
        shortcutModifier = ShortcutModifier.all.first { $0.id == defaults.string(forKey: "shortcutModifier") }
            ?? ShortcutModifier.all[0]
        isLandscape = defaults.bool(forKey: "isLandscape")
        rememberedPanelWidth = defaults.object(forKey: "panelWidth") as? CGFloat
        panelMaxHeight = defaults.object(forKey: "panelMaxHeight") as? CGFloat
        if let parts = defaults.string(forKey: "panelTopLeft")?.split(separator: ","),
           parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1])
        {
            panelTopLeft = CGPoint(x: x, y: y)
        }
        questionKeysUseControl = defaults.object(forKey: "questionKeysUseControl") as? Bool ?? true
        hookHealth = checkHooks()
        reconcileSilence()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcileSilence() }
        }
    }

    deinit {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    private(set) var asks: [Ask] = []
    private(set) var lastReceipt: AnswerReceipt?
    var searchText = "" {
        didSet { changed() }
    }

    var searchHasKeyboard = false {
        didSet { changed() }
    }

    /// The first list starts with the longest-waiting question. Reopening keeps an explicit reversal.
    private(set) var newestFirst = false

    var sortOrderTitle: String {
        newestFirst ? "Newest first" : "Oldest first"
    }

    private func ordered(_ questions: [Ask]) -> [Ask] {
        questions.sorted { lhs, rhs in
            if lhs.isPreview != rhs.isPreview {
                return lhs.isPreview
            }
            if lhs.receivedAt == rhs.receivedAt {
                return newestFirst ? lhs.id > rhs.id : lhs.id < rhs.id
            }
            return newestFirst ? lhs.receivedAt > rhs.receivedAt : lhs.receivedAt < rhs.receivedAt
        }
    }

    func toggleSortOrder() {
        guard !searchHasKeyboard else { return }
        // An implicit first selection becomes explicit before reversing the rows beneath it.
        panelCursorID = panelCurrentID
        queueCursorID = listCurrentID
        newestFirst.toggle()
        changed()
    }

    /// Numbered navigation belongs to the visible list, or to the expanded popup when the list is closed.
    /// This is display order, deliberately independent of the action cursor's rotated keyedAsks.
    private var questionJumpTargets: [Ask] {
        guard !searchHasKeyboard else { return [] }
        if isListOpen {
            return filteredAsks
        }
        return panelExpanded ? panelAsks.filter { !$0.isPreview } : []
    }

    var canReverseQuestionOrder: Bool {
        !questionJumpTargets.isEmpty
    }

    func canJumpToQuestion(_ number: Int) -> Bool {
        (1 ... 9).contains(number) && questionJumpTargets.indices.contains(number - 1)
    }

    func questionNumber(for askID: Int, inList: Bool) -> Int? {
        guard inList == isListOpen, let index = questionJumpTargets.firstIndex(where: { $0.id == askID }), index < 9 else {
            return nil
        }
        return index + 1
    }

    func questionJumpKeyLabel(_ number: Int) -> String? {
        actionKeyLabel(.jumpToQuestion(number))
    }

    var sortOrderKeyLabel: String? {
        actionKeyLabel(.sortOrder)
    }

    private func actionKeyLabel(_ action: HotKeyAction) -> String? {
        guard let binding = HotKeys.bindings.first(where: { $0.action == action }) else { return nil }
        return binding.display(in: self).usableLabel
    }

    private func jumpToQuestion(_ number: Int) {
        guard canJumpToQuestion(number) else { return }
        makeCurrent(questionJumpTargets[number - 1], inList: isListOpen)
    }

    var filteredAsks: [Ask] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return openAsks }
        return openAsks.filter { ask in
            let fields = [ask.session.title, ask.session.workspacePath,
                          ask.session.repositoryName, ask.session.branchLabel,
                          ask.sessionID, ask.agentID, ask.context] + ask.items.map(\.text)
            return fields.compactMap(\.self).contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    func clearReceipt() {
        lastReceipt = nil
    }

    func takeKeyboard(inList: Bool) {
        listHasKeyboard = inList && isListOpen
        if inList {
            requestListKeyFocus?()
        } else {
            requestKeyFocus?()
        }
        changed()
    }

    func returnKeyboard(inList: Bool) {
        if inList {
            releaseListKeyFocus?()
        } else {
            releaseKeyFocus?()
        }
    }

    /// No pop-ups at all, for sharing a screen and the like. Questions keep collecting in the list.
    /// Turning it off any way also ends a timed silence.
    var silenced: Bool {
        didSet {
            defaults.set(silenced, forKey: "silenced")
            if silenced {
                closePreview()
                summoned = false
                armSilenceTimer()
            } else {
                silenceTimer?.cancel()
                silenceTimer = nil
                silencedUntil = nil
            }
            changed()
        }
    }

    /// When a timed silence ends, or nil when it lasts until someone turns it off.
    private(set) var silencedUntil: Date? {
        didSet { defaults.set(silencedUntil, forKey: "silencedUntil") }
    }

    /// Silences pop-ups for a while, or until turned off when `duration` is nil.
    func silence(for duration: TimeInterval?) {
        silencedUntil = duration.map { now().addingTimeInterval($0) }
        silenced = true
    }

    /// Ends a timed silence that has run out. The wall clock decides, so a sleeping Mac cannot overrun it.
    func reconcileSilence() {
        guard silenced else {
            if silencedUntil != nil {
                silencedUntil = nil
            }
            return
        }
        if let until = silencedUntil, until <= now() {
            silenced = false
        } else {
            armSilenceTimer()
        }
    }

    private func armSilenceTimer() {
        silenceTimer?.cancel()
        silenceTimer = nil
        guard let until = silencedUntil else { return }
        let remaining = max(until.timeIntervalSince(now()), 0)
        silenceTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled else { return }
            self?.reconcileSilence()
        }
    }

    /// Apps that hold pop-ups back while they are in front.
    var mutedApps: [String] {
        didSet {
            defaults.set(mutedApps, forKey: "mutedApps")
            changed()
        }
    }

    var frontmostApp: String? {
        didSet { changed() }
    }

    var shortcutModifier: ShortcutModifier {
        didSet {
            defaults.set(shortcutModifier.id, forKey: "shortcutModifier")
            changed()
        }
    }

    private(set) var isListOpen = false
    /// ⌃ held while the list is open shows the keyboard hints it otherwise keeps out of the way.
    var revealHeld = false
    /// The question shown in full and acted on by the keys, in whichever surface is showing. Nil means the
    /// first. Questions keep their order; only this moves, so walking them feels like a list, not a loop.
    private var panelCursorID: Int?
    private var queueCursorID: Int?
    private var listHasKeyboard = false
    private var usesList: Bool {
        isListOpen && listHasKeyboard
    }

    private var cursorID: Int? {
        get { usesList ? queueCursorID : panelCursorID }
        set {
            if usesList {
                queueCursorID = newValue
            } else {
                panelCursorID = newValue
            }
        }
    }

    /// The question after the cursor, so when the cursor's question goes the next one opens in its place.
    private var panelSuccessorID: Int?
    private var queueSuccessorID: Int?

    func setListOpen(_ isOpen: Bool) {
        isListOpen = isOpen
        listHasKeyboard = isOpen
        if !isOpen {
            searchHasKeyboard = false
        }
        changed()
    }

    /// Clicking a folded question opens it where it is; the others stay in place.
    func makeCurrent(_ ask: Ask, inList: Bool? = nil) {
        listHasKeyboard = (inList ?? isListOpen) && isListOpen
        cursorID = ask.id
        changed()
    }

    /// The question open in whichever surface is showing.
    var currentID: Int? {
        keyedAsks.first?.id
    }

    var panelCurrentID: Int? {
        panelAsks.first { $0.id == panelCursorID }?.id ?? panelAsks.first?.id
    }

    /// Which question the list shows in full: the one the keys act on, or the first if that is the preview.
    var listCurrentID: Int? {
        filteredAsks.first { $0.id == queueCursorID }?.id ?? filteredAsks.first?.id
    }

    /// The questions on screen in their order: the pop-up's if it is showing, otherwise the open list's.
    private var surfaceAsks: [Ask] {
        usesList ? filteredAsks : panelAsks
    }

    /// Keeps the cursor on a question that is on screen: the one after it when its own has gone.
    private func settleCursor() {
        func settled(cursor: Int?, successor: Int?, in surface: [Ask]) -> (Int?, Int?) {
            var selected = cursor
            if let current = selected, !surface.contains(where: { $0.id == current }) {
                selected = surface.contains { $0.id == successor } ? successor : nil
            }
            if let index = surface.firstIndex(where: { $0.id == selected }) {
                return (selected, surface.indices.contains(index + 1) ? surface[index + 1].id : nil)
            }
            return (nil, surface.dropFirst().first?.id)
        }
        (panelCursorID, panelSuccessorID) = settled(cursor: panelCursorID, successor: panelSuccessorID, in: panelAsks)
        (queueCursorID, queueSuccessorID) = settled(cursor: queueCursorID, successor: queueSuccessorID, in: filteredAsks)
    }

    /// Whether ⌃N has a card below to open, and ⌃B one above, so the hints say what the keys will do.
    var hasNextCard: Bool {
        cursorIndex.map { $0 + 1 < surfaceAsks.count } ?? false
    }

    var hasPreviousCard: Bool {
        cursorIndex.map { $0 > 0 } ?? false
    }

    private var cursorIndex: Int? {
        let surface = surfaceAsks
        guard !surface.isEmpty else { return nil }
        return surface.firstIndex { $0.id == cursorID } ?? 0
    }

    /// Opens the question `offset` places from the current one, staying put at either end.
    private func moveCursor(by offset: Int) {
        let surface = surfaceAsks
        let index = surface.firstIndex { $0.id == cursorID } ?? 0
        let target = index + offset
        guard surface.indices.contains(target) else { return }
        cursorID = surface[target].id
        changed()
    }

    /// Landscape widens the pop-up and the list, so long questions take fewer lines.
    var isLandscape: Bool {
        didSet {
            defaults.set(isLandscape, forKey: "isLandscape")
            rememberedPanelWidth = nil
            defaults.removeObject(forKey: "panelWidth")
            changed()
        }
    }

    var panelWidth: CGFloat {
        rememberedPanelWidth ?? (isLandscape ? Look.width * 1.5 : Look.width)
    }

    // MARK: Where the pop-up sits

    /// Dragged to a width, height or place, the pop-up keeps it. The layout setting gives the width back.
    private(set) var rememberedPanelWidth: CGFloat?
    /// The open card's height once you have dragged or set it; it then stays that tall for every question.
    private(set) var panelMaxHeight: CGFloat?
    /// The pop-up's top-left corner in screen coordinates, or nil for the top-right of the screen.
    private(set) var panelTopLeft: CGPoint?

    func rememberPanelSize(width: CGFloat, height: CGFloat) {
        rememberedPanelWidth = width
        panelMaxHeight = height
        defaults.set(width, forKey: "panelWidth")
        defaults.set(height, forKey: "panelMaxHeight")
        changed()
    }

    /// Sets or clears the remembered width, as a shell `config set width` does.
    func setPanelWidth(_ width: CGFloat?) {
        rememberedPanelWidth = width
        defaults.set(width, forKey: "panelWidth")
        changed()
    }

    func setPanelMaxHeight(_ height: CGFloat?) {
        panelMaxHeight = height
        defaults.set(height, forKey: "panelMaxHeight")
        changed()
    }

    func rememberPanelTopLeft(_ point: CGPoint) {
        panelTopLeft = point
        defaults.set("\(point.x),\(point.y)", forKey: "panelTopLeft")
    }

    func forgetPanelPlacement() {
        rememberedPanelWidth = nil
        panelMaxHeight = nil
        panelTopLeft = nil
        for key in ["panelWidth", "panelMaxHeight", "panelTopLeft"] {
            defaults.removeObject(forKey: key)
        }
        changed()
    }

    var hasPanelPlacement: Bool {
        rememberedPanelWidth != nil || panelMaxHeight != nil || panelTopLeft != nil
    }

    // MARK: The bubble

    /// A question arrives as a bubble, the size of a notification, and opens into its card on request.
    /// Asking for the pop-up yourself opens it at once.
    private(set) var panelExpanded = false
    private var wasShowingPanel = false
    private var expandOnShow = false

    /// Whether the keys are acting on the bubble, where only opening and dismissing make sense.
    var isBubble: Bool {
        !usesList && !panelAsks.isEmpty && !panelExpanded
    }

    func expandPanel() {
        guard !panelExpanded else { return }
        panelExpanded = true
        changed()
    }

    func togglePanelExpansion() {
        guard !panelAsks.isEmpty else { return }
        panelCursorID = panelCurrentID
        panelExpanded.toggle()
        if !panelExpanded {
            if replyRequest?.inList == false {
                replyRequest = nil
            }
            returnKeyboard(inList: false)
        }
        changed()
    }

    private func settleBubble() {
        let showing = !panelAsks.isEmpty
        if showing, !wasShowingPanel {
            panelExpanded = expandOnShow
        }
        expandOnShow = false
        wasShowingPanel = showing
    }

    /// Off puts the question keys on the same modifier as the rest, for a Mac that uses ⌃ with those keys itself.
    var questionKeysUseControl: Bool {
        didSet {
            defaults.set(questionKeysUseControl, forKey: "questionKeysUseControl")
            changed()
        }
    }

    var questionModifier: ShortcutModifier {
        questionKeysUseControl ? .control : shortcutModifier
    }

    /// The combination a question key really uses, which is the main modifier if another app holds the first
    /// choice, or nil if it holds both.
    func questionKeyLabel(_ key: String) -> String? {
        guard let binding = HotKeys.bindings.first(where: { $0.key == key && $0.fixedModifier == nil && $0.isQuestionKey }) else {
            return nil
        }
        return binding.display(in: self).usableLabel
    }

    /// Combinations another app holds outright, so SmallKnock could not register them.
    private(set) var takenShortcuts: [String] = []
    /// Combinations another app also holds, so a press may reach both.
    private(set) var sharedShortcuts: [String] = []
    /// Hook events this app is not installed for. See HookHealth.
    private(set) var hookHealth: HookHealth.Report
    var missingHooks: [String] {
        hookHealth.missingEvents
    }

    private(set) var replyRequest: ReplyRequest?
    /// Set when you ask for the questions by shortcut, which shows them even while held back.
    private var summoned = false

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var requestKeyFocus: (() -> Void)?
    @ObservationIgnored var requestListKeyFocus: (() -> Void)?
    @ObservationIgnored var releaseListKeyFocus: (() -> Void)?
    @ObservationIgnored var toggleList: (() -> Void)?
    @ObservationIgnored var closeList: (() -> Void)?
    /// Settings opens from the list's view, which hands this over when it first appears. A request made
    /// before then waits for it here, so it is never dropped.
    @ObservationIgnored var showSettings: (() -> Void)? {
        didSet {
            guard settingsPending, let showSettings else { return }
            settingsPending = false
            showSettings()
        }
    }

    @ObservationIgnored private var settingsPending = false
    @ObservationIgnored var releaseKeyFocus: (() -> Void)?
    @ObservationIgnored private var nextID = 1
    @ObservationIgnored private var nextRequestID = 1
    private struct PendingNextStep {
        let step: NextStep
        let emittedAt: Date
    }

    @ObservationIgnored private var pendingNextSteps: [Scope: PendingNextStep] = [:]
    @ObservationIgnored private var frontQuestion: [Int]?
    @ObservationIgnored private var frontQuestionChangedAt = Date.distantPast

    var isHeldBack: Bool {
        silenced || frontmostApp.map(mutedApps.contains) == true
    }

    /// What the question keys act on, starting from the one open on screen.
    var keyedAsks: [Ask] {
        guard !searchHasKeyboard else { return [] }
        let surface = surfaceAsks
        guard let index = surface.firstIndex(where: { $0.id == cursorID }), index > 0 else { return surface }
        return Array(surface[index...]) + Array(surface[..<index])
    }

    var panelAsks: [Ask] {
        ordered(summoned || !isHeldBack ? asks.filter { !$0.hiddenFromPanel } : asks.filter(\.isPreview))
    }

    // MARK: Hook events

    private struct Scope: Hashable {
        let session: String
        let agent: String?
        init(_ event: HookEvent) {
            session = event.sessionID; agent = event.agentID
        }

        init(_ ask: Ask) {
            session = ask.sessionID; agent = ask.agentID
        }
    }

    private struct Completion {
        let scope: Scope
        let toolUseID: String?
        let eventID: String?
        let questions: [QuestionItem]
        let at: Date
    }

    @ObservationIgnored private var completions: [Completion] = []
    @ObservationIgnored private var scopeAdvancedAt: [Scope: Date] = [:]
    @ObservationIgnored private var sessionEndedAt: [String: Date] = [:]
    @ObservationIgnored private var lastStopAt: [Scope: Date] = [:]

    /// Completion IDs outlive the card so a delayed async PreToolUse cannot resurrect it. The bounded
    /// ledger is local to this launch; no question or answer text is persisted.
    private func rememberCompletion(_ ask: Ask, at date: Date? = nil) {
        rememberCompletion(Completion(scope: Scope(ask), toolUseID: ask.toolUseID,
                                      eventID: ask.hookEventID, questions: ask.items, at: date ?? now()))
    }

    private func rememberCompletion(_ completion: Completion) {
        completions.append(completion)
        if completions.count > 512 {
            completions.removeFirst(completions.count - 512)
        }
    }

    private func isObsolete(_ event: HookEvent, joining pending: Ask? = nil) -> Bool {
        let scope = Scope(event)
        if let emitted = event.emittedAt {
            if let advanced = scopeAdvancedAt[scope], emitted <= advanced {
                return true
            }
            if let ended = sessionEndedAt[event.sessionID], emitted <= ended {
                return true
            }
            if let stopped = lastStopAt[scope], event.name == "Stop" ? emitted < stopped : emitted <= stopped {
                return true
            }
        }
        return completions.contains { completion in
            guard completion.scope == scope else { return false }
            if let id = event.eventID, id == completion.eventID {
                return true
            }
            if let id = event.toolUseID, let completedID = completion.toolUseID {
                return id == completedID
            }
            if let pendingID = pending?.toolUseID, let completedID = completion.toolUseID,
               pendingID != completedID
            {
                return false
            }
            return event.emittedAt.map { $0 <= completion.at && event.questions == completion.questions } ?? false
        }
    }

    private func matchingIndices(_ event: HookEvent) -> [Int] {
        asks.indices.filter { index in
            let ask = asks[index]
            guard Scope(ask) == Scope(event), ask.kind == .tool else { return false }
            if let id = event.toolUseID, let existing = ask.toolUseID {
                return id == existing
            }
            return ask.items == event.questions && !event.questions.isEmpty
        }
    }

    /// The waiting hook carries the input that will receive the answer. Earlier PreToolUse input may
    /// have been changed by another hook, so none of its prepared answers can cross a schema change.
    private func adoptWaitingQuestions(_ event: HookEvent, at index: Int) {
        guard asks[index].items != event.questions else { return }
        asks[index].items = event.questions
        asks[index].key = event.questionsKey
        asks[index].selections.removeAll()
        asks[index].typed.removeAll()
        asks[index].skipped.removeAll()
        asks[index].step = 0
        asks[index].deliveryError = nil
        if replyRequest?.askID == asks[index].id {
            replyRequest = nil
        }
        // The identity and step can stay the same even though the visible choices changed.
        frontQuestion = nil
    }

    func handle(_ event: HookEvent, connection: any AskConnection) {
        let scope = Scope(event)
        switch event.name {
        case "PermissionRequest":
            let pending = matchingIndices(event).filter { asks[$0].connection == nil }
            let candidate = pending.count == 1 ? pending.first.map { asks[$0] } : nil
            let canJoin = candidate.map {
                event.emittedAt == nil || $0.emittedAt == nil || event.emittedAt! >= $0.emittedAt!
            } ?? false
            guard event.toolName == "AskUserQuestion", !event.questions.isEmpty,
                  !isObsolete(event, joining: canJoin ? candidate : nil)
            else {
                connection.send(["do": "release"])
                return
            }
            // A reconnect is the same hook process. A different live hook must never steal its connection.
            if let id = event.eventID,
               let index = asks.firstIndex(where: { Scope($0) == scope && $0.hookEventID == id })
            {
                adoptWaitingQuestions(event, at: index)
                asks[index].connection = connection
                asks[index].deliveryError = nil
                changed()
                return
            }
            if canJoin, pending.count == 1, let index = pending.first {
                adoptWaitingQuestions(event, at: index)
                asks[index].connection = connection
                asks[index].hookEventID = event.eventID
                asks[index].emittedAt = event.emittedAt ?? asks[index].emittedAt
                if asks[index].toolUseID == nil {
                    asks[index].toolUseID = event.toolUseID
                }
                changed()
            } else {
                // With ambiguous identical pending calls, keep the actual hook as its own card. Its
                // socket is an exact answer destination even though the optional tool ID is unknown.
                add(event, kind: .tool, items: event.questions, connection: connection)
            }
        case "PreToolUse":
            if event.toolName == "AskUserQuestion" {
                guard !event.questions.isEmpty, !isObsolete(event) else { return }
                let matching = matchingIndices(event)
                if matching.contains(where: { asks[$0].toolUseID == event.toolUseID && event.toolUseID != nil }) {
                    return
                } else if matching.count == 1, let index = matching.first, asks[index].toolUseID == nil {
                    // PermissionRequest can arrive before its async PreToolUse.
                    asks[index].toolUseID = event.toolUseID
                } else {
                    add(event, kind: .tool, items: event.questions, connection: nil)
                }
            } else {
                remove {
                    Scope($0) == scope && $0.kind == .tool && self.now().timeIntervalSince($0.receivedAt) > 3
                        && (event.emittedAt == nil || $0.emittedAt == nil || event.emittedAt! >= $0.emittedAt!)
                }
            }
        case "PostToolUse", "PostToolUseFailure":
            if event.toolName == "AskUserQuestion" {
                let indices = matchingIndices(event).filter { index in
                    guard let incoming = event.emittedAt, let created = asks[index].emittedAt else { return true }
                    return incoming >= created
                }
                // Only IDs establish an exact match. Missing IDs may fall back to an unambiguous card.
                let exact = indices.filter { event.toolUseID != nil && asks[$0].toolUseID == event.toolUseID }
                let resolved = !exact.isEmpty ? exact : (indices.count == 1 ? indices : [])
                let ids = Set(resolved.map { asks[$0].id })
                if let ask = resolved.first.map({ asks[$0] }) {
                    lastReceipt = AnswerReceipt(title: "Question closed in session", detail: ask.destinationDescription,
                                                destination: ask.answerDestinationLabel, state: .resolvedElsewhere, createdAt: now())
                }
                remove(at: event.emittedAt) { ids.contains($0.id) }
                rememberCompletion(Completion(scope: scope, toolUseID: event.toolUseID, eventID: nil,
                                              questions: event.questions, at: event.emittedAt ?? now()))
            } else if let step = event.nextStep {
                guard !isObsolete(event) else { return }
                let at = event.emittedAt ?? now()
                if pendingNextSteps[scope].map({ $0.emittedAt <= at }) ?? true {
                    pendingNextSteps[scope] = PendingNextStep(step: step, emittedAt: at)
                }
            }
        case "UserPromptSubmit":
            let at = event.emittedAt ?? now()
            scopeAdvancedAt[scope] = max(scopeAdvancedAt[scope] ?? .distantPast, at)
            pendingNextSteps[scope] = nil
            remove(at: at) { Scope($0) == scope && ($0.emittedAt == nil || $0.emittedAt! <= at) }
        case "SessionEnd":
            let at = event.emittedAt ?? now()
            sessionEndedAt[event.sessionID] = max(sessionEndedAt[event.sessionID] ?? .distantPast, at)
            pendingNextSteps = pendingNextSteps.filter { $0.key.session != event.sessionID }
            remove(at: at) { $0.sessionID == event.sessionID && ($0.emittedAt == nil || $0.emittedAt! <= at) }
        case "Stop":
            guard !isObsolete(event) else { connection.send(["do": "release"]); return }
            if let at = event.emittedAt, asks.contains(where: { Scope($0) == scope && ($0.emittedAt ?? .distantPast) > at }) {
                connection.send(["do": "release"])
                return
            }
            handleStop(event, connection: connection)
        default:
            break
        }
    }

    private func handleStop(_ event: HookEvent, connection: any AskConnection) {
        let scope = Scope(event)
        if let id = event.eventID, let index = asks.firstIndex(where: { Scope($0) == scope && $0.hookEventID == id }) {
            asks[index].connection = connection
            changed()
            return
        }
        let at = event.emittedAt ?? now()
        lastStopAt[scope] = max(lastStopAt[scope] ?? .distantPast, at)
        remove(at: event.emittedAt) {
            Scope($0) == scope && (event.emittedAt == nil || $0.emittedAt == nil || $0.emittedAt! <= event.emittedAt!)
        }
        let message = event.lastMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let pending = pendingNextSteps[scope]
        if let pending, pending.emittedAt <= at {
            pendingNextSteps[scope] = nil
            let step = pending.step
            let options = step.options.map { QuestionOption(label: $0, description: nil, preview: nil) }
            let item = QuestionItem(text: step.ask, header: nil, options: options, multiSelect: false)
            add(event, kind: .nextStep, items: [item], connection: connection,
                context: step.recap ?? message, blocked: step.blocked)
        } else if message.hasSuffix("?"), !(event.environment["CLAUDE_CODE_ENTRYPOINT"] ?? "").hasPrefix("sdk") {
            let paragraphs = message.components(separatedBy: "\n\n")
            let item = QuestionItem(text: paragraphs.last ?? message, header: nil, options: [], multiSelect: false)
            add(event, kind: .prose, items: [item], connection: connection,
                context: paragraphs.dropLast().joined(separator: "\n\n"))
        } else {
            connection.send(["do": "release"])
        }
    }

    func connectionClosed(_ connection: any AskConnection) {
        let leaving = asks.filter { $0.connection === connection && $0.deliveryError == nil }
        leaving.forEach { rememberCompletion($0) }
        asks.removeAll { $0.connection === connection && $0.deliveryError == nil }
        for index in asks.indices where asks[index].connection === connection {
            asks[index].connection = nil
        }
        changed()
    }

    private func add(
        _ event: HookEvent, kind: AskKind, items: [QuestionItem], connection: (any AskConnection)?,
        context: String? = nil, blocked: Bool = false
    ) {
        let folder = event.folderTitle
        let ask = Ask(
            id: nextID, sessionID: event.sessionID, agentID: event.agentID, kind: kind, items: items,
            key: event.questionsKey, toolUseID: event.toolUseID, connection: connection,
            hookEventID: event.eventID, emittedAt: event.emittedAt, receivedAt: now(),
            session: SessionInfo(title: folder, workspacePath: event.cwd), context: context, blocked: blocked
        )
        nextID += 1
        asks.append(ask)
        changed()
        enrich(askID: ask.id, event: event)
    }

    /// Resolves session identity once off the main thread. Tool cards do not display transcript prose.
    private func enrich(askID: Int, event: HookEvent) {
        guard enrichSessions else { return }
        Task.detached(priority: .userInitiated) { [weak self] in
            var info = SessionLookup.info(for: event)
            info.workspacePath = event.cwd
            await self?.update(askID) { $0.session = info }
        }
    }

    private func update(_ askID: Int, _ change: (inout Ask) -> Void) {
        guard let index = asks.firstIndex(where: { $0.id == askID }) else { return }
        change(&asks[index])
        changed()
    }

    private func remove(at date: Date? = nil, where predicate: (Ask) -> Bool) {
        let leaving = asks.filter(predicate)
        guard !leaving.isEmpty else { return }
        for item in leaving {
            rememberCompletion(item, at: date)
            item.connection?.send(["do": "release"])
        }
        asks.removeAll(where: predicate)
        changed()
    }

    private func changed() {
        if summoned, asks.allSatisfy(\.hiddenFromPanel) {
            summoned = false
        }
        settleCursor()
        settleBubble()
        noteFrontQuestion()
        onChange?()
    }

    private func noteFrontQuestion() {
        let front = keyedAsks.first.map { [$0.id, $0.step] }
        if front != frontQuestion {
            frontQuestion = front
            frontQuestionChangedAt = now()
        }
    }

    /// Answering sends at once, so a key pressed as the next question arrives must not land on it. A second
    /// press of the same key would otherwise answer a question nobody has read.
    private var answerKeysArePaused: Bool {
        now().timeIntervalSince(frontQuestionChangedAt) < 0.4
    }

    // MARK: User actions

    /// `answers` maps each question's text to the chosen label or typed reply.
    @discardableResult
    func answer(_ ask: Ask, answers: [String: String]) -> Bool {
        if ask.isPreview {
            closePreview()
            return true
        }
        // UI snapshots and CLI requests share validation. A removed card can never send again.
        guard let index = asks.firstIndex(where: { $0.id == ask.id }) else { return false }
        let current = asks[index]
        func fail(_ explanation: String) -> Bool {
            asks[index].deliveryError = explanation
            lastReceipt = AnswerReceipt(title: "Answer not sent", detail: current.destinationDescription,
                                        destination: current.answerDestinationLabel, state: .failed, createdAt: now())
            changed()
            return false
        }
        guard current.items == ask.items else {
            return fail("This question changed. Review the current question before sending a new reply.")
        }
        guard current.isAnswerable, let connection = current.connection else {
            return fail("This question cannot be answered here right now. Open its session to continue.")
        }
        let expected = Set(current.items.map(\.text))
        let normalized = answers.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !expected.isEmpty, expected.count == current.items.count,
              Set(normalized.keys) == expected, normalized.values.allSatisfy({ !$0.isEmpty })
        else {
            return fail("Answer every question with a nonempty reply before sending. The question is still open.")
        }
        let sent: Bool
        switch current.kind {
        case .tool:
            sent = connection.send(["do": "answer", "answers": normalized])
        case .nextStep, .prose:
            let reply = normalized[current.items[0].text] ?? ""
            sent = connection.send([
                "do": "wake",
                "text": "SmallKnock reports this answer to your question: \(reply). It reached you as a hook event, so confirm with AskUserQuestion before anything that needs the user's approval.",
            ])
        }
        guard sent else {
            return fail("Could not send to the hook. Your reply is kept. Try again after reconnection or open the session.")
        }
        rememberCompletion(current)
        lastReceipt = AnswerReceipt(
            title: current.kind == .tool ? "Answer sent to hook" : "Wake sent to hook",
            detail: "\(current.destinationDescription). Claude Code receipt is not confirmed.",
            destination: current.answerDestinationLabel, state: .sent, createdAt: now()
        )
        asks.removeAll { $0.id == current.id }
        changed()
        return true
    }

    func hideFromPanel(_ ask: Ask) {
        if ask.isPreview {
            closePreview()
            return
        }
        update(ask.id) { $0.hiddenFromPanel = true }
    }

    // MARK: Preview

    /// The real questions, without the sample pop-up, which never counts as one.
    var openAsks: [Ask] {
        ordered(asks.filter { !$0.isPreview })
    }

    var isPreviewing: Bool {
        asks.contains(where: \.isPreview)
    }

    func togglePreview() {
        if isPreviewing {
            closePreview()
        } else {
            showPreview()
        }
    }

    /// Shown even while pop-ups are held back, because you asked for it. Held-back questions stay held back.
    private func showPreview() {
        let item = QuestionItem(
            text: "Is this the right size for your screen? A longer question like this one shows how much room the text gets.",
            header: nil,
            options: [
                QuestionOption(label: "Looks right", description: "Choosing any option closes the preview.", preview: nil),
                QuestionOption(label: "Try the other layout", description: "Layout is in Settings, and this resizes as you change it.", preview: nil),
                QuestionOption(label: "Close it for now", description: nil, preview: nil),
            ],
            multiSelect: false
        )
        var ask = Ask(
            id: nextID, sessionID: "smallknock-preview", agentID: nil, kind: .tool, items: [item],
            key: "smallknock-preview", toolUseID: nil, connection: nil, receivedAt: Date(),
            session: SessionInfo(title: "Preview", repositoryName: "smallknock", branch: "feature/native-workflow"),
            context: "A sample question, so you can check the size. Nothing here reaches a session."
        )
        ask.isPreview = true
        nextID += 1
        asks.insert(ask, at: 0)
        cursorID = nil
        expandOnShow = true
        panelExpanded = true
        changed()
    }

    private func closePreview() {
        guard isPreviewing else { return }
        asks.removeAll(where: \.isPreview)
        changed()
    }

    func setShortcutClashes(taken: [String], shared: [String]) {
        if taken != takenShortcuts {
            takenShortcuts = taken
        }
        if shared != sharedShortcuts {
            sharedShortcuts = shared
        }
    }

    func refreshHookHealth() {
        let report = checkHooks()
        if report != hookHealth {
            hookHealth = report
        }
    }

    func perform(_ action: HotKeyAction) {
        if searchHasKeyboard {
            switch action {
            case .silence, .showAll, .list, .settings, .preview, .layout, .showKeys:
                break
            default:
                return
            }
        }
        // The bubble shows no options, so a key meant for the card opens it instead of acting unseen.
        if isBubble {
            switch action {
            case .silence, .showAll, .list, .settings, .preview, .layout, .showKeys, .dismiss, .open, .expand, .sortOrder, .jumpToQuestion:
                break
            default:
                expandPanel()
                return
            }
        }
        switch action {
        case .expand:
            togglePanelExpansion()
        case .sortOrder:
            if canReverseQuestionOrder {
                toggleSortOrder()
            }
        case let .jumpToQuestion(number):
            jumpToQuestion(number)
        case .silence:
            if silenced {
                silenced = false
            } else {
                silence(for: nil)
            }
        case .list:
            toggleList?()
        case .settings:
            if let showSettings {
                showSettings()
            } else {
                // The list has not appeared yet. Showing it hands over showSettings, which then runs.
                settingsPending = true
                if !isListOpen {
                    toggleList?()
                }
            }
        case .preview:
            togglePreview()
        case .layout:
            isLandscape.toggle()
        case .showKeys:
            revealHeld.toggle()
        case .showAll:
            closePreview()
            let isShowing = !panelAsks.isEmpty
            for index in asks.indices {
                asks[index].hiddenFromPanel = isShowing
            }
            summoned = !isShowing
            expandOnShow = !isShowing
            panelExpanded = !isShowing
            changed()
        case .skip:
            if !answerKeysArePaused, let current = keyedAsks.first {
                skip(current.id)
            }
        case .next:
            // Moves on or sends when the question has an answer. Otherwise the next card down opens and
            // this one folds up above it.
            guard !answerKeysArePaused, let current = keyedAsks.first else { return }
            if current.isAnswerable, current.currentItem.map(current.isAnswered) == true {
                advance(current.id)
            } else {
                moveCursor(by: 1)
            }
        case .dismiss:
            // Only the pop-up has anything to dismiss from. In the list this would hide a question for good.
            if !panelAsks.isEmpty, let current = keyedAsks.first {
                hideFromPanel(current)
            }
        case .open:
            if let current = keyedAsks.first, current.canOpen {
                open(current)
            }
        case let .choose(number):
            guard let current = keyedAsks.first, !answerKeysArePaused,
                  current.numberedOptions.indices.contains(number - 1)
            else { return }
            let target = current.numberedOptions[number - 1]
            choose(target.option, in: target.item, on: current.id)
        case .back:
            // The previous question of a series, or from its first the card above.
            if let current = keyedAsks.first, current.step > 0 {
                goToStep(current.step - 1, on: current.id)
            } else {
                moveCursor(by: -1)
            }
        case .reply:
            // A card with no hook draws no reply field, so taking the keyboard would strand it.
            guard let current = keyedAsks.first, current.isAnswerable else { return }
            // The list already has the keyboard when it is what you are answering in.
            takeKeyboard(inList: usesList)
            // Becoming key resets focus inside the window, so the field asks for it on the next pass.
            let request = ReplyRequest(id: nextRequestID, askID: current.id, inList: usesList)
            nextRequestID += 1
            DispatchQueue.main.async { [weak self] in self?.replyRequest = request }
        }
    }

    func choose(_ option: QuestionOption, in item: QuestionItem, on askID: Int) {
        guard let index = asks.firstIndex(where: { $0.id == askID }), asks[index].isAnswerable,
              asks[index].currentItem == item, item.options.contains(option)
        else { return }
        if item.multiSelect {
            var chosen = asks[index].selections[item.text] ?? []
            if chosen.contains(option.label) {
                chosen.remove(option.label)
            } else {
                chosen.insert(option.label)
            }
            asks[index].selections[item.text] = chosen
            asks[index].skipped.remove(item.text)
        } else {
            asks[index].selections[item.text] = [option.label]
            asks[index].skipped.remove(item.text)
            asks[index].typed[item.text] = nil
            advance(askID)
        }
    }

    /// The chat's Skip: a waiting tool call gets the same answer that button sends. An idle session has
    /// nothing waiting on the answer, so waking it would only interrupt; it just leaves the list.
    func skip(_ askID: Int) {
        guard let index = asks.firstIndex(where: { $0.id == askID }), asks[index].isAnswerable else { return }
        guard asks[index].kind == .tool else {
            remove { $0.id == askID }
            return
        }
        guard let item = asks[index].currentItem else { return }
        asks[index].selections[item.text] = nil
        asks[index].typed[item.text] = nil
        asks[index].skipped.insert(item.text)
        advance(askID)
    }

    /// Finishes the current question: sends once every question has an answer, otherwise moves to the
    /// next one still waiting.
    func advance(_ askID: Int) {
        guard let index = asks.firstIndex(where: { $0.id == askID }), asks[index].isAnswerable,
              let current = asks[index].currentItem, asks[index].isAnswered(current)
        else { return }
        if asks[index].isComplete {
            send(askID)
            return
        }
        let ask = asks[index]
        let order = Array(ask.step + 1 ..< ask.items.count) + Array(0 ..< ask.step)
        if let next = order.first(where: { !ask.isAnswered(ask.items[$0]) }) {
            asks[index].step = next
            noteFrontQuestion()
        }
    }

    func goToStep(_ step: Int, on askID: Int) {
        guard let index = asks.firstIndex(where: { $0.id == askID }), asks[index].items.indices.contains(step) else { return }
        asks[index].step = step
        noteFrontQuestion()
    }

    func setTyped(_ text: String, for item: QuestionItem, on askID: Int) {
        guard let index = asks.firstIndex(where: { $0.id == askID }), asks[index].items.contains(item) else { return }
        asks[index].typed[item.text] = text
        if !text.isEmpty {
            asks[index].skipped.remove(item.text)
        }
    }

    /// Sends the card's answer if every question on it has one.
    private func send(_ askID: Int) {
        guard let ask = asks.first(where: { $0.id == askID }), ask.isAnswerable, ask.isComplete else { return }
        var answers: [String: String] = [:]
        for item in ask.items {
            answers[item.text] = ask.answerText(for: item)
        }
        answer(ask, answers: answers)
    }

    /// Opening a session takes you to the question, so it no longer needs to float over your work.
    func open(_ ask: Ask) {
        hideFromPanel(ask)
        if let url = ask.session.openURL {
            NSWorkspace.shared.open(url)
        } else if let bundleID = ask.session.terminalBundleID,
                  let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        }
    }

    // MARK: Shell control

    func control(_ json: [String: Any], connection: any AskConnection) {
        switch json["ctl"] as? String {
        case "key":
            let action = (json["arg"] as? String).flatMap(HotKeyAction.init(name:))
            guard let action else {
                connection.send(["ok": false, "error": "unknown key action"])
                return
            }
            perform(action)
            connection.send(["ok": true])
        case "answer":
            guard let answers = json["answers"] as? [String: String], !answers.isEmpty else {
                connection.send(["ok": false, "error": "answers must be a non-empty JSON object of question text to answer text"])
                return
            }
            guard let ask = asks.first(where: { $0.id == json["id"] as? Int }), ask.connection != nil else {
                connection.send(["ok": false, "error": "no answerable question with that id"])
                return
            }
            if answer(ask, answers: answers) {
                connection.send(["ok": true, "status": "sent", "acknowledged": false])
            } else {
                let message = asks.first { $0.id == ask.id }?.deliveryError ?? "question is no longer available"
                connection.send(["ok": false, "error": message])
            }
        case "list":
            connection.send([
                "ok": true,
                "silenced": silenced,
                "frontmost": frontmostApp ?? "",
                "popup": panelAsks.map(\.id),
                "taken": takenShortcuts,
                "shared": sharedShortcuts,
                "listOpen": isListOpen,
                "keyed": keyedAsks.map(\.id),
                "missingHooks": missingHooks,
                "asks": asks.map { ask -> [String: Any] in [
                    "id": ask.id,
                    "session": ask.session.title,
                    "kind": "\(ask.kind)",
                    "questions": ask.items.map(\.text),
                    "options": ask.items.map { $0.options.map(\.label) },
                    "step": ask.step,
                    "context": ask.context ?? "",
                    "answerable": ask.connection != nil,
                    "preview": ask.isPreview,
                    "blocked": ask.blocked,
                ] },
            ])
        case "config":
            controlConfig(json, connection: connection)
        default:
            connection.send(["ok": false, "error": "unknown command; use list, answer, key or config"])
        }
    }

    /// What the app holds for a setting right now, in the shell tool's terms.
    func configValue(_ key: ConfigKey) -> ConfigValue {
        switch key {
        case .width: .number(Double(panelWidth))
        case .maxHeight: panelMaxHeight.map { .number(Double($0)) } ?? .unset
        case .layout: .text(isLandscape ? "landscape" : "portrait")
        case .silenced: silencedUntil.map { .until($0) } ?? .bool(silenced)
        case .mutedApps: .list(mutedApps)
        case .shortcutModifier: .text(shortcutModifier.id)
        case .questionKeysUseControl: .bool(questionKeysUseControl)
        // Read by the hook, not the app, so it lives only in the stored settings.
        case .skipSessions: ConfigKey.skipSessions.read(from: PreferencesDomain())
        }
    }

    /// Applies an already checked value through the same setters Settings uses, so it takes effect live.
    func applyConfig(_ key: ConfigKey, _ value: ConfigValue) {
        switch (key, value) {
        case let (.width, .number(number)): setPanelWidth(CGFloat(number))
        case (.width, .unset): setPanelWidth(nil)
        case let (.maxHeight, .number(number)): setPanelMaxHeight(CGFloat(number))
        case (.maxHeight, .unset): setPanelMaxHeight(nil)
        case let (.layout, .text(text)):
            if (text == "landscape") != isLandscape {
                isLandscape = text == "landscape"
            }
        case let (.silenced, .bool(flag)):
            if flag {
                silence(for: nil)
            } else {
                silenced = false
            }
        case let (.silenced, .duration(seconds)): silence(for: seconds)
        case let (.mutedApps, .list(apps)): mutedApps = apps
        case let (.shortcutModifier, .text(id)):
            if let modifier = ShortcutModifier.all.first(where: { $0.id == id }) {
                shortcutModifier = modifier
            }
        case let (.questionKeysUseControl, .bool(flag)): questionKeysUseControl = flag
        case (.skipSessions, .list): ConfigKey.skipSessions.write(value, to: PreferencesDomain())
        default: break
        }
    }

    private func controlConfig(_ json: [String: Any], connection: any AskConnection) {
        switch json["op"] as? String {
        case "list":
            var values: [String: Any] = [:]
            for key in ConfigKey.allCases {
                values[key.rawValue] = key.json(configValue(key))
            }
            connection.send(["ok": true, "values": values])
        case "set":
            guard let key = (json["key"] as? String).flatMap(ConfigKey.init(rawValue:)) else {
                connection.send(["ok": false, "error": "unknown setting; use \(ConfigKey.names)"])
                return
            }
            do {
                let value = try key.decode(json["value"])
                applyConfig(key, value)
                connection.send(["ok": true, "key": key.rawValue, "value": key.json(configValue(key))])
            } catch {
                connection.send(["ok": false, "error": "\(error)"])
            }
        default:
            connection.send(["ok": false, "error": "config needs op list or set"])
        }
    }
}
