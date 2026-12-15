import SwiftUI

/// The measurements and type every surface draws from, so the pop-up, the list and Settings read as one object.
enum Look {
    static let width: CGFloat = 400
    /// Three steps of rounding: the panel, the surfaces set into it, and the controls on those.
    static let panelRadius: CGFloat = 18
    static let cardRadius: CGFloat = 12
    static let rowRadius: CGFloat = 10
    static let inset: CGFloat = 14

    /// Sized for a tool that is read all day, not a notice: the question leads, and nothing else is large.
    static let session = Font.system(size: 12.5, weight: .semibold)
    static let meta = Font.system(size: 11)
    static let eyebrow = Font.system(size: 10, weight: .semibold)
    static let question = Font.system(size: 13, weight: .semibold)
    static let questionCode = Font.system(size: 12, weight: .medium, design: .monospaced)
    static let option = Font.system(size: 12.5, weight: .medium)
    static let detail = Font.system(size: 11)
    static let detailCode = Font.system(size: 10.5, design: .monospaced)
    static let preview = Font.system(size: 11, design: .monospaced)
    static let key = Font.system(size: 11, weight: .medium)
}

/// The surfaces for one appearance. In the dark the panel is slate navy glass and everything set into it
/// lifts a clear step in white; in the light the same steps are drawn in black over the material.
struct Palette {
    let raised: Color
    let row: Color
    let rowHovered: Color
    let rowPressed: Color
    let quiet: Color
    let hairline: Color
    let keyFill: Color
    let keyStroke: Color
    let selectedFill: Color
    let selectedStroke: Color
    let segment: Color
    let segmentActive: Color

    init(_ scheme: ColorScheme) {
        if scheme == .dark {
            // Glass lets the desktop through, so every step up has to be a clear one.
            raised = .white.opacity(0.15)
            row = .white.opacity(0.13)
            rowHovered = .white.opacity(0.19)
            rowPressed = .white.opacity(0.25)
            quiet = .white.opacity(0.08)
            hairline = .white.opacity(0.17)
            keyFill = .white.opacity(0.1)
            keyStroke = .white.opacity(0.4)
            selectedFill = Color(red: 0.36, green: 0.58, blue: 0.9).opacity(0.28)
            selectedStroke = Color(red: 0.42, green: 0.64, blue: 0.95).opacity(0.95)
            segment = .white.opacity(0.26)
            segmentActive = .white.opacity(0.92)
        } else {
            raised = .black.opacity(0.06)
            row = .black.opacity(0.055)
            rowHovered = .black.opacity(0.09)
            rowPressed = .black.opacity(0.13)
            quiet = .black.opacity(0.035)
            hairline = .black.opacity(0.11)
            keyFill = .black.opacity(0.04)
            keyStroke = .black.opacity(0.24)
            selectedFill = Color.accentColor.opacity(0.14)
            selectedStroke = Color.accentColor.opacity(0.6)
            segment = .black.opacity(0.14)
            segmentActive = .black.opacity(0.8)
        }
    }
}

/// A key drawn as a keycap, for the digits on options and the shortcut references.
struct KeyCap: View {
    let key: String
    var size: CGFloat = 19
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let palette = Palette(colorScheme)
        Text(key)
            .font(Look.key)
            .monospacedDigit()
            .foregroundStyle(.primary.opacity(0.85))
            .frame(minWidth: size, minHeight: size)
            .padding(.horizontal, key.count > 1 ? 5 : 0)
            .background(palette.keyFill, in: shape)
            .overlay(shape.strokeBorder(palette.keyStroke))
            .accessibilityHidden(true)
    }
}

/// One outstanding question, the same card in the menu bar list and the floating panel.
struct AskCard: View {
    let ask: Ask
    let store: AskStore
    var showsHide = false
    /// The card in the pop-up the keyboard shortcuts act on, which always shows them.
    var isCurrent = false
    /// A card in the menu bar list, which shows its shortcuts only on request.
    var inList = false

    @FocusState private var focusedField: String?
    private let replyIsHoveredState = State<Bool>(initialValue: false)
    private var replyIsHovered: Bool {
        get { replyIsHoveredState.wrappedValue }
        nonmutating set { replyIsHoveredState.wrappedValue = newValue }
    }

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var palette: Palette {
        Palette(colorScheme)
    }

    private var isAnswerable: Bool {
        ask.isAnswerable
    }

    private var isKeyTarget: Bool {
        store.keyedAsks.first?.id == ask.id
    }

    private var showsKeys: Bool {
        (isCurrent && isKeyTarget) || (inList && isKeyTarget && store.revealHeld)
    }

