import Foundation
@testable import Smallknock
import SmallknockShared
import Testing

private final class RecordingConnection: AskConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String: Any]] = []
    private let succeeds: Bool

    init(succeeds: Bool = true) {
        self.succeeds = succeeds
    }

    var messages: [[String: Any]] {
        lock.withLock { recorded }
    }

    func send(_ message: [String: Any]) -> Bool {
        lock.withLock {
            guard succeeds else { return false }
            recorded.append(message)
            return true
        }
    }
}

@MainActor
struct AskStoreTests {
    private func store(now: @escaping () -> Date = { Date(timeIntervalSince1970: 1000) }) -> AskStore {
        let defaults = UserDefaults(suiteName: "SmallKnockTests.\(UUID().uuidString)")!
        return AskStore(defaults: defaults, enrichSessions: false, checkHooks: { HookHealth.Report(statuses: [], issue: nil) },
                        now: now)
    }

    private func event(
        _ name: String, toolID: String? = nil, agent: String? = nil,
        text: String = "Proceed?", options: [String] = ["Yes", "No"],
        eventID: String? = nil, at: Double? = nil, extra: [String: Any] = [:]
    ) -> HookEvent {
        var payload: [String: Any] = [
            "hook_event_name": name, "session_id": "fixture-session", "tool_name": "AskUserQuestion",
            "tool_input": ["questions": [["question": text, "options": options.map { ["label": $0] }]]],
        ]
        if let toolID {
            payload["tool_use_id"] = toolID
        }
        if let agent {
            payload["agent_id"] = agent
        }
        for (key, value) in extra {
            payload[key] = value
        }
        var envelope: [String: Any] = ["payload": payload]
        if let eventID {
            envelope["event_id"] = eventID
        }
        if let at {
            envelope["emitted_at"] = at
        }
        return HookEvent(json: envelope)!
    }

    @Test func identicalQuestionsStayWithTheirAgentAndConnection() {
        let store = store(), a = RecordingConnection(), b = RecordingConnection()
        for (agent, id, options, connection) in [
            ("agent-A", "tool-A", ["Run tests", "Wait"], a),
            ("agent-B", "tool-B", ["Deploy", "Cancel"], b),
        ] {
            store.handle(event("PreToolUse", toolID: id, agent: agent, options: options), connection: RecordingConnection())
            store.handle(event("PermissionRequest", agent: agent, options: options), connection: connection)
        }
        #expect(store.asks.count == 2)
        let first = store.asks[0]
        #expect(store.answer(first, answers: ["Proceed?": "Run tests"]))
        #expect(a.messages.first?["answers"] as? [String: String] == ["Proceed?": "Run tests"])
        #expect(b.messages.isEmpty)
        #expect(store.asks[0].agentID == "agent-B")
    }

    @Test func distinctToolIDsNeverFallBackToWording() {
        let store = store(), a = RecordingConnection(), b = RecordingConnection()
        store.handle(event("PreToolUse", toolID: "A"), connection: RecordingConnection())
        store.handle(event("PermissionRequest", eventID: "hook-A"), connection: a)
        store.handle(event("PreToolUse", toolID: "B"), connection: RecordingConnection())
        store.handle(event("PermissionRequest", eventID: "hook-B"), connection: b)
        #expect(store.asks.count == 2)
        #expect(store.asks[0].connection === a)
        #expect(store.asks[1].connection === b)
        store.handle(event("PostToolUse", toolID: "A"), connection: RecordingConnection())
        #expect(store.asks.count == 1)
        #expect(store.asks[0].toolUseID == "B")
        #expect(b.messages.isEmpty)
    }

    @Test func delayedPreToolUseCannotResurrectCompletedQuestion() {
        let store = store()
        store.handle(event("PostToolUse", toolID: "done", at: 20), connection: RecordingConnection())
        store.handle(event("PreToolUse", toolID: "done", at: 10), connection: RecordingConnection())
        #expect(store.asks.isEmpty)
        let stale = RecordingConnection()
        store.handle(event("PermissionRequest", eventID: "stale", at: 11), connection: stale)
        #expect(store.asks.isEmpty)
        #expect(stale.messages.first?["do"] as? String == "release")
        store.handle(event("PreToolUse", toolID: "new", at: 30), connection: RecordingConnection())
        store.handle(event("PermissionRequest", eventID: "new-hook", at: 31), connection: RecordingConnection())
        #expect(store.asks.count == 1)
    }

