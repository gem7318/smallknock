import Foundation

struct QuestionOption: Sendable, Hashable {
    let label: String
    let description: String?
    let preview: String?
}

struct QuestionItem: Sendable, Hashable {
    let text: String
    let header: String?
    let options: [QuestionOption]
    let multiSelect: Bool
}

struct NextStep: Sendable {
    let ask: String
    let recap: String?
    let blocked: Bool
    let options: [String]
}

enum AskKind: Sendable {
    /// `AskUserQuestion`: the session is paused and the answer goes straight back to the tool.
    case tool
    /// The desktop next-step box: the session is idle and the answer wakes it.
    case nextStep
    /// A turn that ended on a question in plain text: the session is idle and the answer wakes it.
    case prose
}

struct SessionInfo: Sendable {
    var title: String
    var openURL: URL?
    var terminalBundleID: String?
    var workspacePath: String?
    var repositoryName: String?
    var branch: String?

    /// Expanded cards prefer repository identity, otherwise the useful working-directory path.
    var locationLabel: String? {
        if let name = nonempty(repositoryName) {
            return name
        }
        return nonempty(workspacePath).map { ($0 as NSString).abbreviatingWithTildeInPath }
    }

    /// Bubbles keep the same identity in less room; the full path remains available for help/copy.
    var compactLocationLabel: String? {
        if let name = nonempty(repositoryName) {
            return name
        }
        guard let path = nonempty(workspacePath) else { return nil }
        return nonempty(URL(fileURLWithPath: path).lastPathComponent) ?? path
    }

    var branchLabel: String? {
        guard let branch = nonempty(branch), branch != "HEAD" else { return nil }
        return branch
    }
}

enum AnswerReceiptState: Sendable {
    case sent, failed, resolvedElsewhere
}

struct AnswerReceipt: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let detail: String
    let destination: String
    let state: AnswerReceiptState
    let createdAt: Date
}

struct Ask: Identifiable {
    let id: Int
    let sessionID: String
    let agentID: String?
    let kind: AskKind
    var items: [QuestionItem]
    var key: String
    var toolUseID: String?
    /// Nil until a hook is holding the question. Without one it can only be answered in the session.
    var connection: (any AskConnection)?
    var hookEventID: String?
    var emittedAt: Date?
    var deliveryError: String?
    let receivedAt: Date
    var session: SessionInfo
    var context: String?
    var blocked = false
    var hiddenFromPanel = false
    /// Kept here rather than in the card so a shortcut works whatever the view is doing, and the pop-up
    /// and the list show the same choices.
    var selections: [String: Set<String>] = [:]
    var typed: [String: String] = [:]
    /// Questions skipped with the Skip button, which answer the way the chat's own Skip does.
    var skipped: Set<String> = []

    /// The sample pop-up from Settings. It behaves like a question but reaches no session.
    var isPreview = false

    var isAnswerable: Bool {
        connection != nil || isPreview
    }

    var answerDestinationLabel: String {
        kind == .tool ? "Tool answer" : "Session wake"
    }

    var deliveryExplanation: String {
        kind == .tool
            ? "Sends to the waiting question in this session. Delivery is not confirmed until the session moves on."
            : "Wakes this idle session with a hook event. Anything needing your approval must be confirmed with AskUserQuestion."
    }

    var destinationDescription: String {
        let identity = String(sessionID.prefix(8)) + (agentID.map { " / " + String($0.prefix(8)) } ?? "")
        return "\(session.title) · \(identity)"
    }

    /// Whether Open Session has somewhere to go.
    var canOpen: Bool {
        session.openURL != nil || session.terminalBundleID != nil
    }

    /// Which question a series is on. Questions are answered one at a time, like a chat dialog.
    var step = 0

    var currentItem: QuestionItem? {
        items.indices.contains(step) ? items[step] : items.first
    }

    var isSeries: Bool {
        items.count > 1
    }

    /// Digits restart on each question of a series, so every option always has a key.
    var numberedOptions: [(item: QuestionItem, option: QuestionOption)] {
        guard let item = currentItem else { return [] }
        return item.options.map { (item, $0) }
    }

    /// What Claude's own Skip button answers with, so a session sees the same thing from either surface.
    static let skippedAnswer = "[No preference]"