    /// Keycaps keep their space even while hidden, so the card does not move when ⌘ goes down or a reply starts.
    private var reservesKeys: Bool {
        isCurrent || (inList && isKeyTarget)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                SessionBlock(ask: ask, store: store, showsHide: showsHide, inList: inList)
                if ask.isSeries {
                    seriesBar
                        .padding(.top, 14)
                }
                if let item = ask.currentItem {
                    questionView(item)
                        .id(ask.step)
                        .transition(.opacity)
                        .padding(.top, ask.isSeries ? 10 : 14)
                }
            }
            .padding(.horizontal, Look.inset)
            .padding(.top, 12)
            .padding(.bottom, 16)
            commandBar
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: ask.needsSendButton)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: ask.step)
        .onChange(of: store.replyRequest) { _, request in
            if request?.askID == ask.id, request?.inList == inList {
                focusedField = ask.currentItem?.text
            }
        }
        .onChange(of: ask.step) {
            // Typing carries over from one question of a series to the next.
            if focusedField != nil {
                focusedField = ask.currentItem?.text
            }
        }
    }

    // MARK: Questions

    /// Where a series stands: "2 of 4", the question's short label, a way back, and a segment per question.
    private var seriesBar: some View {
        HStack(spacing: 7) {
            if ask.step > 0 {
                Button {
                    store.goToStep(ask.step - 1, on: ask.id)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(GlyphButtonStyle())
                .help("Previous question (\(store.questionKeyLabel("B") ?? "no shortcut"))")
                .accessibilityLabel("Previous question")
            }
            Text("Question \(ask.step + 1) of \(ask.items.count)")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
            if let label = ask.currentItem?.header, !label.isEmpty {
                Text("·")
                    .font(Look.meta)
                    .foregroundStyle(.tertiary)
                Text(label.uppercased())
                    .font(Look.eyebrow)
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                ForEach(ask.items.indices, id: \.self) { index in
                    Button {
                        store.goToStep(index, on: ask.id)
                    } label: {
                        Capsule()
                            .fill(segmentStyle(index))
                            .frame(width: 18, height: 4)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Question \(index + 1) of \(ask.items.count)")
                    .accessibilityValue(ask.isAnswered(ask.items[index]) ? "Answered" : "Not answered")
                    .accessibilityAddTraits(index == ask.step ? .isSelected : [])
                }
            }
        }
    }

    private func segmentStyle(_ index: Int) -> AnyShapeStyle {
        if index == ask.step {
            return AnyShapeStyle(palette.segmentActive)
        }
        return ask.isAnswered(ask.items[index])
            ? AnyShapeStyle(Color.accentColor.opacity(0.75))
            : AnyShapeStyle(palette.segment)
    }

    private func questionView(_ item: QuestionItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(TextStyle.codeSpans(item.text, code: Look.questionCode))
                .font(Look.question)
                .foregroundStyle(.primary.opacity(0.95))
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .contextMenu {
                    Button("Copy Question") { NativeClipboard.copy(item.text) }
                }
                .padding(.bottom, 6)
            ForEach(item.options, id: \.self) { option in
                optionRow(option, in: item, keyLabel: reservesKeys ? keyLabel(of: option, in: item) : nil)
            }
            if isAnswerable {
                replyField(item)
            }
        }
    }

    private func optionRow(_ option: QuestionOption, in item: QuestionItem, keyLabel: String?) -> some View {
        let isSelected = ask.selections[item.text]?.contains(option.label) == true
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                store.choose(option, in: item, on: ask.id)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    if item.multiSelect {
                        Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                            .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(option.label)
                            .font(Look.option)
                        if let description = option.description, !description.isEmpty {
                            Text(TextStyle.codeSpans(description, code: Look.detailCode))
                                .font(Look.detail)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    if let keyLabel {
                        KeyCap(key: keyLabel)
                            .opacity(showsKeys ? 1 : 0)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(OptionButtonStyle(isSelected: isSelected))
            .disabled(!isAnswerable)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(item.multiSelect ? "Toggles this option" : ask.isSeries ? "Selects this answer and advances the question" : "Sends this answer")
            .contextMenu {
                Button("Copy Option") { NativeClipboard.copy(option.label) }
                if let description = option.description, !description.isEmpty {
                    Button("Copy Description") { NativeClipboard.copy(description) }
                }
            }
            if let preview = option.preview, !preview.isEmpty {
                OptionPreview(text: preview)
                    .padding(.horizontal, 8)
            }
        }
    }

    /// A card that is only a question gets its Send inside the field, where a reply is typed.
    private func sendsInline(_ item: QuestionItem) -> Bool {
        !ask.isSeries && item.options.isEmpty
    }

    private func replyField(_ item: QuestionItem) -> some View {
        let isFocused = focusedField == item.text
        let shape = RoundedRectangle(cornerRadius: Look.rowRadius, style: .continuous)
        return HStack(spacing: 8) {
            Image(systemName: "pencil")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(
                "", text: binding(for: item),
                prompt: Text(item.options.isEmpty ? "Type a reply" : "Or type a reply").foregroundStyle(.tertiary),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .lineLimit(1 ... 4)
            .focused($focusedField, equals: item.text)
            .accessibilityLabel(item.options.isEmpty ? "Reply" : "Custom reply")
            // The field editor reads Shift-Return as Return, which would send a half-typed reply.
            .onKeyPress(.return, phases: .down) { press in
                guard press.modifiers.contains(.shift) else { return .ignored }
                NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                return .handled
            }
            .onSubmit { submitIfReady() }
            .onExitCommand {
                focusedField = nil
                store.returnKeyboard(inList: inList)
            }
            if reservesKeys, let label = store.questionKeyLabel("T") {
                KeyCap(key: label)
                    .opacity(showsKeys && !isFocused ? 1 : 0)
            }
            if sendsInline(item) {
                Button { submitIfReady() } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(canFinishQuestion ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(inList && store.searchHasKeyboard ? nil : .defaultAction)
                .disabled(!canFinishQuestion)
                .help("Send (\(store.questionKeyLabel("N") ?? "no shortcut"))")
                .accessibilityLabel("Send")
            }
        }
        // Holds its height when the key hint hides for typing, so the card does not jump.
        .frame(minHeight: 19)
        .padding(.leading, 12)
        .padding(.trailing, sendsInline(item) ? 7 : 12)
        .padding(.vertical, 10)
        .modifier(RowLook(palette: palette, isSelected: isFocused, isPressed: false, isHovered: replyIsHovered, isQuiet: true))
        .contentShape(shape)
        .onHover { replyIsHovered = $0 }
        .onTapGesture {
            store.takeKeyboard(inList: inList)
            focusedField = item.text
        }
    }

    // MARK: Actions

    /// The strip along the bottom: the key legend on the left, a divider, and Skip with Send when the card
    /// needs it. A card without a hook shows the way back to its session instead.
    private var commandBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isAnswerable, !ask.isPreview {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ask.answerDestinationLabel)
                        .font(Look.meta.weight(.medium))
                    Text(ask.deliveryExplanation)
                        .font(Look.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if let error = ask.deliveryError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(Look.detail)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isAnswerable {
                // In the list the hints take the note's place when ⌘ goes down, so they start where it does.
                FooterLayout {
                    if showsKeys {
                        keyHints
                    } else if inList, isKeyTarget {
                        HStack(spacing: 5) {
                            KeyCap(key: "⌃")
                            Text("to show shortcuts")
                                .font(Look.meta)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityHidden(true)
                    }
                    HStack(spacing: 10) {
                        if showsKeys || (inList && isKeyTarget) {
                            Rectangle()
                                .fill(palette.keyStroke)
                                .frame(width: 1, height: 18)
                        }
                        Button("Skip") { store.skip(ask.id) }
                            .buttonStyle(.bordered)
                            .modifier(HoverLift())
                            .help("Answer with no preference")
                        if needsFooterSend {
                            Button(ask.advanceTitle) { submitIfReady() }
                                .buttonStyle(.borderedProminent)
                                .keyboardShortcut(inList && store.searchHasKeyboard ? nil : .defaultAction)
                                .disabled(!canFinishQuestion)
                                .modifier(HoverLift())
                        }
                    }
                    .fixedSize()
                }
            } else {
                HStack(spacing: 8) {
                    Label("Answer this one in its session", systemImage: "arrow.up.forward.app")
                        .font(Look.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if ask.canOpen {
                        Button("Open Session") { store.open(ask) }
                            .buttonStyle(.borderedProminent)
                            .modifier(HoverLift())
                    }
                }
                // Its explanation fills the row, so the keys go underneath.
                if showsKeys {
                    keyHints
                }
            }
        }
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Inset to the same margins as the option rows, rather than running to the panel's edges.
        .background(palette.quiet, in: RoundedRectangle(cornerRadius: Look.rowRadius, style: .continuous))
        .padding(.horizontal, Look.inset)
        .padding(.bottom, 12)
    }

    private var needsFooterSend: Bool {
        isAnswerable && ask.needsSendButton && !ask.items.contains(where: sendsInline)
    }

    private var keyHints: some View {
        var hints: [(key: String, label: String, action: HotKeyAction)] = []
        if let title = nextKeyTitle {
            hints.append(("N", title, .next))
        }
        if ask.step > 0 || store.hasPreviousCard {
            hints.append(("B", "Back", .back))
        }
        if isAnswerable {
            hints.append(("S", "Skip", .skip))
        }
        // The list has nothing to dismiss a card from.
        if !inList {
            hints.append(("X", "Dismiss", .dismiss))
        }
        if ask.canOpen {
            hints.append(("O", "Open", .open))
        }
        if !inList {
            hints.append(("↩", "Collapse", .expand))
        }
        return hintRow(hints).accessibilityHidden(inList)
    }

    /// What the next key does right now, which depends on whether this question has an answer yet.
    private var nextKeyTitle: String? {
        if isAnswerable, canFinishQuestion {
            return ask.advanceTitle
        }
        return store.hasNextCard ? "Next card" : nil
    }

    /// Each hint does what its key does when clicked. In the list they only show while ⌃ is down, and a click
    /// with ⌃ is a right click on a Mac, so there they stay a legend.
    private func hintRow(_ hints: [(key: String, label: String, action: HotKeyAction)]) -> some View {
        ShortcutHintLayout {
            ForEach(hints, id: \.key) { key, label, action in
                if let combination = store.questionKeyLabel(key) {
                    if inList {
                        hint(combination, label).foregroundStyle(.secondary)
                    } else {
                        Button { store.perform(action) } label: { hint(combination, label) }
                            .buttonStyle(HintButtonStyle())
                    }
                }
            }
        }
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            KeyCap(key: key)
            Text(label).font(Look.meta)
        }
    }

    // MARK: Answering

    private func keyLabel(of option: QuestionOption, in item: QuestionItem) -> String? {
        guard let index = ask.numberedOptions.firstIndex(where: { $0.item == item && $0.option == option }),
              index < HotKeyAction.choiceKeyCodes.count
        else { return nil }
        return store.questionKeyLabel("\(index + 1)")
    }

    private func binding(for item: QuestionItem) -> Binding<String> {
        Binding(
            get: { ask.typed[item.text] ?? "" },
            set: { store.setTyped($0, for: item, on: ask.id) }
        )
    }

    private var canFinishQuestion: Bool {
        ask.currentItem.map(ask.isAnswered) ?? false
    }

    /// Return or the button: on to the next question, or send if that was the last one waiting.
    private func submitIfReady() {
        guard isAnswerable, canFinishQuestion else { return }
        let wasFocused = focusedField != nil
        store.advance(ask.id)
        // A failed write leaves the answer on screen for retry, with the editor still available.
        if wasFocused, !store.asks.contains(where: { $0.id == ask.id }) {
            store.returnKeyboard(inList: inList)
        }
    }
}

/// Session identity is deliberately separate from question content: name, repository or folder, and branch.
private struct SessionBlock: View {
    let ask: Ask
    let store: AskStore
    var showsHide = false
    var isFolded = false
    var inList = false
    /// A folded question is drawn as an outline only, so the open one stands out; it fills in on hover.
    var isFilled = true
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous)
        let palette = Palette(colorScheme)
        VStack(alignment: .leading, spacing: 4) {
            titleRow
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SessionLocation(session: ask.session)
                Spacer(minLength: 0)
                if let number = store.questionNumber(for: ask.id, inList: inList),
                   let key = store.questionJumpKeyLabel(number)
                {
                    KeyCap(key: key)
                        .opacity(store.revealHeld ? 1 : 0)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(isFilled ? palette.raised : .clear, in: shape)
        .overlay(shape.strokeBorder(palette.hairline))
        .modifier(SessionCopyMenu(session: ask.session))
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(ask.session.title)
                .font(Look.session)
                .help(ask.session.title)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: 8)
            AgeLabel(since: ask.receivedAt)
                .layoutPriority(2)
            if !isFolded, ask.canOpen {
                Button { store.open(ask) } label: {
                    Image(systemName: "arrow.up.forward")
                }
                .buttonStyle(GlyphButtonStyle())
                .help(ShortcutHelp.text("Open Session", action: .open, store: store))
                .accessibilityLabel("Open Session")
                .layoutPriority(2)
            }
            if !isFolded, showsHide {
                Button { store.perform(.expand) } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(GlyphButtonStyle())
                .help(ShortcutHelp.text("Collapse notification", action: .expand, store: store))
                .accessibilityLabel("Collapse notification")
                .layoutPriority(2)
                Button { store.hideFromPanel(ask) } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(GlyphButtonStyle())
                .help("Keep in the menu bar list only")
                .accessibilityLabel("Hide from pop-up")
                .layoutPriority(2)
            }
        }
    }
}

/// Uses structural metadata only. Full paths remain available through help and the context menu.
private struct SessionLocation: View {
    let session: SessionInfo
    var compact = false

    var body: some View {
        let location = compact ? session.compactLocationLabel : session.locationLabel
        let label = [location, session.branchLabel].compactMap(\.self).joined(separator: " · ")
        if !label.isEmpty {
            Text(label)
                .font(Look.meta)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
                .help([session.workspacePath ?? location, session.branchLabel].compactMap(\.self).joined(separator: " · "))
        }
    }
}

private struct SessionCopyMenu: ViewModifier {
    let session: SessionInfo

    func body(content: Content) -> some View {
        content.contextMenu {
            Button("Copy Session Name") { NativeClipboard.copy(session.title) }
            if let path = session.workspacePath {
                Button("Copy Working Directory") { NativeClipboard.copy(path) }
            }
            if let branch = session.branchLabel {
                Button("Copy Branch") { NativeClipboard.copy(branch) }
            }
            if let url = session.openURL {
                Button("Copy Session Link") { NativeClipboard.copy(url.absoluteString) }
            }
        }
    }
}

/// A question waiting its turn. Its row shows only session identity until opened.
private struct FoldedAskRow: View {
    let ask: Ask
    let store: AskStore
    var inList = false
    let open: () -> Void
    private let isHoveredState = State<Bool>(initialValue: false)
    private var isHovered: Bool {
        get { isHoveredState.wrappedValue }
        nonmutating set { isHoveredState.wrappedValue = newValue }
    }

    var body: some View {
        Button(action: open) {
            SessionBlock(ask: ask, store: store, isFolded: true, inList: inList, isFilled: isHovered)
                .opacity(isHovered ? 1 : 0.72)
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .contentShape(RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .padding(.horizontal, Look.inset)
        .padding(.vertical, 4)
        .accessibilityLabel([ask.session.title, ask.session.locationLabel, ask.session.branchLabel].compactMap(\.self).joined(separator: ", "))
        .accessibilityHint("Opens this question")
    }
}

/// The Silence button and its lengths of time, the same in the pop-up and the menu bar list.
private struct SilenceMenu: View {
    let store: AskStore

    var body: some View {
        Menu {
            Button("15 minutes") { store.silence(for: 15 * 60) }
            Button("30 minutes") { store.silence(for: 30 * 60) }
            Button("1 hour") { store.silence(for: 60 * 60) }
            Button("8 hours") { store.silence(for: 8 * 60 * 60) }
            Divider()
            Button("Until I turn it back on") { store.silence(for: nil) }
        } label: {
            Label("Silence", systemImage: "bell")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .fixedSize()
        .help(ShortcutHelp.text("Hold back all pop-ups", action: .silence, store: store))
        .modifier(HoverLift())
    }
}

/// A compact notification identifies the session; opening it reveals the question.
private struct BubbleContent: View {
    let ask: Ask
    let store: AskStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Button { store.expandPanel() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ask.session.title)
                            .font(Look.session)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        SessionLocation(session: ask.session, compact: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Expands the question")
                AgeLabel(since: ask.receivedAt)
                if ask.canOpen {
                    Button { store.open(ask) } label: { Image(systemName: "arrow.up.forward") }
                        .buttonStyle(GlyphButtonStyle())
                        .help(ShortcutHelp.text("Open Session", action: .open, store: store))
                        .accessibilityLabel("Open Session")
                }
                Button { store.hideFromPanel(ask) } label: { Image(systemName: "xmark") }
                    .buttonStyle(GlyphButtonStyle())
                    .help(ShortcutHelp.text("Dismiss", action: .dismiss, store: store))
                    .accessibilityLabel("Dismiss")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    previewActions
                    Spacer(minLength: 8)
                    SilenceMenu(store: store)
                }
                VStack(alignment: .leading, spacing: 8) {
                    previewActions
                    HStack {
                        Spacer(minLength: 0)
                        SilenceMenu(store: store)
                    }
                }
            }
        }
        .padding(.horizontal, Look.inset)
        .padding(.vertical, 12)
        .frame(width: store.panelWidth, alignment: .leading)
        .modifier(SessionCopyMenu(session: ask.session))
    }

    private var previewActions: some View {
        HStack(spacing: 10) {
            Button { store.expandPanel() } label: {
                HStack(spacing: 4) {
                    if let key = store.questionKeyLabel("↩") {
                        KeyCap(key: key)
                    }
                    Text("Open").font(Look.meta)
                }
            }
            Button { store.hideFromPanel(ask) } label: {
                HStack(spacing: 4) {
                    if let key = store.questionKeyLabel("X") {
                        KeyCap(key: key)
                    }
                    Text("Close").font(Look.meta)
                }
            }
            .help("Close the notification; keep the question in the list")
            if store.openAsks.count > 1 {
                Button { store.perform(.list) } label: {
                    HStack(spacing: 4) {
                        if let key = ShortcutHelp.label(for: .list, store: store) {
                            KeyCap(key: key)
                        }
                        Text("List \(store.openAsks.count) questions").font(Look.meta)
                    }
                }
                .help(ShortcutHelp.text("Open the question list", action: .list, store: store))
                .accessibilityLabel("Open list of \(store.openAsks.count) questions")
            }
        }
        .buttonStyle(HintButtonStyle())
        .fixedSize()
    }
}

/// An option row: a lifted card that answers to hover, press and selection.
private struct OptionButtonStyle: ButtonStyle {
    let isSelected: Bool
    private let isHoveredState = State<Bool>(initialValue: false)
    private var isHovered: Bool {
        get { isHoveredState.wrappedValue }
        nonmutating set { isHoveredState.wrappedValue = newValue }
    }

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(RowLook(
                palette: Palette(colorScheme), isSelected: isSelected, isPressed: configuration.isPressed,
                isHovered: isHovered && isEnabled, isQuiet: false
            ))
            .opacity(isEnabled ? 1 : 0.55)
            .onHover { isHovered = $0 }
    }
}

/// How an option and the reply field are drawn, so the two read as rows of one list. A selected row turns
/// blue with a soft glow; the reply field sits a step quieter until it is in use.
struct RowLook: ViewModifier {
    let palette: Palette
    let isSelected: Bool
    let isPressed: Bool
    let isHovered: Bool
    let isQuiet: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Look.rowRadius, style: .continuous)
        content
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(stroke, lineWidth: isSelected ? 1.5 : 1))
            .shadow(color: isSelected ? palette.selectedStroke.opacity(0.35) : .clear, radius: 8)
    }

    private var fill: Color {
        if isSelected {
            return palette.selectedFill
        }
        if isPressed {
            return palette.rowPressed
        }
        if isHovered {
            return palette.rowHovered
        }
        return isQuiet ? palette.quiet : palette.row
    }

    private var stroke: AnyShapeStyle {
        if isSelected {
            return AnyShapeStyle(contrast == .increased ? Color.accentColor : palette.selectedStroke)
        }
        return contrast == .increased ? AnyShapeStyle(.separator) : AnyShapeStyle(palette.hairline)
    }
}

