import Foundation

/// Script reports go through the running app; the CLI never writes Inbox storage itself.
public enum InboxClient {
    public static func report(_ data: Data, paths: Paths = .standard, port: Int = 7650) async throws -> Data {
        guard data.count <= 1 << 20, (1...65535).contains(port) else { throw StoreError.invalid(["Invalid report size or port"]) }
        let report = try JSONDecoder().decode(InboxReport.self, from: data)
        let problems = report.problems()
        guard problems.isEmpty else { throw StoreError.invalid(problems) }
        // Do not create a token if the app has never run or this is the wrong data folder.
        guard let token = try? String(contentsOf: paths.token, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            throw StoreError.invalid(["Open Ekiben first; its local connection token is missing"])
        }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/inbox")!, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do { (bytes, response) = try await session.bytes(for: request) }
        catch { throw StoreError.invalid(["Cannot reach Ekiben; open the app and check its port"] ) }
        guard let http = response as? HTTPURLResponse else { throw StoreError.invalid(["Invalid response from Ekiben"]) }
        guard http.statusCode == 200 else {
            throw StoreError.invalid([http.statusCode == 401 ? "Ekiben refused the local token; check the selected data folder" : "Ekiben refused the report (HTTP \(http.statusCode))"])
        }
        var result = Data()
        for try await byte in bytes {
            guard result.count < 1 << 20 else { throw StoreError.invalid(["Ekiben response is too large"]) }
            result.append(byte)
        }
        return result
    }
}
