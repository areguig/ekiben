import Foundation
import Testing
@testable import EkibenCore

@Suite struct ClaudeSessionsTests {
    let start = Date(timeIntervalSince1970: 1_798_000_000)

    func record(_ id: String, _ status: String? = nil, state: String? = nil, waitingFor: String? = nil, pid: Int32? = 10,
                background: Bool = false, age: TimeInterval = 600, name: String? = nil) -> ClaudeSessions.Record {
        .init(kind: background ? "background" : "interactive", startedAt: (start.timeIntervalSince1970 - age) * 1000, cwd: "/w/\(id)-folder",
              id: background ? id : nil, sessionId: "s-\(id)", name: name ?? id, pid: pid, status: status, state: state, waitingFor: waitingFor)
    }

    @Test func theLongestWaitComesFirstAndSaysWhy() async {
        let source = ClaudeSessions()
        _ = await source.output([record("a", "busy"), record("b", "busy"), record("c", "busy")], now: start)
        _ = await source.output([record("a", "busy"), record("b", "waiting", waitingFor: "permission prompt"), record("c", "busy")], now: start + 10)
        let out = await source.output([record("a", "waiting", waitingFor: "input needed"), record("b", "waiting", waitingFor: "permission prompt"),
                                       record("c", "busy")], now: start + 70)
        #expect(out.status == .warn && out.state == "2 waiting for you" && out.pin == "2 waiting")
        #expect(out.sessions?.items.map(\.name) == ["b", "a", "c"])
        #expect(out.sessions?.items.map(\.reason) == ["Needs permission", "Has a question", nil])
        #expect(out.sessions?.items.prefix(2).map(\.since) == [start + 10, start + 70])
        #expect(out.sessions?.items.first?.folder == "b-folder")
        #expect(out.sessions?.more == nil)
    }

    @Test func aWaitAlreadyThereAtTheFirstLookIsNotExact() async {
        let source = ClaudeSessions()
        let first = await source.output([record("a", "waiting")], now: start)
        #expect(first.sessions?.items.first?.exact == false && first.sessions?.items.first?.reason == "Needs an answer")
        let later = await source.output([record("a", "waiting"), record("b", "waiting")], now: start + 60)
        #expect(later.sessions?.items.map(\.exact) == [false, true], "a session that shows up later is seen from its start")
        #expect(later.sessions?.items.first?.since == start)
        let asked = await source.output([record("a", "waiting", waitingFor: "input needed")], now: start + 90)
        #expect(asked.sessions?.items.first?.since == start + 90, "another reason is another wait")
    }

    @Test func aTurnThatEndsIsFinishedForAnHour() async {
        let source = ClaudeSessions()
        let first = await source.output([record("a", "idle")], now: start)
        #expect(first.state == "Nothing running" && first.sessions?.items.first?.phase == .idle)
        _ = await source.output([record("a", "busy")], now: start + 10)
        let done = await source.output([record("a", "idle")], now: start + 20)
        #expect(done.sessions?.items.first?.phase == .finished && done.sessions?.items.first?.since == start + 20)
        #expect(await source.output([record("a", "idle")], now: start + 3000) == done, "nothing changed, so nothing is redrawn")
        #expect(await source.output([record("a", "idle")], now: start + 3700).sessions?.items.first?.phase == .idle)
        #expect(await source.output([record("a", "busy")], now: start + 3710).state == "1 running")
    }

    @Test func backgroundSessionsLeftLongAgoDontKeepTheCardOrange() async {
        let source = ClaudeSessions()
        let old = record("old", state: "blocked", pid: nil, background: true, age: 70 * 86400)
        let out = await source.output([old, record("a", "idle")], now: start)
        #expect(out.status == .muted && out.sessions?.items.map(\.name) == ["a"])
        #expect(out.sessions?.more == "1 old background session")
        let recent = await source.output([record("new", state: "blocked", pid: nil, background: true, age: 60)], now: start + 5)
        #expect(recent.status == .warn && recent.sessions?.items.first?.background == "new")
        // One that was seen working and then blocks is a real wait, whatever its age.
        _ = await source.output([record("old", state: "working", pid: nil, background: true, age: 70 * 86400)], now: start + 10)
        #expect(await source.output([old], now: start + 20).state == "1 waiting for you")
    }