    @Test func reconnectReusesExactHookWithoutLosingDraft() {
        let store = store(), a = RecordingConnection(), b = RecordingConnection()
        let hook = event("PermissionRequest", eventID: "same-hook", at: 10)
        store.handle(hook, connection: a)
        let ask = store.asks[0]
        store.setTyped("Keep this draft", for: ask.items[0], on: ask.id)
        store.handle(hook, connection: b)
        #expect(store.asks.count == 1)
        #expect(store.asks[0].connection === b)
        #expect(store.asks[0].typed["Proceed?"] == "Keep this draft")
        store.connectionClosed(a)
        #expect(store.asks.count == 1)
    }

    @Test func permissionBeforeAsyncPreToolUseAcquiresItsToolIdentity() {
        let store = store(), connection = RecordingConnection()
        store.handle(event("PermissionRequest", eventID: "hook"), connection: connection)
        store.handle(event("PreToolUse", toolID: "tool"), connection: RecordingConnection())
        #expect(store.asks.count == 1)
        #expect(store.asks[0].toolUseID == "tool")
        store.handle(event("PostToolUse", toolID: "tool"), connection: RecordingConnection())
        #expect(store.asks.isEmpty)
    }

    @Test func cliRejectsUnknownMissingAndEmptyAnswers() {
        for answer in [["unrelated": ""], ["First?": "A"], ["First?": "A", "Second?": "  "]] {
            let store = store(), connection = RecordingConnection(), cli = RecordingConnection()
            store.handle(event("PermissionRequest", extra: ["tool_input": ["questions": [
                ["question": "First?"], ["question": "Second?"],
            ]]]), connection: connection)
            store.control(["ctl": "answer", "id": store.asks[0].id, "answers": answer], connection: cli)
            #expect(store.asks.count == 1)
            #expect(connection.messages.isEmpty)
            #expect(cli.messages.first?["ok"] as? Bool == false)
        }
    }

    @Test func failedSendRetainsQuestionAndDraftWithoutClaimingSuccess() {
        let store = store(), failed = RecordingConnection(succeeds: false)
        store.handle(event("PermissionRequest", eventID: "hook"), connection: failed)
        let ask = store.asks[0]
        store.setTyped("My reply", for: ask.items[0], on: ask.id)
        #expect(!store.answer(ask, answers: ["Proceed?": "My reply"]))
        #expect(store.asks.count == 1)
        #expect(store.asks[0].typed["Proceed?"] == "My reply")
        #expect(store.asks[0].deliveryError != nil)
        #expect(store.lastReceipt?.state == .failed)
        store.connectionClosed(failed)
        #expect(store.asks.count == 1)
        #expect(!store.asks[0].isAnswerable)
        let reconnected = RecordingConnection()
        store.handle(event("PermissionRequest", eventID: "hook"), connection: reconnected)
        #expect(store.asks[0].isAnswerable)
        #expect(store.answer(store.asks[0], answers: ["Proceed?": "My reply"]))
        #expect(store.lastReceipt?.state == .sent)
        #expect(store.lastReceipt?.detail.contains("not confirmed") == true)
    }

    @Test func staleViewSnapshotCannotSendTwice() {
        let store = store(), connection = RecordingConnection()
        store.handle(event("PermissionRequest"), connection: connection)
        let ask = store.asks[0]
        #expect(store.answer(ask, answers: ["Proceed?": "Yes"]))
        #expect(!store.answer(ask, answers: ["Proceed?": "No"]))
        #expect(connection.messages.count == 1)
    }

    @Test func dismissedQuestionCanBeSelectedInListWithoutChangingPopup() {
        let store = store()
        store.handle(event("PermissionRequest", text: "Question A?"), connection: RecordingConnection())
        store.handle(event("PermissionRequest", text: "Question B?"), connection: RecordingConnection())
        let a = store.asks[0], b = store.asks[1]
        store.hideFromPanel(a)
        store.setListOpen(true)
        store.makeCurrent(a, inList: true)
        #expect(store.listCurrentID == a.id)
        #expect(store.keyedAsks.first?.id == a.id)
        #expect(store.panelCurrentID == b.id)
        #expect(!store.isBubble)
    }

