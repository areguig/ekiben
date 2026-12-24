import CryptoKit
import Foundation

/// Everything Ekiben keeps, as plain files an agent or a person can read and edit:
/// widgets/<id>.json, scripts/ (written by presets and agents), state/<id>.json (pushed state), approvals.json, token.
public struct Paths: Sendable {
    public let root: URL
    public var widgets: URL { root.appending(path: "widgets") }
    public var scripts: URL { root.appending(path: "scripts") }
    public var state: URL { root.appending(path: "state") }
    public var approvals: URL { root.appending(path: "approvals.json") }
    public var token: URL { root.appending(path: "token") }

    public init(root: URL) { self.root = root }

    public static var standard: Paths {
        if let custom = ProcessInfo.processInfo.environment["EKIBEN_HOME"] { return Paths(root: URL(fileURLWithPath: custom)) }
        return Paths(root: FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/ekiben"))
    }

    public func create() throws {
        for folder in [root, widgets, scripts, state] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    /// The bearer token for MCP and POST /state, made on first use, readable only by the user.
    public func readToken() throws -> String {
        if let text = try? String(contentsOf: token, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text
        }
        try create()
        let value = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.map { String(format: "%02x", $0) }.joined()
        try Data(value.utf8).write(to: token, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: token.path)
        return value
    }
}

/// A widget file that can't be used, and why.
public struct Broken: Sendable, Equatable {
    public let file: String
    public let problem: String
}

public struct WidgetStore: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    public func load() -> (widgets: [Widget], broken: [Broken]) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var widgets: [Widget] = []
        var broken: [Broken] = []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "json" {
            do {
                let widget = try JSONDecoder().decode(Widget.self, from: Data(contentsOf: file))
                let problems = widget.problems()
                    + (widget.id == file.deletingPathExtension().lastPathComponent ? [] : ["id \"\(widget.id)\" must match the file name"])
                if problems.isEmpty { widgets.append(widget) } else {
                    broken.append(Broken(file: file.lastPathComponent, problem: problems.joined(separator: "; ")))
                }
            } catch {
                broken.append(Broken(file: file.lastPathComponent, problem: Self.describe(error)))
            }
        }
        widgets.sort { ($0.order ?? 1000, $0.id) < ($1.order ?? 1000, $1.id) }
        return (widgets, broken)
    }

    public func get(_ id: String) -> Widget? {
        guard let data = try? Data(contentsOf: file(id)) else { return nil }
        return try? JSONDecoder().decode(Widget.self, from: data)
    }

    /// Checked first; nothing is written when something is wrong.
    public func save(_ widget: Widget) throws {
        let problems = widget.problems()
        guard problems.isEmpty else { throw StoreError.invalid(problems) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encoder.encode(widget).write(to: file(widget.id), options: .atomic)
    }

    public func delete(_ id: String) throws {
        guard get(id) != nil else { throw StoreError.notFound(id) }
        try FileManager.default.removeItem(at: file(id))
    }

    func file(_ id: String) -> URL { folder.appending(path: "\(id).json") }

    /// A fingerprint of the folder, to notice edits made by hand or by an agent.
    public func fingerprint() -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.sorted { $0.path < $1.path }.map { url in
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return "\(url.lastPathComponent)@\(date.timeIntervalSince1970)"
        }.joined(separator: "|")
    }

    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    public static func describe(_ error: Error) -> String {
        switch error {
        case let DecodingError.keyNotFound(key, context):
            return "missing \(path(context.codingPath + [key]))"
        case let DecodingError.typeMismatch(type, context):
            if let key = context.codingPath.last(where: { $0.intValue == nil })?.stringValue, let allowed = Choices.allowed(key),
               context.codingPath.last?.intValue == nil || key == "when" {
                return "\(path(context.codingPath)): expected a string, one of \(allowed.joined(separator: ", "))"
            }
            return "\(path(context.codingPath)): expected \(type)"
        case let DecodingError.valueNotFound(_, context):
            return "\(path(context.codingPath)): missing value"
        case let DecodingError.dataCorrupted(context):
            guard !context.codingPath.isEmpty else { return "not valid JSON" }
            // A word outside an enum ("Cannot initialize Accent from invalid String value indigo"): name the field's choices.
            if let key = context.codingPath.last(where: { $0.intValue == nil })?.stringValue, let allowed = Choices.allowed(key),
               let range = context.debugDescription.range(of: "invalid String value ") {
                return "\(path(context.codingPath)): " + Choices.notAllowed(String(context.debugDescription[range.upperBound...]), allowed)
            }
            return "\(path(context.codingPath)): \(context.debugDescription)"
        default:
            return error.localizedDescription
        }
    }

