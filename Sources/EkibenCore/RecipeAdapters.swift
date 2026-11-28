import Foundation
import CoreFoundation

/// Read-only recipe adapters. They run in the separately approved bundled command helper.
public struct RecipeAdapters: Sendable {
    public struct Problem: Error, LocalizedError, Sendable {
        public let errorDescription: String?
        public init(_ message: String) { errorDescription = message }
    }
    private let fetch: @Sendable (URL) async -> Data?
    private let execute: @Sendable ([String]) async -> Runner.Result
    private let credential: @Sendable (String) -> String?

    public init(fetch: @escaping @Sendable (URL) async -> Data? = Fetch.data,
                execute: @escaping @Sendable ([String]) async -> Runner.Result = { argv in
                    await Runner.run(argv, timeout: 15, path: ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/opt/homebrew/bin")
                }, credential: @escaping @Sendable (String) -> String? = { ProcessInfo.processInfo.environment[$0] }) {
        self.fetch = fetch; self.execute = execute; self.credential = credential
    }

    public func output(_ recipe: String, options: [String: String]) async throws -> Output {
        let accepted: [String: Set<String>] = [
            "stock-quote": ["symbol", "currency"], "youtube-channel": ["channel", "metric"],
            "github-count": ["repo", "kind", "state"], "kubernetes": ["context", "namespace", "kind"],
            "claude-usage": ["file", "window"],
        ]
        guard let names = accepted[recipe], Set(options.keys).isSubset(of: names), options.values.allSatisfy({ $0.count <= 4096 }) else {
            throw Problem("Unknown recipe, unexpected option, or oversized input")
        }
        switch recipe {
        case "stock-quote":
            let symbol = try required("symbol", options)
            let key = try secret("ALPHAVANTAGE_API_KEY")
            let data = try await get("https://www.alphavantage.co/query", query: [("function", "GLOBAL_QUOTE"), ("symbol", symbol), ("apikey", key)])
            return try Self.stock(data, currency: options["currency"] ?? "USD")
        case "youtube-channel":
            let channel = try required("channel", options)
            let key = try secret("YOUTUBE_API_KEY")
            let lookup = channel.hasPrefix("UC") ? "id" : "forHandle"
            let data = try await get("https://www.googleapis.com/youtube/v3/channels", query: [("part", "snippet,statistics"), (lookup, channel), ("key", key)])
            return try Self.youtube(data, metric: options["metric"] ?? "subscribers")
        case "github-count":
            let repo = try required("repo", options)
            guard repo.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil, repo.count <= 100 else {
                throw Problem("Repository must be owner/name")
            }
            let kind = options["kind"] ?? "issues", state = options["state"] ?? "open"
            guard ["issues", "prs"].contains(kind), ["open", "closed"].contains(state) else { throw Problem("Choose issues or prs, and open or closed") }
            let data = try await command(["gh", "api", "--method", "GET", "search/issues", "-f", "q=repo:\(repo) is:\(kind == "prs" ? "pr" : "issue") is:\(state)"], help: "Install gh, run gh auth login, and check repository access")
            return try Self.github(data, repo: repo, kind: kind, state: state)
        case "kubernetes":
            let kind = options["kind"] ?? "pods"
            guard ["pods", "deployments"].contains(kind) else { throw Problem("Choose pods or deployments") }
            let namespace = options["namespace"] ?? "default"
            guard !namespace.isEmpty, !namespace.hasPrefix("-"), namespace.count <= 253 else { throw Problem("Choose a valid namespace") }
            var argv = ["kubectl"]
            if let context = options["context"], !context.isEmpty {
                guard !context.hasPrefix("-") else { throw Problem("Choose a valid context") }
                argv += ["--context", context]
            }
            argv += ["--namespace", namespace, "get", kind, "-o", "json"]
            let data = try await command(argv, help: "Install kubectl and check the selected context, namespace and read permissions")
            return try Self.kubernetes(data, kind: kind, namespace: namespace)
        case "claude-usage":
            let path = Runner.expand(try required("file", options))
            let handle: FileHandle
            do { handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path)) }
            catch { throw Problem("Capture Claude Code status-line JSON to the selected file first") }
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: Fetch.responseLimit + 1), data.count <= Fetch.responseLimit else {
                throw Problem("Status-line file is too large")
            }
            var output = try Self.claude(data, window: options["window"] ?? "five_hour")
            if let stamp = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                output.rows = (output.rows ?? []) + [Row(label: "Captured", value: stamp.formatted(date: .abbreviated, time: .shortened))]
                if Date().timeIntervalSince(stamp) > 300 { output.status = .warn; output.state = "Capture is old" }
            }
            return output
        default: throw Problem("Unknown recipe")
        }
    }

    private func required(_ key: String, _ options: [String: String]) throws -> String {
        guard let value = options[key], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Problem("\(key) is required") }
        return value
    }
    private func secret(_ name: String) throws -> String {
        guard let value = credential(name), !value.isEmpty else { throw Problem("Add the recipe's Keychain reference in Settings → Keys") }
        return value
    }
    private func get(_ base: String, query: [(String, String)]) async throws -> Data {
        var url = URLComponents(string: base)!
        url.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let data = await fetch(url.url!) else { throw Problem("Provider unavailable: check the connection, key and quota") }
        return data
    }
    private func command(_ argv: [String], help: String) async throws -> Data {
        let result = await execute(argv)
        guard result.status == 0, !result.truncated else { throw Problem(help) }
        return result.stdout
    }
    private static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Problem("Provider did not return a JSON object") }
        return object
    }
    private static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite { return n.doubleValue }
        if let text = value as? String, let n = Double(text), n.isFinite { return n }
        return nil
    }

    public static func stock(_ data: Data, currency: String) throws -> Output {
        let object = try object(data)
        guard object["Information"] == nil, object["Note"] == nil, object["Error Message"] == nil,
              let quote = object["Global Quote"] as? [String: Any],
              let price = number(quote["05. price"]), price >= 0,
              let date = quote["07. latest trading day"] as? String, !date.isEmpty else {
            throw Problem("Stock quote unavailable: check the symbol, key and provider quota")
        }
        var out = Output(); out.status = .ok
        out.value = String(format: "%.2f", price); out.unit = String(currency.prefix(16))
        out.subtitle = "End-of-day quote · \(date)"
        if let change = quote["10. change percent"] as? String { out.rows = [Row(label: "Change", value: String(change.prefix(60)))] }
        return out
    }

    public static func github(_ data: Data, repo: String, kind: String, state: String) throws -> Output {
        let object = try object(data)
        guard let count = number(object["total_count"]), count >= 0, count.rounded() == count else { throw Problem("GitHub count unavailable") }
        var out = Output(); out.value = String(format: "%.0f", count); out.unit = kind == "prs" ? "PRs" : "issues"
        out.status = object["incomplete_results"] as? Bool == true ? .warn : .ok
        out.subtitle = String("\(repo) · \(state)".prefix(120))
        if out.status == .warn { out.state = "Partial search results" }
        return out
    }

    public static func youtube(_ data: Data, metric: String) throws -> Output {
        let object = try object(data)
        guard object["error"] == nil, let item = (object["items"] as? [[String: Any]])?.first,
              let stats = item["statistics"] as? [String: Any],
              let key = ["subscribers": "subscriberCount", "views": "viewCount", "videos": "videoCount"][metric] else {
            throw Problem("YouTube unavailable: check channel, key, API access and quota")
        }
        var out = Output(); out.status = .ok
        if metric == "subscribers", stats["hiddenSubscriberCount"] as? Bool == true {
            out.value = "Hidden"; out.status = .muted
        } else {
            guard let count = stats[key] as? String, count.range(of: #"^[0-9]{1,24}$"#, options: .regularExpression) != nil else {
                throw Problem("This YouTube statistic is unavailable")
            }
            out.value = count
        }
        out.unit = metric
        let title = (item["snippet"] as? [String: Any])?["title"] as? String ?? "YouTube channel"
        out.subtitle = String((title + (metric == "subscribers" ? " · subscribers may be rounded" : "")).prefix(120))
        return out
    }

    public static func kubernetes(_ data: Data, kind: String, namespace: String) throws -> Output {
        let object = try object(data)
        guard let items = object["items"] as? [[String: Any]] else { throw Problem("Cluster data unavailable; check kubectl permissions") }
        let visible = items.filter { ($0["metadata"] as? [String: Any])?["deletionTimestamp"] == nil }
        let notReady = visible.filter { item in
            let status = item["status"] as? [String: Any] ?? [:]
            if kind == "deployments" {
                let desired = number((item["spec"] as? [String: Any])?["replicas"]) ?? 1
                return (number(status["availableReplicas"]) ?? 0) < desired
            }
            if status["phase"] as? String == "Succeeded" { return false }
            guard status["phase"] as? String == "Running", let conditions = status["conditions"] as? [[String: Any]] else { return true }
            return !conditions.contains { $0["type"] as? String == "Ready" && $0["status"] as? String == "True" }
        }.count
        var out = Output(); out.value = "\(notReady)"; out.unit = "not ready"; out.status = notReady == 0 ? .ok : .warn
        out.subtitle = String("\(namespace) · \(visible.count) \(kind)".prefix(120))
        return out
    }

    public static func claude(_ data: Data, window: String) throws -> Output {
        let object = try object(data)
        guard ["five_hour", "seven_day"].contains(window),
              let limits = object["rate_limits"] as? [String: Any], let selected = limits[window] as? [String: Any],
              let used = number(selected["used_percentage"]), (0...100).contains(used) else {
            throw Problem("Selected usage window unavailable in the captured Claude status-line data")
        }
        var out = Output(); out.value = Output.format(used); out.unit = "% used"; out.progress = used / 100
        out.status = used >= 95 ? .warn : .ok
        out.subtitle = "Captured Claude data · \(window == "five_hour" ? "5-hour" : "7-day") window"
        if let reset = number(selected["resets_at"]) {
            out.rows = [Row(label: "Resets", value: Date(timeIntervalSince1970: reset).formatted(date: .abbreviated, time: .shortened))]
        }
        return out
    }
}
