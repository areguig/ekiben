import Foundation

/// One source attempt. Captured text is bounded and scrubbed for known credential patterns.
/// Arbitrary script output may still contain private data; copying excludes it by default.
public struct RunReport: Sendable, Equatable, Identifiable {
    public enum Outcome: String, Codable, Sendable {
        case success, noAccess, failed, timedOut, cancelled, invalidOutput, needsApproval, waiting

        /// Whether anything was run: a script waiting for approval or a push card waiting for data ran nothing.
        public var ran: Bool { self != .needsApproval && self != .waiting }
    }
    public enum Approval: String, Codable, Sendable {
        case notRequired, approved, required, changed, executableMissing
    }
    public let id: UUID
    public let widgetID: String
    public let sourceType: String
    public let startedAt: Date
    public let finishedAt: Date
    public var duration: TimeInterval { max(0, finishedAt.timeIntervalSince(startedAt)) }
    public let outcome: Outcome
    public let approval: Approval
    public let command: [String]?
    public let executable: String?
    public let endpoint: String?
    public let exitCode: Int32?
    public let message: String?
    public let stdout: String
    public let stderr: String
    public let truncated: Bool
    /// What was fitted to the schema's limits: "Shortened 3 row labels to 40 characters".
    public let shortened: [String]
    /// What changed since the user approved it, when it waits for approval again.
    public let changed: [String]

    init(widget: Widget, startedAt: Date, finishedAt: Date = Date(), sample: Sample, approval: Approval,
         executable: String? = nil, result: Runner.Result? = nil, output: Data? = nil, shortened: [String] = [], secrets: [String] = []) {
        id = UUID(); widgetID = widget.id; sourceType = widget.source.type
        self.startedAt = startedAt; self.finishedAt = finishedAt; self.approval = approval
        if case let .command(argv, _) = widget.source { command = DiagnosticText.command(argv) } else { command = nil }
        self.executable = executable.map { DiagnosticText.scrub($0) }
        switch widget.source {
        case let .http(url, _), let .openai(url): endpoint = DiagnosticText.scrub(url)
        default: endpoint = nil
        }
        exitCode = result?.status
        self.shortened = shortened
        if case let .needsApproval(_, _, what) = sample { changed = what } else { changed = [] }
        let rawOut = String(decoding: result?.stdout ?? output ?? Data(), as: UTF8.self)
        let rawErr = result?.stderr ?? ""
        stdout = String(DiagnosticText.scrub(rawOut, secrets: secrets).prefix(8192))
        stderr = String(DiagnosticText.scrub(rawErr, secrets: secrets).prefix(8192))
        truncated = result?.truncated == true || rawOut.count > 8192 || rawErr.count > 8192
        let reason: String?
        switch sample {
        case let .output(output):
            // A calendar card without access still shows (a warning with the way to allow it), but nothing was read.
            if case .calendar = widget.source, output.state == CalendarSource.noAccessState {
                outcome = .noAccess; reason = output.subtitle
            } else { outcome = .success; reason = nil }
        case let .failed(text):
            outcome = result?.cancelled == true ? .cancelled : result?.timedOut == true ? .timedOut : .failed
            reason = text
        case let .schemaError(problems): outcome = .invalidOutput; reason = problems.joined(separator: "\n")
        case let .needsApproval(_, wasApproved, what):
            outcome = .needsApproval
            reason = !wasApproved ? "Needs your approval before execution"
                : what.isEmpty ? "Changed since you approved it; needs your approval again"
                : "\(what.joined(separator: ", ")) changed since you approved it; needs your approval again"
        case .waiting: outcome = .waiting; reason = "Waiting for its first pushed update"
        }
        message = reason.map { String(DiagnosticText.scrub($0, secrets: secrets).prefix(1024)) }
    }

    public func copyText(includeOutput: Bool = false) -> String {
        var lines = ["Widget: \(widgetID)", "Source: \(sourceType)", "Outcome: \(outcome.rawValue)",
                     "Approval: \(approval.rawValue)", "Started: \(startedAt.formatted(.iso8601))",
                     "Duration: \(String(format: "%.3f", duration)) s"]
        if let command { lines.append("Command (display argv): \(command)") }
        if let executable { lines.append("Executable: \(executable)") }
        if let endpoint { lines.append("Endpoint: \(endpoint)") }
        if let exitCode { lines.append("Exit: \(exitCode)") }
        if let message { lines.append("Reason: \(message)") }
        lines += shortened.map { "Warning: \($0)" }
        if truncated { lines.append("Captured output was truncated") }
        if includeOutput {
            if !stdout.isEmpty { lines.append("stdout:\n" + stdout) }
            if !stderr.isEmpty { lines.append("stderr:\n" + stderr) }
        }
        return lines.joined(separator: "\n")
    }
}

public struct SamplingRun: Sendable {
    public let sample: Sample
    public let report: RunReport
}

/// Conservative display redaction, not an execution sandbox or a universal secret detector.
enum DiagnosticText {
    private static let sensitive = ["token", "access-token", "refresh-token", "password", "secret", "api-key", "apikey", "authorization", "cookie"]
    private static let patterns: [(NSRegularExpression, String)] = [
        (try! NSRegularExpression(pattern: #"(?im)\b(authorization|cookie)\s*:\s*[^\r\n]+"#), "$1: <redacted>"),
        (try! NSRegularExpression(pattern: #"(?i)\b(?:Bearer|Basic)[ \t]+[^\s\"'<>]+"#), "<redacted>"),
        (try! NSRegularExpression(pattern: #"(?i)([\"']?(?:[a-z0-9_-]*(?:token|secret|password)|api[_-]?key|authorization|cookie)[\"']?\s*[:=]\s*)(?:\"[^\"]*\"|'[^']*'|[^\s,;&]+)"#), "$1<redacted>"),
        (try! NSRegularExpression(pattern: #"(?i)(https?://)[^/\s@]+@"#), "$1<redacted>@"),
    ]

    static func scrub(_ text: String, secrets: [String] = []) -> String {
        let known = secrets.filter { !$0.isEmpty }.reduce(text) { $0.replacingOccurrences(of: $1, with: "<redacted>") }
        return patterns.reduce(known) { text, rule in
            rule.0.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.1)
        }
    }

    static func command(_ argv: [String]) -> [String] {
        var hideNext = false
        return argv.map { argument in
            if hideNext { hideNext = false; return "<redacted>" }
            let key = argument.trimmingCharacters(in: CharacterSet(charactersIn: "-")).lowercased().replacingOccurrences(of: "_", with: "-")
            if sensitive.contains(key) { hideNext = true }
            return scrub(argument)
        }
    }
}
