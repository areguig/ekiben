import CryptoKit
import Foundation

/// A command runs only after the user approved it, and only while it is exactly what was approved:
/// the argv and the content of every file it names (the program and, say, the script an interpreter runs).
/// An agent can write any widget; it can't make one run code by itself.
public struct Approvals: Sendable {
    public let file: URL

    public init(file: URL) { self.file = file }

    public struct Entry: Codable, Sendable, Equatable {
        public var command: [String]
        public var fingerprint: String
        public var approved: Date
    }

    public enum Verdict: Sendable, Equatable {
        case approved
        /// Never approved (`changed` false) or changed since.
        case needed(changed: Bool)
        case missing(String)
    }

    /// The key of a widget's source ("<id>") or of one of its actions ("<id>/<action>").
    public static func key(_ widget: String, action: String? = nil) -> String {
        action.map { "\(widget)/\($0)" } ?? widget
    }

    public func verdict(_ key: String, command: [String], path: String, credentialReferences: [String: String] = [:]) -> Verdict {
        guard let fingerprint = Self.fingerprint(command, path: path, credentialReferences: credentialReferences) else {
            return .missing("can't find \(command.first ?? "") on PATH")
        }
        guard let entry = load()[key] else { return .needed(changed: false) }
        return entry.fingerprint == fingerprint ? .approved : .needed(changed: true)
    }

    public func approve(_ key: String, command: [String], path: String, credentialReferences: [String: String] = [:]) throws {
        guard let fingerprint = Self.fingerprint(command, path: path, credentialReferences: credentialReferences) else { throw StoreError.notFound(command.first ?? "") }
        var all = load()
        all[key] = Entry(command: command, fingerprint: fingerprint, approved: Date())
        try save(all)
    }

    public func revoke(widget: String) {
        var all = load()
        all = all.filter { $0.key != widget && !$0.key.hasPrefix("\(widget)/") }
        try? save(all)
    }

    public func load() -> [String: Entry] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([String: Entry].self, from: data)) ?? [:]
    }

    func save(_ all: [String: Entry]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(all).write(to: file, options: .atomic)
    }

    /// sha256 over the argv and the bytes of each argument that is a file. Nil when the program can't be found.
    public static func fingerprint(_ command: [String], path: String, credentialReferences: [String: String] = [:]) -> String? {
        guard let program = command.first, let resolved = Runner.resolve(program, path: path) else { return nil }
        var hasher = SHA256()
        hasher.update(data: Data(resolved.utf8))
        for (i, argument) in command.enumerated() {
            hasher.update(data: Data("\u{0}\(argument)".utf8))
            let file = i == 0 ? resolved : Runner.expand(argument)
            var isDirectory: ObjCBool = false
            if file.hasPrefix("/"), FileManager.default.fileExists(atPath: file, isDirectory: &isDirectory), !isDirectory.boolValue,
               let bytes = FileManager.default.contents(atPath: file) {
                hasher.update(data: bytes)
            }
        }
        for (name, reference) in credentialReferences.sorted(by: { $0.key < $1.key }) {
            hasher.update(data: Data("\u{0}credential-reference\u{0}\(name)\u{0}\(reference)".utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// "9f3c…a41e", for showing.
    public static func short(_ fingerprint: String) -> String {
        "\(fingerprint.prefix(4))…\(fingerprint.suffix(4))"
    }
}