/// How long a question has waited, in the fewest words, kept current without a store change.
private struct AgeLabel: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 30)) { context in
            Text(Self.text(from: since, to: context.date))
                .font(Look.meta)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    static func text(from: Date, to: Date) -> String {
        let seconds = Int(to.timeIntervalSince(from))
        if seconds < 60 {
            return "now"
        }
        if seconds < 3600 {
            return "\(seconds / 60) min"
        }
        let hours = seconds / 3600
        let minutes = seconds % 3600 / 60
        return minutes == 0 ? "\(hours) hr" : "\(hours) hr \(minutes) min"
    }
}

/// A small symbol button that shows a circle of hover behind it.
private struct GlyphButtonStyle: ButtonStyle {
    private let isHoveredState = State<Bool>(initialValue: false)
    private var isHovered: Bool {
        get { isHoveredState.wrappedValue }
        nonmutating set { isHoveredState.wrappedValue = newValue }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.secondary)
            .frame(width: 20, height: 20)
            .background(.primary.opacity(configuration.isPressed ? 0.16 : isHovered ? 0.1 : 0), in: Circle())
            .contentShape(Circle())
            .onHover { isHovered = $0 }
    }
}

/// A key and what it does, as a button: under the cursor the words come forward on a soft backing, so the
/// shortcut reads as something to click too. The backing sits in the row's gaps, so nothing moves.
private struct HintButtonStyle: ButtonStyle {
    private let isHoveredState = State<Bool>(initialValue: false)
    private var isHovered: Bool {
        get { isHoveredState.wrappedValue }
        nonmutating set { isHoveredState.wrappedValue = newValue }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let isLit = isHovered || configuration.isPressed
        configuration.label
            .foregroundStyle(isLit ? .primary : .secondary)
            .padding(4)
            .background(.primary.opacity(configuration.isPressed ? 0.16 : isHovered ? 0.1 : 0), in: shape)
            .contentShape(shape)
            .onHover { isHovered = $0 }
            .padding(-4)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isLit)
    }
}

