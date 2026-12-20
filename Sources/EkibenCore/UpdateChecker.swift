import Foundation

/// A numeric release version. Suffixes and malformed tags are deliberately not guessed at.
public struct ReleaseVersion: Comparable, Sendable {
    private let parts: [UInt64]

    public init?(_ text: String) {
        let text = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !fields.isEmpty, fields.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        let numbers = fields.compactMap { UInt64($0) }
        guard numbers.count == fields.count else { return nil }
        var parts = numbers
        while parts.count > 1, parts.last == 0 { parts.removeLast() }
        self.parts = parts
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        for index in 0..<max(lhs.parts.count, rhs.parts.count) {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0
            let right = index < rhs.parts.count ? rhs.parts[index] : 0
            if left != right { return left < right }
        }
        return false
    }
}

public struct AppRelease: Codable, Equatable, Sendable {
    public let version: String
    public let url: URL
    public let name: String

    public init(version: String, url: URL, name: String) {
        self.version = version; self.url = url; self.name = name
    }
}

/// Only asks GitHub for public release metadata. An unavailable answer is never an actionable error.
public actor UpdateChecker {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    public static let interval: TimeInterval = 24 * 60 * 60
    private let fetch: Fetch
    private var etag: String?
    private var cached: AppRelease?

    public init(fetch: @escaping Fetch = UpdateChecker.live) { self.fetch = fetch }

    public func check(currentVersion: String) async -> AppRelease? {
        guard let current = ReleaseVersion(currentVersion) else { return nil }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/areguig/ekiben/releases/latest")!)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        do {
            let (data, response) = try await fetch(request)
            let release: AppRelease
            if response.statusCode == 304, let cached {
                release = cached
            } else {
                guard response.statusCode == 200, data.count <= 1_048_576,
                      let payload = try? JSONDecoder().decode(Payload.self, from: data),
                      ReleaseVersion(payload.tag_name) != nil,
                      let url = URL(string: payload.html_url), Self.isReleaseURL(url) else {
                    // Do not reuse stale metadata after a missing or invalid release.
                    etag = nil; cached = nil
                    return nil
                }
                release = AppRelease(version: payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name,
                                     url: url, name: payload.name ?? payload.tag_name)
                etag = response.value(forHTTPHeaderField: "ETag")
                cached = release
            }
            guard let version = ReleaseVersion(release.version), current < version else { return nil }
            return release
        } catch { return nil }
    }

    public static func isReleaseURL(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com" && url.user == nil && url.password == nil &&
            url.path.hasPrefix("/areguig/ekiben/releases/")
    }

    public static func shouldNotify(_ release: AppRelease, lastNotified: String?, enabled: Bool) -> Bool {
        enabled && ReleaseVersion(release.version) != lastNotified.flatMap(ReleaseVersion.init)
    }

    public static func isDue(lastCheck: Date?, now: Date = Date()) -> Bool {
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= interval
    }

    private struct Payload: Decodable {
        let tag_name: String
        let html_url: String
        let name: String?
    }

    public static let live: Fetch = { request in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration, delegate: NoReleaseRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }
}

private final class NoReleaseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// A newer Ekiben installed over the running one (`brew upgrade`, a copy over the app): the process keeps the old
/// version until it restarts. Read by path each time, never through `Bundle`, which caches its Info.plist.
public enum InstalledUpdate {
    /// The version in `app`'s Info.plist when it is strictly newer than `running`. A missing or unreadable plist
    /// (an installer halfway through replacing the bundle) says nothing.
    public static func version(of app: URL, newerThan running: String) -> String? {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let installed = info["CFBundleShortVersionString"] as? String,
              let new = ReleaseVersion(installed), let current = ReleaseVersion(running), current < new
        else { return nil }
        return installed
    }

    /// Restart: starts the helper that opens `app` once this process has exited, then quits (`quit`). Nothing quits
    /// if the helper couldn't start.
    public static func restart(_ app: URL, arguments: [String], pid: Int32 = getpid(), open: String = "/usr/bin/open",
                               wait: Double = 60, quit: () -> Void) throws {
        try relaunch(app, after: pid, arguments: arguments, open: open, wait: wait)
        quit()
    }

    /// Opens `app` again once process `pid` has exited, from a detached shell that outlives it, so the relaunched app
    /// is whatever is installed at that path then and never meets the old process on the same port. `arguments` are
    /// the old process's own (`--home`, `--port`), so an instance comes back on the same data folder.
    public static func relaunch(_ app: URL, after pid: Int32, arguments: [String] = [], open: String = "/usr/bin/open",
                                wait: Double = 60) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = relaunchArguments(app, after: String(pid), arguments: arguments, open: open, wait: wait)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    /// The arguments of the `/bin/sh` that relaunches. It waits up to `wait` seconds for the old process; if that
    /// process is still running then, it opens nothing, so a quit that failed never leaves two instances on one data
    /// folder and port. It opens a new instance (`open -n`): another instance of the same app, on another data
    /// folder, would otherwise be brought forward instead and these arguments dropped. Each argument passes on as it was.
    static func relaunchArguments(_ app: URL, after pid: String, arguments: [String], open: String, wait: Double = 60) -> [String] {
        ["-c", "i=0; while kill -0 \"$1\" 2>/dev/null; do [ $i -ge \"$2\" ] && exit 0; sleep 0.2; i=$((i+1)); done; o=$3; a=$4; shift 4; exec \"$o\" -n \"$a\" --args \"$@\"",
         "relaunch", pid, String(max(1, Int(wait / 0.2))), open, app.path] + arguments
    }
}