    @Test func searchKeepsArrivalOrderAndSelectsVisibleMatch() {
        let store = store()
        store.handle(event("PermissionRequest", text: "Build backend?"), connection: RecordingConnection())
        store.handle(event("PermissionRequest", text: "Build client?"), connection: RecordingConnection())
        store.setListOpen(true)
        store.makeCurrent(store.asks[0], inList: true)
        store.searchText = "CLIENT"
        #expect(store.filteredAsks.map(\.id) == [store.asks[1].id])
        #expect(store.listCurrentID == store.asks[1].id)
        #expect(store.keyedAsks.first?.id == store.asks[1].id)
        store.searchText = "Build"
        #expect(store.filteredAsks.map(\.id) == store.asks.map(\.id))
    }

    @Test func idleAnswerIsExplicitlyAWakeWithoutApproval() {
        let store = store(), connection = RecordingConnection()
        store.handle(event("Stop", extra: ["last_assistant_message": "Continue?"]), connection: connection)
        #expect(store.asks[0].answerDestinationLabel == "Session wake")
        #expect(store.answer(store.asks[0], answers: ["Continue?": "Yes"]))
        #expect(connection.messages.first?["do"] as? String == "wake")
        #expect((connection.messages.first?["text"] as? String)?.contains("confirm with AskUserQuestion") == true)
        #expect(store.lastReceipt?.title == "Wake sent to hook")
    }

    @Test func multiQuestionSeriesSendsOnlyAfterEveryStep() {
        let store = store(), connection = RecordingConnection()
        store.handle(event("PermissionRequest", extra: ["tool_input": ["questions": [
            ["question": "First?", "options": [["label": "A"]]],
            ["question": "Second?", "options": [["label": "B"]]],
        ]]]), connection: connection)
        var ask = store.asks[0]
        store.choose(ask.items[0].options[0], in: ask.items[0], on: ask.id)
        #expect(connection.messages.isEmpty)
        #expect(store.asks[0].step == 1)
        ask = store.asks[0]
        store.choose(ask.items[1].options[0], in: ask.items[1], on: ask.id)
        #expect(store.asks.isEmpty)
        #expect(connection.messages.first?["answers"] as? [String: String] == ["First?": "A", "Second?": "B"])
    }

    @Test func delayedPermissionForDifferentPendingToolSurvivesOtherAnswer() {
        let store = store(), first = RecordingConnection(), second = RecordingConnection()
        store.handle(event("PreToolUse", toolID: "A", at: 10), connection: RecordingConnection())
        store.handle(event("PermissionRequest", eventID: "hook-A", at: 11), connection: first)
        store.handle(event("PreToolUse", toolID: "B", at: 20), connection: RecordingConnection())
        #expect(store.answer(store.asks[0], answers: ["Proceed?": "Yes"]))
        store.handle(event("PermissionRequest", eventID: "hook-B", at: 21), connection: second)
        #expect(store.asks.count == 1)
        #expect(store.asks[0].toolUseID == "B")
        #expect(store.asks[0].connection === second)
        #expect(second.messages.isEmpty)
    }

    @Test func completionTimestampDoesNotInvalidateLaterSameTextQuestion() {
        let store = store()
        store.handle(event("PreToolUse", toolID: "A", at: 10), connection: RecordingConnection())
        store.handle(event("PermissionRequest", eventID: "hook-A", at: 11), connection: RecordingConnection())
        store.handle(event("PostToolUse", toolID: "A", at: 20), connection: RecordingConnection())
        store.handle(event("PreToolUse", toolID: "B", at: 30), connection: RecordingConnection())
        store.handle(event("PermissionRequest", eventID: "hook-B", at: 31), connection: RecordingConnection())
        #expect(store.asks.count == 1)
        #expect(store.asks[0].toolUseID == "B")
        #expect(store.asks[0].isAnswerable)
    }

