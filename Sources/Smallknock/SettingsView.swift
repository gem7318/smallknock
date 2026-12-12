import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The sections down the side, as a Mac utility's settings read: a page per section, a few groups of
/// rows on each, every group and row with the one line that says what it does.
enum SettingsSection: String, CaseIterable, Identifiable {
    case general, quiet, shortcuts, hooks

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .general: "General"
        case .quiet: "Quiet"
        case .shortcuts: "Shortcuts"
        case .hooks: "Hooks"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .quiet: "bell.slash"
        case .shortcuts: "keyboard"
        case .hooks: "point.3.connected.trianglepath.dotted"
        }
    }
}

struct SettingsView: View {
    @Bindable var store: AskStore
    /// Reopens where you left it.
    @AppStorage("settingsSection") private var savedSection = SettingsSection.general
    private var section: Binding<SettingsSection?> {
        Binding(get: { savedSection }, set: { savedSection = $0 ?? .general })
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: section) { section in
                Label {
                    Text(section.title)
                        .font(.system(size: 13))
                } icon: {
                    // Left to the sidebar to tint, so it turns white on the selected row.
                    Image(systemName: section.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 22, height: 22)
                }
                .frame(height: 24)
                .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 190, max: 240)
            .toolbar(removing: .sidebarToggle)
            .padding(.top, 8)
        } detail: {
            Group {
                switch savedSection {
                case .general: GeneralSettings(store: store)
                case .quiet: QuietSettings(store: store)
                case .shortcuts: ShortcutSettings(store: store)
                case .hooks: HookSettings(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .navigationTitle(savedSection.title)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 640, idealWidth: 680, minHeight: 480, idealHeight: 600)
    }
}

// MARK: - The pieces every page is made of

/// A scrollable settings page inside the system window chrome.
private struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private enum SettingsMetrics {
    static let rowInset: CGFloat = 10
    static let cardRadius: CGFloat = 12
    static let cardFill = Color.primary.opacity(0.055)
}

/// A group header: what the card under it is about, in a line.
private struct GroupHeader: View {
    var title: String?
    var description: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            if let description {
                Text(description)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, SettingsMetrics.rowInset)
        .padding(.top, 16)
    }
}

/// A group of rows in one card, with its header above if it has one.
private struct SettingsGroup<Content: View>: View {
    var title: String?
    var description: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if title != nil || description != nil {
                GroupHeader(title: title, description: description)
            }
            SettingsCard {
                content
            }
        }
    }
}

/// The card itself: rows stacked with a hairline between each pair.
private struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    row
                    if row.id != rows.last?.id {
                        Divider()
                            .padding(.horizontal, SettingsMetrics.rowInset)
                    }
                }
            }
        }
        .background(SettingsMetrics.cardFill, in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
    }
}

/// One setting: its name, the line that says what it does, and its control on the right.
private struct SettingsRow<Control: View>: View {
    let title: String
    var description: String?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                if let description {
                    Text(description)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
                .labelsHidden()
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, 10)
    }
}

/// A list the way a Mac shows one: rows you can select, and a bar with add and remove under it.
private struct AppListCard: View {
    @Binding var bundleIDs: [String]
    private let selectionState = State<String?>(initialValue: nil)
    private var selection: String? {
        get { selectionState.wrappedValue }
        nonmutating set { selectionState.wrappedValue = newValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            if bundleIDs.isEmpty {
                Text("No items")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
            } else {
                List(bundleIDs, id: \.self, selection: selectionState.projectedValue) { bundleID in
                    HStack(spacing: 10) {
                        Image(nsImage: AppIdentity.icon(bundleID))
                            .resizable()
                            .frame(width: 24, height: 24)
                            .accessibilityHidden(true)
                        Text(AppIdentity.name(bundleID))
                            .font(.system(size: 13))
                        Spacer(minLength: 0)
                    }
                    .tag(bundleID)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .frame(height: min(220, max(72, CGFloat(bundleIDs.count) * 36 + 8)))
                .onDeleteCommand(perform: removeSelection)
                .accessibilityLabel("Applications that hold back pop-ups")
            }
            Divider()
            HStack(spacing: 0) {
                Menu {
                    ForEach(runningApps, id: \.self) { bundleID in
                        Button(AppIdentity.name(bundleID)) { bundleIDs.append(bundleID) }
                    }
                    Divider()
                    Button("Choose Another App…", action: chooseApp)
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 30, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Add an app")
                .accessibilityLabel("Add an app")
                Divider().frame(height: 16)
                Button(action: removeSelection) {
                    Image(systemName: "minus")
                        .frame(width: 30, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(selection == nil)
                .help("Remove the selected app")
                .accessibilityLabel("Remove the selected app")
                Spacer()
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.04))
        }
        .background(SettingsMetrics.cardFill)
        .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
        .onChange(of: bundleIDs) { _, ids in
            if let selection, !ids.contains(selection) {
                self.selection = nil
            }
        }
    }

    private func removeSelection() {
        guard let selection else { return }
        bundleIDs.removeAll { $0 == selection }
        self.selection = nil
    }

    private var runningApps: [String] {
        let own = Bundle.main.bundleIdentifier
        let ids = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier)
            .filter { $0 != own && !bundleIDs.contains($0) }
        return Array(Set(ids)).sorted { AppIdentity.name($0) < AppIdentity.name($1) }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier,
              !bundleIDs.contains(bundleID)
        else { return }
        bundleIDs.append(bundleID)
    }
}

/// A shortcut as it is pressed, drawn as one key.
private struct ShortcutPill: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(keys.enumerated()), id: \.offset) { index, key in
                if index > 0 {
                    Text("to")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Text(key)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .padding(.horizontal, 10)
                    .frame(minWidth: 60)
                    .frame(height: 24)
                    .background(Color.primary.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .accessibilityLabel(keys.joined(separator: " to "))
    }
}

// MARK: - The pages

private struct GeneralSettings: View {
    @Bindable var store: AskStore
    private let loginItemState = State<LoginItemController>(initialValue: LoginItemController())
    private var loginItem: LoginItemController {
        get { loginItemState.wrappedValue }
        nonmutating set { loginItemState.wrappedValue = newValue }
    }