/// What the app is and whether sessions can reach it, at the top of the list and the pop-up.
private struct AppHeader: View {
    let store: AskStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: Bundle.main.image(forResource: "AppIcon") ?? NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("SmallKnock")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("Questions from your agents")
                    .font(Look.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            healthIndicator
        }
        .padding(.horizontal, Look.inset)
        .padding(.vertical, 11)
    }

    private var healthIndicator: some View {
        let isHealthy = store.hookHealth.isConfigured
        return HStack(spacing: 5) {
            Circle()
                .fill(isHealthy ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Text(isHealthy ? "Configured" : "Setup issue")
                .font(Look.meta.weight(.medium))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Palette(colorScheme).keyFill, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette(colorScheme).keyStroke))
        .help(
            isHealthy
                ? "The required hooks are configured. This does not test a live session connection."
                : store.hookHealth.summary
        )
        .accessibilityElement(children: .combine)
    }
}

/// Keep every shortcut legible in order, wrapping whole hints when the card is narrow.
private struct ShortcutHintLayout: Layout {
    private let horizontalGap: CGFloat = 10
    private let verticalGap: CGFloat = 6

    private func arrangement(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + verticalGap
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            usedWidth = max(usedWidth, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + horizontalGap
        }
        return (CGSize(width: usedWidth, height: y + rowHeight), origins)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        arrangement(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let origins = arrangement(width: bounds.width, subviews: subviews).origins
        for (subview, origin) in zip(subviews, origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }
}

/// The key legend at the left edge and the buttons at the right, with the legend offered exactly the width
/// the buttons leave so it can wrap hints that do not fit.
private struct FooterLayout: Layout {
    private let gap: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard let buttons = subviews.last else { return .zero }
        let buttonSize = buttons.sizeThatFits(.unspecified)
        guard subviews.count > 1, let hints = subviews.first else {
            return CGSize(width: proposal.width ?? buttonSize.width, height: buttonSize.height)
        }
        let width = proposal.width ?? hints.sizeThatFits(.unspecified).width + gap + buttonSize.width
        let hintSize = hints.sizeThatFits(hintProposal(width: width, buttons: buttonSize))
        return CGSize(width: width, height: max(hintSize.height, buttonSize.height))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        guard let buttons = subviews.last else { return }
        let buttonSize = buttons.sizeThatFits(.unspecified)
        buttons.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
        guard subviews.count > 1, let hints = subviews.first else { return }
        let available = hintProposal(width: bounds.width, buttons: buttonSize)
        hints.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: available)
    }

