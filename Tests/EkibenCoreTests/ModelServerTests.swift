import Foundation
import Testing
@testable import EkibenCore

@Suite struct ModelServerTests {
    /// A fake server: path → reply.
    func server(_ replies: [String: Fetch.Reply]) -> ModelServer {
        ModelServer(url: "http://127.0.0.1:8001", fetch: Fetch { url in replies[url.path()] ?? .failed })
    }

    func json(_ text: String) -> Fetch.Reply { .ok(JSON(try! JSONSerialization.jsonObject(with: Data(text.utf8)))) }

    @Test func stoppedWhenNothingAnswers() async {
        let out = await server(["/v1/models": .unreachable]).output()
        #expect(out.status == .muted)
        #expect(out.state == "Stopped")
    }

    @Test func startingWhenItAnswersWithoutModels() async {
        #expect(await server(["/v1/models": .failed]).output().state == "Starting…")
    }

    @Test func plainServerIsReadyWithItsModel() async {
        let out = await server(["/v1/models": json(#"{"data":[{"id":"qwen"}]}"#)]).output()
        #expect(out.status == .ok)
        #expect(out.title == "qwen")
        #expect(out.pin == "ready")
    }

    @Test func mtplxShowsSpeedAndBusyState() async {
        let out = await server([
            "/v1/models": json(#"{"data":[{"id":"local-model"}]}"#),
            "/health": json(#"{"active_requests":1,"runtime_mode":"Sustained MTP","thermal_pressure":{"level":"nominal"}}"#),
            "/metrics": json(#"{"latest":{"decode_tok_s":28.36,"context_len":50836,"cached_tokens":34411,"ttft_s":0.89,"drafted_tokens":100,"accepted_drafts":62,"finish_reason":"length"},"recent":[{"decode_tok_s":30},{"decode_tok_s":28.36}]}"#),
        ]).output()
        #expect(out.status == .busy)
        #expect(out.state == "Generating · 1 request")
        #expect(out.value == "28.4")
        #expect(out.spark == [30, 28.36])
        let rows = Dictionary(uniqueKeysWithValues: (out.rows ?? []).map { ($0.label, $0.value) })
        #expect(rows["Context"] == "50.8k · 34.4k cached")
        #expect(rows["Mode"] == "Sustained MTP")
        #expect(out.tiles?.map(\.label) == ["First token", "Draft accept", "Thermal"])
        #expect(out.tiles?[1].value == "62%")
        #expect(rows["Last reply"] == "Hit max tokens")
        #expect(out.pin == "28.4 tok/s")
    }

    @Test func llamaCppSlotsShowBusy() async {
        let out = await server([
            "/v1/models": json(#"{"data":[{"id":"gemma"}]}"#),
            "/slots": json(#"[{"is_processing":true},{"is_processing":false}]"#),
        ]).output()
        #expect(out.status == .busy)
        #expect(out.rows == [Row(label: "Slots", value: "1 busy of 2")])
    }
}
