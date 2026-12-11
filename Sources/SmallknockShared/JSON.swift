import Foundation

/// A JSON value that keeps the order of an object's keys and the exact text of its numbers, so rewriting
/// a user's settings file changes only what we meant to change.
public enum JSON: Equatable, Sendable {
    case null
    case bool(Bool)
    /// The number exactly as written.
    case number(String)
    case string(String)
    case array([JSON])
    case object([(key: String, value: JSON)])

    public struct ParseError: Error {}

    public static func == (lhs: JSON, rhs: JSON) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): true
        case let (.bool(a), .bool(b)): a == b
        case let (.number(a), .number(b)): a == b
        case let (.string(a), .string(b)): a == b
        case let (.array(a), .array(b)): a == b
        case let (.object(a), .object(b)):
            // Key order is not part of a JSON object's meaning.
            a.count == b.count && a.allSatisfy { pair in b.first { $0.key == pair.key }?.value == pair.value }
        default: false
        }
    }

    public static func number(_ value: Int) -> JSON {
        .number(String(value))
    }

    // MARK: Reading

    public var objectValue: [(key: String, value: JSON)]? {
        if case let .object(pairs) = self {
            pairs
        } else {
            nil
        }
    }

    public var arrayValue: [JSON]? {
        if case let .array(items) = self {
            items
        } else {
            nil
        }
    }

    public var stringValue: String? {
        if case let .string(text) = self {
            text
        } else {
            nil
        }
    }

    public subscript(key: String) -> JSON? {
        get { objectValue?.first { $0.key == key }?.value }
        set {
            guard case var .object(pairs) = self else { return }
            if let index = pairs.firstIndex(where: { $0.key == key }) {
                if let newValue {
                    pairs[index].value = newValue
                } else {
                    pairs.remove(at: index)
                }
            } else if let newValue {
                pairs.append((key, newValue))
            }
            self = .object(pairs)
        }
    }

    // MARK: Parsing

    public init(parsing data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else { throw ParseError() }
        var parser = Parser(scalars: Array(text.unicodeScalars))
        parser.skipSpace()
        self = try parser.value(depth: 0)
        parser.skipSpace()
        guard parser.atEnd else { throw ParseError() }
    }

    private struct Parser {
        let scalars: [Unicode.Scalar]
        var index = 0

        init(scalars: [Unicode.Scalar]) {
            self.scalars = scalars
        }

        var atEnd: Bool {
            index >= scalars.count
        }

        mutating func skipSpace() {
            while index < scalars.count, [" ", "\t", "\n", "\r"].contains(scalars[index]) {
                index += 1
            }
        }

        mutating func consume(_ literal: String) -> Bool {
            let wanted = Array(literal.unicodeScalars)
            guard index + wanted.count <= scalars.count, Array(scalars[index ..< index + wanted.count]) == wanted else {
                return false
            }
            index += wanted.count
            return true
        }

        mutating func value(depth: Int) throws -> JSON {
            guard depth < 512, index < scalars.count else { throw ParseError() }
            switch scalars[index] {
            case "{": return try object(depth: depth)
            case "[": return try array(depth: depth)
            case "\"": return try .string(string())
            case "t": if consume("true") {
                    return .bool(true)
                }
            case "f": if consume("false") {
                    return .bool(false)
                }
            case "n": if consume("null") {
                    return .null
                }
            default: return try number()
            }
            throw ParseError()
        }

        mutating func object(depth: Int) throws -> JSON {
            index += 1
            var pairs: [(key: String, value: JSON)] = []
            skipSpace()
            if index < scalars.count, scalars[index] == "}" {
                index += 1
                return .object(pairs)
            }
            while true {
                skipSpace()
                guard index < scalars.count, scalars[index] == "\"" else { throw ParseError() }
                let key = try string()
                skipSpace()
                guard index < scalars.count, scalars[index] == ":" else { throw ParseError() }
                index += 1
                skipSpace()
                let item = try value(depth: depth + 1)
                // A repeated key keeps its first position and its last value.
                if let existing = pairs.firstIndex(where: { $0.key == key }) {
                    pairs[existing].value = item
                } else {
                    pairs.append((key, item))
                }
                skipSpace()
                guard index < scalars.count else { throw ParseError() }
                index += 1
                switch scalars[index - 1] {
                case ",": continue
                case "}": return .object(pairs)
                default: throw ParseError()
                }
            }
        }

        mutating func array(depth: Int) throws -> JSON {
            index += 1
            var items: [JSON] = []
            skipSpace()
            if index < scalars.count, scalars[index] == "]" {
                index += 1
                return .array(items)
            }
            while true {
                skipSpace()
                try items.append(value(depth: depth + 1))
                skipSpace()
                guard index < scalars.count else { throw ParseError() }
                index += 1
                switch scalars[index - 1] {
                case ",": continue
                case "]": return .array(items)
                default: throw ParseError()
                }
            }
        }

        mutating func number() throws -> JSON {
            let start = index
            func digits() -> Int {
                var count = 0
                while index < scalars.count, ("0" ... "9").contains(scalars[index]) {
                    index += 1
                    count += 1
                }
                return count
            }
            if index < scalars.count, scalars[index] == "-" {
                index += 1
            }
            if index < scalars.count, scalars[index] == "0" {
                index += 1
            } else if digits() == 0 {
                throw ParseError()
            }
            if index < scalars.count, scalars[index] == "." {
                index += 1
                guard digits() > 0 else { throw ParseError() }
            }
            if index < scalars.count, scalars[index] == "e" || scalars[index] == "E" {
                index += 1
                if index < scalars.count, scalars[index] == "+" || scalars[index] == "-" {
                    index += 1
                }
                guard digits() > 0 else { throw ParseError() }
            }
            var text = ""
            text.unicodeScalars.append(contentsOf: scalars[start ..< index])
            return .number(text)
        }

        mutating func hex4() throws -> UInt32 {
            guard index + 4 <= scalars.count else { throw ParseError() }
            var text = ""
            text.unicodeScalars.append(contentsOf: scalars[index ..< index + 4])
            guard let value = UInt32(text, radix: 16), text.allSatisfy(\.isHexDigit) else { throw ParseError() }
            index += 4
            return value
        }

        mutating func string() throws -> String {
            index += 1
            var result = String.UnicodeScalarView()
            while index < scalars.count {
                let scalar = scalars[index]
                index += 1
                switch scalar {
                case "\"":
                    return String(result)
                case "\\":
                    guard index < scalars.count else { throw ParseError() }
                    let escape = scalars[index]
                    index += 1
                    switch escape {
                    case "\"": result.append("\"")
                    case "\\": result.append("\\")
                    case "/": result.append("/")
                    case "b": result.append("\u{8}")
                    case "f": result.append("\u{c}")
                    case "n": result.append("\n")
                    case "r": result.append("\r")
                    case "t": result.append("\t")
                    case "u":
                        var code = try hex4()
                        if (0xD800 ... 0xDBFF).contains(code) {
                            guard consume("\\u") else { throw ParseError() }
                            let low = try hex4()
                            guard (0xDC00 ... 0xDFFF).contains(low) else { throw ParseError() }
                            code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                        }
                        guard let decoded = Unicode.Scalar(code) else { throw ParseError() }
                        result.append(decoded)
                    default: throw ParseError()
                    }
                default:
                    guard scalar.value >= 0x20 else { throw ParseError() }
                    result.append(scalar)
                }
            }
            throw ParseError()
        }
    }

    // MARK: Writing

    /// Two-space indentation, one entry per line, like `json.dumps(value, indent=2)`.
    public func pretty() -> String {
        var output = ""
        write(to: &output, indent: 0)
        return output
    }

    private func write(to output: inout String, indent: Int) {
        let pad = String(repeating: " ", count: indent + 2)
        switch self {
        case .null: output += "null"
        case let .bool(value): output += value ? "true" : "false"
        case let .number(text): output += text
        case let .string(text): output += Self.quoted(text)
        case let .array(items):
            guard !items.isEmpty else { return output += "[]" }
            output += "[\n"
            for (offset, item) in items.enumerated() {
                output += pad
                item.write(to: &output, indent: indent + 2)
                output += offset == items.count - 1 ? "\n" : ",\n"
            }
            output += String(repeating: " ", count: indent) + "]"
        case let .object(pairs):
            guard !pairs.isEmpty else { return output += "{}" }
            output += "{\n"
            for (offset, pair) in pairs.enumerated() {
                output += pad + Self.quoted(pair.key) + ": "
                pair.value.write(to: &output, indent: indent + 2)
                output += offset == pairs.count - 1 ? "\n" : ",\n"
            }
            output += String(repeating: " ", count: indent) + "}"
        }
    }

    private static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value < 0x20 {
                    result += String(format: "\\u%04x", scalar.value)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }
}
