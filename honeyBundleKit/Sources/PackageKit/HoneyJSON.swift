import Foundation

/// A JSON object whose key order is preserved exactly as written.
///
/// Plain `Dictionary<String, Any>` (and the `Codable` structs built on
/// it) lose insertion order — and unknown keys — on a round-trip. The
/// schema codec (§4.2) keeps every entry in written sequence so
/// `schema.json` survives open → edit → save unchanged apart from
/// real edits.
public struct JSONObject: Equatable, Sendable {
    /// Key/value pairs in written order. Duplicate keys are kept as
    /// written (lookups see the first occurrence).
    public var pairs: [(String, HoneyJSONValue)]

    public init(pairs: [(String, HoneyJSONValue)] = []) {
        self.pairs = pairs
    }

    public static func == (lhs: JSONObject, rhs: JSONObject) -> Bool {
        guard lhs.pairs.count == rhs.pairs.count else { return false }
        return zip(lhs.pairs, rhs.pairs).allSatisfy { pair in
            pair.0.0 == pair.1.0 && pair.0.1 == pair.1.1
        }
    }

    /// First value for `key`, if present.
    public func lookup(_ key: String) -> HoneyJSONValue? {
        pairs.first { $0.0 == key }?.1
    }

    /// Replace the first `key` in place (keeping its position) or
    /// append when absent.
    public mutating func set(_ key: String, value: HoneyJSONValue) {
        if let index = pairs.firstIndex(where: { $0.0 == key }) {
            pairs[index].1 = value
        } else {
            pairs.append((key, value))
        }
    }

    /// Remove all occurrences of `key`.
    public mutating func remove(_ key: String) {
        pairs.removeAll { $0.0 == key }
    }
}

/// One JSON value, in the tree form `schema.json` is stored as.
public enum HoneyJSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case integer(Int)
    case double(Double)
    case string(String)
    case array([HoneyJSONValue])
    case object(JSONObject)

    public var objectValue: JSONObject? {
        guard case .object(let object) = self else { return nil }
        return object
    }

    public var arrayValue: [HoneyJSONValue]? {
        guard case .array(let array) = self else { return nil }
        return array
    }

    public var stringValue: String? {
        guard case .string(let string) = self else { return nil }
        return string
    }

    public var intValue: Int? {
        guard case .integer(let integer) = self else { return nil }
        return integer
    }

    public var boolValue: Bool? {
        guard case .bool(let bool) = self else { return nil }
        return bool
    }

    public func lookup(_ key: String) -> HoneyJSONValue? {
        objectValue?.lookup(key)
    }

    public func string(_ key: String) -> String? { lookup(key)?.stringValue }
    public func int(_ key: String) -> Int? { lookup(key)?.intValue }
    public func bool(_ key: String) -> Bool? { lookup(key)?.boolValue }
    public func array(_ key: String) -> [HoneyJSONValue]? { lookup(key)?.arrayValue }
    public func object(_ key: String) -> JSONObject? { lookup(key)?.objectValue }

    /// Replace `key` in place (preserving its position) or append it,
    /// and return the updated value. No-op on non-objects.
    public func setting(_ key: String, to value: HoneyJSONValue) -> HoneyJSONValue {
        guard case .object(var object) = self else { return self }
        object.set(key, value: value)
        return .object(object)
    }
}

public enum HoneyJSONError: LocalizedError, Equatable {
    case parse(String)
    case trailingContent

    public var errorDescription: String? {
        switch self {
        case .parse(let message): return "JSON parse error: \(message)"
        case .trailingContent: return "Unexpected content after JSON value"
        }
    }
}

/// Order-preserving JSON reader/writer for `schema.json` (§4.2).
/// A small recursive-descent parser: it keeps object key order and
/// duplicate keys, unlike `JSONSerialization` into a dictionary.
public enum HoneyJSON {
    public static func parse(_ data: Data) throws -> HoneyJSONValue {
        var parser = Parser(bytes: [UInt8](data))
        return try parser.parseTopLevel()
    }

    public static func parse(_ text: String) throws -> HoneyJSONValue {
        try parse(Data(text.utf8))
    }

