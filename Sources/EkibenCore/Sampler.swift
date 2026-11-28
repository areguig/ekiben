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
    private let credentials: @Sendable ([String: String]) throws -> [String: String]

    public init(approvals: Approvals, states: StateStore, system: SystemStats = SystemStats(), path: String, fetch: Fetch = .live,
                credentials: @escaping @Sendable ([String: String]) throws -> [String: String] = { try CredentialStore().resolve($0) }) {
        (self.approvals, self.states, self.system, self.path, self.fetch) = (approvals, states, system, path, fetch)
        self.credentials = credentials
    }

    public func sample(_ widget: Widget) async -> Sample { await run(widget).sample }

    /// Source sampling and its bounded diagnostics are produced together; preview callers may discard the report.
    public func run(_ widget: Widget) async -> SamplingRun {
        let started = Date()
        var approval = RunReport.Approval.notRequired
        var executable: String?
        var result: Runner.Result?
        var captured: Data?
        var environment: [String: String] = [:]
        let sample: Sample
        switch widget.source {
        case let .command(argv, timeout):
            executable = argv.first.flatMap { Runner.resolve($0, path: path) }
            switch approvals.verdict(Approvals.key(widget.id), command: argv, path: path, credentialReferences: widget.credentials ?? [:]) {
            case .approved: approval = .approved
            case let .needed(changed):
                let sample = Sample.needsApproval(command: argv, changed: changed)
                return SamplingRun(sample: sample, report: RunReport(widget: widget, startedAt: started, sample: sample,
                    approval: changed ? .changed : .required, executable: executable))
            case let .missing(problem):
                let sample = Sample.failed(problem)
                return SamplingRun(sample: sample, report: RunReport(widget: widget, startedAt: started, sample: sample,
                    approval: .executableMissing, executable: executable))
            }
            do { environment = try credentials(widget.credentials ?? [:]) }
            catch {
                let sample = Sample.failed(error.localizedDescription)
                return SamplingRun(sample: sample, report: RunReport(widget: widget, startedAt: started, sample: sample,
                    approval: approval, executable: executable))
            }
            let run = await Runner.run(argv, timeout: timeout ?? 10, path: path, environment: environment)
            result = run
            let safeError = DiagnosticText.scrub(run.stderr, secrets: Array(environment.values))
            if run.cancelled { sample = .failed("cancelled") }
            else if run.stdoutTruncated { sample = .failed("source output exceeds \(Runner.stdoutLimit) bytes") }
            else if run.timedOut { sample = .failed("timed out after \(Output.format(timeout ?? 10)) s") }
            else if run.status != 0 {
                sample = .failed("exit \(run.status)" + (safeError.isEmpty ? "" : ": \(safeError.prefix(200))"))
            } else {
                if case let .schemaError(problems) = Self.parsed(Output.parse(run.stdout)) {
                    sample = .schemaError(problems.map { DiagnosticText.scrub($0, secrets: Array(environment.values)) })
                } else { sample = Self.parsed(Output.parse(run.stdout)) }
            }
        case let .http(url, map):
            if let url = URL(string: url), let data = await fetch.data(url) {
                captured = data
                if let map {
                    if let document = try? JSONSerialization.jsonObject(with: data) { sample = Self.parsed(Self.mapped(map, document)) }
                    else { sample = .schemaError(["$: the URL didn't return JSON"]) }
                } else { sample = Self.parsed(Output.parse(data)) }
            } else { sample = .failed("no answer from \(url)") }
        case .push:
            sample = states.load(widget.id).map(Sample.output) ?? .waiting
        case let .system(metric): sample = .output(await system.output(metric))
        case let .openai(url): sample = .output(await ModelServer(url: url, fetch: fetch).output())
        }
        return SamplingRun(sample: sample, report: RunReport(widget: widget, startedAt: started, sample: sample,
            approval: approval, executable: executable, result: result, output: captured, secrets: Array(environment.values)))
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