    @Test func backgroundHistoryStaysOutUntilOneEndsWhileWatched() async {
        let source = ClaudeSessions()
        let done = record("x", state: "done", pid: nil, background: true)
        #expect(await source.output([done, record("y", state: "stopped", pid: nil, background: true)], now: start).state == "No sessions open")
        _ = await source.output([record("z", state: "working", background: true)], now: start + 5)
        let failed = await source.output([record("z", state: "failed", pid: nil, background: true)], now: start + 10)
        #expect(failed.sessions?.items.map(\.phase) == [.failed])
    }

    @Test func longListsAreCountedNotCut() {
        func many(_ phase: AgentSession.Phase, _ count: Int) -> [AgentSession] {
            (0..<count).map { AgentSession(id: "\(phase)\($0)", name: "\($0)", folder: "f", phase: phase, since: start + Double($0)) }
        }
        let waiting = ClaudeSessions.card(many(.waiting, 6) + many(.working, 2) + many(.idle, 1))
        #expect(waiting.sessions?.items.map(\.phase) == Array(repeating: .waiting, count: 6))
        #expect(waiting.sessions?.more == "2 running · 1 idle")
        let running = ClaudeSessions.card(many(.idle, 3) + many(.finished, 4) + many(.working, 3))
        #expect(running.status == .busy && running.state == "3 running")
        #expect(running.sessions?.items.map(\.phase) == [.working, .working, .working, .finished, .finished, .idle])
        #expect(running.sessions?.more == "2 more finished · 2 more idle")
        #expect(ClaudeSessions.card([]).sessions == SessionList())
    }

    @Test func itReadsWhatClaudePrintsAndRunsItOnlyWhenSomethingChanged() async throws {
        let json = #"[{"cwd":"/w/app","kind":"interactive","startedAt":1798000000000,"pid":7,"status":"waiting","waitingFor":"input needed","sessionId":"q","name":"Fix\nlogin","new":{"a":1}},{"cwd":"/","kind":"background","startedAt":1,"id":"1f","state":"done"}]"#
        let runs = Counter(), mark = Box("1")
        let source = ClaudeSessions(run: { _ in runs.add(); return .init(stdout: Data(json.utf8), stderr: "", status: 0, timedOut: false) },
                                    mark: { mark.value })
        let out = try #require(await source.sample(path: "", now: start).output)
        #expect(out.sessions?.items.map(\.name) == ["Fix login"], "a name is one line")
        #expect(out.sessions?.items.first?.pid == 7)
        _ = await source.sample(path: "", now: start + 30)
        #expect(runs.count == 1)
        mark.value = "2"; _ = await source.sample(path: "", now: start + 33)
        #expect(runs.count == 2)
        _ = await source.sample(path: "", now: start + 94)
        #expect(runs.count == 3, "a minute at most, whatever the files say")
        mark.value = nil; _ = await source.sample(path: "", now: start + 95); _ = await source.sample(path: "", now: start + 96)
        #expect(runs.count == 5, "with nothing to go by, every look asks")
    }

