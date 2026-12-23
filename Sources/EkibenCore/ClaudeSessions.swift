import Foundation

/// One Claude Code session as a card lists it. Only the built-in source makes these: a script's output can't carry
/// one, so text from elsewhere never becomes something to click.
public struct AgentSession: Codable, Sendable, Equatable, Identifiable {
    public enum Phase: String, Codable, Sendable { case waiting, working, finished, failed, idle }

    public let id: String
    public var name: String
    /// The name of the folder it works in.
    public var folder: String
    public var phase: Phase
    /// Why it waits: "Needs permission".
    public var reason: String?
    /// When it got into this phase, as seen from here; `exact` is false when it was already in it at the first look.
    public var since: Date
    public var exact: Bool
    public var pid: Int32?
    /// The id `claude attach` takes, for a background session.
    public var background: String?

    public init(id: String, name: String, folder: String, phase: Phase, reason: String? = nil, since: Date, exact: Bool = true,
                pid: Int32? = nil, background: String? = nil) {
        (self.id, self.name, self.folder, self.phase, self.reason) = (id, name, folder, phase, reason)
        (self.since, self.exact, self.pid, self.background) = (since, exact, pid, background)
    }
}

/// What the card lists, in order, and what it only counts: "2 more running".
public struct SessionList: Codable, Sendable, Equatable {
    public var items: [AgentSession]
    public var more: String?

    public init(items: [AgentSession] = [], more: String? = nil) { (self.items, self.more) = (items, more) }
}

