import SwiftUI

/// How text from a session is shown. Questions and descriptions name files and commands, where `*` and `_`
/// are letters, not emphasis, so only backticks and web links mean anything there. A message excerpt is
/// prose, so it gets Markdown when it is read in full and loses its markers when it is clipped.
enum TextStyle {
    /// Backticks become code and web links become clickable; everything else is shown exactly as sent.
    static func codeSpans(_ text: String, code: Font) -> AttributedString {
        var result = AttributedString()
        var literal = ""
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "`") {
            let afterOpen = rest.index(after: open)
            guard let close = rest[afterOpen...].firstIndex(of: "`") else { break }
            literal += rest[..<open]
            result += links(in: literal)
            literal = ""
            var span = AttributedString(String(rest[afterOpen ..< close]))
            span.font = code
            result += span
            rest = rest[rest.index(after: close)...]
        }
        result += links(in: literal + rest)
        return result
    }

    /// Web links become clickable: `[label](https://…)` shows its label, and a bare address shows a short
    /// name in place of the whole address. Only http and https count, so a session cannot hand over a link
    /// that opens a file or another app, and a file name such as `notes.md` is never taken for a site.
    static func links(in text: String) -> AttributedString {
        var result = AttributedString()
        var rest = Substring(text)
        while let match = rest.firstMatch(of: /\[([^\]\n]+)\]\((https?:\/\/(?:[^\s()]|\([^\s()]*\))+)\)/) {
            result += bareLinks(in: String(rest[..<match.range.lowerBound]))
            if let url = URL(string: String(match.2)) {
                result += link(String(match.1), to: url)
            } else {
                result += AttributedString(String(rest[match.range]))
            }
            rest = rest[match.range.upperBound...]
        }
        result += bareLinks(in: String(rest))
        return result
    }

    /// What a bare address is shown as: its site and the start of its path.
    static func linkLabel(_ url: URL) -> String {
        guard let host = url.host(percentEncoded: false) else { return url.absoluteString }
        let path = url.path(percentEncoded: false)
        let label = (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) + (path == "/" ? "" : path)
        if label.count > linkLabelLimit {
            return label.prefix(linkLabelLimit - 1) + "…"
        }
        return url.query() == nil && url.fragment() == nil ? label : label + "…"
    }

    private static let linkLabelLimit = 40
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func bareLinks(in text: String) -> AttributedString {
        guard let linkDetector, text.contains("://") else { return AttributedString(text) }
        let whole = text as NSString
        var result = AttributedString()
        var cursor = 0
        for match in linkDetector.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            let written = whole.substring(with: match.range).lowercased()
            guard let url = match.url, written.hasPrefix("http://") || written.hasPrefix("https://") else { continue }
            result += AttributedString(whole.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            result += link(linkLabel(url), to: url)
            cursor = match.range.location + match.range.length
        }
        result += AttributedString(whole.substring(from: cursor))
        return result
    }

    private static func link(_ label: String, to url: URL) -> AttributedString {
        var span = AttributedString(label)
        span.link = url
        span.underlineStyle = .single
        return span
    }

    /// Inline Markdown, the way the chat shows prose.
    static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    /// Prose with its Markdown markers taken out, for an excerpt that is cut short.
    static func stripped(_ text: String) -> String {
        text
            .replacing(/\*\*(.+?)\*\*/) { String($0.1) }
            .replacing(/__(.+?)__/) { String($0.1) }
            .replacing(/`([^`]*)`/) { String($0.1) }
            .replacing(/\[([^\]]+)\]\([^)]+\)/) { String($0.1) }
            .replacing(/(?m)^#{1,6}[ \t]+/, with: "")
    }
}