    var body: some View {
        SettingsPage {
            SettingsGroup {
                SettingsRow(title: "Open at login", description: loginItem.status.detail) {
                    Toggle("Open at login", isOn: Binding(get: { loginItem.isRequested }, set: { loginItem.setEnabled($0) }))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                if loginItem.status == .requiresApproval {
                    SettingsRow(title: "Allow SmallKnock in Login Items", description: "macOS needs your approval before SmallKnock can open automatically.") {
                        Button("Open System Settings") { loginItem.openSystemSettings() }
                    }
                }
                if let error = loginItem.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(SettingsMetrics.rowInset)
                }
            }

            SettingsGroup(title: "Pop-up", description: "Where a question appears and how much room it gets.") {
                SettingsRow(title: "Layout", description: "Landscape makes the pop-up and the list 1.5 times as wide.") {
                    Picker("Layout", selection: $store.isLandscape) {
                        Text("Portrait").tag(false)
                        Text("Landscape").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                SettingsRow(
                    title: "Position and width",
                    description: "Drag the pop-up anywhere, or its sides once open, and it stays there. Its height always fits."
                ) {
                    Button("Reset") { store.forgetPanelPlacement() }
                        .disabled(!store.hasPanelPlacement)
                }
                SettingsRow(
                    title: "Preview",
                    description: "A sample pop-up at its real size, even while silenced. It never reaches a session."
                ) {
                    Button(store.isPreviewing ? "Hide Preview" : "Show Preview") { store.togglePreview() }
                }
            }

            if !store.takenShortcuts.isEmpty || !store.sharedShortcuts.isEmpty {
                SettingsGroup {
                    TakenShortcutsWarning(store: store, pointsToShortcuts: true)
                }
            }
        }
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in loginItem.refresh() }
    }
}

/// When pop-ups stay away: altogether, or while certain apps are in front.
private struct QuietSettings: View {
    @Bindable var store: AskStore

    var body: some View {
        SettingsPage {
            SettingsGroup {
                SettingsRow(
                    title: "Silence pop-ups",
                    description: "Questions wait in the menu bar list and pop up once you turn this off."
                ) {
                    Toggle("Silence pop-ups", isOn: $store.silenced)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                GroupHeader(
                    title: "Do not show while using these applications",
                    description: "Questions wait, and pop up once you leave the app."
                )
                AppListCard(bundleIDs: $store.mutedApps)
            }
        }
    }
}

private struct ShortcutSettings: View {
    @Bindable var store: AskStore

    private struct Row: Identifiable {
        let title: String
        let display: ShortcutDisplay
        let isAlwaysOn: Bool
        var id: String {
            title
        }
    }

    /// Only the wording lives here. Keys and sections come from the bindings that actually register.
    private var rows: [Row] {
        let titles: [(HotKeyAction, String)] = [
            (.silence, "Silence or unsilence"),
            (.showAll, "Show or hide all questions"),
            (.list, "Open or close the list"),
            (.preview, "Show or hide a preview pop-up"),
            (.expand, "Expand or collapse the notification"),
            (.sortOrder, "Reverse question order"),
            (.choose(1), "Choose option 1"),
            (.choose(2), "Choose option 2"),
            (.choose(3), "Choose option 3"),
            (.choose(4), "Choose option 4"),
            (.choose(5), "Choose option 5"),
            (.reply, "Type a reply"),
            (.next, "Next, send, or go to the next card"),
            (.back, "Back a question, or to the card above"),
            (.skip, "Skip the question, answering no preference"),
            (.dismiss, "Dismiss from the pop-up"),
            (.open, "Open the session"),
            (.settings, "Open Settings"),
        ] + (1 ... 9).map { (.jumpToQuestion($0), "Jump to question \($0)") }
        return titles.compactMap { action, title in
            guard let binding = HotKeys.bindings.first(where: { $0.action == action }) else { return nil }
            return Row(title: title, display: binding.display(in: store), isAlwaysOn: binding.isAlwaysOn)
        }
    }

