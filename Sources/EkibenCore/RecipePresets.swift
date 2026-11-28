import Foundation

extension Preset {
    /// The helper is adjacent to Ekiben in the app bundle (and SwiftPM's products folder).
    static var helper: String {
        (Bundle.main.executableURL?.deletingLastPathComponent() ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
            .appending(path: "ekiben-cli").path
    }

    private static func recipe(_ id: String, title: String, icon: String, every: Double,
                               options: [(String, String)], credentials: [String: String]? = nil) -> Widget {
        let argv = [helper, "source", id] + options.map { "--\($0.0)=\($0.1)" }
        return Widget(id: slug(title), title: title, icon: icon, every: every,
                      source: .command(argv: argv, timeout: 20), credentials: credentials)
    }

    static let stockQuote = Preset(id: "stock-quote", title: "Stock quote",
        summary: "Alpha Vantage end-of-day quotes. Add your API key in Keys; market time is shown separately from refresh time.",
        icon: "chart.line.uptrend.xyaxis", category: "Finance", params: [
            Param(name: "title", summary: "card title", fallback: "Stock quote"),
            Param(name: "symbol", summary: "provider ticker, e.g. IBM", fallback: "IBM"),
            Param(name: "currency", summary: "display currency for the selected symbol", fallback: "USD"),
            Param(name: "key", summary: "Alpha Vantage Keychain reference", fallback: nil, kind: .credentialReference),
        ], build: { p in
            recipe("stock-quote", title: p["title"]!, icon: "chart.line.uptrend.xyaxis", every: 14400,
                   options: [("symbol", p["symbol"]!), ("currency", p["currency"]!)], credentials: ["ALPHAVANTAGE_API_KEY": p["key"]!])
        })

    static let githubCount = Preset(id: "github-count", title: "GitHub count",
        summary: "Issue or pull request counts through gh. Uses gh's signed-in account, or an optional Keychain token reference.",
        icon: "number.square", category: "Development", params: [
            Param(name: "title", summary: "card title", fallback: "GitHub count"),
            Param(name: "repo", summary: "owner/repository", fallback: nil),
            Param(name: "kind", summary: "what to count", fallback: "issues", kind: .choice(["issues", "prs"])),
            Param(name: "state", summary: "issue state", fallback: "open", kind: .choice(["open", "closed"])),
            Param(name: "token", summary: "optional GH_TOKEN Keychain reference; blank uses gh auth", fallback: "", kind: .credentialReference),
        ], build: { p in
            recipe("github-count", title: p["title"]!, icon: "number.square", every: 300,
                   options: [("repo", p["repo"]!), ("kind", p["kind"]!), ("state", p["state"]!)],
                   credentials: p["token"]!.isEmpty ? nil : ["GH_TOKEN": p["token"]!])
        })

    static let youtubeChannel = Preset(id: "youtube-channel", title: "YouTube channel",
        summary: "Public channel statistics from the YouTube Data API. Subscriber counts may be rounded or hidden. Requires your API key in Keys.",
        icon: "play.rectangle", category: "Web", params: [
            Param(name: "title", summary: "card title", fallback: "YouTube channel"),
            Param(name: "channel", summary: "channel ID (UC…) or @handle", fallback: nil),
            Param(name: "metric", summary: "statistic", fallback: "subscribers", kind: .choice(["subscribers", "views", "videos"])),
            Param(name: "key", summary: "YouTube API Keychain reference", fallback: nil, kind: .credentialReference),
        ], build: { p in
            recipe("youtube-channel", title: p["title"]!, icon: "play.rectangle", every: 900,
                   options: [("channel", p["channel"]!), ("metric", p["metric"]!)], credentials: ["YOUTUBE_API_KEY": p["key"]!])
        })

    static let kubernetes = Preset(id: "kubernetes", title: "Kubernetes health",
        summary: "Pods or deployments not ready, read with kubectl. Choose a namespace and context; blank context uses kubectl's current one.",
        icon: "shippingbox", category: "Development", params: [
            Param(name: "title", summary: "card title", fallback: "Kubernetes"),
            Param(name: "context", summary: "kubectl context, blank uses current context", fallback: ""),
            Param(name: "namespace", summary: "namespace to inspect", fallback: "default"),
            Param(name: "kind", summary: "resource kind", fallback: "pods", kind: .choice(["pods", "deployments"])),
        ], build: { p in
            recipe("kubernetes", title: p["title"]!, icon: "shippingbox", every: 30,
                   options: [("context", p["context"]!), ("namespace", p["namespace"]!), ("kind", p["kind"]!)])
        })

    static let claudeUsage = Preset(id: "claude-usage", title: "Claude usage",
        summary: "Read a captured Claude Code status-line JSON file. Optional recipe; missing windows stay unavailable. No cookies or account scanning.",
        icon: "chart.bar", category: "Local AI", params: [
            Param(name: "title", summary: "card title", fallback: "Claude usage"),
            Param(name: "file", summary: "captured status-line JSON file", fallback: "~/.config/ekiben/claude-status.json"),
            Param(name: "window", summary: "usage window", fallback: "five_hour", kind: .choice(["five_hour", "seven_day"])),
        ], build: { p in
            recipe("claude-usage", title: p["title"]!, icon: "chart.bar", every: 30,
                   options: [("file", Runner.expand(p["file"]!)), ("window", p["window"]!)])
        })
}