    @Test func staleStopCannotClearANewerQuestion() {
        let store = store(), current = RecordingConnection(), stale = RecordingConnection()
        store.handle(event("PermissionRequest", eventID: "current", at: 20), connection: current)
        store.handle(event("Stop", eventID: "old-stop", at: 10, extra: ["last_assistant_message": "Old question?"]), connection: stale)
        #expect(store.asks.count == 1)
        #expect(store.asks[0].connection === current)
        #expect(current.messages.isEmpty)
        #expect(stale.messages.first?["do"] as? String == "release")
    }

    @Test func staleWrapUpCannotSeedQuestionAfterNewPrompt() {
        let store = store(), stop = RecordingConnection()
        store.handle(event("UserPromptSubmit", at: 15), connection: RecordingConnection())
        store.handle(event("PostToolUse", at: 10, extra: [
            "tool_name": "mcp__ccd_turn__wrap_up", "tool_input": ["ask": "Outdated next step?"],
        ]), connection: RecordingConnection())
        store.handle(event("Stop", eventID: "stop", at: 20, extra: ["last_assistant_message": "Done."]), connection: stop)
        #expect(store.asks.isEmpty)
        #expect(stop.messages.first?["do"] as? String == "release")
    }

    @Test func stopReconnectPreservesTheIdleQuestion() {
        let store = store(), a = RecordingConnection(), b = RecordingConnection()
        let stop = event("Stop", eventID: "idle", at: 20, extra: ["last_assistant_message": "Continue?"])
        store.handle(stop, connection: a)
        store.handle(stop, connection: b)
        #expect(store.asks.count == 1)
        #expect(store.asks[0].connection === b)
        #expect(b.messages.isEmpty)
    }

    @Test func closedListRetainsItsOwnSuccessorWhenPopupMoves() {
        let store = store()
        for name in ["A", "B", "C", "D", "E"] {
            store.handle(event("PreToolUse", toolID: name, text: name), connection: RecordingConnection())
            store.handle(event("PermissionRequest", text: name), connection: RecordingConnection())
        }
        let expected = store.asks[2].id
        store.setListOpen(true)
        store.makeCurrent(store.asks[1], inList: true)
        store.setListOpen(false)
        store.makeCurrent(store.asks[3], inList: false)
        store.handle(event("PostToolUse", toolID: "B", text: "B"), connection: RecordingConnection())
        store.setListOpen(true)
        #expect(store.listCurrentID == expected)
    }

    @Test func searchFocusPausesQuestionKeysAndKeepsSettingsAvailable() {
        let store = store(), connection = RecordingConnection()
        store.handle(event("PermissionRequest"), connection: connection)
        store.setListOpen(true)
        let ask = store.asks[0]
        store.setTyped("My draft", for: ask.items[0], on: ask.id)
        store.searchHasKeyboard = true
        #expect(store.keyedAsks.isEmpty)
        for action in [HotKeyAction.choose(1), .next, .skip, .back, .dismiss, .reply, .expand] {
            store.perform(action)
        }
        #expect(store.asks.count == 1)
        #expect(store.asks[0].typed["Proceed?"] == "My draft")
        #expect(connection.messages.isEmpty)
        var settingsOpened = false
        store.showSettings = { settingsOpened = true }
        store.perform(.settings)
        #expect(settingsOpened)
        store.setListOpen(false)
        #expect(!store.searchHasKeyboard)
        #expect(!store.keyedAsks.isEmpty)
    }