    func answerText(for item: QuestionItem) -> String {
        if skipped.contains(item.text) {
            return Ask.skippedAnswer
        }
        let reply = (typed[item.text] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !item.multiSelect, !reply.isEmpty {
            return reply
        }
        let chosen = item.options.map(\.label).filter { selections[item.text]?.contains($0) == true }
        return (chosen + (reply.isEmpty ? [] : [reply])).joined(separator: ", ")
    }

    var isComplete: Bool {
        items.allSatisfy { !answerText(for: $0).isEmpty }
    }

    func isAnswered(_ item: QuestionItem) -> Bool {
        !answerText(for: item).isEmpty
    }

    /// A single-choice click moves on by itself, so the button only earns its place when it is needed:
    /// several choices, typing, or a question revisited that already has an answer.
    var needsSendButton: Bool {
        guard let item = currentItem else { return false }
        if !isSeries, !item.multiSelect, !item.options.isEmpty {
            return !(typed[item.text] ?? "").isEmpty
        }
        return item.multiSelect || item.options.isEmpty || isAnswered(item)
    }

    /// What finishing the current question does: anything still unanswered means it moves on.
    var advanceTitle: String {
        isComplete ? "Send" : "Next"
    }
}

/// A request for a card to put the cursor in its reply field.
struct ReplyRequest: Equatable {
    let id: Int
    let askID: Int
    let inList: Bool
}

/// One decoded hook event, parsed off the main thread.
struct HookEvent: Sendable {
    /// A hook process keeps these values when reconnecting; they are not tool-use identifiers.
    let eventID: String?
    let emittedAt: Date?
    let name: String
    let sessionID: String
    let agentID: String?
    let toolName: String?
    let toolUseID: String?
    let cwd: String?
    let transcriptPath: String?
    let lastMessage: String?
    let questions: [QuestionItem]
    let questionsKey: String
    let nextStep: NextStep?
    let environment: [String: String]

    /// The session's folder name: the title until the transcript or desktop app supplies a better one.
    var folderTitle: String {
        cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude Code"
    }

    init?(json: [String: Any]) {
        guard let payload = json["payload"] as? [String: Any],
              let name = payload["hook_event_name"] as? String,
              let sessionID = payload["session_id"] as? String
        else { return nil }
        self.name = name
        eventID = json["event_id"] as? String
        emittedAt = (json["emitted_at"] as? Double).map(Date.init(timeIntervalSince1970:))
        self.sessionID = sessionID
        agentID = payload["agent_id"] as? String
        toolName = payload["tool_name"] as? String
        toolUseID = payload["tool_use_id"] as? String
        cwd = payload["cwd"] as? String
        transcriptPath = payload["transcript_path"] as? String
        lastMessage = payload["last_assistant_message"] as? String
        environment = json["env"] as? [String: String] ?? [:]

        let input = payload["tool_input"] as? [String: Any] ?? [:]
        let rawQuestions = input["questions"] as? [[String: Any]] ?? []
        questions = rawQuestions.map(HookEvent.parseQuestion)
        questionsKey = questions.map(\.text).joined(separator: "\u{1F}")
        nextStep = toolName == "mcp__ccd_turn__wrap_up" ? HookEvent.parseNextStep(input) : nil
    }

    private static func parseQuestion(_ raw: [String: Any]) -> QuestionItem {
        let options = (raw["options"] as? [[String: Any]] ?? []).map {
            QuestionOption(
                label: $0["label"] as? String ?? "",
                description: $0["description"] as? String,
                preview: $0["preview"] as? String
            )
        }
        return QuestionItem(
            text: raw["question"] as? String ?? "",
            header: raw["header"] as? String,
            options: options,
            multiSelect: raw["multiSelect"] as? Bool ?? false
        )
    }

    private static func parseNextStep(_ input: [String: Any]) -> NextStep? {
        guard let ask = input["ask"] as? String, !ask.isEmpty else { return nil }
        var actions = input["actions"] as? [[String: Any]]
        if actions == nil, let text = input["actions"] as? String {
            actions = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [[String: Any]]
        }
        let labels = (actions ?? []).compactMap { action -> String? in
            if let label = action["label"] as? String, !label.isEmpty, action["action"] == nil {
                return label
            }
            // An app action carries no usable label; say the same thing in words.
            return (action["action"] as? String)?.replacingOccurrences(of: "_", with: " ").capitalized
        }
        return NextStep(
            ask: ask,
            recap: input["recap"] as? String,
            blocked: input["blocked"] as? Bool ?? false,
            options: labels
        )
    }
}

/// Shared normalization for session identity read from local metadata.
func nonempty(_ value: String?) -> String? {
    guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
    return value
}
