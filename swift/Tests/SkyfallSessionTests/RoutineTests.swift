import Foundation
import Testing
import SkyfallCore
@testable import SkyfallSession

/// Routines through the real session: the name starts the first step, a step
/// that is done starts the next one, and any other ending ends the routine.
@Suite struct RoutineTests {
    private let tidyUp = Routine(name: "tidy up", steps: ["click Search", "scroll down"])

    private func makeHarness(_ routines: [Routine]) throws -> LiveHarness {
        let url = SkyfallCore.repoRoot().appendingPathComponent("tests/fixtures/skyfall_fixture_tree.txt")
        let harness = LiveHarness(tree: url, elements: try parseTreeFile(url), appName: "Skyfall Fixture")
        harness.driver.routinesProvider = { routines }
        harness.enableLive()
        return harness
    }

    private func requests(_ harness: LiveHarness) -> [String] {
        harness.collector.all.compactMap { if case let .requestStarted(_, text) = $0 { text } else { nil } }
    }

    private func responses(_ events: [SessionEvent]) -> [ResponseStatus] {
        events.compactMap { if case let .responseDone(status) = $0 { status } else { nil } }
    }

    /// Long enough for a next step to start, if one wrongly would.
    private func pause() async throws {
        try await Task.sleep(nanoseconds: 300_000_000)
    }

    @Test("The name runs every step in order, each as a request of its own")
    func runsEveryStep() async throws {
        let harness = try makeHarness([tidyUp])
        harness.driver.submitRequest("Tidy up.")
        try await harness.collector.waitUntil { self.responses($0).count == 2 }
        #expect(requests(harness) == ["click Search", "scroll down"])
        #expect(responses(harness.collector.all) == [.completed, .completed])
        #expect(harness.poster.events.filter { $0.hasPrefix("mouseDown") }.count == 1)
        #expect(harness.poster.events.contains { $0.hasPrefix("scroll down") })
        try await pause()
        #expect(requests(harness).count == 2)
    }

    @Test("A spoken name runs the routine, also after a filler word")
    func spokenName() async throws {
        let harness = try makeHarness([tidyUp])
        harness.driver.processDecodedFinal("Okay, tidy up.", decodeMs: 0, started: 0)
        try await harness.collector.waitUntil { self.responses($0).count == 2 }
        #expect(requests(harness) == ["click Search", "scroll down"])
    }

    @Test("A request that only mentions the name is no routine")
    func mentionedName() async throws {
        let harness = try makeHarness([Routine(name: "scroll", steps: ["click Search"])])
        harness.driver.submitRequest("scroll down")
        try await harness.collector.waitUntil { $0.lastResponse() != nil }
        #expect(requests(harness) == ["scroll down"])
        #expect(!harness.poster.events.contains { $0.hasPrefix("mouseDown") })
    }

    @Test("With actions only shown, the first step is shown and the routine ends")
    func shownOnly() async throws {
        let harness = try makeHarness([tidyUp])
        harness.session.setActingPolicy(.showOnly)
        harness.driver.submitRequest("tidy up")
        try await harness.collector.waitUntil { $0.lastResponse() != nil }
        try await pause()
        #expect(requests(harness) == ["click Search"])
        #expect(!harness.postedAnything())
    }

    @Test("A risky step still asks, and Stop there ends the routine")
    func stopEndsTheRoutine() async throws {
        let harness = try makeHarness([Routine(name: "clean up", steps: ["Click Move to Trash", "scroll down"])])
        harness.driver.submitRequest("clean up")
        try await harness.collector.waitUntil { events in
            events.contains { if case .confirmRequest = $0 { true } else { false } }
        }
        harness.session.globalStop()
        try await harness.collector.waitUntil { $0.lastResponse() == .cancelled }
        try await pause()
        #expect(requests(harness) == ["Click Move to Trash"])
        #expect(!harness.postedAnything())
    }

    @Test("A request typed during a routine replaces what is left of it")
    func replacedByAnotherRequest() async throws {
        let harness = try makeHarness([Routine(name: "clean up", steps: ["Click Move to Trash", "click Search"])])
        harness.driver.submitRequest("clean up")
        try await harness.collector.waitUntil { events in
            events.contains { if case .confirmRequest = $0 { true } else { false } }
        }
        harness.driver.replaceRequest("scroll down")
        try await harness.collector.waitUntil { $0.lastResponse() == .completed }
        try await pause()
        #expect(requests(harness) == ["Click Move to Trash", "scroll down"])
        #expect(!harness.poster.events.contains { $0.hasPrefix("mouseDown") })
    }
}