    private func hintProposal(width: CGFloat, buttons: CGSize) -> ProposedViewSize {
        ProposedViewSize(width: max(0, width - buttons.width - gap), height: nil)
    }
}

/// A small lift under the cursor, for the buttons in a card's footer and the list's.
private struct HoverLift: ViewModifier {
    private let isHoveredState = State<Bool>(initialValue: false)
    private var isHovered: Bool {
        get { isHoveredState.wrappedValue }
        nonmutating set { isHoveredState.wrappedValue = newValue }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .brightness(isHovered ? 0.07 : 0)
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
    }
}

/// The list you get from clicking the menu bar icon: every outstanding question, plus the few settings.
struct MenuContent: View {
    @Bindable var store: AskStore
    let onHeightChange: (CGFloat) -> Void
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    private let searchIsVisibleState = State<Bool>(initialValue: false)
    private var searchIsVisible: Bool {
        get { searchIsVisibleState.wrappedValue }
        nonmutating set { searchIsVisibleState.wrappedValue = newValue }
    }

    private let receiptHeightState = State<CGFloat>(initialValue: 68)
    private var receiptHeight: CGFloat {
        get { receiptHeightState.wrappedValue }
        nonmutating set { receiptHeightState.wrappedValue = newValue }
    }

    @FocusState private var searchIsFocused: Bool

