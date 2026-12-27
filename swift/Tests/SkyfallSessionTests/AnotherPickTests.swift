import Foundation
import Testing
@testable import SkyfallCore
@testable import SkyfallSession

/// A click of the model's that changes nothing was not the control: the
/// planner picks another one, once, unless the request named the first.
@Suite struct AnotherPickTests {
    private var screen: [Element] {
        [("New Note", 100.0), ("Title", 140), ("Body", 180), ("Share", 220), ("Remove", 260)].map { label, y in
            Element(
                id: "?", role: label == "Title" ? "AXTextField" : "AXButton", label: label,
                x: 100, y: y, width: 80, height: 20, enabled: true
            )
        }
    }

    /// Hands out the labels to pick, in order, and counts the steps posted.
    private final class Script: @unchecked Sendable {
        private let lock = NSLock()
        private var left: [String]
        private var posts = 0
        init(_ picks: [String]) { left = picks }
        func next() -> String? { lock.withLock { left.isEmpty ? nil : left.removeFirst() } }
        func posted() -> Int {
            lock.withLock {
                posts += 1
                return posts
            }
        }
    }

    /// The model picks "New Note" first and then `picks` in order. Only the
    /// steps from `changesFrom` on change the screen.
    private func makeHarness(picks: [String], changesFrom: Int) throws -> LiveHarness {
        let model = FakeModel()
        model.generateReply = "none"
        // Asked or not, the model would vouch for its pick.
        model.verification = VerifyResult(text: "yes", pYes: 0.95, firstTokenMs: 0, totalMs: 0)
        let elements = screen
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("skyfall-another-\(UUID().uuidString).txt")
        try elements.map { "\($0.role)|\($0.label)|\($0.x)|\($0.y)|\($0.width)|\($0.height)" }
            .joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        let harness = LiveHarness(tree: url, elements: elements, appName: "Notepad", model: model)
        let poster = harness.poster
        let script = Script(picks)
        model.picker = { options, _ in
            let wanted = poster.events.isEmpty ? "New Note" : script.next()
            return options.firstIndex { $0.label == wanted }
        }
        harness.driver.liveEventPostedHook = { [weak harness] _, _, _ in
            if script.posted() >= changesFrom { harness?.probe.ack() }
        }
        harness.enableLive()
        return harness
    }

    private func run(_ harness: LiveHarness, _ request: String) async throws -> ResponseStatus? {
        harness.driver.submitRequest(request)
        try await harness.collector.waitUntil(timeout: 15) { $0.lastResponse() != nil }
        return harness.collector.all.lastResponse()
    }

    private func clicks(_ harness: LiveHarness) -> [String] {
        harness.poster.events.filter { $0.hasPrefix("mouseDown") }
    }

    private func statuses(_ harness: LiveHarness) -> [String] {
        harness.collector.all.compactMap { if case .statusText(let text) = $0 { return text }; return nil }
    }

    private let lookingForAnother = "That changed nothing. Looking for another control…"

    @Test("After a click that changed nothing the planner picks another control")
    func picksAnother() async throws {
        let harness = try makeHarness(picks: ["Share"], changesFrom: 2)
        _ = try await run(harness, "Start something fresh")
        // New Note, which did nothing, and then Share.
        #expect(clicks(harness) == ["mouseDown 140,110", "mouseDown 140,230"])
        #expect(statuses(harness).contains(lookingForAnother))
    }

    @Test("Only once: when the other control changes nothing either, the planner is not asked to start over again")
    func onlyOnce() async throws {
        let harness = try makeHarness(picks: ["Share"], changesFrom: 99)
        #expect(try await run(harness, "Start something fresh") == .cancelled)
        #expect(clicks(harness) == ["mouseDown 140,110", "mouseDown 140,230"])
        #expect(statuses(harness).filter { $0 == lookingForAnother }.count == 1)
    }

    @Test("A control the request names is not swapped for another")
    func namedControlStays() async throws {
        let harness = try makeHarness(picks: [], changesFrom: 99)
        #expect(try await run(harness, "Make me a note") == .cancelled)
        #expect(clicks(harness) == ["mouseDown 140,110"])
        #expect(!statuses(harness).contains(lookingForAnother))
        #expect(statuses(harness).last?.contains("did not change") == true)
    }

    @Test("When no other control is as sure as a first step, the request ends as before")
    func nothingElseFits() async throws {
        let harness = try makeHarness(picks: [], changesFrom: 99)
        #expect(try await run(harness, "Start something fresh") == .cancelled)
        #expect(clicks(harness) == ["mouseDown 140,110"])
        #expect(statuses(harness).contains(lookingForAnother))
    }
}
