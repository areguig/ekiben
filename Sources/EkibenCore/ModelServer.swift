import Foundation

/// An OpenAI-compatible model server seen from outside: stopped, starting, ready or generating, which model,
/// and the last request's speed when the server reports it (MTPLX /health and /metrics, llama.cpp /slots).
public struct ModelServer: Sendable {
    let base: URL
    let fetch: Fetch

    public init(url: String, fetch: Fetch = .live) {
        base = URL(string: url.hasSuffix("/") ? String(url.dropLast()) : url) ?? URL(string: "http://127.0.0.1")!
        self.fetch = fetch
    }

    public func output() async -> Output {
        var out = Output()
        let models: JSON
        switch await fetch.json(base.appending(path: "v1/models")) {
        case .unreachable:
            out.status = .muted; out.state = "Stopped"; out.pin = "off"
            return out
        case .failed:
            out.status = .warn; out.state = "Starting…"; out.pin = "…"
            return out
        case let .ok(json): models = json
        }
        out.title = JSONPath.value("$.data[0].id", in: models.value).map(JSONPath.text)
        out.status = .ok; out.state = "Ready"

        if case let .ok(health) = await fetch.json(base.appending(path: "health")),
           let active = JSONPath.value("$.active_requests", in: health.value) as? NSNumber {
            describe(health: health.value, active: active.intValue, into: &out)
            if case let .ok(metrics) = await fetch.json(base.appending(path: "metrics")) { describe(metrics: metrics.value, into: &out) }
        } else if case let .ok(slots) = await fetch.json(base.appending(path: "slots")), let list = slots.value as? [[String: Any]] {
            let busy = list.filter { ($0["is_processing"] as? Bool) == true }.count
            if busy > 0 { out.status = .busy; out.state = "Generating · \(busy) request\(busy == 1 ? "" : "s")" }
            out.rows = [Row(label: "Slots", value: "\(busy) busy of \(list.count)")]
        }
        if out.pin == nil { out.pin = out.value.map { "\($0) tok/s" } ?? (out.status == .busy ? "busy" : "ready") }
        return out
    }

    private func describe(health: Any, active: Int, into out: inout Output) {
        if active > 0 { out.status = .busy; out.state = "Generating · \(active) request\(active == 1 ? "" : "s")" }
        if let name = JSONPath.value("$.startup.backend.display_name", in: health) as? String { out.title = name }
        if let mode = JSONPath.value("$.runtime_mode", in: health) as? String { out.rows = [Row(label: "Mode", value: mode)] }
        if let level = JSONPath.value("$.thermal_pressure.level", in: health) as? String {
            out.tiles = [Row(label: "Thermal", value: level.capitalized, status: level == "nominal" ? .ok : .warn)]
        }
    }

    private func describe(metrics: Any, into out: inout Output) {
        guard let latest = JSONPath.value("$.latest", in: metrics) as? [String: Any] else { return }
        if let speed = latest["decode_tok_s"] as? Double { out.value = Output.format(speed); out.unit = "tok/s" }
        if let recent = JSONPath.value("$.recent", in: metrics) as? [[String: Any]] {
            let speeds = recent.compactMap { $0["decode_tok_s"] as? Double }.suffix(30)
            if speeds.count > 1 { out.spark = Spark(values: Array(speeds)) }
        }
        var rows = out.rows ?? []
        if let context = latest["context_len"] as? Double {
            let cached = (latest["cached_tokens"] as? Double).map { " · \(Self.compact($0)) cached" } ?? ""
            rows.insert(Row(label: "Context", value: Self.compact(context) + cached), at: 0)
        }
        var tiles: [Row] = []
        if let ttft = latest["ttft_s"] as? Double { tiles.append(Row(label: "First token", value: "\(Output.format(ttft)) s")) }
        if let drafted = latest["drafted_tokens"] as? Double, drafted > 0, let accepted = latest["accepted_drafts"] as? Double {
            tiles.append(Row(label: "Draft accept", value: "\(Int((accepted / drafted * 100).rounded()))%"))
        }
        out.tiles = Array((tiles + (out.tiles ?? [])).prefix(4))
        if (latest["finish_reason"] as? String) == "length" {
            rows.append(Row(label: "Last reply", value: "Hit max tokens", status: .warn))
        }
        out.rows = Array(rows.prefix(12))
    }

    /// 50836 → "50.8k".
    static func compact(_ x: Double) -> String {
        x >= 1000 ? "\(Output.format((x / 100).rounded() / 10))k" : Output.format(x)
    }
}

/// GETs JSON with a short timeout. A value so tests can swap it.
public struct Fetch: Sendable {
    public enum Reply: Sendable {
        case ok(JSON)
        /// Nothing answers (connection refused, timeout).
        case unreachable
        /// Something answered, but not 200 with JSON.
        case failed
    }

    public let json: @Sendable (URL) async -> Reply
    public let data: @Sendable (URL) async -> Data?
    public static let responseLimit = 1 << 20

    public init(json: @escaping @Sendable (URL) async -> Reply) {
        self.json = json; self.data = Self.data
    }

    public init(json: @escaping @Sendable (URL) async -> Reply,
                data: @escaping @Sendable (URL) async -> Data?) {
        self.json = json; self.data = data
    }

    public static let live = Fetch { url in
        switch await request(url) {
        case .unreachable: return .unreachable
        case .invalid: return .failed
        case let .bytes(data):
            guard let object = try? JSONSerialization.jsonObject(with: data) else { return .failed }
            return .ok(JSON(object))
        }
    }

    private enum Body { case bytes(Data), unreachable, invalid }

    private static func request(_ url: URL) async -> Body {
        guard !Task.isCancelled else { return .unreachable }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  response.expectedContentLength <= Int64(responseLimit) else { return .invalid }
            var data = Data()
            for try await byte in bytes {
                guard data.count < responseLimit else { return .invalid }
                data.append(byte)
            }
            return .bytes(data)
        } catch { return .unreachable }
    }

    /// Bounded raw bytes for HTTP widgets, with the same network policy as model-server reads.
    public static func data(_ url: URL) async -> Data? {
        if case let .bytes(data) = await request(url) { return data }
        return nil
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 10
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config)
    }()
}

/// A parsed JSON document. JSONSerialization makes immutable Foundation values, safe to hand across tasks.
public struct JSON: @unchecked Sendable {
    public let value: Any
    public init(_ value: Any) { self.value = value }
}