    /// Leaves room on the screen for the footer and the menu bar, so only a truly long list scrolls.
    private var maxListHeight: CGFloat {
        let chrome: CGFloat = 120
            + (store.openAsks.isEmpty ? 0 : 36)
            + (store.silenced ? 36 : 0)
            + (store.lastReceipt == nil ? 0 : receiptHeight)
            + (searchIsVisible || !store.searchText.isEmpty ? 40 : 0)
        return max(80, (NSScreen.main?.visibleFrame.height ?? 800) * 0.85 - chrome)
    }

    var body: some View {
        VStack(spacing: 0) {
            AppHeader(store: store)
            Divider()
            if !store.openAsks.isEmpty {
                queueOrderBar
                Divider()
            }
            if searchIsVisible || !store.searchText.isEmpty {
                searchBar
                Divider()
            }
            if let receipt = store.lastReceipt {
                receiptBanner(receipt)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { receiptHeight = $0 }
                Divider()
            }
            if store.silenced {
                silencedBanner
                Divider()
            }
            if store.openAsks.isEmpty {
                emptyState
            } else if store.filteredAsks.isEmpty {
                VStack(spacing: 6) {
                    Text("No matching questions")
                        .font(.system(size: 13, weight: .semibold))
                    Button("Clear Search") { store.searchText = "" }
                        .buttonStyle(.borderless)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 130)
            } else {
                // One question open at a time; the rest fold to their session blocks and stay in order.
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(store.filteredAsks) { ask in
                                Group {
                                    if ask.id == store.listCurrentID {
                                        AskCard(ask: ask, store: store, inList: true)
                                    } else {
                                        FoldedAskRow(ask: ask, store: store, inList: true) { store.makeCurrent(ask, inList: true) }
                                    }
                                }
                                .id(ask.id)
                            }
                        }
                        .padding(.vertical, 4)
                        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: store.listCurrentID)
                    }
                    .onChange(of: store.listCurrentID) { _, id in reveal(id, using: proxy) }
                    .onChange(of: store.searchText) { reveal(store.listCurrentID, using: proxy) }
                    .onChange(of: store.newestFirst) { reveal(store.listCurrentID, using: proxy) }
                    .onChange(of: store.filteredAsks.first(where: { $0.id == store.listCurrentID })?.step) {
                        reveal(store.listCurrentID, using: proxy)
                    }
                    .onAppear { reveal(store.listCurrentID, using: proxy) }
                }
                .frame(maxHeight: maxListHeight)
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            footer
        }
        .frame(width: store.panelWidth)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeightChange($0) }
        .modifier(PanelSurface())
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            store.showSettings = {
                store.closeList?()
                openSettings()
                NSApplication.shared.activate()
            }
        }
        .onChange(of: searchIsFocused) { _, focused in store.searchHasKeyboard = focused }
        .onChange(of: store.isListOpen) { _, isOpen in
            if !isOpen {
                searchIsFocused = false
            }
        }
    }

    private func reveal(_ id: Int?, using proxy: ScrollViewProxy) {
        guard let id else { return }
        // Let the newly expanded card lay out before positioning its top in the viewport.
        DispatchQueue.main.async { proxy.scrollTo(id, anchor: .top) }
    }

    private var queueOrderBar: some View {
        HStack(spacing: 8) {
            Text(store.openAsks.count == 1 ? "1 question" : "\(store.openAsks.count) questions")
                .font(Look.meta.weight(.medium))
                .monospacedDigit()
            Spacer(minLength: 8)
            Button {
                // Clicking the control finishes search editing; the shortcut stays suppressed while typing.
                searchIsFocused = false
                store.searchHasKeyboard = false
                store.toggleSortOrder()
            } label: {
                HStack(spacing: 5) {
                    Text(store.sortOrderTitle)
                    Image(systemName: "arrow.up.arrow.down")
                    if let key = store.sortOrderKeyLabel {
                        KeyCap(key: key, size: 16)
                            .opacity(store.revealHeld ? 1 : 0)
                    }
                }
            }
            .font(Look.meta)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(ShortcutHelp.text("Reverse question order", action: .sortOrder, store: store))
            .accessibilityLabel("Sort questions: \(store.sortOrderTitle)")
            .accessibilityHint("Reverses the list order")
        }
        .padding(.horizontal, Look.inset)
        .padding(.vertical, 8)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search sessions and questions", text: $store.searchText)
                .textFieldStyle(.plain)
                .focused($searchIsFocused)
                .onSubmit {} // Return belongs to search, never to a prepared answer's default button.
                .onExitCommand {
                    if store.searchText.isEmpty {
                        searchIsVisible = false
                        searchIsFocused = false
                    } else {
                        store.searchText = ""
                    }
                }
            if !store.searchText.isEmpty {
                Text("\(store.filteredAsks.count) of \(store.openAsks.count)")
                    .font(Look.meta)
                    .foregroundStyle(.secondary)
                Button {
                    store.searchText = ""
                    searchIsFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, Look.inset)
        .padding(.vertical, 10)
    }

    private func receiptBanner(_ receipt: AnswerReceipt) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: receipt.state == .failed ? "exclamationmark.triangle" : "checkmark.circle")
                .foregroundStyle(receipt.state == .failed ? Color.orange : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(receipt.title)
                    .font(Look.meta.weight(.medium))
                Text("\(receipt.detail) · \(receipt.destination)")
                    .font(Look.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            Button { store.clearReceipt() } label: { Image(systemName: "xmark") }
                .buttonStyle(GlyphButtonStyle())
                .accessibilityLabel("Dismiss delivery receipt")
        }
        .padding(.horizontal, Look.inset)
        .padding(.vertical, 9)
    }

    private var silencedText: String {
        if let until = store.silencedUntil {
            return "Silenced until \(until.formatted(date: .omitted, time: .shortened)). Questions wait here instead of popping up."
        }
        return "Silenced. Questions wait here instead of popping up."
    }

    private var silencedBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "bell.slash.fill")
            Text(silencedText)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .font(Look.detail)
        .foregroundStyle(.secondary)
        .padding(.horizontal, Look.inset)
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        Label("No open questions", systemImage: "checkmark.bubble")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Look.inset)
            .padding(.vertical, 18)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Group {
                if store.silenced {
                    Button { store.perform(.silence) } label: {
                        Label("Silence", systemImage: "bell.slash.fill")
                    }
                    .buttonStyle(.bordered)
                    .help(ShortcutHelp.text("Turn pop-ups back on", action: .silence, store: store))
                    .modifier(HoverLift())
                } else {
                    SilenceMenu(store: store)
                }
            }
            Spacer()
            Button {
                searchIsVisible = true
                store.takeKeyboard(inList: true)
                searchIsFocused = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .frame(width: 18)
            }
            .keyboardShortcut("f", modifiers: .command)
            .help("Search questions (⌘F)")
            .accessibilityLabel("Search questions")
            Button {
                store.showSettings?()
            } label: {
                Image(systemName: "gearshape")
                    .frame(width: 18)
            }
            .help(ShortcutHelp.text("Settings", action: .settings, store: store))
            .accessibilityLabel("Settings")
            .modifier(HoverLift())
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .modifier(HoverLift())
        }
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .padding(.horizontal, Look.inset)
        .padding(.vertical, 13)
        .background(Palette(colorScheme).quiet)
    }
}

