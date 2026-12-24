import EkibenCore
import Foundation
import Testing
@testable import Ekiben

@Suite struct SessionsTests {
    let now = Date(timeIntervalSince1970: 1_798_000_000)

    func session(_ phase: AgentSession.Phase = .waiting, ago: TimeInterval = 300, exact: Bool = true, pid: Int32? = 50, background: String? = nil) -> AgentSession {
        AgentSession(id: "s", name: "Fix login", folder: "app", phase: phase, reason: phase == .waiting ? "Has a question" : nil,
                     since: now - ago, exact: exact, pid: pid, background: background)
    }

    func target(_ session: AgentSession, app: Bool = false, terminal: String? = nil) -> SessionOpener.Target {
        SessionOpener.target(session, parents: { _ in [40, 30, 20] }, isApp: { app && $0 == 30 }, environment: { _, _ in terminal })
    }

    @Test func aSessionOpensWhereItRuns() {
        #expect(target(session(), terminal: "t7") == .herdr(terminal: "t7"))
        #expect(target(session(), app: true, terminal: "t7") == .app(pid: 30), "an editor opened from Herdr inherits its address")
        #expect(target(session(background: "1f2e"), app: true) == .app(pid: 30))
        #expect(target(session(pid: nil, background: "1f2e"), app: true, terminal: "t7") == .attach(id: "1f2e"))
        #expect(target(session()) == .nowhere)
    }

    @Test func onlyTheBuiltInSourceOpensSessions() {
        let sources: [Source] = [.push, .command(argv: ["/bin/x"], timeout: nil), .http(url: "http://localhost", map: nil),
                                 .system(metric: "cpu"), .openai(url: "http://localhost"), .calendar(show: .events, calendars: nil)]
        for source in sources { #expect(!WidgetCard.opensSessions(Widget(id: "a", title: "A", source: source), interactive: true)) }
        let claude = Widget(id: "a", title: "A", source: .claude)
        #expect(WidgetCard.opensSessions(claude, interactive: true) && !WidgetCard.opensSessions(claude, interactive: false))
    }

    @Test func onlyAPlainIdGoesIntoACommand() {
        for bad in ["", "-x", "a b", "a;b", "$(x)", "a\n", "a/b", String(repeating: "a", count: 65)] {
            #expect(!SessionOpener.plain(bad))
            #expect(target(session(pid: nil, background: bad)) == .nowhere)
            #expect(target(session(), terminal: bad) == .nowhere)
        }
        #expect(SessionOpener.script("1f") == "#!/bin/zsh -li\nrm -f -- \"$0\"\nexec claude attach 1f\n")
    }

    /// The terminal may read a script long after the click: two quick ones must each still hold their own session.
    @Test func quickClicksEachOpenTheirOwnSession() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var asked: [URL] = []
        for id in ["aaaa1111", "bbbb2222"] {
            let accepted = try SessionOpener.attach(id, folder: folder) { asked.append($0); return true }
            #expect(accepted)
        }
        let read = try asked.map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(read == [SessionOpener.script("aaaa1111"), SessionOpener.script("bbbb2222")])
        #expect(asked.allSatisfy { FileManager.default.isExecutableFile(atPath: $0.path) })

        let refused = try SessionOpener.attach("cccc3333", folder: folder) { _ in false }
        #expect(!refused)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2, "a refused one leaves no file")
    }

    @Test func aVariableIsFoundAfterTheArguments() {
        let block: [UInt8] = [2, 0, 0, 0] + Array("/bin/x\0\0\0x\0HC=argument\0A=1\0HC=t9\0Z=2\0\0HC=after\0".utf8)
        #expect(SessionOpener.variable("HC", in: block[...]) == "t9")
        #expect(SessionOpener.variable("Z", in: block[...]) == "2")
        #expect(SessionOpener.variable("Q", in: block[...]) == nil)
        #expect(SessionOpener.variable("HC", in: [9, 0, 0, 0, 65][...]) == nil)
        #expect(SessionOpener.variable("HC", in: [][...]) == nil)
    }

    @Test func thisProcessHasParentsAndAnEnvironment() {
        #expect(SessionOpener.parents(of: getpid()).first == getppid())
        #expect(SessionOpener.environment(of: getpid(), "PATH")?.isEmpty == false)
        #expect(SessionOpener.environment(of: -5, "PATH") == nil)
    }

    @Test func timesSayOnlyWhatIsKnown() {
        #expect(SessionRow.time(session(ago: 10), now: now) == "now")
        #expect(SessionRow.time(session(ago: 300), now: now) == "5 min")
        #expect(SessionRow.time(session(ago: 10, exact: false), now: now) == "")
        #expect(SessionRow.time(session(ago: 7300, exact: false), now: now) == "2+ h")
        #expect(SessionRow.detail(session(.finished), now: now) == "Finished 5 min ago")
        #expect(SessionRow.detail(session(.failed, ago: 3), now: now) == "Failed just now")
        #expect(SessionRow.detail(session(.working), now: now) == "Running · app")
        #expect(SessionRow.detail(session(.idle), now: now) == "Idle · app")
        #expect(SessionRow.spoken(session(), now: now) == "Fix login, Has a question, app, 5 min")
        var asking = session(); asking.question = "Push it?"
        #expect(SessionRow.spoken(asking, now: now) == "Fix login, Has a question, Push it?, app, 5 min")
        #expect(SessionRow.spoken(session(.working), now: now) == "Fix login, running, app")
    }

    @Test func aSmallCardCountsAndNamesTheFirst() {
        var out = Output()
        out.status = .warn; out.state = "2 waiting for you"; out.sessions = SessionList(items: [session(), session()])
        let small = HalfSlots.shown(out, small: true, compact: false, now: now)
        #expect(small.value == "2" && small.unit == "waiting" && small.rows?.first == Row(label: "Fix login", value: "5 min"))
        #expect(HalfSlots(.output(small), compact: false, paused: false, small: true) == HalfSlots(line: .firstRow, value: .output))
        #expect(HalfSlots.leftOut(small).isEmpty, "Details lists no sessions, so the tooltip doesn't send you there")
        out.status = .muted; out.state = "Nothing running"
        #expect(HalfSlots.shown(out, small: true, compact: false) == out)
    }
}