/// Reads this Mac's Claude Code sessions with `claude agents --json`, the command Claude Code documents for status bars.
/// It gives states, not dates, so the time in a state counts from when it is first seen here.
public actor ClaudeSessions {
    /// Runs `claude agents` and returns what it printed.
    public typealias Run = @Sendable (_ path: String) async -> Runner.Result
    /// Something that changes when a session does, and costs almost nothing to read; nil when there is nothing to go by.
    public typealias Mark = @Sendable () -> String?

    public static let command = ["claude", "agents", "--json", "--all"]
    /// The command starts a whole Claude Code (about 0.1 s of a core), so it runs when its files changed and, whatever
    /// they say, this often.
    static let longest: TimeInterval = 60
    /// A background session keeps saying it is blocked for months after its process left. One this old that was already
    /// blocked at the first look is counted apart, or the card would never be calm.
    static let forgotten: TimeInterval = 86400
    static let finishedFor: TimeInterval = 3600
    static let shown = 6, finishedShown = 2

    private struct Seen { var phase: AgentSession.Phase?; var reason: String?; var since: Date; var exact: Bool }
    private var seen: [String: Seen] = [:]
    private var looked = false
    private var last: (records: [Record], mark: String, at: Date)?
    /// The read under way. Cards and previews share this source: whoever looks meanwhile gets the same answer, so an
    /// older one never lands on top of a newer one.
    private var reading: Task<Sample, Never>?
    private let run: Run
    private let mark: Mark

    public init(run: @escaping Run = { await Runner.run(ClaudeSessions.command, path: $0) },
                mark: @escaping Mark = { ClaudeSessions.fileMark() }) {
        (self.run, self.mark) = (run, mark)
    }

    public func sample(path: String, now: Date = Date()) async -> Sample {
        let mark = self.mark()
        if let last, last.mark == mark, (0..<Self.longest).contains(now.timeIntervalSince(last.at)) {
            return .output(output(last.records, now: now))
        }
        if let reading { return await reading.value }
        // Its own task: one caller being cancelled doesn't take the answer from the others.
        let task = Task { await read(path: path, mark: mark, now: now) }
        reading = task
        return await task.value
    }

    private func read(path: String, mark: String?, now: Date) async -> Sample {
        defer { reading = nil }
        let result = await run(path)
        if result.cancelled { return .failed("cancelled") }
        if result.status == 127 { return .output(Self.unavailable) }
        if result.timedOut { return .failed("Claude Code didn't answer in time") }
        guard result.status == 0, let records = Self.read(result.stdout) else {
            return .failed("Claude Code can't list its sessions; update it with \"claude update\"")
        }
        last = mark.map { (records, $0, now) }
        return .output(output(records, now: now))
    }

    static var unavailable: Output {
        var out = Output(); out.status = .muted; out.state = "Not installed"
        out.subtitle = "Ekiben can't find the claude command on this Mac"
        return out
    }

    // MARK: Reading

    /// The documented fields used here; every other one is ignored.
    struct Record: Decodable, Equatable {
        var kind: String
        var startedAt: Double
        var cwd: String
        var id: String?
        var sessionId: String?
        var name: String?
        var pid: Int32?
        var status: String?
        var state: String?
        var waitingFor: String?

        var key: String? { sessionId ?? id ?? pid.map(String.init) }

        var phase: AgentSession.Phase? {
            switch status {
            case "waiting": return .waiting
            case "busy": return .working
            default: break
            }
            switch state {
            case "blocked": return .waiting
            case "working": return .working
            case "done": return .finished
            case "failed": return .failed
            case "stopped": return nil
            default: return status == "idle" ? .idle : nil
            }
        }

        var reason: String {
            switch waitingFor {
            case "permission prompt", "sandbox request", "worker request": "Needs permission"
            case "input needed": "Has a question"
            default: "Needs an answer"
            }
        }
    }

    static func read(_ data: Data) -> [Record]? { try? JSONDecoder().decode([Record].self, from: data) }

    /// The names, dates and sizes of the files Claude Code keeps per session. They only say when to ask again: nothing
    /// in them is read, since their content isn't documented.
    public static func fileMark(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        let root = home.appending(path: ".claude")
        func entry(_ url: URL) -> String? {
            var info = stat()
            guard stat(url.path, &info) == 0 else { return nil }
            return "\(url.lastPathComponent) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec) \(info.st_size)"
        }
        func names(_ folder: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: folder).path)) ?? []).sorted()
        }
        let sessions = names("sessions").filter { $0.hasSuffix(".json") }.compactMap { entry(root.appending(path: "sessions/\($0)")) }
        let jobs = names("jobs").compactMap { name in entry(root.appending(path: "jobs/\(name)/state.json")).map { "\(name) \($0)" } }
        // No session file at all may also mean they moved: then every look asks Claude Code.
        return sessions.isEmpty && jobs.isEmpty ? nil : (sessions + jobs).joined(separator: "\n")
    }

    // MARK: The card

    func output(_ records: [Record], now: Date) -> Output {
        var sessions: [AgentSession] = []
        var old = 0
        var keep: [String: Seen] = [:]
        for record in records {
            guard let key = record.key else { continue }
            var phase = record.phase
            let reason = phase == .waiting ? record.reason : nil
            let before = seen[key]
            var entry: Seen
            if let before, before.phase == phase || (before.phase == .finished && phase == .idle) {
                entry = before
                phase = before.phase
                if before.reason != reason { entry = Seen(phase: phase, reason: reason, since: now, exact: true) }
            } else {
                // Idle right after working is a finished turn. One already idle at the first look says nothing new.
                if phase == .idle, before?.phase == .working { phase = .finished }
                entry = Seen(phase: phase, reason: reason, since: now, exact: before != nil || looked)
            }
            keep[key] = entry
            guard var shown = phase else { continue }
            let started = Date(timeIntervalSince1970: record.startedAt / 1000)
            if shown == .waiting, record.pid == nil, !entry.exact, now.timeIntervalSince(started) > Self.forgotten { old += 1; continue }
            if shown == .finished || shown == .failed, !entry.exact || now.timeIntervalSince(entry.since) > Self.finishedFor {
                // Over: an open one is idle again, a background one is history.
                guard record.pid != nil else { continue }
                shown = .idle
            }
            sessions.append(AgentSession(id: key, name: Self.clean(record.name) ?? Self.folder(record.cwd), folder: Self.folder(record.cwd),
                                         phase: shown, reason: entry.reason, since: entry.since, exact: entry.exact,
                                         pid: record.pid, background: record.kind == "background" ? record.id : nil))
        }
        seen = keep
        looked = true
        return Self.card(sessions, old: old)
    }

    static func card(_ sessions: [AgentSession], old: Int = 0) -> Output {
        func all(_ phases: AgentSession.Phase...) -> [AgentSession] { sessions.filter { phases.contains($0.phase) } }
        // The longest wait first. Those already there at the first look waited longer than any seen since.
        let waiting = all(.waiting).sorted { ($0.since, $0.name) < ($1.since, $1.name) }
        let working = all(.working).sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        let finished = all(.finished, .failed).sorted { $0.since > $1.since }
        let idle = all(.idle).sorted { ($0.name, $0.id) < ($1.name, $1.id) }

        // Every open session has its row while there is room, so the list matches what is open on the Mac.
        let items = Array((waiting + working + finished.prefix(finishedShown) + idle).prefix(Self.shown))

        let shown = Set(items.map(\.id))
        func more(_ list: [AgentSession], _ word: String) -> String? {
            let left = list.filter { !shown.contains($0.id) }.count
            return left == 0 ? nil : "\(left)\(left < list.count ? " more" : "") \(word)"
        }
        let counts = [more(waiting, "waiting"), more(working, "running"), more(finished, "finished"), more(idle, "idle"),
                      old == 0 ? nil : "\(old) old background session\(old == 1 ? "" : "s")"].compactMap { $0 }

        var out = Output()
        out.sessions = SessionList(items: items, more: counts.isEmpty ? nil : counts.joined(separator: " · "))
        if !waiting.isEmpty {
            out.status = .warn; out.state = "\(waiting.count) waiting for you"; out.pin = "\(waiting.count) waiting"
        } else if !working.isEmpty {
            // Not "working": Claude Code says busy both for a turn and for a background script left running after one.
            out.status = .busy; out.state = "\(working.count) running"
        } else {
            out.status = .muted; out.state = sessions.isEmpty ? "No sessions open" : "Nothing running"
        }
        return out
    }

    static func folder(_ path: String) -> String { clean(URL(fileURLWithPath: path).lastPathComponent) ?? "/" }

    /// One line of plain text, as long as a title may be. Names come from prompts, so they can hold anything.
    static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let words = text.components(separatedBy: .whitespacesAndNewlines.union(.controlCharacters)).filter { !$0.isEmpty }.joined(separator: " ")
        guard !words.isEmpty else { return nil }
        return words.count > 60 ? words.prefix(59) + "…" : words
    }
}