/// The floating pop-up: the questions in their order, the open one in full and the rest folded to their
/// session blocks above and below it, sized to its content up to a limit.
struct PanelContent: View {
    let store: AskStore
    let onHeightChange: (CGFloat) -> Void
    private let contentHeightState = State<CGFloat>(initialValue: 0)
    private var contentHeight: CGFloat {
        get { contentHeightState.wrappedValue }
        nonmutating set { contentHeightState.wrappedValue = newValue }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The room from the pop-up's top down to the bottom of the screen, less the gap it keeps from the edge.
    private var roomBelowTop: CGFloat {
        guard let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return 800 }
        let top = min(store.panelTopLeft?.y ?? visible.maxY, visible.maxY - PanelPlacement.edgeMargin)
        return max(PanelPlacement.minSize.height, top - visible.minY - PanelPlacement.edgeMargin)
    }

    /// The pop-up grows to show everything, down to the bottom of the screen, and only scrolls when it truly
    /// does not fit. There is no user-set height.
    private var shownHeight: CGFloat {
        min(contentHeight, roomBelowTop)
    }

    var body: some View {
        let asks = store.panelAsks
        let current = store.panelCurrentID
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    if !store.panelExpanded, let first = asks.first(where: { $0.id == current }) ?? asks.first {
                        BubbleContent(ask: first, store: store)
                            .transition(.opacity)
                    } else {
                        AppHeader(store: store)
                        Divider()
                        VStack(spacing: 0) {
                            ForEach(asks) { ask in
                                Group {
                                    if ask.id == current {
                                        AskCard(ask: ask, store: store, showsHide: true, isCurrent: true)
                                            .transition(.opacity)
                                    } else {
                                        FoldedAskRow(ask: ask, store: store) { store.makeCurrent(ask, inList: false) }
                                            .transition(.opacity)
                                    }
                                }
                                .id(ask.id)
                            }
                        }
                        .padding(.vertical, asks.count > 1 ? 4 : 0)
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: asks.map(\.id))
                .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: current)
                .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: store.panelExpanded)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    contentHeight = height
                    onHeightChange(shownHeight)
                }
            }
            .scrollIndicators(.automatic)
            .frame(width: store.panelWidth, height: shownHeight, alignment: .top)
            .onChange(of: store.panelExpanded) { onHeightChange(shownHeight) }
            .modifier(PanelSurface())
            .onChange(of: current) { _, id in reveal(id, using: proxy) }
            .onChange(of: store.newestFirst) { reveal(current, using: proxy) }
            .onChange(of: store.panelExpanded) {
                if store.panelExpanded {
                    reveal(current, using: proxy)
                }
            }
            .onChange(of: asks.first(where: { $0.id == current })?.step) { reveal(current, using: proxy) }
        }
        // Mid-drag the window can be a step ahead of the content; the card stays pinned to its top-left corner.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func reveal(_ id: Int?, using proxy: ScrollViewProxy) {
        guard let id, store.panelExpanded else { return }
        DispatchQueue.main.async { proxy.scrollTo(id, anchor: .top) }
    }
}