    private func explanation(_ display: ShortcutDisplay) -> String? {
        switch display.status {
        case .registered: nil
        case .shared: "Shared with another app. A press may reach both."
        case .unavailable: "Unavailable. Choose different modifiers above."
        case .inactive: "Inactive until its question surface opens."
        }
    }

    var body: some View {
        SettingsPage {
            SettingsGroup(
                title: "Modifiers",
                description: "Shortcuts work from any app, because the pop-up never takes focus."
            ) {
                SettingsRow(title: "Shortcut modifier", description: "For the keys that work anywhere.") {
                    Picker("Shortcut modifier", selection: $store.shortcutModifier) {
                        ForEach(ShortcutModifier.all) { Text($0.id).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                SettingsRow(title: "Question keys", description: "For the keys that act on a question. Choose the same as above if ⌃ clashes with tmux.") {
                    Picker("Question keys", selection: $store.questionKeysUseControl) {
                        Text("⌃ alone").tag(true)
                        Text("Same as above").tag(false)
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                if !store.takenShortcuts.isEmpty || !store.sharedShortcuts.isEmpty {
                    TakenShortcutsWarning(store: store, pointsToShortcuts: false)
                }
            }

            SettingsGroup(title: "Anywhere") {
                ForEach(rows.filter(\.isAlwaysOn)) { row in
                    SettingsRow(title: row.title, description: explanation(row.display)) {
                        ShortcutPill(keys: [row.display.label ?? "Unavailable"])
                    }
                }
            }

            SettingsGroup(
                title: "While a pop-up or the list is showing",
                description: "Registered only then, so these keys stay free for other apps."
            ) {
                ForEach(rows.filter { !$0.isAlwaysOn }) { row in
                    SettingsRow(title: row.title, description: explanation(row.display)) {
                        ShortcutPill(keys: [row.display.label ?? "Unavailable"])
                    }
                }
                SettingsRow(title: "Hand the keyboard back after a reply") {
                    ShortcutPill(keys: ["Esc"])
                }
                SettingsRow(title: "Reveal question and command shortcuts", description: "Question jumps follow the visible sort and search order. They open a question without answering it.") {
                    ShortcutPill(keys: ["Hold ⌃"])
                }
            }
        }
    }
}

/// Checks the installed configuration without claiming that a live session has connected.
private struct HookSettings: View {
    let store: AskStore
    private let diagnosticsCopiedState = State<Bool>(initialValue: false)
    private var diagnosticsCopied: Bool {
        get { diagnosticsCopiedState.wrappedValue }
        nonmutating set { diagnosticsCopiedState.wrappedValue = newValue }
    }

    var body: some View {
        SettingsPage {
            SettingsGroup(
                title: "Claude Code configuration",
                description: "Checks user settings only. Project or managed settings can override them. A configured hook still needs a live session to verify delivery."
            ) {
                if let issue = store.hookHealth.issue, store.hookHealth.statuses.isEmpty {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(SettingsMetrics.rowInset)
                }
                ForEach(store.hookHealth.statuses, id: \.event) { status in
                    SettingsRow(title: status.event, description: status.issue) {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(status.issue != nil ? Color.orange : Color.green)
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                            Text(status.issue != nil ? "Check" : "Configured")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            SettingsGroup(title: "Status", description: store.hookHealth.summary) {
                SettingsRow(
                    title: "Check configuration",
                    description: "After moving SmallKnock or changing Claude Code settings, run smallknock hooks install again and check here."
                ) {
                    Button("Check Again") {
                        store.refreshHookHealth()
                        diagnosticsCopied = false
                    }
                }
                SettingsRow(title: "Diagnostics", description: "Copies configuration results without session content or personal paths.") {
                    Button(diagnosticsCopied ? "Copied" : "Copy Diagnostics") {
                        NativeClipboard.copy(store.hookHealth.diagnosticText)
                        diagnosticsCopied = true
                    }
                }
            }
        }
        .onAppear { store.refreshHookHealth() }
    }
}

/// Shown wherever it matters, so a taken shortcut never goes unnoticed.
private struct TakenShortcutsWarning: View {
    let store: AskStore
    let pointsToShortcuts: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Some shortcuts clash with another app")
                    .font(.system(size: 13))
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, 10)
    }
}

private extension TakenShortcutsWarning {
    var message: String {
        var parts: [String] = []
        if !store.sharedShortcuts.isEmpty {
            parts.append("Another app also uses \(store.sharedShortcuts.joined(separator: ", ")), so pressing it may reach both.")
        }
        if !store.takenShortcuts.isEmpty {
            parts.append(
                "Another app holds \(store.takenShortcuts.joined(separator: ", ")). A question key moves to the other modifier when it can, and each card shows the key to press."
            )
        }
        parts.append("To change this, choose different keys\(pointsToShortcuts ? " under Shortcuts" : "").")
        return parts.joined(separator: " ")
    }
}

enum AppIdentity {
    private static func url(_ bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    static func name(_ bundleID: String) -> String {
        guard let url = url(bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func icon(_ bundleID: String) -> NSImage {
        guard let url = url(bundleID) else { return NSImage(named: NSImage.applicationIconName) ?? NSImage() }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
