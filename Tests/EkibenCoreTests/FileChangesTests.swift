import Foundation
import Testing
@testable import EkibenCore

@Suite struct FileChangesTests {
    @Test func restoresChangedAndRemovedFilesButPreservesLaterEdits() throws {
        let home = try TempHome()
        let script = try home.script("run.sh", "echo old")
        let store = WidgetStore(folder: home.paths.widgets)
        try store.save(Widget(id: "a", title: "Old", source: .push))
        try store.save(Widget(id: "b", title: "B", source: .push))
        let before = try FileSnapshot.capture(home.paths)
        try store.save(Widget(id: "a", title: "New", source: .push))
        try store.delete("b")
        _ = try home.script("run.sh", "echo new")
        try store.save(Widget(id: "c", title: "C", source: .push))
        let changes = FileChanges(before: before, after: try FileSnapshot.capture(home.paths))
        try store.save(Widget(id: "a", title: "Later", source: .push))
        let problems = changes.undo()
        #expect(problems.count == 1, "\(problems); paths \(changes.paths)")
        #expect(store.get("a")?.title == "Later")
        #expect(store.get("b")?.title == "B")
        #expect(store.get("c") == nil)
        #expect(try String(contentsOfFile: script, encoding: .utf8).contains("echo old"))
        #expect(FileManager.default.isExecutableFile(atPath: script))
    }

    @Test func undoRejectsSymlinkSubstitutionAndDoesNotTouchApprovals() throws {
        let home = try TempHome()
        _ = try home.script("script.sh", "echo before")
        let before = try FileSnapshot.capture(home.paths)
        _ = try home.script("script.sh", "echo after")
        let changes = FileChanges(before: before, after: try FileSnapshot.capture(home.paths))
        let outside = home.paths.root.appending(path: "outside")
        try Data("keep me".utf8).write(to: outside)
        let script = home.paths.scripts.appending(path: "script.sh")
        try FileManager.default.removeItem(at: script)
        try FileManager.default.createSymbolicLink(at: script, withDestinationURL: outside)
        #expect(changes.undo().count == 1)
        #expect(try String(contentsOf: outside, encoding: .utf8) == "keep me")
        try Data("approvals".utf8).write(to: home.paths.approvals)
        #expect(try FileSnapshot.capture(home.paths).files.keys.allSatisfy { !$0.contains("approvals") })
    }
}
