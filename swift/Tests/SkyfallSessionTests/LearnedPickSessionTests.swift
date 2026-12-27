import Foundation
import Testing
@testable import SkyfallCore
@testable import SkyfallSession

/// Learned picks through the real session: the model is asked twice, and the
/// third time the same words get the same control without it.
@Suite struct LearnedPickSessionTests {
    private var screen: [Element] {
        ["New Note", "Title", "Body", "Share", "Remove"].enumerated().map { index, label in
            Element(
                id: "?", role: label == "Title" ? "AXTextField" : "AXButton", label: label,
                x: 100, y: 100 + Double(index * 40), width: 80, height: 20, enabled: true
            )
        }
    }

    /// How many clicks were posted when the request under way began: the
    /// model picks "New Note" until that request has clicked, and nothing after.
    private final class Runs: @unchecked Sendable {
        private let lock = NSLock()
        private var clicksBefore = 0
        var before: Int { lock.withLock { clicksBefore } }
        func begin(at clicks: Int) { lock.withLock { clicksBefore = clicks } }
    }

    private struct Setup {
        let harness: LiveHarness
        let model: FakeModel
        let runs: Runs
        let picks: LearnedPicks
    }

    private static func clicks(_ poster: RecordingPoster) -> Int {
        poster.events.filter { $0.hasPrefix("mouseDown") }.count
    }

    private func makeSetup(learning: Bool = true) throws -> Setup {
        let model = FakeModel()
        let elements = screen
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("skyfall-picks-\(UUID().uuidString).txt")
        try elements.map { "\($0.role)|\($0.label)|\($0.x)|\($0.y)|\($0.width)|\($0.height)" }
            .joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        let harness = LiveHarness(tree: url, elements: elements, appName: "Notepad", model: model)
        let poster = harness.poster
        let runs = Runs()
        model.picker = { options, _ in
            Self.clicks(poster) == runs.before ? options.firstIndex { $0.label == "New Note" } : nil
        }
        let picks = LearnedPicks(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("skyfall-picks-store-\(UUID().uuidString)"),
            isOn: { true }
        )
        if learning { harness.driver.learnedPicks = picks }
        harness.enableLive()
        return Setup(harness: harness, model: model, runs: runs, picks: picks)
    }

    private func responses(_ events: [SessionEvent]) -> [ResponseStatus] {
        events.compactMap { if case let .responseDone(status) = $0 { status } else { nil } }
    }

    /// One request, from its submission to its end.
    private func run(_ setup: Setup, _ request: String = "Make me a note") async throws -> ResponseStatus? {
        setup.runs.begin(at: Self.clicks(setup.harness.poster))
        let ended = responses(setup.harness.collector.all).count
        setup.harness.driver.submitRequest(request)
        try await setup.harness.collector.waitUntil(timeout: 15) { self.responses($0).count > ended }
        return responses(setup.harness.collector.all).last
    }

    @Test("The model is asked twice; the third time the same words get the same control without it")
    func learnedAfterTwo() async throws {
        let setup = try makeSetup()
        #expect(try await run(setup) == .completed)
        #expect(setup.picks.all().map(\.times) == [1])
        #expect(try await run(setup, "make me a note.") == .completed)
        #expect(setup.picks.all().map(\.times) == [2])
        #expect(setup.picks.all().map(\.label) == ["New Note"])
        #expect(setup.picks.all().map(\.app) == ["Notepad"])
        let asked = setup.model.decideCalls
        #expect(asked >= 2)
        #expect(try await run(setup) == .completed)
        #expect(setup.model.decideCalls == asked)
        #expect(Self.clicks(setup.harness.poster) == 3)
        #expect(setup.harness.collector.all.lastProposedAction()?.stage == .rule)
        #expect(setup.picks.all().map(\.times) == [3])
        // Other words are still the model's.
        _ = try await run(setup, "Start a fresh note")
        #expect(setup.model.decideCalls > asked)
    }

    @Test("Without a store the model is asked every time")
    func notLearning() async throws {
        let setup = try makeSetup(learning: false)
        var asked = 0
        for _ in 0..<3 {
            #expect(try await run(setup) == .completed)
            #expect(setup.model.decideCalls > asked)
            asked = setup.model.decideCalls
        }
        #expect(setup.picks.all().isEmpty)
    }

    @Test("A control of a web page is not learned: the page is another one tomorrow")
    func pagesAreNotLearned() async throws {
        let setup = try makeSetup()
        setup.harness.driver.webAreaProvider = { _ in true }
        for _ in 0..<2 { #expect(try await run(setup) == .completed) }
        #expect(setup.picks.all().isEmpty)
    }

    @Test("The control the person clicked themselves during a pause is noted in the pick's place")
    func thePersonsClick() async throws {
        // The pause of LiveLoopTests' "After a pause the plan goes on from what
        // the user did"; here the person clicks another control than the pick.
        let setup = try makeSetup()
        let harness = setup.harness
        harness.driver.clickedControlProvider = { _ in ("Share", 4242) }
        harness.driver.screenFollowUpProvider = { _, _ in .complete }
        harness.driver.holdForTyping(true)
        harness.driver.submitRequest("Make me a note")
        try await harness.collector.waitUntil(timeout: 15) {
            $0.contains { if case .livePaused(.some) = $0 { true } else { false } }
        }
        harness.driver.holdForTyping(false)
        harness.tap.firePhysical(type: .leftMouseDown)
        harness.driver.waitForUserSteps()
        harness.session.resumeLiveRequest()
        try await harness.collector.waitUntil(timeout: 15) { $0.lastResponse() != nil }
        #expect(setup.picks.all().map(\.label) == ["Share"])
        #expect(setup.picks.all().map(\.times) == [1])
        #expect(setup.picks.all().first?.role == nil)
    }
}
