import Foundation

/// What a card shows: the output, or why there is none.
public enum Sample: Sendable, Equatable {
    case output(Output)
    /// The source answered, but not with valid schema-v1 output.
    case schemaError([String])
    /// The command failed or the URL didn't answer.
    case failed(String)
    /// A command that waits for the user's approval (`changed`: it was approved, then edited; `what`: the files or
    /// parts that changed, when known).
    case needsApproval(command: [String], changed: Bool, what: [String] = [])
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
    let calendar = CalendarSource()
    let weather = WeatherSource()
    let claude: ClaudeSessions
    let path: String
    let fetch: Fetch
    private let credentials: @Sendable ([String: String]) throws -> [String: String]

    public init(approvals: Approvals, states: StateStore, system: SystemStats = SystemStats(), path: String, fetch: Fetch = .live,
                claude: ClaudeSessions = ClaudeSessions(),
                credentials: @escaping @Sendable ([String: String]) throws -> [String: String] = { try CredentialStore().resolve($0) }) {
        (self.approvals, self.states, self.system, self.path, self.fetch) = (approvals, states, system, path, fetch)
        self.claude = claude
        self.credentials = credentials
    }

    /// `asks` false keeps a preview from bringing up a macOS permission prompt, and from sending a city being typed.
    public func sample(_ widget: Widget, asks: Bool = true) async -> Sample { await run(widget, asks: asks).sample }

    /// Source sampling and its bounded diagnostics are produced together; preview callers may discard the report.
    public func run(_ widget: Widget, asks: Bool = true) async -> SamplingRun {
        let started = Date()
        var approval = RunReport.Approval.notRequired
        var executable: String?
        var result: Runner.Result?
        var captured: Data?
        var environment: [String: String] = [:]
        var shortened: [String] = []
        var sample: Sample
        switch widget.source {
        case let .command(argv, timeout):
            executable = argv.first.flatMap { Runner.resolve($0, path: path) }
            switch approvals.verdict(Approvals.key(widget.id), command: argv, path: path, credentialReferences: widget.credentials ?? [:]) {
            case .approved: approval = .approved
            case let .needed(changed, what):
                let sample = Sample.needsApproval(command: argv, changed: changed, what: what)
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
                (sample, shortened) = Self.parsed(Output.check(run.stdout))
                // An unknown key is echoed back by name; keep credential values out of it all the same.
                if case let .schemaError(problems) = sample {
                    sample = .schemaError(problems.map { DiagnosticText.scrub($0, secrets: Array(environment.values)) })
                }
            }
        case let .http(url, map):
            if let url = URL(string: url), let data = await fetch.data(url) {
                captured = data
                if let map {
                    if let document = try? JSONSerialization.jsonObject(with: data) { (sample, shortened) = Self.parsed(Self.mapped(map, document)) }
                    else { sample = .schemaError(["$: the URL didn't return JSON"]) }
                } else { (sample, shortened) = Self.parsed(Output.check(data)) }
            } else { sample = .failed("no answer from \(url)") }
        case .push:
            switch states.read(widget.id) {
            case .missing: sample = .waiting
            case let .unreadable(reason): sample = .failed(reason)
            case let .invalid(problems): sample = .schemaError(problems)
            case let .output(checked): (sample, shortened) = (.output(checked.output), checked.shortened)
            }
        case let .system(metric): sample = .output(await system.output(metric))
        case let .openai(url): sample = .output(await ModelServer(url: url, fetch: fetch).output())
        case let .calendar(show, calendars): sample = .output(await calendar.output(show, calendars: calendars, asks: asks))
        case .claude: sample = await claude.sample(path: path)
        case let .weather(city): sample = asks ? await weather.sample(city, fetch: fetch) : .output(WeatherSource.notAsked)
        }
        return SamplingRun(sample: sample, report: RunReport(widget: widget, startedAt: started, sample: sample,
            approval: approval, executable: executable, result: result, output: captured, shortened: shortened, secrets: Array(environment.values)))
    }

    /// Builds schema-v1 output from `field → expression` over any JSON document.
    static func mapped(_ map: [String: String], _ document: Any) -> Result<CheckedOutput, SchemaErrors> {
        var object: [String: Any] = ["v": 1]
        var missing: [String] = []
        for (field, expression) in map {
            if let value = JSONPath.evaluate(expression, in: document) { object[field] = value } else {
                missing.append("map.\(field): nothing at \(expression)")
            }
        }
        let result = Output.check(object)
        if case let .failure(errors) = result { return .failure(SchemaErrors(missing + errors.problems)) }
        return missing.isEmpty ? result : .failure(SchemaErrors(missing))
    }

    /// Problems name paths and limits, never the printed values, so they are safe to show agents.
    static func parsed(_ result: Result<CheckedOutput, SchemaErrors>) -> (Sample, shortened: [String]) {
        switch result {
        case let .success(checked): (.output(checked.output), checked.shortened)
        case let .failure(errors): (.schemaError(errors.problems), [])
        }
    }
}
