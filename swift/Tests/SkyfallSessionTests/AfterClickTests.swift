import Foundation
import Testing
@testable import SkyfallCore
@testable import SkyfallSession

/// A request asked the model for a control and did not get there. The control
/// the person clicks in that app right after is kept: once, for a while, and
/// only when a trace or a learned pick can hold it.
@Suite struct AfterClickTests {
    private var screen: [Element] {
        [("New Note", 100.0), ("Title", 140), ("Body", 180), ("Share", 220), ("Remove", 260)].map { label, y in
            Element(
                id: "?", role: label == "Title" ? "AXTextField" : "AXButton", label: label,
                x: 100, y: y, width: 80, height: 20, enabled: true
            )
        }
    }

    private struct Setup {
        let harness: LiveHarness
        let log: TraceLog
        let picks: LearnedPicks
    }

    /// The model picks "New Note" and nothing after it. With `changes` the
    /// click does something and the request ends as done; without, the screen
    /// stays as it was and the request ends without getting anywhere.
    private func makeSetup(changes: Bool, tracing: Bool = true, learning: Bool = true) throws -> Setup {
        let model = FakeModel()
        model.generateReply = "none"
        model.verification = VerifyResult(text: "yes", pYes: 0.95, firstTokenMs: 0, totalMs: 0)
        let elements = screen
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("skyfall-after-\(UUID().uuidString).txt")
        try elements.map { "\($0.role)|\($0.label)|\($0.x)|\($0.y)|\($0.width)|\($0.height)" }
            .joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        let harness = LiveHarness(tree: url, elements: elements, appName: "Notepad", model: model)
        let poster = harness.poster
        model.picker = { options, _ in
            poster.events.isEmpty ? options.firstIndex { $0.label == "New Note" } : nil
        }
        harness.driver.liveEventPostedHook = { [weak harness] _, _, _ in
            if changes { harness?.probe.ack() }
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("skyfall-after-log-\(UUID().uuidString)")
        let log = TraceLog(directory: directory, isOn: { tracing })
        let picks = LearnedPicks(directory: directory, isOn: { learning })
        harness.driver.traceLog = log
        harness.driver.learnedPicks = picks
        harness.enableLive()
        return Setup(harness: harness, log: log, picks: picks)
    }

    /// Run the request to its end, then click `name` in the app with `pid`.
    private func request(
        _ setup: Setup, _ text: String = "Start something fresh", thenClick name: String, pid: Int32 = 4242
    ) async throws {
        let harness = setup.harness
        harness.driver.clickedControlProvider = { _ in (name, pid) }
        harness.driver.submitRequest(text)
        try await harness.collector.waitUntil(timeout: 15) { $0.lastResponse() != nil }
        harness.tap.firePhysical(type: .leftMouseDown)
        harness.driver.waitForUserSteps()
    }

    private func afterClicks(_ log: TraceLog) -> [TraceRecord] { log.records().filter { $0.kind == .after } }

    @Test("The control clicked right after a request that did not get there is written down and counts once")
    func kept() async throws {
        let setup = try makeSetup(changes: false)
        try await request(setup, thenClick: "Share")
        let after = try #require(afterClicks(setup.log).first)
        #expect(after.text == "Start something fresh")
        #expect(after.personClicked == ["Share"])
        // Seen once: a pick is used from the second time on.
        let learned = setup.picks.all()
        #expect(learned.map(\.label) == ["Share"])
        #expect(learned.first?.times == 1 && learned.first?.app == "Notepad")
        // A second click belongs to whatever the person does next.
        setup.harness.tap.firePhysical(type: .leftMouseDown)
        setup.harness.driver.waitForUserSteps()
        #expect(afterClicks(setup.log).count == 1)
        #expect(setup.picks.all().first?.times == 1)
    }

    @Test("A request that was done is followed by nothing")
    func notAfterDone() async throws {
        let setup = try makeSetup(changes: true)
        try await request(setup, "Make me a note", thenClick: "Share")
        #expect(setup.harness.collector.all.lastResponse() == .completed)
        #expect(afterClicks(setup.log).isEmpty)
        #expect(!setup.picks.all().contains { $0.label == "Share" })
    }

    @Test("A click in another app, and one on the very control that was picked, say nothing")
    func notJustAnyClick() async throws {
        let elsewhere = try makeSetup(changes: false)
        try await request(elsewhere, thenClick: "Share", pid: 777)
        #expect(afterClicks(elsewhere.log).isEmpty && elsewhere.picks.all().isEmpty)
        // The app's own click still counts after that one.
        elsewhere.harness.driver.clickedControlProvider = { _ in ("Share", 4242) }
        elsewhere.harness.tap.firePhysical(type: .leftMouseDown)
        elsewhere.harness.driver.waitForUserSteps()
        #expect(afterClicks(elsewhere.log).map(\.personClicked) == [["Share"]])

        let same = try makeSetup(changes: false)
        try await request(same, thenClick: "New Note")
        #expect(afterClicks(same.log).isEmpty && same.picks.all().isEmpty)
    }

    @Test("When the wait is over the click is the person's own")
    func notLater() async throws {
        let late = try makeSetup(changes: false)
        late.harness.driver.afterwardsWindowMs = -1
        try await request(late, thenClick: "Share")
        #expect(afterClicks(late.log).isEmpty && late.picks.all().isEmpty)
    }

    @Test("With traces and learned picks both off nothing is watched for")
    func off() async throws {
        let setup = try makeSetup(changes: false, tracing: false, learning: false)
        try await request(setup, thenClick: "Share")
        #expect(setup.log.records().isEmpty)
        #expect(setup.picks.all().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: setup.picks.url.path))
    }

    @Test("With traces off a learned pick still counts it, and the other way round")
    func oneOfTheTwo() async throws {
        let learning = try makeSetup(changes: false, tracing: false)
        try await request(learning, thenClick: "Share")
        #expect(learning.log.records().isEmpty)
        #expect(learning.picks.all().map(\.label) == ["Share"])

        let tracing = try makeSetup(changes: false, learning: false)
        try await request(tracing, thenClick: "Share")
        #expect(afterClicks(tracing.log).map(\.personClicked) == [["Share"]])
        #expect(tracing.picks.all().isEmpty)
    }

    @Test("In the trace the click becomes a row of its own kind, for the list the model was shown")
    func teachesARow() async throws {
        let setup = try makeSetup(changes: false)
        let harness = setup.harness
        harness.driver.clickedControlProvider = { _ in ("Share", 4242) }
        harness.driver.submitRequest("Start something fresh")
        try await harness.collector.waitUntil(timeout: 15) { $0.lastResponse() != nil }
        // The outcome is written after the ending is shown.
        for _ in 0..<500 where !setup.log.records().contains(where: { $0.kind == .outcome }) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        harness.tap.firePhysical(type: .leftMouseDown)
        harness.driver.waitForUserSteps()
        let records = setup.log.records()
        #expect(records.last?.kind == .after)
        let episode = try #require(TraceEpisode.all(in: records).first)
        #expect(episode.outcome?.answer != TraceRecord.done)
        #expect(episode.after?.personClicked == ["Share"])
        let rows = episode.trainingRows
        #expect(rows.map(\.source) == [.afterwards])
        let decide = try #require(episode.calls.last { $0.kind == .decide && $0.elements?.contains { $0.label == "Share" } == true })
        let share = try #require(decide.elements?.firstIndex { $0.label == "Share" })
        #expect(rows.map(\.target) == [String(modelIds()[share])])
    }
}