    /// A second look during a read, whose files have changed since, joins it: no second read can finish first and be
    /// overwritten by the older answer. The next look reads again.
    @Test func overlappingLooksShareOneRead() async throws {
        func json(_ status: String) -> Data { Data(#"[{"cwd":"/w/a","kind":"interactive","startedAt":1,"sessionId":"a","pid":7,"status":"\#(status)"}]"#.utf8) }
        let gate = Gate(later: json("busy")), mark = Box("1"), looks = Counter()
        let source = ClaudeSessions(run: { _ in .init(stdout: await gate.enter(), stderr: "", status: 0, timedOut: false) },
                                    mark: { looks.add(); return mark.value })
        let first = Task { await source.sample(path: "", now: start) }
        while await gate.entered < 1 { await Task.yield() }
        mark.value = "2"
        let second = Task { await source.sample(path: "", now: start + 1) }
        // A look reads the mark and then, without giving up the actor, joins a read or starts one. The first read can
        // only end on that same actor, so by then the second look has decided.
        while looks.count < 2 { await Task.yield() }
        await gate.answer(json("waiting"))
        // Only the first read is held. One started by mistake answers "busy" at once, so nothing is left hanging.
        let answers = (await first.value, await second.value)
        #expect(await gate.entered == 1, "a second read could finish first")
        #expect(answers.0 == answers.1 && answers.0.output?.state == "1 waiting for you")
        #expect(await source.sample(path: "", now: start + 3).output?.state == "1 running", "the next look reads again")
        #expect(await source.sample(path: "", now: start + 4).output?.state == "1 running", "and that answer stays")
    }

    @Test func aMissingOrOldClaudeSaysWhatToDo() async {
        func sample(_ status: Int32, _ text: String = "", timedOut: Bool = false) async -> Sample {
            await ClaudeSessions(run: { _ in .init(stdout: Data(text.utf8), stderr: "", status: status, timedOut: timedOut) }, mark: { "" }).sample(path: "")
        }
        #expect(await sample(127).output?.state == "Not installed")
        guard case let .failed(old) = await sample(1) else { Issue.record("an error is a failure"); return }
        #expect(old.contains("claude update"))
        #expect(await sample(0, "hello") == .failed(old))
        #expect(await sample(-1, timedOut: true) == .failed("Claude Code didn't answer in time"))
    }

    @Test func theFileMarkFollowsSessionsAndJobs() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(ClaudeSessions.fileMark(home: home) == nil)
        for folder in ["sessions", "jobs/ab"] { try FileManager.default.createDirectory(at: home.appending(path: ".claude/\(folder)"), withIntermediateDirectories: true) }
        try Data("1".utf8).write(to: home.appending(path: ".claude/sessions/5.json"))
        let one = try #require(ClaudeSessions.fileMark(home: home))
        #expect(ClaudeSessions.fileMark(home: home) == one)
        try Data("12".utf8).write(to: home.appending(path: ".claude/sessions/5.json"))
        let two = try #require(ClaudeSessions.fileMark(home: home))
        #expect(two != one)
        try Data("{}".utf8).write(to: home.appending(path: ".claude/jobs/ab/state.json"))
        #expect(ClaudeSessions.fileMark(home: home) != two)
    }

    @Test func aScriptCantPrintSessions() {
        guard case let .failure(errors) = Output.parse(Data(#"{"v":1,"sessions":{"items":[]}}"#.utf8)) else { Issue.record("refused"); return }
        #expect(errors.problems.first?.contains("$.sessions: unknown field") == true)
    }

    @Test func sessionsAreNeverSavedOrReadBack() throws {
        let out = ClaudeSessions.card([AgentSession(id: "a", name: "Fix login", folder: "app", phase: .waiting, since: start, pid: 7)])
        let data = try JSONEncoder().encode(out)
        #expect(!String(decoding: data, as: UTF8.self).contains("Fix login"))
        let again = try JSONDecoder().decode(Output.self, from: data)
        #expect(again.sessions == nil && again.state == out.state && again.status == .warn)
        let forged = Data(#"{"v":1,"state":"x","sessions":{"items":[{"id":"a","name":"n","folder":"f","phase":"waiting","since":0,"exact":true,"pid":7}]}}"#.utf8)
        #expect(try JSONDecoder().decode(Output.self, from: forged).sessions == nil)
    }

    @Test func theSourceIsPrivateAndTakesTheRow() throws {
        let widget = try Preset.claudeCode.make([:])
        #expect(widget.problems().isEmpty && !widget.sharedWithAgents)
        let again = try JSONDecoder().decode(Widget.self, from: JSONEncoder().encode(widget))
        #expect(again == widget && again.source.type == "claude")
        #expect(!AutoSize.fitsHalf(ClaudeSessions.card([]), halfWidth: nil, measure: nil), "one width in every state, so the panel doesn't jump")
    }
}

/// Holds the first read until the test answers it, however long that takes; later reads answer at once.
private actor Gate {
    private(set) var entered = 0
    private let later: Data
    private var held: CheckedContinuation<Data, Never>?
    init(later: Data) { self.later = later }
    func enter() async -> Data {
        entered += 1
        guard entered == 1 else { return later }
        return await withCheckedContinuation { held = $0 }
    }
    func answer(_ data: Data) { held?.resume(returning: data); held = nil }
}
private final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    var count: Int { lock.withLock { n } }
    func add() { lock.withLock { n += 1 } }
}
private final class Box: @unchecked Sendable {
    private let lock = NSLock(); private var stored: String?
    init(_ value: String?) { stored = value }
    var value: String? { get { lock.withLock { stored } } set { lock.withLock { stored = newValue } } }
}