    static func path(_ keys: [CodingKey]) -> String {
        keys.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".").replacingOccurrences(of: ".[", with: "[")
    }
}

public enum StoreError: Error, LocalizedError, Equatable {
    case invalid([String])
    case notFound(String)

    public var errorDescription: String? {
        switch self {
        case let .invalid(problems): problems.joined(separator: "\n")
        case let .notFound(id): "No widget \(id)"
        }
    }
}

/// Pushed state survives a restart.
public struct StateStore: Sendable {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    /// Notes are tied to the exact stored bytes, so a hand edit cannot inherit an old warning.
    public func save(_ id: String, _ output: Output, shortened: [String] = []) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try WidgetStore.encoder.encode(output)
            let notes = folder.appending(path: ".warnings")
            // Write metadata first: readers of the old output ignore a mismatching digest.
            // Diagnostic storage must never prevent the actual pushed state from being saved.
            let metadata = WarningNotes(digest: Self.digest(data), shortened: shortened)
            do {
                try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
                try WidgetStore.encoder.encode(metadata).write(to: notes.appending(path: "\(id).json"), options: .atomic)
            } catch { try? FileManager.default.removeItem(at: notes.appending(path: "\(id).json")) }
            try data.write(to: folder.appending(path: "\(id).json"), options: .atomic)
        } catch { /* Pushed state keeps the existing best-effort save behaviour. */ }
    }

    /// What reading `state/<id>.json` found. A file written by a script, an agent or by hand goes through the same
    /// checker as pushed output, so what is accepted when pushed is accepted after a restart too.
    public enum Read: Equatable, Sendable {
        /// Nobody has pushed yet.
        case missing
        /// The file is there but couldn't be read.
        case unreadable(String)
        /// Not valid schema v1: the problems, each naming the file and the field.
        case invalid([String])
        case output(CheckedOutput)
    }

    public func load(_ id: String) -> Output? { loadChecked(id)?.output }

    public func loadChecked(_ id: String) -> CheckedOutput? {
        if case let .output(checked) = read(id) { checked } else { nil }
    }

    public func read(_ id: String) -> Read {
        let file = folder.appending(path: "\(id).json")
        let data: Data
        do { data = try Data(contentsOf: file) } catch {
            if (error as NSError).domain == NSCocoaErrorDomain, (error as NSError).code == NSFileReadNoSuchFileError { return .missing }
            return .unreadable("state/\(id).json can't be read: \((error as NSError).localizedFailureReason ?? error.localizedDescription)")
        }
        // Bytes Ekiben saved itself (their digest matches the notes saved with them) were checked when pushed: read
        // them as saved, with their notes, so state from an older version (a long number kept as text) reads the same
        // after an upgrade. Anything written or edited elsewhere goes through the checker and reports its own notes.
        // Every version since 1.0 writes the notes with the state. Without them (their write failed) the file can't be
        // told from one written elsewhere, so it is checked too: a number of 1e24 or more an older version kept as
        // text then shows shortened, with a note, until the next push saves it again.
        let notes = folder.appending(path: ".warnings/\(id).json")
        let metadata = (try? Data(contentsOf: notes)).flatMap { try? JSONDecoder().decode(WarningNotes.self, from: $0) }
        if let metadata, metadata.digest == Self.digest(data), var saved = try? JSONDecoder().decode(Output.self, from: data) {
            // Versions before 1.3 saved blank text.
            saved.dropBlankText()
            return .output(CheckedOutput(output: saved, shortened: metadata.shortened))
        }
        switch Output.check(data) {
        case let .failure(errors): return .invalid(errors.problems.map { "state/\(id).json: \($0)" })
        case let .success(checked): return .output(checked)
        }
    }

    private struct WarningNotes: Codable {
        let digest: String
        let shortened: [String]
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
