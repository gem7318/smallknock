import AppKit
import SwiftUI

@MainActor
enum NativeClipboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

@MainActor
enum ShortcutHelp {
    static func label(for action: HotKeyAction, store: AskStore) -> String? {
        HotKeys.bindings.filter { $0.action == action }
            .compactMap { $0.display(in: store).usableLabel }.first
    }

    static func text(_ title: String, action: HotKeyAction, store: AskStore) -> String {
        guard let label = label(for: action, store: store) else { return title }
        return "\(title) (\(label))"
    }
}

/// Preview controls stay outside the option's answer button, so inspecting code never sends an answer.
struct OptionPreview: View {
    let text: String
    private let expandedState = State<Bool>(initialValue: false)
    private var expanded: Bool {
        get { expandedState.wrappedValue }
        nonmutating set { expandedState.wrappedValue = newValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(text)
                .font(Look.preview)
                .lineLimit(expanded ? nil : 8)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button(expanded ? "Show less" : "Show full preview") { expanded.toggle() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                Spacer(minLength: 8)
                Button("Copy", systemImage: "doc.on.doc") { NativeClipboard.copy(text) }
                    .buttonStyle(.borderless)
                    .help("Copy the complete preview")
            }
            .font(Look.detail)
        }
        .padding(8)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
