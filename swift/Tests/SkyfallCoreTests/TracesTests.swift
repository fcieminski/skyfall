import Foundation
import Testing
@testable import SkyfallCore

/// Counts every call, so a requirement that is not passed on shows.
private final class CountingModel: Model {
    var calls: [String] = []
    var speculative: Bool?

    var name: String { "counting" }
    var loadMs: Double { 7 }
    func ensureReady() throws -> Double {
        calls.append("ensureReady")
        return 7
    }
    func prepare(_ elements: [ModelElement]) throws -> Double {
        calls.append("prepare")
        return 1
    }
    func decide(_ elements: [ModelElement], task: String, shortlist: Int?) throws -> ModelDecision {
        calls.append("decide")
        return ModelDecision(index: elements.firstIndex { $0.label == "Share" }, p: 0.93)
    }
    func ground(image: URL, target: String) throws -> GroundPoint {
        calls.append("ground")
        return GroundPoint(y: 1, x: 2)
    }
    func prepareShuffled(_ elements: [ModelElement]) throws -> Double {
        calls.append("prepareShuffled")
        return 2
    }
    func decideShuffled(_ elements: [ModelElement], task: String, shortlist: Int?) throws -> ModelDecision {
        calls.append("decideShuffled")
        return ModelDecision(index: nil, p: 0.5)
    }
    func decideShortcuts(_ elements: [ModelElement], task: String, shortlist: Int?) throws -> ModelDecision {
        calls.append("decideShortcuts")
        return ModelDecision(index: 0, p: 0.6)
    }
    func prepareRouter(appName: String?, summary: String) throws -> Double {
        calls.append("prepareRouter")
        return 3
    }
    func route(_ task: String) throws -> RouteDecision {
        calls.append("route")
        return RouteDecision(route: .click, p: 0.97)
    }
    func generate(_ prompt: String, maxTokens: Int) throws -> String {
        calls.append("generate")
        return "plain"
    }
    func generate(_ prompt: String, maxTokens: Int, progress: ReplyProgress?) throws -> String {
        calls.append("generateProgress")
        return "streamed"
    }
    func answer(image: URL, question: String) throws -> AnswerResult {
        calls.append("answer")
        return AnswerResult(text: "plain", firstTokenMs: 1, totalMs: 2)
    }
    func answer(image: URL, question: String, progress: ReplyProgress?) throws -> AnswerResult {
        calls.append("answerProgress")
        return AnswerResult(text: "streamed", firstTokenMs: 1, totalMs: 2)
    }
    func verify(label: String, role: String, task: String) throws -> VerifyResult {
        calls.append("verify")
        return VerifyResult(text: "yes", pYes: 0.8, firstTokenMs: 1, totalMs: 2)
    }
    func judge(instructions: String, question: String, answers: [String]) throws -> [Double] {
        calls.append("judge")
        return [0.25]
    }
    func setSpeculativeDecoding(_ on: Bool) throws {
        calls.append("setSpeculativeDecoding")
        speculative = on
    }
    var recordedCallCount: Int { 42 }
    func resetRecordedCallCount() { calls.append("reset") }
}

@Suite struct TracesTests {
    private let screen = ["New Note", "Title", "Share", "Remove"].map { ModelElement(role: "AXButton", label: $0) }
    private var rows: [TraceElement] { screen.map { TraceElement(role: $0.role, label: $0.label) } }
    private let image = URL(fileURLWithPath: "/tmp/skyfall-no-such-image.png")
    private let then = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeLog(maxBytes: Int = TraceLog.maxBytes, on: Bool = true) -> TraceLog {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("skyfall-traces-\(UUID().uuidString)")
        return TraceLog(directory: directory, maxBytes: maxBytes, isOn: { on })
    }

    private func permissions(_ log: TraceLog) throws -> Int? {
        (try FileManager.default.attributesOfItem(atPath: log.url.path)[.posixPermissions] as? NSNumber)?.intValue
    }

