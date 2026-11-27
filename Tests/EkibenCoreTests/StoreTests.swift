import Foundation
import Testing
@testable import EkibenCore

/// A throwaway Ekiben folder per test.
struct TempHome {
    let paths: Paths

    init() throws {
        paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-tests-\(UUID().uuidString)"))
        try paths.create()
    }

    /// An executable script in the scripts folder.
    func script(_ name: String, _ body: String) throws -> String {
        let url = paths.scripts.appending(path: name)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }
}

@Suite struct StoreTests {
    @Test func savesLoadsAndDeletes() throws {
        let home = try TempHome()
        let store = WidgetStore(folder: home.paths.widgets)
        try store.save(Widget(id: "b", title: "B", source: .push, order: 2))
        try store.save(Widget(id: "a", title: "A", source: .push, order: 1))
        #expect(store.load().widgets.map(\.id) == ["a", "b"])
        try store.delete("a")
        #expect(store.load().widgets.map(\.id) == ["b"])
        #expect(throws: StoreError.notFound("a")) { try store.delete("a") }
    }

    @Test func refusesInvalidWidgetsAndWritesNothing() throws {
        let home = try TempHome()
        let store = WidgetStore(folder: home.paths.widgets)
        #expect(throws: StoreError.self) { try store.save(Widget(id: "x", title: "X", source: .system(metric: "gpu"))) }
        #expect(store.load().widgets.isEmpty)
    }

    @Test func reportsBrokenFiles() throws {
        let home = try TempHome()
        try Data("{nope".utf8).write(to: home.paths.widgets.appending(path: "bad.json"))
        try Data(#"{"id":"other","title":"T","source":{"type":"push"}}"#.utf8).write(to: home.paths.widgets.appending(path: "named.json"))
        let broken = WidgetStore(folder: home.paths.widgets).load().broken
        #expect(broken.map(\.file) == ["bad.json", "named.json"])
        #expect(broken[1].problem.contains("must match the file name"))
    }

    @Test func fingerprintChangesWhenAFileChanges() throws {
        let home = try TempHome()
        let store = WidgetStore(folder: home.paths.widgets)
        let before = store.fingerprint()
        try store.save(Widget(id: "a", title: "A", source: .push))
        #expect(store.fingerprint() != before)
    }

    @Test func tokenIsStableAndPrivate() throws {
        let home = try TempHome()
        let token = try home.paths.readToken()
        #expect(token.count == 64)
        #expect(try home.paths.readToken() == token)
        let mode = try FileManager.default.attributesOfItem(atPath: home.paths.token.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func pushedStateSurvives() throws {
        let home = try TempHome()
        var out = Output(); out.value = "9"
        StateStore(folder: home.paths.state).save("job", out)
        #expect(StateStore(folder: home.paths.state).load("job") == out)
    }
}
