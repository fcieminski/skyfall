import Foundation
import Testing
@testable import SkyfallCore

/// Answers by the words it is asked with, and keeps what it was shown.
private final class AskedModel: Model, @unchecked Sendable {
    private(set) var asked: [(rows: [ModelElement], task: String, shortlist: Int?)] = []
    private let answer: (String) -> (Int?, Double)
    init(_ answer: @escaping (String) -> (Int?, Double)) { self.answer = answer }

    var name: String { "asked" }
    var loadMs: Double { 0 }
    func ensureReady() throws -> Double { 0 }
    func prepare(_ elements: [ModelElement]) throws -> Double { 0 }
    func decide(_ elements: [ModelElement], task: String, shortlist: Int?) throws -> ModelDecision {
        asked.append((elements, task, shortlist))
        let (index, p) = answer(task)
        return ModelDecision(index: index, p: p)
    }
    func ground(image: URL, target: String) throws -> GroundPoint { throw SkyfallError("no picture") }
}

@Suite struct TraceReplayTests {
    private let then = Date(timeIntervalSince1970: 1_800_000_000)
    private let names = ["New Note", "Title", "Share", "Remove"]
    private var rows: [TraceElement] { names.map { TraceElement(role: "AXButton", label: $0) } }

    /// Left to finish with a described control, corrected, stopped, and
    /// left to finish once more.
    private var episodes: [TraceEpisode] {
        var described = rows
        described[2].hint = "send the note to someone else"
        return TraceEpisode.all(in: [
            TraceRecord(.request, text: "share it", time: then, app: "Notepad"),
            TraceRecord(.decide, text: "share it", time: then, elements: described, pick: 2, p: 0.93),
            TraceRecord(.outcome, text: "share it", time: then, answer: TraceRecord.done, steps: ["click Share"]),
            TraceRecord(.request, text: "get rid of it", time: then, app: "Notepad"),
            TraceRecord(.decide, text: "get rid of it", time: then, elements: rows, pick: 0, p: 0.91),
            TraceRecord(
                .outcome, text: "get rid of it", time: then, answer: TraceRecord.done,
                steps: ["click New Note", "click Remove"], personClicked: ["Remove"]
            ),
            TraceRecord(.request, text: "rename it", time: then, app: "Finder"),
            TraceRecord(.decide, text: "rename it", time: then, elements: rows, pick: 1, p: 0.92),
            TraceRecord(.outcome, text: "rename it", time: then, answer: "cancelled", steps: []),
            TraceRecord(.request, text: "title", time: then, app: "Finder"),
            TraceRecord(.decide, text: "title", time: then, elements: rows, pick: 1, p: 0.92),
            TraceRecord(.outcome, text: "title", time: then, answer: TraceRecord.done, steps: ["click Title"]),
        ])
    }

    @Test("Every question that teaches something is asked again, with the rows and hints of its prompt")
    func asksWhatWasAsked() throws {
        let model = AskedModel { _ in (2, 0.9) }
        let picks = try TraceReplay.run(episodes, model: model)
        // The request that was stopped asks nothing: nobody said what was right.
        #expect(picks.map(\.request) == ["share it", "get rid of it", "title"])
        #expect(model.asked.map(\.task) == ["share it", "get rid of it", "title"])
        #expect(model.asked.allSatisfy { $0.shortlist == nil && $0.rows.map(\.label) == names })
        #expect(model.asked[0].rows.map(\.hint) == [nil, nil, "send the note to someone else", nil])
        // The very prompt of the export.
        let shown = preparedSelection(model.asked[0].rows, task: "share it", shortlist: nil)
        #expect(episodes[0].trainingRows.first?.prompt == prefixText(shown.lines) + suffixText("share it"))
    }

    @Test("A pick that stood is the same or not; a corrected one is right or not; none is a miss")
    func counts() throws {
        // Gets the corrected one right now, and no longer finds Title.
        let better = AskedModel { task in
            task == "get rid of it" ? (3, 0.88) : task == "title" ? (nil, 0.4) : (2, 0.97)
        }
        var lines: [String] = []
        let picks = try TraceReplay.run(episodes, model: better) { lines.append(TraceReplay.line($0)) }
        #expect(picks.map(\.isRight) == [true, true, false])
        #expect(picks.map(\.source) == [.confirmed, .corrected, .confirmed])
        #expect(picks[1].wanted == "Remove" && picks[1].picked == "Remove")
        #expect(picks[2].wanted == "Title" && picks[2].picked == nil)
        #expect(lines == [
            "ok   Notepad \"share it\": wanted \"Share\", picked \"Share\" (0.97)",
            "ok   Notepad \"get rid of it\": wanted \"Remove\", picked \"Remove\" (0.88)",
            "MISS Finder \"title\": wanted \"Title\", picked none (0.40)",
        ])
        #expect(TraceReplay.report(picks) == """
            All apps: 1 of 2 picks you let stand are the same, 1 of 1 you corrected are right
            Finder: 0 of 1 picks you let stand are the same, 0 of 0 you corrected are right
            Notepad: 1 of 1 picks you let stand are the same, 1 of 1 you corrected are right
            """)
    }

    @Test("The model that was traced gets what the person corrected wrong again")
    func theTracedModel() throws {
        let traced = AskedModel { task in task == "get rid of it" ? (0, 0.91) : task == "title" ? (1, 0.92) : (2, 0.93) }
        #expect(try TraceReplay.run(episodes, model: traced).map(\.isRight) == [true, false, true])
    }

    @Test("A control clicked after a request that did not get there is counted apart")
    func afterwards() throws {
        let missed = TraceEpisode.all(in: [
            TraceRecord(.request, text: "get rid of it", time: then, app: "Notepad"),
            TraceRecord(.decide, text: "get rid of it", time: then, elements: rows, pick: 0, p: 0.91),
            TraceRecord(.outcome, text: "get rid of it", time: then, answer: "cancelled", steps: ["click New Note"]),
            TraceRecord(.after, text: "get rid of it", time: then, personClicked: ["Remove"]),
        ])
        let picks = try TraceReplay.run(missed, model: AskedModel { _ in (3, 0.8) })
        #expect(picks.map(\.source) == [.afterwards] && picks.map(\.isRight) == [true])
        #expect(TraceReplay.report(picks).hasPrefix(
            "All apps: 0 of 0 picks you let stand are the same, 0 of 0 you corrected are right, "
                + "1 of 1 you clicked afterwards are right"
        ))
    }

    @Test("By names alone no row says what its control does")
    func plain() throws {
        let model = AskedModel { _ in (2, 0.9) }
        _ = try TraceReplay.run(episodes, model: model, plain: true)
        #expect(model.asked.count == 3)
        #expect(model.asked.allSatisfy { $0.rows.allSatisfy { $0.hint == nil } })
    }

    @Test("A trace file without a finished or corrected request says so")
    func nothingToAsk() throws {
        let model = AskedModel { _ in (0, 1) }
        let stopped = Array(episodes[2...2])
        #expect(try TraceReplay.run(stopped, model: model).isEmpty)
        #expect(model.asked.isEmpty)
        #expect(TraceReplay.report([]).hasPrefix("Nothing to ask again"))
    }
}