    /// Five requests: left to finish, corrected, stopped, picked but not
    /// clicked, and cut short.
    private var story: [TraceRecord] {
        [
            // Asked while "share it" was still being said, and something else before it.
            TraceRecord(.route, text: "something else", time: then, answer: "open", p: 0.9),
            TraceRecord(.route, text: "Share it.", time: then, app: "Notepad", answer: "click", p: 0.97),
            TraceRecord(.request, text: "share it", time: then, app: "Notepad"),
            TraceRecord(.decide, text: "share it", time: then, elements: rows, pick: 2, p: 0.93),
            TraceRecord(.shuffled, text: "share it", time: then, pick: 2, p: 0.9),
            TraceRecord(.outcome, text: "share it", time: then, answer: TraceRecord.done, steps: ["click Share"]),
            // The model picked New Note; the person clicked Remove themselves.
            TraceRecord(.request, text: "get rid of it", time: then, app: "Notepad"),
            TraceRecord(.decide, text: "get rid of it", time: then, elements: rows, pick: 0, p: 0.91),
            TraceRecord(.shuffled, text: "get rid of it", time: then, pick: 3, p: 0.6),
            TraceRecord(
                .outcome, text: "get rid of it", time: then, answer: TraceRecord.done,
                steps: ["click New Note", "click Remove"], personClicked: ["Remove"]
            ),
            // Stopped: the pick may have been wrong, but nobody said what was right.
            TraceRecord(.request, text: "rename it", time: then, app: "Finder"),
            TraceRecord(.decide, text: "rename it", time: then, elements: rows, pick: 1, p: 0.92),
            TraceRecord(.outcome, text: "rename it", time: then, answer: "cancelled", steps: []),
            // Picked, but never clicked: not confirmed.
            TraceRecord(.request, text: "title", time: then, app: "Finder"),
            TraceRecord(.decide, text: "title", time: then, elements: rows, pick: 1, p: 0.92),
            TraceRecord(.outcome, text: "title", time: then, answer: TraceRecord.done, steps: ["press return"]),
            // Skyfall quit before the end.
            TraceRecord(.request, text: "cut short", time: then, app: "Finder"),
            TraceRecord(.decide, text: "cut short", time: then, elements: rows, pick: 1, p: 0.92),
        ]
    }

    // MARK: The model in between

