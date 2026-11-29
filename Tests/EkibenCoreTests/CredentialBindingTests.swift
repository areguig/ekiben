import Foundation
import Testing
@testable import EkibenCore

@Suite struct CredentialBindingTests {
    @Test func bindingChangesRequireApprovalButOldEmptyBindingsKeepTheirFingerprint() throws {
        let home = try TempHome()
        let command = ["/bin/echo", "value"]
        let path = "/usr/bin:/bin"
        let approvals = Approvals(file: home.paths.approvals)
        try approvals.approve("w", command: command, path: path)
        #expect(approvals.verdict("w", command: command, path: path) == .approved)
        #expect(approvals.verdict("w", command: command, path: path, credentialReferences: ["API_KEY": "one"]) == .needed(changed: true, what: [Approvals.credentialsPart]))
        try approvals.approve("w", command: command, path: path, credentialReferences: ["API_KEY": "one"])
        #expect(approvals.verdict("w", command: command, path: path, credentialReferences: ["API_KEY": "one"]) == .approved)
        #expect(approvals.verdict("w", command: command, path: path, credentialReferences: ["API_KEY": "two"]) == .needed(changed: true, what: [Approvals.credentialsPart]))
    }

    @Test func credentialsAreResolvedAfterApprovalAndKnownValuesNeverReachDiagnostics() async throws {
        let home = try TempHome()
        let script = try home.script("credential.sh", "printf '%s' \"$API_KEY\" >&2; exit 4")
        let widget = Widget(id: "w", title: "W", source: .command(argv: [script], timeout: 5), credentials: ["API_KEY": "test-reference"])
        let approvals = Approvals(file: home.paths.approvals)
        let sampler = Sampler(approvals: approvals, states: StateStore(folder: home.paths.state), path: "/usr/bin:/bin",
            credentials: { references in
                #expect(references == ["API_KEY": "test-reference"])
                return ["API_KEY": "pretend-runtime-value"]
            })
        #expect(await sampler.run(widget).report.approval == .required)
        try approvals.approve("w", command: [script], path: "/usr/bin:/bin", credentialReferences: widget.credentials!)
        let run = await sampler.run(widget)
        #expect(run.report.exitCode == 4)
        #expect(!run.report.stderr.contains("pretend-runtime-value"))
        #expect(!run.report.copyText(includeOutput: true).contains("pretend-runtime-value"))
        if case let .failed(message) = run.sample { #expect(!message.contains("pretend-runtime-value")) }
        else { Issue.record("Expected command failure") }
    }

    @Test func invalidBindingsAreRefusedWithoutReadingTheKeychain() throws {
        let widget = Widget(id: "w", title: "W", source: .push, credentials: ["bad env": "secret literal with spaces"])
        #expect(!widget.problems().isEmpty)
        #expect(throws: StoreError.self) { _ = try CredentialStore().resolve(["bad env": "bad"]) }
        #expect(!CredentialStore.validReference("../other-service"))
    }
}