    @Test func permissionSchemaReplacesEarlierInputWithoutMovingOrReusingDraft() {
        let store = store(), waiting = RecordingConnection()
        let originalQuestions: [[String: Any]] = [
            ["question": "Proceed?", "options": [["label": "Run tests"], ["label": "Wait"]]],
            ["question": "Old follow-up?", "options": [["label": "Yes"], ["label": "No"]]],
        ]
        store.handle(event("PreToolUse", toolID: "before", text: "First card?"), connection: RecordingConnection())
        store.handle(event("PreToolUse", toolID: "mutated", extra: ["tool_input": ["questions": originalQuestions]]), connection: RecordingConnection())
        store.handle(event("PreToolUse", toolID: "after", text: "Last card?"), connection: RecordingConnection())
        let original = store.asks[1]
        let order = store.asks.map(\.id)
        store.setTyped("Old draft", for: original.items[0], on: original.id)
        store.goToStep(1, on: original.id)
        store.handle(event("PermissionRequest", toolID: "mutated", options: ["Deploy production", "Cancel"], eventID: "waiting"), connection: waiting)
        let updated = store.asks[1]
        #expect(store.asks.map(\.id) == order)
        #expect(updated.id == original.id)
        #expect(updated.items.count == 1)
        #expect(updated.items[0].options.map(\.label) == ["Deploy production", "Cancel"])
        #expect(updated.step == 0)
        #expect(updated.typed.isEmpty && updated.selections.isEmpty && updated.skipped.isEmpty)
        #expect(waiting.messages.isEmpty)
        #expect(!updated.isComplete)
        store.choose(original.items[0].options[0], in: original.items[0], on: original.id)
        store.setTyped("Late old draft", for: original.items[0], on: original.id)
        #expect(store.asks[1].typed.isEmpty && store.asks[1].selections.isEmpty)
        #expect(!store.answer(original, answers: ["Proceed?": "Run tests"]))
        #expect(waiting.messages.isEmpty)
        store.choose(updated.items[0].options[1], in: updated.items[0], on: updated.id)
        #expect(waiting.messages.first?["answers"] as? [String: String] == ["Proceed?": "Cancel"])
    }

    @Test func changedSchemaOnExactReconnectClearsPreparedAnswersAndPausesKeys() {
        let store = store(), waiting = RecordingConnection()
        let originalQuestions: [[String: Any]] = [
            ["question": "Proceed?", "multiSelect": true, "options": [["label": "Tests"], ["label": "Lint"]]],
            ["question": "Old follow-up?", "options": [["label": "Yes"], ["label": "No"]]],
            ["question": "Unanswered last question?", "options": [["label": "Yes"], ["label": "No"]]],
        ]
        store.handle(event("PermissionRequest", eventID: "same-hook", extra: ["tool_input": ["questions": originalQuestions]]), connection: waiting)
        var ask = store.asks[0]
        store.choose(ask.items[0].options[0], in: ask.items[0], on: ask.id)
        store.setTyped("Old draft", for: ask.items[0], on: ask.id)
        store.goToStep(1, on: ask.id)
        store.skip(ask.id)
        ask = store.asks[0]
        #expect(!ask.selections.isEmpty && !ask.skipped.isEmpty && !ask.typed.isEmpty)
        store.handle(event("PermissionRequest", options: ["Deploy production", "Cancel"], eventID: "same-hook"), connection: waiting)
        let updated = store.asks[0]
        #expect(updated.id == ask.id)
        #expect(updated.items[0].options.map(\.label) == ["Deploy production", "Cancel"])
        #expect(updated.selections.isEmpty && updated.skipped.isEmpty && updated.typed.isEmpty)
        #expect(updated.step == 0)
        #expect(waiting.messages.isEmpty)
        store.expandPanel()
        store.perform(.choose(1))
        #expect(waiting.messages.isEmpty)
    }

    @Test func collapseAndExpandPreserveDraftsAndDoNotReopenForNewQuestions() throws {
        let store = store(), connection = RecordingConnection()
        store.handle(event("PermissionRequest", extra: ["tool_input": ["questions": [
            ["question": "Which checks?", "multiSelect": true, "options": [["label": "Tests"], ["label": "Lint"]]],
            ["question": "Any notes?"],
        ]]]), connection: connection)
        let ask = store.asks[0]
        store.choose(ask.items[0].options[0], in: ask.items[0], on: ask.id)
        store.setTyped("Keep coverage", for: ask.items[0], on: ask.id)
        store.goToStep(1, on: ask.id)
        store.setTyped("Do this tomorrow", for: ask.items[1], on: ask.id)
        var keyboardReturns = 0
        store.releaseKeyFocus = { keyboardReturns += 1 }
        store.expandPanel()
        store.perform(.expand)
        #expect(!store.panelExpanded)
        #expect(keyboardReturns == 1)
        store.handle(event("PermissionRequest", text: "Another question?"), connection: RecordingConnection())
        #expect(!store.panelExpanded)
        #expect(store.panelCurrentID == ask.id)
        store.perform(.expand)
        #expect(store.panelExpanded)
        let retained = try #require(store.asks.first { $0.id == ask.id })
        #expect(retained.step == 1)
        #expect(retained.selections["Which checks?"] == ["Tests"])
        #expect(retained.typed == ["Which checks?": "Keep coverage", "Any notes?": "Do this tomorrow"])
        #expect(connection.messages.isEmpty)
        store.expandPanel()
        #expect(store.panelExpanded)
    }

