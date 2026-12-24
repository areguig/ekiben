import Foundation

/// Finds the question a Claude Code session ended its turn with, in the conversation file Claude Code keeps on this Mac.
/// Its session list only says "idle" then. Only the end of the file is read, only the question is kept, in memory, and
/// anything unexpected in the file means no question, never an error.
struct ClaudeConversations {
    struct Ask: Equatable, Sendable {
        var text: String
        /// When it was asked.
        var at: Date
        /// From a question menu, which stays open until it is answered.
        var menu = false
    }

    /// The end of the file is enough: what follows a last message is small, but a script's turns can come after a question.
    static let tail = 256 << 10, longTail = 2 << 20

    /// `searched` is the file's size when it was last read: what was asked before that is known.
    private struct Known { var modified: timespec; var size: off_t; var ask: Ask?; var read = true; var searched: off_t }
    private let root: URL
    private var files: [String: URL] = [:]
    private var missing: [String: Date] = [:]
    private var known: [String: Known] = [:]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { root = home.appending(path: ".claude/projects") }

    /// Forgets the sessions that are gone.
    mutating func keep(_ sessions: Set<String>) {
        files = files.filter { sessions.contains($0.key) }
        missing = missing.filter { sessions.contains($0.key) }
        known = known.filter { sessions.contains($0.key) }
    }

    /// The question the session waits with, read again only when its file changed. A busy session writes to it all the
    /// time while its turn runs: its file is read once it stayed the same for one look, or at once while it has an open
    /// question, to notice the answer.
    mutating func ask(session: String, folder: String, busy: Bool = false, now: Date) -> Ask? {
        guard let file = file(session, folder: folder, now: now) else { return nil }
        var info = stat()
        guard stat(file.path, &info) == 0 else { files[session] = nil; return nil }
        if let known = known[session], known.size == info.st_size, known.modified.tv_sec == info.st_mtimespec.tv_sec,
           known.modified.tv_nsec == info.st_mtimespec.tv_nsec {
            if known.read { return known.ask }
        } else if busy, known[session]?.ask == nil {
            known[session] = Known(modified: info.st_mtimespec, size: info.st_size, ask: nil, read: false, searched: known[session]?.searched ?? 0)
            return nil
        }
        // A question may have gone out of the short end of the file unseen: at the first look, or when much came at once.
        let unseen = info.st_size - (known[session]?.searched ?? 0) > off_t(Self.tail)
        var ask: Ask?
        for length in [Self.tail, Self.longTail] {
            let end = Self.end(of: file, length: length)
            switch Self.find(in: end.data, whole: end.whole) {
            case let .asks(found): ask = found
            case .no: break
            case .unknown: continue
            // A long turn, most often one the user started: not worth reading further each time the file changes.
            case .turn: if unseen || known[session]?.ask != nil { continue }
            }
            break
        }
        known[session] = Known(modified: info.st_mtimespec, size: info.st_size, ask: ask, searched: info.st_size)
        return ask
    }

    /// `~/.claude/projects/<folder, other characters as "-">/<session>.jsonl`; a session that changed folder keeps its
    /// first one, so the others are looked through, once a minute at most.
    private mutating func file(_ session: String, folder: String, now: Date) -> URL? {
        if let file = files[session] { return file }
        guard session.range(of: #"\A[A-Za-z0-9-]{1,64}\z"#, options: .regularExpression) != nil else { return nil }
        if let looked = missing[session], (0..<60).contains(now.timeIntervalSince(looked)) { return nil }
        let own = String(folder.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let others = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        for project in [own] + others {
            let file = root.appending(path: project).appending(path: "\(session).jsonl")
            if FileManager.default.fileExists(atPath: file.path) { files[session] = file; missing[session] = nil; return file }
        }
        missing[session] = now
        return nil
    }

    private static func end(of file: URL, length: Int) -> (data: Data, whole: Bool) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return (Data(), true) }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(length) ? size - UInt64(length) : 0
        try? handle.seek(toOffset: start)
        return ((try? handle.read(upToCount: length)) ?? Data(), start == 0)
    }

    // MARK: Reading

    enum Found: Equatable { case asks(Ask), no, unknown, turn }

    private struct Line: Decodable {
        struct Origin: Decodable { var kind: String? }
        struct Message: Decodable {
            var id: String?
            var stop_reason: String?
            var content: Content?
        }
        struct Block: Decodable {
            struct Input: Decodable { struct Question: Decodable { var question: String? }; var questions: [Question]? }
            var type: String
            /// A tool call's own id, and the one a result answers.
            var id: String?
            var answers: String?
            var text: String?
            var name: String?
            var input: Input?

