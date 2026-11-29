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
        /// One hash per part (see `parts`), so a changed approval can say what changed. Missing in older files.
        public var parts: [String: String]?
    }

    public enum Verdict: Sendable, Equatable {
        case approved
        /// Never approved (`changed` false) or changed since; `what` names the changed parts ("~/scripts/x.sh"),
        /// empty when unknown (approved before parts were recorded).
        case needed(changed: Bool, what: [String] = [])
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
        guard entry.fingerprint != fingerprint else { return .approved }
        guard let before = entry.parts else { return .needed(changed: true) }
        let now = Self.parts(command, path: path, credentialReferences: credentialReferences)
        let what = now.keys.filter { before[$0] != now[$0] } + before.keys.filter { now[$0] == nil }
        return .needed(changed: true, what: Self.ordered(Set(what), command: command))
    }

    /// Files first, in argv order, then the command line, then the key references.
    private static func ordered(_ parts: Set<String>, command: [String]) -> [String] {
        command.filter(parts.contains).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            + [Self.commandPart, Self.credentialsPart].filter(parts.contains)
    }

    public static let commandPart = "the command line"
    public static let credentialsPart = "its Keychain references"

    /// What the fingerprint covers, hashed one by one: each file argument (named as written), the argv with the
    /// resolved program, and the credential references.
    static func parts(_ command: [String], path: String, credentialReferences: [String: String]) -> [String: String] {
        func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        var parts: [String: String] = [:]
        let resolved = command.first.flatMap { Runner.resolve($0, path: path) } ?? ""
        parts[commandPart] = hash(Data(([resolved] + command).joined(separator: "\u{0}").utf8))
        for (i, argument) in command.enumerated() {
            let file = i == 0 ? resolved : Runner.expand(argument)
            var isDirectory: ObjCBool = false
            if file.hasPrefix("/"), FileManager.default.fileExists(atPath: file, isDirectory: &isDirectory), !isDirectory.boolValue,
               let bytes = FileManager.default.contents(atPath: file) {
                parts[argument] = hash(bytes)
            }
        }
        let references = credentialReferences.sorted { $0.key < $1.key }.map { "\($0.key)\u{0}\($0.value)" }
        parts[credentialsPart] = hash(Data(references.joined(separator: "\u{0}").utf8))
        return parts
    }

    public func approve(_ key: String, command: [String], path: String, credentialReferences: [String: String] = [:]) throws {
        guard let fingerprint = Self.fingerprint(command, path: path, credentialReferences: credentialReferences) else { throw StoreError.notFound(command.first ?? "") }
        var all = load()
        all[key] = Entry(command: command, fingerprint: fingerprint, approved: Date(),
                         parts: Self.parts(command, path: path, credentialReferences: credentialReferences))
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
