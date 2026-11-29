import Foundation
import Testing
@testable import EkibenCore

@Suite struct UpdateCheckerTests {
    @Test func numericVersionsRejectJunkAndCompareComponents() throws {
        #expect(try #require(ReleaseVersion("1.0")) < #require(ReleaseVersion("1.0.1")))
        #expect(try #require(ReleaseVersion("1.9")) < #require(ReleaseVersion("1.10")))
        #expect(ReleaseVersion("v1.2.0") == ReleaseVersion("1.2"))
        for junk in ["", "v", "1..2", "1.2-beta", " 1.2", "1.-2", "1.a", "1.", "١.٢"] {
            #expect(ReleaseVersion(junk) == nil)
        }
    }

    @Test func missingOfflineAndInvalidReleasesStayQuiet() async {
        for status in [404, 403, 429, 500] {
            let checker = UpdateChecker { request in
                (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            #expect(await checker.check(currentVersion: "1.0") == nil)
        }
        let offline = UpdateChecker { _ in throw URLError(.notConnectedToInternet) }
        #expect(await offline.check(currentVersion: "1.0") == nil)
        for body in ["not json", #"{"tag_name":"junk","html_url":"https://github.com/areguig/ekiben/releases/tag/v2"}"#,
                     #"{"tag_name":"v2","html_url":"https://example.com/release"}"#] {
            let checker = UpdateChecker { request in
                (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            #expect(await checker.check(currentVersion: "1.0") == nil)
        }
    }

    @Test func conditionalRequestsReuseOnlyValidatedMetadata() async throws {
        let fixture = ReleaseFetch()
        let checker = UpdateChecker(fetch: { request in await fixture.fetch(request) })
        let first = try #require(await checker.check(currentVersion: "1.0"))
        #expect(first.version == "1.10")
        #expect(first.name == "A new Ekiben")
        #expect(await checker.check(currentVersion: "1.0") == first)
        #expect(await checker.check(currentVersion: "1.10") == nil)
        #expect(await fixture.count == 3)
    }

    @Test func notificationPolicyRemembersVersionsAndRespectsOptOut() {
        let release = AppRelease(version: "1.2", url: URL(string: "https://github.com/areguig/ekiben/releases/tag/v1.2")!, name: "Release")
        #expect(UpdateChecker.shouldNotify(release, lastNotified: nil, enabled: true))
        #expect(!UpdateChecker.shouldNotify(release, lastNotified: "v1.2.0", enabled: true))
        #expect(!UpdateChecker.shouldNotify(release, lastNotified: nil, enabled: false))
        #expect(UpdateChecker.shouldNotify(release, lastNotified: "1.1", enabled: true))
    }

    @Test func dailyScheduleAndOldSettings() throws {
        let now = Date()
        #expect(UpdateChecker.isDue(lastCheck: nil, now: now))
        #expect(!UpdateChecker.isDue(lastCheck: now.addingTimeInterval(-86_399), now: now))
        #expect(UpdateChecker.isDue(lastCheck: now.addingTimeInterval(-86_400), now: now))
        let old = try JSONDecoder().decode(Settings.self, from: Data("{}".utf8))
        #expect(old.checkForUpdates != false)
        var settings = old
        settings.updateLastCheck = now
        settings.updateLastNotified = "1.2"
        #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings)) == settings)
    }
}

private actor ReleaseFetch {
    var count = 0
    func fetch(_ request: URLRequest) -> (Data, HTTPURLResponse) {
        #expect(request.url?.absoluteString == "https://api.github.com/repos/areguig/ekiben/releases/latest")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.timeoutInterval == 10)
        count += 1
        if count == 1 {
            #expect(request.value(forHTTPHeaderField: "If-None-Match") == nil)
            return (Data(#"{"tag_name":"v1.10","html_url":"https://github.com/areguig/ekiben/releases/tag/v1.10","name":"A new Ekiben"}"#.utf8),
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"release-1\""])!)
        }
        #expect(request.value(forHTTPHeaderField: "If-None-Match") == "\"release-1\"")
        return (Data(), HTTPURLResponse(url: request.url!, statusCode: 304, httpVersion: nil, headerFields: nil)!)
    }
}
