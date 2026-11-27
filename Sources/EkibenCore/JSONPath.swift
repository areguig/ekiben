import Foundation

/// The small JSONPath subset that mapping needs: `$.a.b[0].c`, and text templates like `"{$.speed} tok/s"`.
public enum JSONPath {
    /// The value at `path` in a parsed JSON document, or nil.
    public static func value(_ path: String, in document: Any) -> Any? {
        guard path.hasPrefix("$") else { return nil }
        var current: Any? = document
        for step in steps(String(path.dropFirst())) {
            switch step {
            case let .key(key): current = (current as? [String: Any])?[key]
            case let .index(i):
                guard let list = current as? [Any] else { return nil }
                let index = i < 0 ? list.count + i : i
                current = list.indices.contains(index) ? list[index] : nil
            }
            if current == nil { return nil }
        }
        return current is NSNull ? nil : current
    }

    /// A mapping expression: a bare path gives the value itself (number, string, bool); anything else is a
    /// template where each `{$.path}` is replaced by its value as text.
    public static func evaluate(_ expression: String, in document: Any) -> Any? {
        if expression.hasPrefix("$"), !expression.contains("{") { return value(expression, in: document) }
        var result = ""
        var rest = Substring(expression)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            result += rest[..<open]
            let path = String(rest[rest.index(after: open)..<close])
            guard let found = value(path, in: document) else { return nil }
            result += text(found)
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }

    public static func text(_ value: Any) -> String {
        switch value {
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): n.boolValue ? "true" : "false"
        case let n as NSNumber: Output.format(n.doubleValue)
        case let s as String: s
        default: String(describing: value)
        }
    }

    enum Step: Equatable { case key(String), index(Int) }

    static func steps(_ path: String) -> [Step] {
        var out: [Step] = []
        var key = ""
        var chars = path.makeIterator()
        func flush() { if !key.isEmpty { out.append(.key(key)); key = "" } }
        while let c = chars.next() {
            switch c {
            case ".": flush()
            case "[":
                flush()
                var inside = ""
                while let d = chars.next(), d != "]" { inside.append(d) }
                if let i = Int(inside) { out.append(.index(i)) } else { out.append(.key(inside.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")))) }
            default: key.append(c)
            }
        }
        flush()
        return out
    }
}
