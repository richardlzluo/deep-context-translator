import Foundation

/// A JSON value whose objects keep their key order. `JSONSerialization` sorts or shuffles keys,
/// but the order of the structured-output schema decides the order Claude writes the fields in,
/// and the panel streams them in that order: translation first, explanation last.
indirect enum JSONValue: Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([(String, JSONValue)])

    static func == (lhs: JSONValue, rhs: JSONValue) -> Bool {
        lhs.serialized() == rhs.serialized()
    }

    /// The value for `key` if this is an object.
    subscript(key: String) -> JSONValue? {
        guard case .object(let pairs) = self else { return nil }
        return pairs.first { $0.0 == key }?.1
    }

    /// Keys in order, if this is an object.
    var keys: [String] {
        guard case .object(let pairs) = self else { return [] }
        return pairs.map(\.0)
    }

    var arrayValue: [JSONValue]? {
        if case .array(let items) = self { return items }
        return nil
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    /// Sets `key` on an object, keeping its place if it's already there. Does nothing to other values.
    mutating func set(_ key: String, _ value: JSONValue) {
        guard case .object(var pairs) = self else { return }
        if let i = pairs.firstIndex(where: { $0.0 == key }) {
            pairs[i].1 = value
        } else {
            pairs.append((key, value))
        }
        self = .object(pairs)
    }

    /// Converts a `JSONSerialization` result. Object keys come out sorted, since their order is lost.
    init(any value: Any) {
        switch value {
        case let s as String:
            self = .string(s)
        case let n as NSNumber:
            self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
        case let items as [Any]:
            self = .array(items.map(JSONValue.init(any:)))
        case let dict as [String: Any]:
            self = .object(dict.keys.sorted().map { ($0, JSONValue(any: dict[$0]!)) })
        default:
            self = .null
        }
    }

    /// Parses JSON text. Nil if it isn't valid JSON.
    init?(parsing text: String) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) else {
            return nil
        }
        self.init(any: object)
    }

    func serialized() -> String {
        var out = ""
        write(to: &out)
        return out
    }

    private func write(to out: inout String) {
        switch self {
        case .string(let s): Self.writeString(s, to: &out)
        case .number(let n):
            if n.rounded() == n, abs(n) < 1e15 { out += String(Int64(n)) } else { out += String(n) }
        case .bool(let b): out += b ? "true" : "false"
        case .null: out += "null"
        case .array(let items):
            out += "["
            for (i, item) in items.enumerated() {
                if i > 0 { out += "," }
                item.write(to: &out)
            }
            out += "]"
        case .object(let pairs):
            out += "{"
            for (i, (key, value)) in pairs.enumerated() {
                if i > 0 { out += "," }
                Self.writeString(key, to: &out)
                out += ":"
                value.write(to: &out)
            }
            out += "}"
        }
    }

    private static func writeString(_ s: String, to out: inout String) {
        out += "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
                     ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }
    init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    /// Dictionary literals keep the order they're written in.
    init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(elements) }
}

/// Makes a half-received JSON document parseable, so a streamed answer can be shown as it arrives.
/// A string value that's still being written is closed where it stops ("Hel" → "Hel"); a key or
/// number that's still being written is dropped; open objects and arrays are closed.
enum PartialJSON {
    static func complete(_ text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        let chars = Array(text[start...].unicodeScalars)

        enum Container { case object(expectingKey: Bool), array }
        var stack: [Container] = []
        // The last point where cutting the text and closing the containers gives valid JSON.
        var checkpoint: (end: Int, closers: String)? = nil
        var inString = false
        var stringIsKey = false
        var escapeStart: Int? = nil   // index of a backslash whose escape isn't finished yet
        var unicodeDigitsLeft = 0

        func closers(_ stack: [Container]) -> String {
            String(stack.reversed().map { if case .array = $0 { "]" } else { "}" } })
        }

        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inString {
                if let _ = escapeStart {
                    if unicodeDigitsLeft > 0 {
                        unicodeDigitsLeft -= 1
                        if unicodeDigitsLeft == 0 { escapeStart = nil }
                    } else if c == "u" {
                        unicodeDigitsLeft = 4
                    } else {
                        escapeStart = nil
                    }
                } else if c == "\\" {
                    escapeStart = i
                } else if c == "\"" {
                    inString = false
                    if !stringIsKey { checkpoint = (i + 1, closers(stack)) }
                }
                i += 1
                continue
            }
            switch c {
            case "{":
                stack.append(.object(expectingKey: true))
                checkpoint = (i + 1, closers(stack))
            case "[":
                stack.append(.array)
                checkpoint = (i + 1, closers(stack))
            case "}", "]":
                guard !stack.isEmpty else { return nil }
                stack.removeLast()
                checkpoint = (i + 1, closers(stack))
                if stack.isEmpty {
                    // The document is complete.
                    return String(String.UnicodeScalarView(chars[...i]))
                }
            case ":":
                if case .object = stack.last { stack[stack.count - 1] = .object(expectingKey: false) }
            case ",":
                // Whatever came before the comma (a number, true, null) is complete.
                checkpoint = (i, closers(stack))
                if case .object = stack.last { stack[stack.count - 1] = .object(expectingKey: true) }
            case "\"":
                inString = true
                if case .object(let expectingKey) = stack.last { stringIsKey = expectingKey } else { stringIsKey = false }
            default:
                break
            }
            i += 1
        }

        if inString && !stringIsKey {
            // Close the string value where it stops, leaving out an unfinished escape.
            let end = escapeStart ?? chars.count
            return String(String.UnicodeScalarView(chars[..<end])) + "\"" + closers(stack)
        }
        guard let checkpoint else { return nil }
        return String(String.UnicodeScalarView(chars[..<checkpoint.end])) + checkpoint.closers
    }
}
