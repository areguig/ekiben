import Darwin
import Foundation

public enum InboxSeverity: String, Codable, Sendable, CaseIterable { case info, success, warning, error }

public struct InboxReport: Codable, Sendable, Equatable {
    public var title: String
    public var body: String?
    public var severity: InboxSeverity
    public var source: String?
    public var widgetID: String?
    public var link: String?
    public var dedupKey: String?

    public init(title: String, body: String? = nil, severity: InboxSeverity = .info, source: String? = nil,
                widgetID: String? = nil, link: String? = nil, dedupKey: String? = nil) {
        self.title = title; self.body = body; self.severity = severity; self.source = source
        self.widgetID = widgetID; self.link = link; self.dedupKey = dedupKey
    }

    enum CodingKeys: String, CodingKey { case title, body, severity, source, widgetID, link, dedupKey }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        body = try c.decodeIfPresent(String.self, forKey: .body)
        severity = try c.decodeIfPresent(InboxSeverity.self, forKey: .severity) ?? .info
        source = try c.decodeIfPresent(String.self, forKey: .source)
        widgetID = try c.decodeIfPresent(String.self, forKey: .widgetID)
        link = try c.decodeIfPresent(String.self, forKey: .link)
        dedupKey = try c.decodeIfPresent(String.self, forKey: .dedupKey)
    }

    public func problems() -> [String] {
        var errors: [String] = []
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 120 || title.utf8.count > 480 { errors.append("title: 1…120 characters") }
        for (name, value, limit) in [("body", body, 4000), ("source", source, 80), ("widgetID", widgetID, 80), ("dedupKey", dedupKey, 160)] {
            if let value, (value.count > limit || value.utf8.count > limit * 4) { errors.append("\(name): at most \(limit) characters") }
        }
        if let dedupKey, dedupKey.isEmpty { errors.append("dedupKey: must not be empty") }
        if let link {
            guard link.count <= 2048, link.utf8.count <= 8192, let url = URLComponents(string: link),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else {
                return errors + ["link: an http(s) URL without embedded credentials, at most 2048 characters"]
            }
        }
        return errors
    }
}

public struct InboxItem: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let report: InboxReport
    public let receivedAt: Date
    public var readAt: Date?
}

public struct InboxPage: Codable, Sendable {
    public let items: [InboxItem]
    public let nextCursor: String?
}

/// One writer shared by the GUI, MCP and HTTP; malformed persisted data is never silently overwritten.
public actor InboxStore {
    private let file: URL
    private var items: [InboxItem]?
    public static let retainedLimit = 1000
    private struct Cursor: Codable { let date: Date; let id: UUID }
    private struct Document: Codable { let version: Int; let items: [InboxItem] }

    public init(paths: Paths) { file = paths.root.appending(path: "inbox.json") }

    public func report(_ report: InboxReport) throws -> (item: InboxItem, created: Bool) {
        let problems = report.problems()
        guard problems.isEmpty else { throw StoreError.invalid(problems) }
        var current = try load()
        if let key = report.dedupKey, let existing = current.first(where: { $0.report.dedupKey == key && ($0.report.source ?? "") == (report.source ?? "") }) {
            return (existing, false)
        }
        let item = InboxItem(id: UUID(), report: report, receivedAt: Date(), readAt: nil)
        current.append(item)
        current.sort(by: Self.newer)
        current = Array(current.prefix(Self.retainedLimit))
        try save(current)
        return (item, true)
    }

    public func page(limit: Int = 50, cursor: String? = nil) throws -> InboxPage {
        guard (1...50).contains(limit) else { throw StoreError.invalid(["limit: 1…50"]) }
        var current = try load()
        if let cursor {
            guard cursor.count <= 256, let data = Data(base64Encoded: cursor),
                  let point = try? JSONDecoder().decode(Cursor.self, from: data), point.date.timeIntervalSince1970.isFinite else {
                throw StoreError.invalid(["cursor: invalid"])
            }
            current = current.filter { $0.receivedAt < point.date || ($0.receivedAt == point.date && $0.id.uuidString < point.id.uuidString) }
        }
        let page = Array(current.prefix(limit))
        let next: String?
        if current.count > limit, let last = page.last {
            next = try JSONEncoder().encode(Cursor(date: last.receivedAt, id: last.id)).base64EncodedString()
        } else { next = nil }
        return InboxPage(items: page, nextCursor: next)
    }

    public func snapshot() throws -> (page: InboxPage, unreadCount: Int) {
        (try page(), try unreadCount())
    }

    public func unreadCount() throws -> Int { try load().filter { $0.readAt == nil }.count }
    public func markRead(_ id: UUID) throws {
        var current = try load()
        guard let index = current.firstIndex(where: { $0.id == id }), current[index].readAt == nil else { return }
        current[index].readAt = Date()
        try save(current)
    }
    public func markAllRead() throws {
        var current = try load()
        let now = Date()
        for index in current.indices where current[index].readAt == nil { current[index].readAt = now }
        try save(current)
    }
    public func remove(_ id: UUID) throws { try save(load().filter { $0.id != id }) }

    private static func newer(_ a: InboxItem, _ b: InboxItem) -> Bool {
        a.receivedAt == b.receivedAt ? a.id.uuidString > b.id.uuidString : a.receivedAt > b.receivedAt
    }
    private func load() throws -> [InboxItem] {
        if let items { return items }
        guard FileManager.default.fileExists(atPath: file.path) else { items = []; return [] }
        let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
        guard values.isSymbolicLink != true, (values.fileSize ?? Int.max) <= 64 << 20 else { throw StoreError.invalid(["Inbox file is a symlink or too large"]) }
        let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: file))
        guard document.version == 1, document.items.count <= Self.retainedLimit,
              Set(document.items.map(\.id)).count == document.items.count,
              document.items.allSatisfy({ $0.report.problems().isEmpty && $0.receivedAt.timeIntervalSince1970.isFinite }) else {
            throw StoreError.invalid(["Inbox file has an unsupported format or invalid items"])
        }
        let sorted = document.items.sorted(by: Self.newer)
        items = sorted
        return sorted
    }
    private func save(_ current: [InboxItem]) throws {
        let data = try JSONEncoder().encode(Document(version: 1, items: current))
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = file.deletingLastPathComponent().appending(path: ".inbox-\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw StoreError.invalid(["Cannot write Inbox file"])
        }
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard rename(temporary.path, file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        items = current
    }
}
