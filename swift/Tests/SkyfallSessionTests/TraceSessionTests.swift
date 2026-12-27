import Foundation
import Testing
@testable import SkyfallCore
@testable import SkyfallSession

/// Traces through the real session: a request is written down from its first
/// line to its outcome, with what the model was shown in between, and only
/// while traces are on.
@Suite struct TraceSessionTests {
    private var screen: [Element] {
        ["New Note", "Title", "Body", "Share", "Remove"].enumerated().map { index, label in
            Element(
                id: "?", role: label == "Title" ? "AXTextField" : "AXButton", label: label,
                x: 100, y: 100 + Double(index * 40), width: 80, height: 20, enabled: true
            )
        }
    }

    /// A model that picks "New Note" first and nothing after it, as in LiveLoopTests.
    private func harness(
        tracing: Bool = true, payload: String = "none"
    ) throws -> (LiveHarness, FakeModel, TraceLog) {
        let model = FakeModel()
        model.generateReply = payload
        let elements = screen
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("skyfall-trace-\(UUID().uuidString).txt")
        try elements.map { "\($0.role)|\($0.label)|\($0.x)|\($0.y)|\($0.width)|\($0.height)" }
            .joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        let harness = LiveHarness(tree: url, elements: elements, appName: "Notepad", model: model)
        let poster = harness.poster
        model.picker = { options, _ in
            poster.events.isEmpty ? options.firstIndex { $0.label == "New Note" } : nil
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("skyfall-trace-log-\(UUID().uuidString)")
        let log = TraceLog(directory: directory, isOn: { tracing })
        harness.driver.traceLog = log
        harness.enableLive()
        return (harness, model, log)
    }

    private func label(pickedIn record: TraceRecord) -> String? {
        guard let pick = record.pick, let elements = record.elements, elements.indices.contains(pick) else { return nil }
        return elements[pick].label
    }

    @Test("A request left to finish is written from its first line to its outcome, and teaches its pick")
    func leftToFinish() async throws {
        let (harness, _, log) = try harness()
        harness.driver.submitRequest("Make me a note")
        try await harness.collector.waitUntil(timeout: 15) { $0.lastResponse() != nil }
        #expect(harness.collector.all.lastResponse() == .completed)
        let records = log.records()
        #expect(records.first?.kind == .request)
        #expect(records.first?.text == "Make me a note")
        #expect(records.first?.app == "Notepad")
        #expect(records.contains { $0.kind == .decide && label(pickedIn: $0) == "New Note" })
        let outcome = try #require(records.last)
        #expect(outcome.kind == .outcome)
        #expect(outcome.answer == TraceRecord.done)
        #expect(outcome.steps?.contains("click New Note") == true)
        #expect(outcome.personClicked == [])
        let episode = try #require(TraceEpisode.all(in: records).first)
        #expect(episode.wasLeftToFinish)
        #expect(episode.trainingRows.contains { $0.source == .confirmed && $0.prompt.contains("\"New Note\"") })
    }

    @Test("The control the person clicked themselves during a pause is kept as the correction")
    func correctedByThePerson() async throws {
        // The request and the pause of LiveLoopTests' "After a pause the plan
        // goes on from what the user did"; here the person clicks another control.
        let (harness, _, log) = try harness(payload: "Fresh milk")
        harness.driver.clickedControlProvider = { _ in ("Share", 4242) }
        harness.driver.screenFollowUpProvider = { _, _ in .complete }
        harness.driver.holdForTyping(true)
        harness.driver.submitRequest("Make me a note that says fresh milk")
        try await harness.collector.waitUntil(timeout: 15) {
            $0.contains { if case .livePaused(.some) = $0 { true } else { false } }
        }
        harness.driver.holdForTyping(false)
        harness.tap.firePhysical(type: .leftMouseDown)
        harness.driver.waitForUserSteps()
        harness.session.resumeLiveRequest()
        try await harness.collector.waitUntil(timeout: 15) { $0.lastResponse() != nil }
        let records = log.records()
        let outcome = try #require(records.last)
        #expect(outcome.kind == .outcome)
        #expect(outcome.personClicked == ["Share"])
        let decide = try #require(records.last { $0.kind == .decide })
        #expect(label(pickedIn: decide) == "New Note")
        let share = try #require(decide.elements?.firstIndex { $0.label == "Share" })
        let rows = try #require(TraceEpisode.all(in: records).first).trainingRows
        #expect(rows.map(\.source) == [.corrected])
        #expect(rows.map(\.target) == [String(modelIds()[share])])
    }

    @Test("Off, which is how it starts: the model is asked itself and nothing is written")
    func off() async throws {
        let (harness, model, log) = try harness(tracing: false)
        harness.driver.submitRequest("Make me a note")
        try await harness.collector.waitUntil(timeout: 15) { $0.lastResponse() != nil }
        #expect(model.decideCalls > 0)
        #expect(log.records().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: log.url.path))
        // The person's own setting, which nothing has turned on.
        #expect(!TraceLog(directory: log.url.deletingLastPathComponent()).isOn)
    }
}
