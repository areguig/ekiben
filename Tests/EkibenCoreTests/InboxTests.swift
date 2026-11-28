import Foundation
import Testing
@testable import EkibenCore

@Suite struct InboxTests {
    func paths() -> Paths { Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-inbox-\(UUID().uuidString)")) }

    @Test func persistsPrivatelyAndDedupDoesNotResetReadState() async throws {
        let paths = paths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = InboxStore(paths: paths)
        let report = InboxReport(title: "Build finished", severity: .success, source: "test", dedupKey: "build-1")
        let first = try await store.report(report)
        #expect(first.created)
        try await store.markRead(first.item.id)
        let restarted = InboxStore(paths: paths)
        let duplicate = try await restarted.report(report)
        #expect(!duplicate.created)
        #expect(duplicate.item.id == first.item.id)
        #expect(duplicate.item.readAt != nil)
        #expect(try await restarted.unreadCount() == 0)
        #expect(try await restarted.report(InboxReport(title: "Different source", source: "other", dedupKey: "build-1")).created)
        let mode = try FileManager.default.attributesOfItem(atPath: paths.root.appending(path: "inbox.json").path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }

    @Test func pagingStaysStableAcrossNewArrivalsAndDeletes() async throws {
        let paths = paths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = InboxStore(paths: paths)
        for number in 0..<5 { _ = try await store.report(InboxReport(title: "\(number)")) }
        let first = try await store.page(limit: 2)
        #expect(first.items.map(\.report.title) == ["4", "3"])
        _ = try await store.report(InboxReport(title: "New"))
        try await store.remove(first.items.last!.id)
        let second = try await store.page(limit: 2, cursor: first.nextCursor)
        #expect(second.items.map(\.report.title) == ["2", "1"])
        try await store.markAllRead()
        #expect(try await store.unreadCount() == 0)
    }

    @Test func concurrentDedupHasExactlyOneCreatedItem() async throws {
        let paths = paths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = InboxStore(paths: paths)
        let created = try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 0..<20 { group.addTask { try await store.report(InboxReport(title: "One", dedupKey: "same")).created } }
            var count = 0
            for try await value in group where value { count += 1 }
            return count
        }
        #expect(created == 1)
        #expect(try await store.page().items.count == 1)
    }

    @Test func retentionAndPageLimitsStayBounded() async throws {
        let paths = paths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = InboxStore(paths: paths)
        for number in 0...InboxStore.retainedLimit { _ = try await store.report(InboxReport(title: "Item \(number)")) }
        #expect(try await store.unreadCount() == InboxStore.retainedLimit)
        var cursor: String?
        var titles: [String] = []
        repeat {
            let page = try await store.page(cursor: cursor)
            #expect(page.items.count <= 50)
            titles += page.items.map(\.report.title)
            cursor = page.nextCursor
        } while cursor != nil
        #expect(titles.count == InboxStore.retainedLimit)
        #expect(!titles.contains("Item 0"))
        await #expect(throws: (any Error).self) { try await store.page(limit: 51) }
        await #expect(throws: (any Error).self) { try await store.page(cursor: "bad-cursor") }
    }

    @Test func validatesReportsAndNeverOverwritesCorruptStorage() async throws {
        let report = try JSONDecoder().decode(InboxReport.self, from: Data(#"{"title":"Hello"}"#.utf8))
        #expect(report.severity == .info)
        #expect(!InboxReport(title: " ").problems().isEmpty)
        #expect(!InboxReport(title: "Hello", link: "ekiben://refresh/all").problems().isEmpty)
        #expect(!InboxReport(title: "Hello", link: "https://user:pass@example.com").problems().isEmpty)
        #expect(!InboxReport(title: "Hello", body: String(repeating: "x", count: 4001)).problems().isEmpty)
        let paths = paths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.create()
        let file = paths.root.appending(path: "inbox.json")
        let bad = Data("broken".utf8)
        try bad.write(to: file)
        let store = InboxStore(paths: paths)
        await #expect(throws: (any Error).self) { try await store.report(report) }
        #expect(try Data(contentsOf: file) == bad)
    }
}