/// The pop-up's body: the system's glass with a slate navy cast where the Mac has it, otherwise a thick
/// material with the same cast painted on, or a solid surface when transparency is reduced.
private struct PanelSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Look.panelRadius, style: .continuous)
        Group {
            if reduceTransparency {
                content
                    .background(Color(nsColor: .windowBackgroundColor).overlay(tint))
                    .clipShape(shape)
            } else if #available(macOS 26, *) {
                // The glass is rounded but does not clip, so the footer's fill would reach the square corners.
                content
                    .clipShape(shape)
                    .glassEffect(colorScheme == .dark ? .regular.tint(glassTint) : .regular, in: shape)
            } else {
                content
                    .background(Rectangle().fill(.thickMaterial).overlay(tint))
                    .clipShape(shape)
            }
        }
        .overlay(shape.strokeBorder(edge, lineWidth: 1))
    }

    /// What the glass is tinted in the dark: enough navy to read as the mockup, little enough to stay glass.
    private var glassTint: Color {
        Color(red: 0.15, green: 0.19, blue: 0.27).opacity(0.55)
    }

    /// The painted stand-in where there is no glass: slate navy that lightens toward the foot in the dark,
    /// a cool breath in the light.
    private var tint: LinearGradient {
        let colors = colorScheme == .dark
            ? [Color(red: 0.17, green: 0.19, blue: 0.23).opacity(0.86), Color(red: 0.25, green: 0.29, blue: 0.36).opacity(0.86)]
            : [Color(red: 0.6, green: 0.65, blue: 0.72).opacity(0.06), Color(red: 0.6, green: 0.65, blue: 0.72).opacity(0.1)]
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    private var edge: AnyShapeStyle {
        if contrast == .increased {
            return AnyShapeStyle(.primary.opacity(0.6))
        }
        if colorScheme == .dark {
            return AnyShapeStyle(LinearGradient(
                colors: [.white.opacity(0.26), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom
            ))
        }
        return AnyShapeStyle(Color.black.opacity(0.1))
    }
}
