import Foundation

/// A `Sendable` JSON AST with convenient typed accessors and pretty-printing.
public enum JSONValue: Sendable, Hashable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case null

    public static func parse(_ string: String) -> JSONValue? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8) else {
            return nil
        }
        return parse(data)
    }

    public static func parse(_ data: Data) -> JSONValue? {
        // ComfyUI sometimes emits NaN / Infinity in unquoted JSON (from Python json.dumps)
        if let raw = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            return fromFoundation(raw)
        }
        if let str = String(data: data, encoding: .utf8) {
            let sanitized = sanitizePythonJSON(str)
            if let sanitizedData = sanitized.data(using: .utf8),
               let raw = try? JSONSerialization.jsonObject(with: sanitizedData, options: [.fragmentsAllowed]) {
                return fromFoundation(raw)
            }
        }
        return nil
    }

    public static func prettyPrint(_ string: String) -> String {
        guard let data = string.data(using: .utf8) else { return string }
        let obj: Any
        if let parsed = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            obj = parsed
        } else if let sanitizedData = sanitizePythonJSON(string).data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: sanitizedData, options: [.fragmentsAllowed]) {
            obj = parsed
        } else {
            return string
        }
        guard let prettyData = try? JSONSerialization.data(
            withJSONObject: obj,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ),
              let pretty = String(data: prettyData, encoding: .utf8) else {
            return string
        }
        return pretty
    }

    /// Replaces bare Python `NaN`, `Infinity`, `-Infinity` literals with `null`.
    private static func sanitizePythonJSON(_ input: String) -> String {
        guard input.contains("NaN") || input.contains("Infinity") else { return input }
        var result = input
        let patterns = [
            (#"(?<=[:,\[\s])-?Infinity(?=[,\]\}\s])"#, "null"),
            (#"(?<=[:,\[\s])NaN(?=[,\]\}\s])"#, "null")
        ]
        for (pattern, replacement) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                result = regex.stringByReplacingMatches(
                    in: result,
                    range: NSRange(result.startIndex..., in: result),
                    withTemplate: replacement
                )
            }
        }
        return result
    }

    private static func fromFoundation(_ any: Any) -> JSONValue {
        switch any {
        case let dict as [String: Any]:
            var out: [String: JSONValue] = [:]
            out.reserveCapacity(dict.count)
            for (k, v) in dict {
                out[k] = fromFoundation(v)
            }
            return .object(out)
        case let arr as [Any]:
            return .array(arr.map(fromFoundation))
        case let str as String:
            return .string(str)
        case let num as NSNumber:
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .bool(num.boolValue)
            }
            let doubleVal = num.doubleValue
            if doubleVal.isFinite && doubleVal == floor(doubleVal) && doubleVal >= Double(Int64.min) && doubleVal <= Double(Int64.max) {
                return .int(num.int64Value)
            }
            return .double(doubleVal)
        default:
            return .null
        }
    }

    // MARK: - Accessors

    public var objectValue: [String: JSONValue]? {
        if case .object(let d) = self { return d }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var intValue: Int64? {
        switch self {
        case .int(let i): return i
        case .double(let d) where d.isFinite && d == floor(d): return Int64(d)
        case .string(let s): return Int64(s)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .string(let s):
            let lower = s.lowercased()
            if lower == "true" { return true }
            if lower == "false" { return false }
            return nil
        default: return nil
        }
    }

    public subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }

    public subscript(index: Int) -> JSONValue? {
        guard let arr = arrayValue, index >= 0, index < arr.count else { return nil }
        return arr[index]
    }

    public var displayString: String {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d):
            let rounded = (d * 10000).rounded() / 10000
            if rounded == rounded.rounded() {
                return String(format: "%.1f", rounded)
            }
            return String(format: "%g", rounded)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .array(let a):
            // ComfyUI link format: ["nodeId", slotIndex]
            if a.count == 2, let nodeId = a[0].stringValue, let slot = a[1].intValue {
                return "→ Node #\(nodeId) [slot \(slot)]"
            }
            return "[\(a.map(\.displayString).joined(separator: ", "))]"
        case .object(let d):
            let pairs = d.keys.sorted().map { "\($0): \(d[$0]?.displayString ?? "")" }
            return "{ \(pairs.joined(separator: ", ")) }"
        }
    }
}
