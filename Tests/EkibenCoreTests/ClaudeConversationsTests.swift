import Foundation
import Testing
@testable import EkibenCore

@Suite struct ClaudeConversationsTests {
    let start = Date(timeIntervalSince1970: 1_798_000_000)

    /// Lines as Claude Code writes them.
    func line(_ type: String, _ content: Any, stop: String? = nil, at seconds: Double = 0, _ more: [String: Any] = [:]) -> String {
        var message: [String: Any] = ["role": type, "content": content]
        if let stop { message["stop_reason"] = stop }
        var entry: [String: Any] = ["type": type, "message": message,
                                    "timestamp": (start + seconds).formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))]
        entry.merge(more) { $1 }
        return String(decoding: try! JSONSerialization.data(withJSONObject: entry), as: UTF8.self)
    }
    func says(_ text: String, stop: String = "end_turn", at seconds: Double = 0) -> String {
        line("assistant", [["type": "text", "text": text]], stop: stop, at: seconds)
    }
    var human: String { line("user", "Do it", ["origin": ["kind": "human"]]) }
    var notice: String { line("user", "Task done", ["origin": ["kind": "task-notification"]]) }
    var hook: String { line("user", "Memory check", ["isMeta": true]) }
    var toolUse: String { line("assistant", [["type": "tool_use", "name": "Bash", "input": ["command": "ls"]]], stop: "tool_use") }
    var toolResult: String { line("user", [["type": "tool_result", "content": "x"]]) }
    let other = #"{"type":"system","subtype":"turn_duration"}"#

    func find(_ lines: String..., whole: Bool = true) -> ClaudeConversations.Found {
        ClaudeConversations.find(in: Data(lines.joined(separator: "\n").utf8), whole: whole)
    }
    func text(_ found: ClaudeConversations.Found) -> String? { if case let .asks(ask) = found { ask.text } else { nil } }

    @Test func aTurnThatEndsWithAQuestionAsks() {
        #expect(find(human, says("Done. Shall I push it?", at: 5), other) == .asks(.init(text: "Shall I push it?", at: start + 5)))
        #expect(find(human, says("Done."), other) == .no)
        #expect(find(human, says("Shall I look? Yes.", stop: "tool_use"), toolUse) == .no, "still in its turn")
        #expect(find(says("Shall I push it?"), human) == .no, "answered")
        #expect(find(says("Shall I push it?"), human, toolUse, toolResult) == .no)
    }

    /// A hook or a finished script wakes Claude up without the user: the question before is still open.
    @Test func scriptsAndHooksDontAnswerIt() {
        #expect(text(find(human, says("Shall I push it?"), hook, says("Nothing to save."))) == "Shall I push it?")
        #expect(text(find(human, says("Shall I push it?"), notice, toolUse, toolResult, says("Tests pass."))) == "Shall I push it?")
        #expect(text(find(human, says("Shall I push it?"), notice)) == "Shall I push it?", "it is working on the notice")
        #expect(text(find(human, says("Shall I push it?"), notice, toolUse)) == "Shall I push it?")
        #expect(text(find(human, says("Shall I push it?"), notice, toolUse, toolResult, toolUse, toolResult)) == "Shall I push it?")
        #expect(text(find(human, says("Shall I push it?"), hook, says("Let me check.", stop: "tool_use"), toolUse, hook)) == "Shall I push it?")
        #expect(find(human, says("Shall I push it?"), notice, toolUse, toolResult, human) == .no, "the user spoke meanwhile")
        #expect(find(human, says("Shall I push it?"), human, toolUse, notice, toolResult) == .no, "a notice in the user's own turn")
        #expect(text(find(human, says("Shall I push it?"), notice, says("Tests pass. Merge it?"))) == "Merge it?")
        #expect(find(says("Shall I push it?"), human, says("Pushed."), notice, says("Tests pass.")) == .no)
    }

    @Test func aQuestionMenuShowsItsQuestion() {
        let menu = line("assistant", [["type": "tool_use", "name": "AskUserQuestion", "input": ["questions": [["question": "Which layout?"]]]]], stop: "tool_use")
        #expect(text(find(human, menu)) == "Which layout?")
        #expect(find(human, menu, toolResult) == .no)
        #expect(find(human, says("Push?"), notice, menu, toolResult, toolUse) == .no, "the user answered the menu, so was there")
        #expect(find(human, says("Push?"), notice, menu, toolResult, says("Done.")) == .no)
    }

    /// Claude can call other tools along with the menu. Each call is a line of the same message, and results come in any order.
    @Test func onlyItsOwnAnswerClosesAQuestionMenu() {
        func call(_ name: String, _ id: String, message: String = "m1") -> String {
            let input: [String: Any] = name == "AskUserQuestion" ? ["questions": [["question": "Which layout?"]]] : ["command": "ls"]
            var entry = try! JSONSerialization.jsonObject(with: Data(line("assistant", [["type": "tool_use", "id": id, "name": name, "input": input]],
                                                                          stop: "tool_use").utf8)) as! [String: Any]
            entry["message"] = (entry["message"] as! [String: Any]).merging(["id": message]) { $1 }
            return String(decoding: try! JSONSerialization.data(withJSONObject: entry), as: UTF8.self)
        }
        func result(_ id: String) -> String { line("user", [["type": "tool_result", "tool_use_id": id, "content": "x"]]) }
        let menu = call("AskUserQuestion", "menu"), bash = call("Bash", "bash")

        #expect(text(find(human, bash, menu, result("bash"))) == "Which layout?")
        #expect(text(find(human, menu, bash, result("bash"))) == "Which layout?")
        #expect(text(find(human, bash, result("bash"), menu)) == "Which layout?")
        #expect(text(find(human, menu, bash)) == "Which layout?", "the other tool still runs")
        #expect(find(human, bash, menu, result("menu")) == .no, "answered while the other tool still runs")
        #expect(find(human, menu, bash, result("bash"), result("menu")) == .no)
        #expect(find(human, menu, bash, result("menu"), result("bash")) == .no)
        #expect(find(human, menu, result("bash"), human) == .no, "the user typed something else instead")
        #expect(find(human, menu, call("Bash", "later", message: "m2"), result("later")) == .no, "Claude went on")
        #expect(find("cut", bash, result("bash"), whole: false) == .unknown, "the menu may be further up")
        #expect(find("cut", bash, result("bash"), call("Bash", "later", message: "m2"), whole: false) == .turn, "the last message had no menu")
    }

    @Test func theUnexpectedIsNoQuestion() {
        #expect(find("not json", "{}", #"{"type":"assistant"}"#) == .no)
        #expect(find(#"{"type":"assistant","timestamp":"soon","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Push?"}]}}"#) == .no)
        #expect(find() == .no)
        #expect(find("cut", says("Tests pass."), whole: false) == .unknown, "the question may be further up")
        #expect(text(find("cut", says("Push?"), whole: false)) == "Push?")
        #expect(find(human, says("Push?"), line("assistant", [["type": "text", "text": "Sub?"]], stop: "end_turn", ["isSidechain": true]))
                == .asks(.init(text: "Push?", at: start)), "a subagent speaks to Claude, not to the user")
    }

    @Test(arguments: [
        ("All done.\n\nShould I open the PR?", "Should I open the PR?"),
        ("Want **both**, or only `main`?", "Want both, or only main?"),
        ("See [the PR](https://x.y/?a=1). Merge it?", "Merge it?"),
        ("Is it ready? Until then, I wait.", "Is it ready?"),
        ("Which one?\n\n1. Queue\n2. Board", "Which one?"),
        ("Which one?\n- Queue\n- Board", "Which one?"),
        ("- Should I go on?", "Should I go on?"),
        ("Why did it fail? A timeout.\n\nIt's fixed now.", nil),
        ("Read https://x.y/?a=1 first.", nil),
        ("Is it https://x.y/?a=1?", "Is it https://x.y/?"),
        ("", nil),
    ] as [(String, String?)])
    func theQuestionIsTheLastOneOfTheLastParagraph(message: String, question: String?) {
        #expect(ClaudeConversations.question(in: message) == question)
    }

    @Test func aLongQuestionIsShortened() {
        #expect(ClaudeConversations.question(in: String(repeating: "very ", count: 100) + "long?")?.count == 240)
    }

    struct Home {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        func write(_ session: String, in project: String, _ lines: [String]) throws {
            let folder = url.appending(path: ".claude/projects/\(project)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(lines.joined(separator: "\n").utf8).write(to: folder.appending(path: "\(session).jsonl"))
        }
        func remove() { try? FileManager.default.removeItem(at: url) }
    }

    @Test func itFindsAndFollowsTheFile() throws {
        let home = Home(); defer { home.remove() }
        var conversations = ClaudeConversations(home: home.url)
        #expect(conversations.ask(session: "s1", folder: "/w/my app", now: start) == nil)
        try home.write("s1", in: "-w-my-app", [human, says("Push?")])
        #expect(conversations.ask(session: "s1", folder: "/w/my app", now: start + 5) == nil, "looked for once a minute")
        #expect(conversations.ask(session: "s1", folder: "/w/my app", now: start + 61)?.text == "Push?")
        try home.write("s1", in: "-w-my-app", [human, says("Push?"), human])
        #expect(conversations.ask(session: "s1", folder: "/w/my app", now: start + 62) == nil)
        try home.write("s2", in: "-w-before", [human, says("Merge?")])
        #expect(conversations.ask(session: "s2", folder: "/w/after", now: start)?.text == "Merge?", "it changed folder")
        #expect(conversations.ask(session: "../s2", folder: "/w/after", now: start) == nil)
    }

    @Test func aBusySessionIsReadOnceItsFileIsQuiet() throws {
        let home = Home(); defer { home.remove() }
        try home.write("s", in: "-w", [human, says("Push?")])
        var conversations = ClaudeConversations(home: home.url)
        func look(busy: Bool) -> String? { conversations.ask(session: "s", folder: "/w", busy: busy, now: start)?.text }
        #expect(look(busy: true) == nil)
        #expect(look(busy: true) == "Push?" && look(busy: true) == "Push?")
        try home.write("s", in: "-w", [human, says("Push?"), notice, toolUse])
        #expect(look(busy: true) == "Push?", "it doesn't blink while a notice is handled")
        let long = line("user", [["type": "tool_result", "content": String(repeating: "x", count: 400_000)]])
        try home.write("s", in: "-w", [human, says("Push?"), notice, toolUse, long, toolUse, toolResult, toolUse])
        #expect(look(busy: true) == "Push?", "nor when that takes long")
        try home.write("s", in: "-w", [human, says("Push?"), human])
        #expect(look(busy: true) == nil, "an answered question goes at once")
        try home.write("s", in: "-w", [human, says("Push?"), human, says("Done. Merge?")])
        #expect(look(busy: true) == nil && look(busy: true) == "Merge?")
    }

    /// A script's long turn pushes the question out of the first read.
    @Test func itReadsFurtherBackWhenItMust() throws {
        let home = Home(); defer { home.remove() }
        let long = line("user", [["type": "tool_result", "content": String(repeating: "x", count: 400_000)]])
        try home.write("s", in: "-w", [human, says("Push?"), notice, toolUse, long, says("Tests pass.")])
        var conversations = ClaudeConversations(home: home.url)
        #expect(conversations.ask(session: "s", folder: "/w", now: start)?.text == "Push?")
    }

    /// Claude Code says it waits in all three: what is asked shows while it is recent, or while its menu is still open.
    @Test func anOldQuestionShowsOnlyWhileItsMenuIsOpen() async throws {
        let home = Home(); defer { home.remove() }
        let menu = line("assistant", [["type": "tool_use", "id": "m", "name": "AskUserQuestion", "input": ["questions": [["question": "Which layout?"]]]]],
                        stop: "tool_use", at: -90000)
        try home.write("menu", in: "-w", [human, menu])
        try home.write("text", in: "-w", [human, says("Still?", at: -90000)])
        try home.write("new", in: "-w", [human, says("Merge it?", at: -60)])
        let records = ["menu", "text", "new"].enumerated().map {
            #"{"cwd":"/w","kind":"interactive","startedAt":1,"sessionId":"\#($1)","pid":\#($0 + 1),"status":"waiting","waitingFor":"input needed","name":"\#($1)"}"#
        }
        let source = ClaudeSessions(run: { _ in .init(stdout: Data("[\(records.joined(separator: ","))]".utf8), stderr: "", status: 0, timedOut: false) },
                                    mark: { "same" }, home: home.url)
        let items = try #require(await source.sample(path: "", now: start).output?.sessions?.items)
        #expect(items.allSatisfy { $0.phase == .waiting && $0.reason == "Has a question" }, "they wait, whatever is shown")
        let questions = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.question) })
        #expect(questions["menu"] == "Which layout?" && questions["text"] == .some(nil) && questions["new"] == "Merge it?")
    }

    /// Ekiben starts, or much is written between two looks, while a notice's long turn still runs.
    @Test func aLongTurnUnderWayHidesNoQuestion() throws {
        let home = Home(); defer { home.remove() }
        func call(_ message: String) -> String {
            #"{"type":"assistant","message":{"id":"\#(message)","stop_reason":"tool_use","content":[{"type":"tool_use","id":"\#(message)","name":"Bash","input":{}}]}}"#
        }
        let long = line("user", [["type": "tool_result", "content": String(repeating: "x", count: 400_000)]])
        let under = [notice, call("m1"), long, call("m2"), toolResult, call("m3")]
        func look(_ conversations: inout ClaudeConversations) -> String? { conversations.ask(session: "s", folder: "/w", busy: true, now: start)?.text }

        try home.write("s", in: "-w", [human, says("Push?")] + under)
        var fresh = ClaudeConversations(home: home.url)
        #expect(look(&fresh) == nil, "a busy file waits for one look")
        #expect(look(&fresh) == "Push?")

        try home.write("s", in: "-w", [human, toolUse])
        var running = ClaudeConversations(home: home.url)
        #expect(look(&running) == nil && look(&running) == nil)
        try home.write("s", in: "-w", [human, toolUse, toolResult, says("Push?")] + under)
        #expect(look(&running) == nil && look(&running) == "Push?")

        try home.write("s", in: "-w", [human, says("Push?"), human] + under)
        #expect(look(&running) == nil && look(&running) == nil, "the user has answered")
    }

    @Test func theCardWaitsWithTheQuestion() async throws {
        let home = Home(); defer { home.remove() }
        try home.write("a", in: "-w", [human, says("Push it?", at: -120)])
        try home.write("b", in: "-w", [human, says("Merge it?", at: -60)])
        try home.write("old", in: "-w", [human, says("Still?", at: -90000)])
        let json = #"[{"cwd":"/w","kind":"interactive","startedAt":1,"sessionId":"a","pid":1,"status":"idle","name":"A"},{"cwd":"/w","kind":"interactive","startedAt":1,"sessionId":"b","pid":2,"status":"busy","name":"B"},{"cwd":"/w","kind":"interactive","startedAt":1,"sessionId":"old","pid":3,"status":"idle","name":"Old"}]"#
        let source = ClaudeSessions(run: { _ in .init(stdout: Data(json.utf8), stderr: "", status: 0, timedOut: false) }, mark: { "same" }, home: home.url)
        #expect(await source.sample(path: "", now: start - 3).output?.state == "1 waiting for you", "the busy one next time")
        let out = try #require(await source.sample(path: "", now: start).output)
        #expect(out.state == "2 waiting for you" && out.status == .warn)
        #expect(out.sessions?.items.map(\.question) == ["Push it?", "Merge it?", nil], "busy with a script counts; a day-old one doesn't")
        #expect(out.sessions?.items.first?.since == start - 120 && out.sessions?.items.first?.exact == true, "the file says since when")
        #expect(out.sessions?.items.last?.phase == .idle)
        // Answered: noticed from the file alone, with nothing else changed.
        try home.write("a", in: "-w", [human, says("Push it?", at: -120), human])
        #expect(await source.sample(path: "", now: start + 3).output?.state == "1 waiting for you")
    }
}