    /// Pretty-printed (two-space indent) with key order preserved.
    public static func serialize(_ value: HoneyJSONValue) -> Data {
        Data(serialize(value, indent: 0).utf8)
    }

    private static func serialize(_ value: HoneyJSONValue, indent: Int) -> String {
        let pad = String(repeating: " ", count: indent)
        let childPad = String(repeating: " ", count: indent + 2)
        switch value {
        case .null: return "null"
        case .bool(let flag): return flag ? "true" : "false"
        case .integer(let integer): return String(integer)
        case .double(let number): return String(describing: number)
        case .string(let string): return escape(string)
        case .array(let array):
            if array.isEmpty { return "[]" }
            let items = array.map { childPad + serialize($0, indent: indent + 2) }
            return "[\n" + items.joined(separator: ",\n") + "\n" + pad + "]"
        case .object(let object):
            if object.pairs.isEmpty { return "{}" }
            let items = object.pairs.map {
                childPad + escape($0.0) + ": " + serialize($0.1, indent: indent + 2)
            }
            return "{\n" + items.joined(separator: ",\n") + "\n" + pad + "}"
        }
    }

    static func escape(_ string: String) -> String {
        var result = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case "\u{08}": result += "\\b"
            case "\u{0C}": result += "\\f"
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

private struct Parser {
    let bytes: [UInt8]
    var index = 0

    func peek() -> UInt8? { index < bytes.count ? bytes[index] : nil }

    mutating func parseTopLevel() throws -> HoneyJSONValue {
        skipWhitespace()
        let value = try parseValue(depth: 0)
        skipWhitespace()
        if index != bytes.count { throw HoneyJSONError.trailingContent }
        return value
    }

    mutating func skipWhitespace() {
        while let byte = peek(), byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D {
            index += 1
        }
    }

    mutating func parseValue(depth: Int) throws -> HoneyJSONValue {
        guard depth < 512 else { throw HoneyJSONError.parse("nesting too deep") }
        skipWhitespace()
        guard let byte = peek() else { throw HoneyJSONError.parse("unexpected end of input") }
        switch byte {
        case 0x7B: return try parseObject(depth: depth) // {
        case 0x5B: return try parseArray(depth: depth) // [
        case 0x22: return .string(try parseString()) // "
        case 0x74: return try parseLiteral("true", .bool(true)) // t
        case 0x66: return try parseLiteral("false", .bool(false)) // f
        case 0x6E: return try parseLiteral("null", .null) // n
        default: return try parseNumber()
        }
    }

    mutating func parseLiteral(_ word: String, _ value: HoneyJSONValue) throws -> HoneyJSONValue {
        guard bytes[index..<min(index + word.count, bytes.count)]
                .elementsEqual(word.utf8) else {
            throw HoneyJSONError.parse("invalid literal at offset \(index)")
        }
        index += word.count
        return value
    }

    mutating func parseObject(depth: Int) throws -> HoneyJSONValue {
        index += 1 // {
        skipWhitespace()
        var pairs: [(String, HoneyJSONValue)] = []
        if peek() == 0x7D { index += 1; return .object(JSONObject(pairs: pairs)) } // }
        while true {
            skipWhitespace()
            guard peek() == 0x22 else { throw HoneyJSONError.parse("expected object key at offset \(index)") }
            let key = try parseString()
            skipWhitespace()
            guard peek() == 0x3A else { throw HoneyJSONError.parse("expected ':' at offset \(index)") }
            index += 1
            let value = try parseValue(depth: depth + 1)
            pairs.append((key, value))
            skipWhitespace()
            switch peek() {
            case 0x2C: index += 1 // ,
            case 0x7D: index += 1; return .object(JSONObject(pairs: pairs)) // }
            default: throw HoneyJSONError.parse("expected ',' or '}' at offset \(index)")
            }
        }
    }

    mutating func parseArray(depth: Int) throws -> HoneyJSONValue {
        index += 1 // [
        skipWhitespace()
        var values: [HoneyJSONValue] = []
        if peek() == 0x5D { index += 1; return .array(values) } // ]
        while true {
            values.append(try parseValue(depth: depth + 1))
            skipWhitespace()
            switch peek() {
            case 0x2C: index += 1 // ,
            case 0x5D: index += 1; return .array(values) // ]
            default: throw HoneyJSONError.parse("expected ',' or ']' at offset \(index)")
            }
        }
    }

    mutating func parseString() throws -> String {
        index += 1 // opening quote
        var scalars: [Unicode.Scalar] = []
        while let byte = peek() {
            index += 1
            switch byte {
            case 0x22: return String(String.UnicodeScalarView(scalars))
            case 0x5C: // backslash
                guard let next = peek() else { throw HoneyJSONError.parse("unterminated escape") }
                index += 1
                switch next {
                case 0x22: scalars.append("\"")
                case 0x5C: scalars.append("\\")
                case 0x2F: scalars.append("/")
                case 0x62: scalars.append("\u{08}")
                case 0x66: scalars.append("\u{0C}")
                case 0x6E: scalars.append("\n")
                case 0x72: scalars.append("\r")
                case 0x74: scalars.append("\t")
                case 0x75: // \uXXXX, with surrogate pairs
                    let first = try parseHex4()
                    if (0xD800...0xDBFF).contains(first) {
                        guard peek() == 0x5C else { throw HoneyJSONError.parse("lone high surrogate") }
                        index += 1
                        guard peek() == 0x75 else { throw HoneyJSONError.parse("expected low surrogate") }
                        index += 1
                        let second = try parseHex4()
                        guard (0xDC00...0xDFFF).contains(second) else {
                            throw HoneyJSONError.parse("invalid low surrogate")
                        }
                        let combined = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
                        scalars.append(Unicode.Scalar(combined)!)
                    } else if (0xDC00...0xDFFF).contains(first) {
                        throw HoneyJSONError.parse("lone low surrogate")
                    } else {
                        scalars.append(Unicode.Scalar(first)!)
                    }
                default: throw HoneyJSONError.parse("invalid escape")
                }
            case 0x00...0x1F:
                throw HoneyJSONError.parse("unescaped control character in string")
            default:
                // Reassemble UTF-8 from the raw bytes: advance back and
                // decode the scalar at this position.
                index -= 1
                let remaining = Array(bytes[index...])
                guard let scalar = String(decoding: remaining, as: UTF8.self)
                        .unicodeScalars.first else {
                    throw HoneyJSONError.parse("invalid UTF-8 in string")
                }
                index += String(String.UnicodeScalarView([scalar])).utf8.count
                scalars.append(scalar)
            }
        }
        throw HoneyJSONError.parse("unterminated string")
    }

    mutating func parseHex4() throws -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<4 {
            guard let byte = peek() else { throw HoneyJSONError.parse("short \\u escape") }
            index += 1
            let digit: UInt32
            switch byte {
            case 0x30...0x39: digit = UInt32(byte - 0x30)
            case 0x61...0x66: digit = UInt32(byte - 0x61) + 10
            case 0x41...0x46: digit = UInt32(byte - 0x41) + 10
            default: throw HoneyJSONError.parse("invalid hex digit in \\u escape")
            }
            value = value * 16 + digit
        }
        return value
    }

    mutating func parseNumber() throws -> HoneyJSONValue {
        let start = index
        if peek() == 0x2D { index += 1 } // -
        var seenDigit = false
        while let byte = peek(), (0x30...0x39).contains(byte) {
            seenDigit = true
            index += 1
        }
        var isFloat = false
        if peek() == 0x2E { // .
            isFloat = true
            index += 1
            while let byte = peek(), (0x30...0x39).contains(byte) { index += 1 }
        }
        if let byte = peek(), byte == 0x65 || byte == 0x45 { // e/E
            isFloat = true
            index += 1
            if let sign = peek(), sign == 0x2B || sign == 0x2D { index += 1 }
            while let byte = peek(), (0x30...0x39).contains(byte) { index += 1 }
        }
        guard seenDigit else { throw HoneyJSONError.parse("invalid number at offset \(start)") }
        let text = String(decoding: bytes[start..<index], as: UTF8.self)
        if isFloat {
            guard let number = Double(text) else { throw HoneyJSONError.parse("invalid number \(text)") }
            return .double(number)
        }
        if let integer = Int(text) { return .integer(integer) }
        guard let number = Double(text) else { throw HoneyJSONError.parse("invalid number \(text)") }
        return .double(number)
    }
}