    @Test func receivedTimeSortIsStableAndReversalPreservesSelection() {
        var time: TimeInterval = 30
        let store = store(now: { Date(timeIntervalSince1970: time) })
        store.handle(event("PermissionRequest", text: "Newest?"), connection: RecordingConnection())
        time = 10
        store.handle(event("PermissionRequest", text: "Oldest?"), connection: RecordingConnection())
        store.handle(event("PermissionRequest", text: "Same timestamp?"), connection: RecordingConnection())
        let newest = store.asks[0], oldest = store.asks[1], tied = store.asks[2]
        #expect(store.openAsks.map(\.id) == [oldest.id, tied.id, newest.id])
        #expect(store.panelAsks.map(\.id) == [oldest.id, tied.id, newest.id])
        store.setListOpen(true)
        store.makeCurrent(tied, inList: true)
        store.setTyped("Preserve draft", for: tied.items[0], on: tied.id)
        store.perform(.sortOrder)
        #expect(store.newestFirst)
        #expect(store.sortOrderTitle == "Newest first")
        #expect(store.filteredAsks.map(\.id) == [newest.id, tied.id, oldest.id])
        #expect(store.listCurrentID == tied.id)
        #expect(store.asks[2].typed[tied.items[0].text] == "Preserve draft")
        store.setListOpen(false)
        store.setListOpen(true)
        #expect(store.newestFirst)
        #expect(store.listCurrentID == tied.id)
        store.toggleSortOrder()
        #expect(store.filteredAsks.map(\.id) == [oldest.id, tied.id, newest.id])
        #expect(store.listCurrentID == tied.id)
    }

    @Test func reversingAnImplicitSelectionKeepsTheOriginalQuestionOpen() {
        let store = store()
        for text in ["A?", "B?", "C?"] {
            store.handle(event("PermissionRequest", text: text), connection: RecordingConnection())
        }
        let first = store.asks[0].id
        store.expandPanel()
        store.setListOpen(true)
        #expect(store.listCurrentID == first && store.panelCurrentID == first)
        store.toggleSortOrder()
        #expect(store.listCurrentID == first && store.panelCurrentID == first)
        #expect(store.filteredAsks.first?.id == store.asks[2].id)
    }

    @Test func numberedJumpsUseVisibleOrderInsteadOfRotatedActionCursor() {
        let store = store()
        for text in ["A?", "B?", "C?"] {
            store.handle(event("PermissionRequest", text: text), connection: RecordingConnection())
        }
        store.setListOpen(true)
        store.makeCurrent(store.asks[2], inList: true)
        #expect(store.keyedAsks.first?.id == store.asks[2].id)
        #expect(store.questionNumber(for: store.asks[2].id, inList: true) == 3)
        store.perform(.jumpToQuestion(1))
        #expect(store.listCurrentID == store.asks[0].id)
        store.perform(.jumpToQuestion(3))
        #expect(store.listCurrentID == store.asks[2].id)
        #expect(store.questionNumber(for: store.asks[0].id, inList: false) == nil)
        store.revealHeld = true
        #expect(store.questionJumpKeyLabel(1) == "⌘1")
    }

    @Test func numberedJumpsFollowFilteringAndReversedVisibleRows() {
        let store = store()
        for text in ["Unrelated?", "Match one?", "Match two?"] {
            store.handle(event("PermissionRequest", text: text), connection: RecordingConnection())
        }
        store.setListOpen(true)
        store.searchText = "Match"
        store.perform(.jumpToQuestion(1))
        #expect(store.listCurrentID == store.asks[1].id)
        #expect(store.questionNumber(for: store.asks[2].id, inList: true) == 2)
        #expect(!store.canJumpToQuestion(3))
        store.toggleSortOrder()
        store.perform(.jumpToQuestion(1))
        #expect(store.listCurrentID == store.asks[2].id)
        store.perform(.jumpToQuestion(2))
        #expect(store.listCurrentID == store.asks[1].id)
    }