            private enum Key: String, CodingKey { case type, id, answers = "tool_use_id", text, name, input }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Key.self)
                type = try c.decode(String.self, forKey: .type)
                id = try? c.decode(String.self, forKey: .id)
                answers = try? c.decode(String.self, forKey: .answers)
                text = try? c.decode(String.self, forKey: .text)
                name = try? c.decode(String.self, forKey: .name)
                // Every tool has its own input; only the question menu's is of interest.
                input = name == "AskUserQuestion" ? try? c.decode(Input.self, forKey: .input) : nil
            }
        }
        /// Typed text is a plain string, everything else a list.
        enum Content: Decodable {
            case text, blocks([Block])
            init(from decoder: Decoder) throws {
                if let blocks = try? [Block](from: decoder) { self = .blocks(blocks) } else { self = .text }
            }
            var blocks: [Block] { if case let .blocks(blocks) = self { blocks } else { [] } }
        }
        var type: String?
        var isSidechain: Bool?
        var isMeta: Bool?
        var isCompactSummary: Bool?
        var origin: Origin?
        var timestamp: String?
        var message: Message?
    }

    /// Reads backwards from the end, to a question or to the user speaking: a hook or a finished script that starts
    /// another turn answers nothing, so the question before it stays open, also while that turn runs. In a turn, a
    /// question menu without its answer comes first. Claude can call other tools in the same message, and their results may
    /// come before. `unknown` and `turn` (still in the last turn) say the data starts too late to tell.
    static func find(in data: Data, whole: Bool) -> Found {
        let lines = data.split(separator: UInt8(ascii: "\n"))
        let decoder = JSONDecoder()
        var over = false
        // In a turn: the tool calls that have their result, and the last message, whose parts are lines of their own.
        var answered: Set<String?> = [], last: String?, earlier = false
        // The first line of a part of the file is cut.
        for bytes in (whole ? lines[...] : lines.dropFirst()).reversed() {
            guard let line = try? decoder.decode(Line.self, from: Data(bytes)), line.isSidechain != true else { continue }
            let blocks = line.message?.content?.blocks ?? []
            if line.type == "assistant" {
                if let last, last != line.message?.id { earlier = true }
                if let menu = blocks.last(where: { $0.name == "AskUserQuestion" }) {
                    // Answered, there or by what came after: the user has spoken.
                    guard !over, !earlier, !answered.contains(menu.id),
                          let text = ClaudeSessions.clean(menu.input?.questions?.first?.question, limit: questionLimit),
                          let at = date(line.timestamp) else { return .no }
                    return .asks(Ask(text: text, at: at, menu: true))
                }
                last = line.message?.id ?? ""
                guard line.message?.stop_reason == "end_turn" else { continue }
                over = true
                if let text = blocks.last(where: { $0.type == "text" })?.text, let question = question(in: text), let at = date(line.timestamp) {
                    return .asks(Ask(text: question, at: at))
                }
            } else if line.type == "user" {
                let results = blocks.filter { $0.type == "tool_result" }
                if !results.isEmpty { answered.formUnion(results.map(\.answers)); continue }
                guard line.isMeta == true || line.origin?.kind == "task-notification" else { return .no }
            }
        }
        return whole ? .no : !over && earlier ? .turn : .unknown
    }

    private static func date(_ text: String?) -> Date? {
        text.flatMap { try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) }
            ?? text.flatMap { try? Date($0, strategy: .iso8601) }
    }

    static let questionLimit = 240

    /// The last question of the message's last paragraph; one followed by its choices counts too.
    static func question(in message: String) -> String? {
        var paragraphs: [[Substring]] = [[]]
        for line in message.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.allSatisfy(\.isWhitespace) { paragraphs.append([]) } else { paragraphs[paragraphs.count - 1].append(line) }
        }
        func isChoice(_ line: Substring) -> Bool {
            line.range(of: #"^\s*([-*•|]|\d+[.)])\s?"#, options: .regularExpression) != nil && !line.hasPrefix("**")
        }
        for paragraph in paragraphs.reversed() where !paragraph.isEmpty {
            let text = paragraph.reversed().drop { isChoice($0) && !$0.contains("?") }.reversed().joined(separator: " ")
            // Nothing but choices: the question is in the paragraph above.
            if text.isEmpty { continue }
            return lastQuestion(in: plain(text))
        }
        return nil
    }

    private static func lastQuestion(in text: String) -> String? {
        var found: String?
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence = sentence?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            let end = sentence.reversed().drop { "\"'”’)]".contains($0) }.first
            if end == "?" { found = sentence }
        }
        return ClaudeSessions.clean(found, limit: questionLimit)
    }

    /// Without Markdown's marks: links keep their words, code its text. A web address loses its "?…", which asks nothing.
    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"(https?://[^\s?]*)\?[^\s?]+"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"^\s*([-*•>]|#+|\d+[.)])\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression)
    }
}
