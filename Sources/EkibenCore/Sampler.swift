import Foundation

/// What a card shows: the output, or why there is none.
public enum Sample: Sendable, Equatable {
    case output(Output)
    /// The source answered, but not with valid schema-v1 output.
    case schemaError([String])
    /// The command failed or the URL didn't answer.
    case failed(String)
    /// A command that waits for the user's approval (`changed`: it was approved, then edited).
    case needsApproval(command: [String], changed: Bool)
    /// A push widget nobody has pushed to yet.
    case waiting

    public var output: Output? {
        if case let .output(output) = self { return output }
        return nil
    }
}

/// Reads one widget's source once.
public struct Sampler: Sendable {
    let approvals: Approvals
    let states: StateStore
    let system: SystemStats
    let path: String
    let fetch: Fetch

    public init(approvals: Approvals, states: StateStore, system: SystemStats = SystemStats(), path: String, fetch: Fetch = .live) {
        (self.approvals, self.states, self.system, self.path, self.fetch) = (approvals, states, system, path, fetch)
    }

    public func sample(_ widget: Widget) async -> Sample {
        switch widget.source {
        case let .command(argv, timeout):
            switch approvals.verdict(Approvals.key(widget.id), command: argv, path: path) {
            case .approved: break
            case let .needed(changed): return .needsApproval(command: argv, changed: changed)
            case let .missing(problem): return .failed(problem)
            }
            let result = await Runner.run(argv, timeout: timeout ?? 10, path: path)
            if result.cancelled { return .failed("cancelled") }
            if result.stdoutTruncated { return .failed("source output exceeds \(Runner.stdoutLimit) bytes") }
            if result.timedOut { return .failed("timed out after \(Output.format(timeout ?? 10)) s") }
            guard result.status == 0 else {
                return .failed("exit \(result.status)" + (result.stderr.isEmpty ? "" : ": \(result.stderr.prefix(200))"))
            }
            return Self.parsed(Output.parse(result.stdout))
        case let .http(url, map):
            guard let url = URL(string: url), let data = await fetch.data(url) else { return .failed("no answer from \(url)") }
            guard let map else { return Self.parsed(Output.parse(data)) }
            guard let document = try? JSONSerialization.jsonObject(with: data) else { return .schemaError(["$: the URL didn't return JSON"]) }
            return Self.parsed(Self.mapped(map, document))
        case .push:
            return states.load(widget.id).map(Sample.output) ?? .waiting
        case let .system(metric):
            return .output(await system.output(metric))
        case let .openai(url):
            return .output(await ModelServer(url: url, fetch: fetch).output())
        }
    }

    /// Builds schema-v1 output from `field → expression` over any JSON document.
    static func mapped(_ map: [String: String], _ document: Any) -> Result<Output, SchemaErrors> {
        var object: [String: Any] = ["v": 1]
        var missing: [String] = []
        for (field, expression) in map {
            if let value = JSONPath.evaluate(expression, in: document) { object[field] = value } else {
                missing.append("map.\(field): nothing at \(expression)")
            }
        }
        let result = Output.from(object)
        if case let .failure(errors) = result { return .failure(SchemaErrors(missing + errors.problems)) }
        return missing.isEmpty ? result : .failure(SchemaErrors(missing))
    }

    static func parsed(_ result: Result<Output, SchemaErrors>) -> Sample {
        switch result {
        case let .success(output): .output(output)
        case let .failure(errors): .schemaError(errors.problems)
        }
    }
}