    @Test func searchFocusDisablesNavigationRegistrationsAndSortActions() throws {
        let store = store()
        for text in ["A?", "B?"] {
            store.handle(event("PermissionRequest", text: text), connection: RecordingConnection())
        }
        store.setListOpen(true)
        let selected = store.listCurrentID
        let jump = try #require(HotKeys.bindings.first { $0.action == .jumpToQuestion(2) })
        let sort = try #require(HotKeys.bindings.first { $0.action == .sortOrder })
        #expect(jump.isActive(in: store) && sort.isActive(in: store))
        store.searchHasKeyboard = true
        #expect(!jump.isActive(in: store) && !sort.isActive(in: store))
        store.perform(.jumpToQuestion(2))
        store.perform(.sortOrder)
        #expect(store.listCurrentID == selected)
        #expect(!store.newestFirst)
        #expect(HotKeys.bindings.filter { $0.action == .settings }.allSatisfy { $0.isActive(in: store) })
        store.searchHasKeyboard = false
        #expect(jump.isActive(in: store) && sort.isActive(in: store))
    }

    @Test func jumpsRegisterOnlyForAvailableRowsInExpandedSurfaces() throws {
        let store = store()
        for number in 1 ... 10 {
            store.handle(event("PermissionRequest", text: "Question \(number)?"), connection: RecordingConnection())
        }
        let jump = try #require(HotKeys.bindings.first { $0.action == .jumpToQuestion(9) })
        #expect(!jump.isActive(in: store))
        store.perform(.jumpToQuestion(9))
        #expect(!store.panelExpanded)
        store.expandPanel()
        #expect(jump.isActive(in: store))
        store.perform(.jumpToQuestion(9))
        #expect(store.panelCurrentID == store.asks[8].id)
        #expect(store.questionNumber(for: store.asks[9].id, inList: false) == nil)
        #expect(!store.canJumpToQuestion(0) && !store.canJumpToQuestion(10))
        store.perform(.expand)
        #expect(!jump.isActive(in: store))
        store.setListOpen(true)
        #expect(jump.isActive(in: store))
        #expect(store.questionNumber(for: store.asks[8].id, inList: true) == 9)
    }

    @Test func numberAndSortHintsRespectUnavailableAndSharedCombinations() {
        let store = store()
        for text in ["A?", "B?"] {
            store.handle(event("PermissionRequest", text: text), connection: RecordingConnection())
        }
        store.setListOpen(true)
        #expect(store.sortOrderKeyLabel == "⌃⇧R")
        store.setShortcutClashes(taken: ["⌘2", "⌃⇧R"], shared: ["⌘1"])
        #expect(store.questionJumpKeyLabel(1) == "⌘1")
        #expect(store.questionJumpKeyLabel(2) == nil)
        #expect(store.sortOrderKeyLabel == nil)
        #expect(HotKeys.bindings.first { $0.action == .jumpToQuestion(1) }?.display(in: store).status == .shared)
        #expect(HotKeys.bindings.first { $0.action == .sortOrder }?.display(in: store).status == .unavailable)
    }

    @Test func listActionFromCollapsedStackIncludesDismissedQuestions() {
        let store = store()
        for text in ["A?", "B?", "C?"] {
            store.handle(event("PermissionRequest", text: text), connection: RecordingConnection())
        }
        store.hideFromPanel(store.asks[0])
        store.toggleList = { [weak store] in
            guard let store else { return }
            store.setListOpen(!store.isListOpen)
        }
        #expect(store.isBubble)
        store.perform(.list)
        #expect(store.isListOpen)
        #expect(store.filteredAsks.map(\.id) == store.asks.map(\.id))
        #expect(!store.newestFirst)
        #expect(!store.panelExpanded)
    }

    @Test func newControlNamesDoNotChangeNumericAnswerCommands() {
        #expect(HotKeyAction(name: "1") == .choose(1))
        #expect(HotKeyAction(name: "5") == .choose(5))
        #expect(HotKeyAction(name: "jump1") == .jumpToQuestion(1))
        #expect(HotKeyAction(name: "jump9") == .jumpToQuestion(9))
        #expect(HotKeyAction(name: "jump0") == nil && HotKeyAction(name: "jump10") == nil)
        #expect(HotKeyAction(name: "sortOrder") == .sortOrder)
    }
}