    @Test("Every requirement of Model is passed on once, with its answer")
    func passesEverythingOn() throws {
        let base = CountingModel()
        let model: any Model = TracingModel(base, log: makeLog())
        #expect(model.name == "counting")
        #expect(model.loadMs == 7)
        #expect(model.recordedCallCount == 42)
        #expect(try model.ensureReady() == 7)
        #expect(try model.prepare(screen) == 1)
        #expect(try model.prepareShuffled(screen) == 2)
        #expect(try model.decide(screen, task: "share it", shortlist: nil).index == 2)
        #expect(try model.decideShuffled(screen, task: "share it", shortlist: nil).index == nil)
        #expect(try model.decideShortcuts(screen, task: "share it", shortlist: nil).p == 0.6)
        #expect(try model.prepareRouter(appName: "Notepad", summary: "a note") == 3)
        #expect(try model.route("share it").route == .click)
        #expect(try model.generate("prompt", maxTokens: 4) == "plain")
        #expect(try model.generate("prompt", maxTokens: 4, progress: nil) == "streamed")
        #expect(try model.ground(image: image, target: "the bell").x == 2)
        #expect(try model.answer(image: image, question: "what is it?").text == "plain")
        #expect(try model.answer(image: image, question: "what is it?", progress: nil).text == "streamed")
        #expect(try model.verify(label: "Share", role: "AXButton", task: "share it").pYes == 0.8)
        #expect(try model.judge(instructions: "judge", question: "risky?", answers: ["yes"]) == [0.25])
        try model.setSpeculativeDecoding(true)
        model.resetRecordedCallCount()
        #expect(base.speculative == true)
        #expect(base.calls == [
            "ensureReady", "prepare", "prepareShuffled", "decide", "decideShuffled", "decideShortcuts",
            "prepareRouter", "route", "generate", "generateProgress", "ground", "answer", "answerProgress",
            "verify", "judge", "setSpeculativeDecoding", "reset",
        ])
    }

    @Test("A route, a pick, its second opinion and a check are written down")
    func writesDownWhatWasAsked() throws {
        let log = makeLog()
        let model = TracingModel(CountingModel(), log: log)
        _ = try model.decide(screen, task: "share it", shortlist: nil)
        _ = try model.decideShuffled(screen, task: "share it", shortlist: nil)
        _ = try model.prepareRouter(appName: "Notepad", summary: "a note")
        _ = try model.route("share it")
        _ = try model.verify(label: "Share", role: "AXButton", task: "share it")
        // Shortcuts, answers and pointing are not: they show no list of controls.
        _ = try model.decideShortcuts(screen, task: "share it", shortlist: nil)
        _ = try model.generate("prompt", maxTokens: 4)
        _ = try model.ground(image: image, target: "the bell")
        let written = log.records()
        #expect(written.map(\.kind) == [.decide, .shuffled, .route, .verify])
        #expect(written.allSatisfy { $0.text == "share it" })
        #expect(written[0].elements == rows)
        #expect(written[0].pick == 2)
        #expect(written[0].p == 0.93)
        #expect(written[1].elements == nil)
        #expect(written[1].pick == nil)
        #expect(written[2].app == "Notepad")
        #expect(written[2].answer == "click")
        #expect(written[3].elements == [TraceElement(role: "AXButton", label: "Share")])
        #expect(written[3].p == 0.8)
    }

    @Test("With a shortlist the rows are the prompt's, and the pick is its place among them")
    func shortlistedRows() throws {
        let log = makeLog()
        _ = try TracingModel(CountingModel(), log: log).decide(screen, task: "share the title", shortlist: 2)
        let row = try #require(log.records().first)
        #expect(row.elements?.map(\.label) == ["Title", "Share"])
        #expect(row.pick == 1)
    }

    @Test("Off: the model is asked as before, nothing is written and no file appears")
    func off() throws {
        let log = makeLog(on: false)
        let base = CountingModel()
        #expect(try TracingModel(base, log: log).decide(screen, task: "share it", shortlist: nil).index == 2)
        log.record(TraceRecord(.request, text: "share it"))
        #expect(base.calls == ["decide"])
        #expect(log.records().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: log.url.path))
    }

    // MARK: The file

    @Test("What is written is what is read; lines nobody can read are skipped")
    func roundTrip() throws {
        let log = makeLog()
        story.forEach(log.record)
        #expect(log.records() == story)
        let handle = try FileHandle(forWritingTo: log.url)
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: Data(
            "{\"kind\":\"later\",\"text\":\"x\",\"time\":\"2027-01-01T00:00:00Z\"}\nnot json\n".utf8
        ))
        try handle.close()
        #expect(log.records() == story)
        log.clear()
        #expect(log.records().isEmpty)
    }

    @Test("The file is the person's alone and stops growing: the older half goes, from a whole request on")
    func privateAndBounded() throws {
        let log = makeLog(maxBytes: 4000)
        log.record(TraceRecord(.request, text: "first"))
        #expect(try permissions(log) == 0o600)
        for number in 0..<60 {
            log.record(TraceRecord(.request, text: "request \(number)", app: "Notes"))
            log.record(TraceRecord(.route, text: "request \(number)", answer: "click", p: 0.9))
            log.record(TraceRecord(.outcome, text: "request \(number)", answer: TraceRecord.done))
        }
        let size = try #require(
            (try FileManager.default.attributesOfItem(atPath: log.url.path)[.size] as? NSNumber)?.intValue
        )
        #expect(size > 0)
        #expect(size <= 4000)
        let kept = log.records()
        #expect(kept.first?.kind == .request)
        #expect(kept.last?.text == "request 59")
        #expect(try permissions(log) == 0o600)
    }

    // MARK: Requests, and what they teach

    @Test("A log is read as requests; what was asked while one was being said belongs to it")
    func episodes() {
        let episodes = TraceEpisode.all(in: story)
        #expect(episodes.map(\.request.text) == ["share it", "get rid of it", "rename it", "title", "cut short"])
        #expect(episodes[0].calls.map(\.kind) == [.route, .decide, .shuffled])
        #expect(episodes[0].wasLeftToFinish)
        #expect(!episodes[1].wasLeftToFinish)
        #expect(episodes[4].outcome == nil)
    }

    @Test("A pick that was clicked in a request left to finish becomes a row in the model's own prompt")
    func confirmedRow() throws {
        let row = try #require(TraceEpisode.all(in: story)[0].trainingRows.first)
        #expect(row.source == .confirmed)
        #expect(row.target == "C")
        #expect(row.app == "Notepad")
        // The very text the model is given for these controls and this request.
        let shown = preparedSelection(screen, task: "share it", shortlist: nil)
        #expect(row.prompt == prefixText(shown.lines) + suffixText("share it"))
        #expect(row.prompt.contains("\nC AXButton \"Share\"\n"))
    }

    @Test("The control the person clicked themselves is the answer where the model picked another")
    func correctedRow() throws {
        let episode = TraceEpisode.all(in: story)[1]
        #expect(episode.trainingRows.map(\.source) == [.corrected])
        #expect(episode.trainingRows.map(\.target) == ["D"])
        // Two controls of that name: nobody can tell which one was meant.
        var twins = episode
        twins.calls[0].elements?.append(TraceElement(role: "AXButton", label: "Remove"))
        #expect(twins.trainingRows.isEmpty)
        // They clicked what the model had picked: nothing to correct.
        var same = episode
        same.calls[0].pick = 3
        #expect(same.trainingRows.isEmpty)
    }

    @Test("A request that was stopped, a pick that was never clicked and a request cut short teach nothing")
    func noRows() {
        let episodes = TraceEpisode.all(in: story)
        #expect(episodes[2].trainingRows.isEmpty)
        #expect(episodes[3].trainingRows.isEmpty)
        #expect(episodes[4].trainingRows.isEmpty)
    }

    @Test("Of the steps only clicks are kept whole: no typed text and no address is written")
    func keptSteps() {
        #expect(TraceRecord.kept(steps: [
            "click Share", "type \"my secret\" into Body", "open https://example.com/private in Safari",
            "press Command T", "click Wi-Fi (Network)",
        ]) == ["click Share", "type", "open", "press", "click Wi-Fi (Network)"])
    }

    @Test("The summary counts how requests ended, for all apps and for each")
    func summary() {
        let episodes = TraceEpisode.all(in: story)
        var expected = TraceSummary()
        (expected.requests, expected.leftToFinish, expected.corrected, expected.other, expected.disagreed) = (5, 2, 1, 2, 1)
        #expect(TraceSummary.of(episodes) == expected)
        let apps = TraceSummary.byApp(episodes)
        #expect(apps.map(\.app) == ["Finder", "Notepad"])
        #expect(apps.map(\.summary.requests) == [3, 2])
        #expect(TraceSummary.report(episodes) == """
            All apps: 5 requests, 2 left to finish, 1 corrected, 2 ended another way, 1 picks that changed with the order
            Finder: 3 requests, 1 left to finish, 0 corrected, 2 ended another way, 0 picks that changed with the order
            Notepad: 2 requests, 1 left to finish, 1 corrected, 0 ended another way, 1 picks that changed with the order
            Training rows: 1 confirmed, 1 corrected
            """)
    }

    @Test("A copy of the file is read like the file itself")
    func readsACopy() throws {
        let log = makeLog()
        story.forEach(log.record)
        let copy = log.url.deletingLastPathComponent().appendingPathComponent("copy.jsonl")
        try FileManager.default.copyItem(at: log.url, to: copy)
        #expect(TraceLog.read(copy) == story)
        #expect(TraceLog.read(copy.appendingPathExtension("missing")).isEmpty)
    }
}
