import Foundation

/// Which Claude Code sessions SmallKnock leaves alone, so their questions never pop up: a session started with
/// `SMALLKNOCK_SKIP` set (to anything but 0), or with any variable named in `smallknock config set skip-sessions`.
/// For sessions nobody answers at this Mac, such as ones driven from a phone or a script.
public enum SessionSkip {
    public static let variable = "SMALLKNOCK_SKIP"

    public static func skips(_ environment: [String: String], alsoWhenSet names: [String]) -> Bool {
        if let value = environment[variable], !value.isEmpty, value != "0" {
            return true
        }
        return names.contains { environment[$0] != nil }
    }

    /// A shell variable name: a letter or underscore, then letters, digits or underscores.
    public static func isVariableName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, first == "_" || CharacterSet.letters.contains(first),
              name.unicodeScalars.allSatisfy({ $0 == "_" || ($0.isASCII && CharacterSet.alphanumerics.contains($0)) })
        else { return false }
        return first.isASCII
    }
}
