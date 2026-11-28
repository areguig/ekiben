import Foundation
import Testing
@testable import EkibenCore

@Suite struct RecipeTests {
    func data(_ json: String) -> Data { Data(json.utf8) }

    @Test func stockShowsMarketDateAndRateLimitsNeverBecomeZero() throws {
        let output = try RecipeAdapters.stock(data(#"{"Global Quote":{"05. price":"214.3200","07. latest trading day":"2026-11-27","10. change percent":"1.25%"}}"#), currency: "USD")
        #expect(output.value == "214.32")
        #expect(output.subtitle == "End-of-day quote · 2026-11-27")
        for response in [#"{"Information":"daily quota reached"}"#, #"{"Note":"rate limited"}"#, #"{"Global Quote":{}}"#, #"{"Global Quote":{"05. price":true,"07. latest trading day":"x"}}"#] {
            #expect(throws: (any Error).self) { try RecipeAdapters.stock(data(response), currency: "USD") }
        }
    }

    @Test func hiddenOrMissingYouTubeStatisticsAreExplicit() throws {
        let hidden = try RecipeAdapters.youtube(data(#"{"items":[{"statistics":{"hiddenSubscriberCount":true},"snippet":{"title":"Example"}}]}"#), metric: "subscribers")
        #expect(hidden.value == "Hidden")
        #expect(hidden.status == .muted)
        #expect(throws: (any Error).self) { try RecipeAdapters.youtube(data(#"{"items":[]}"#), metric: "subscribers") }
        #expect(throws: (any Error).self) { try RecipeAdapters.youtube(data(#"{"items":[{"statistics":{}}]}"#), metric: "views") }
    }

    @Test func kubernetesCountsUnreadyWithoutFlaggingCompletedOrScaledDownWork() throws {
        let pods = try RecipeAdapters.kubernetes(data(#"{"items":[{"status":{"phase":"Succeeded"}},{"status":{"phase":"Running","conditions":[{"type":"Ready","status":"True"}]}},{"status":{"phase":"Pending"}},{"metadata":{"deletionTimestamp":"now"},"status":{"phase":"Failed"}}]}"#), kind: "pods", namespace: "test")
        #expect(pods.value == "1")
        #expect(pods.subtitle == "test · 3 pods")
        let deployments = try RecipeAdapters.kubernetes(data(#"{"items":[{"spec":{"replicas":0}},{"spec":{"replicas":3},"status":{"availableReplicas":2}}]}"#), kind: "deployments", namespace: "test")
        #expect(deployments.value == "1")
        #expect(throws: (any Error).self) { try RecipeAdapters.kubernetes(data(#"{"message":"Forbidden"}"#), kind: "pods", namespace: "test") }
    }

    @Test func absentQuotaWindowsAreUnavailable() throws {
        #expect(throws: (any Error).self) { try RecipeAdapters.claude(data(#"{"rate_limits":{}}"#), window: "five_hour") }
        #expect(throws: (any Error).self) { try RecipeAdapters.claude(data(#"{"rate_limits":{"five_hour":{"used_percentage":101}}}"#), window: "five_hour") }
        let output = try RecipeAdapters.claude(data(#"{"rate_limits":{"five_hour":{"used_percentage":96}}}"#), window: "five_hour")
        #expect(output.progress == 0.96)
        #expect(output.status == .warn)
    }

    @Test func commandsUseExplicitReadOnlyArguments() async throws {
        let adapters = RecipeAdapters(execute: { argv in
            #expect(argv == ["gh", "api", "--method", "GET", "search/issues", "-f", "q=repo:owner/repo is:pr is:closed"])
            return Runner.Result(stdout: Data(#"{"total_count":12,"incomplete_results":true}"#.utf8), stderr: "", status: 0, timedOut: false)
        })
        let output = try await adapters.output("github-count", options: ["repo": "owner/repo", "kind": "prs", "state": "closed"])
        #expect(output.value == "12")
        #expect(output.status == .warn)
        await #expect(throws: (any Error).self) { try await adapters.output("github-count", options: ["repo": "owner/repo; echo bad"]) }
    }

    @Test func stockUsesDocumentedDemoQueryOrderAndEnvironmentOnlyKey() async throws {
        let adapters = RecipeAdapters(fetch: { url in
            #expect(url.absoluteString == "https://www.alphavantage.co/query?function=GLOBAL_QUOTE&symbol=IBM&apikey=demo")
            return Data(#"{"Global Quote":{"05. price":"248.08","07. latest trading day":"2026-11-27"}}"#.utf8)
        }, credential: { name in
            #expect(name == "ALPHAVANTAGE_API_KEY")
            return "demo"
        })
        let output = try await adapters.output("stock-quote", options: ["symbol": "IBM"])
        #expect(output.value == "248.08")
    }

    @Test func keysStayOutOfWidgetArgumentsAndChoicesAreValidated() throws {
        let widget = try Preset.stockQuote.make(["key": "finance-key"])
        #expect(widget.credentials == ["ALPHAVANTAGE_API_KEY": "finance-key"])
        if case let .command(argv, _) = widget.source {
            #expect(argv.contains("--symbol=IBM"))
            #expect(!argv.joined().contains("finance-key"))
        } else { Issue.record("Expected approved command source") }
        #expect(throws: (any Error).self) { try Preset.youtubeChannel.make(["channel": "@example", "key": "yt", "metric": "invalid"]) }
        #expect(throws: (any Error).self) { try Preset.stockQuote.make(["key": "raw credential value!"]) }
    }
}
