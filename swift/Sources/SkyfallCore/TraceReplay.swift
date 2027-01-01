import Foundation

// ---------------------------------------------------------------------------
// skyfall traces replay: the questions of the trace file, asked again.
//
// A trace says what the model picked and what turned out to be right
// (Traces.swift). Asked again with the same rows and the same words, another
// model file, or the same one without the hints, shows at once whether it does
// better on this person's own screens: no benchmark has those.
//
// Two numbers, never added up. A pick the person let stand is only taken as
// right, so "the same" is the word for it. A control the person clicked
// instead is right, and the model that was traced got every one of them wrong.
// A control clicked right after a request that did not get there is counted
// apart once more: it is the weakest of the three.
// ---------------------------------------------------------------------------

/// One question of a trace and what the model says to it now.
public struct ReplayedPick: Codable, Sendable, Equatable {
    public var app: String?
    /// The words the model was asked with.
    public var request: String
    public var source: TrainingRow.Source
    /// The name of the control that is taken as right.
    public var wanted: String
    /// The name of the control picked now; nil for none.
    public var picked: String?
    public var p: Double
    public var isRight: Bool
}

public enum TraceReplay {
    /// Ask `model` every question the requests teach something about.
    /// `plain` leaves out what the prompt said the controls do.
    public static func run(
        _ episodes: [TraceEpisode], model: any Model, plain: Bool = false,
        progress: (ReplayedPick) -> Void = { _ in }
    ) throws -> [ReplayedPick] {
        var picks: [ReplayedPick] = []
        for episode in episodes {
            for lesson in episode.lessons {
                // More rows than ids were never one prompt.
                guard let rows = lesson.call.elements, rows.count <= modelIds().count,
                    rows.indices.contains(lesson.answer)
                else { continue }
                // The rows are the prompt's, in its order: all of them are asked.
                let elements = rows.map { ModelElement(role: $0.role, label: $0.label, hint: plain ? nil : $0.hint) }
                let decision = try model.decide(elements, task: lesson.call.text, shortlist: nil)
                let pick = ReplayedPick(
                    app: episode.request.app, request: lesson.call.text, source: lesson.source,
                    wanted: rows[lesson.answer].label,
                    picked: decision.index.flatMap { rows.indices.contains($0) ? rows[$0].label : nil },
                    p: decision.p, isRight: decision.index == lesson.answer
                )
                progress(pick)
                picks.append(pick)
            }
        }
        return picks
    }

    /// "Notes "pass it on": wanted "Share", picked "New Note" (0.71)".
    public static func line(_ pick: ReplayedPick) -> String {
        let picked = pick.picked.map { "\"\($0)\"" } ?? "none"
        return "\(pick.isRight ? "ok  " : "MISS") \(pick.app ?? "?") \"\(pick.request)\": wanted \"\(pick.wanted)\", "
            + "picked \(picked) (\(String(format: "%.2f", pick.p)))"
    }

    /// All apps, then each app that has a question.
    public static func report(_ picks: [ReplayedPick]) -> String {
        func count(_ picks: [ReplayedPick], _ source: TrainingRow.Source) -> (right: Int, of: Int) {
            let asked = picks.filter { $0.source == source }
            return (asked.filter(\.isRight).count, asked.count)
        }
        func line(_ name: String, _ picks: [ReplayedPick]) -> String {
            let stood = count(picks, .confirmed), corrected = count(picks, .corrected)
            let after = count(picks, .afterwards)
            return "\(name): \(stood.right) of \(stood.of) picks you let stand are the same, "
                + "\(corrected.right) of \(corrected.of) you corrected are right"
                + (after.of > 0 ? ", \(after.right) of \(after.of) you clicked afterwards are right" : "")
        }
        guard !picks.isEmpty else {
            return "Nothing to ask again: no request in the trace file was left to finish or corrected."
        }
        var lines = [line("All apps", picks)]
        let apps = Dictionary(grouping: picks, by: { $0.app ?? "?" })
        lines += apps.keys.sorted().map { line($0, apps[$0] ?? []) }
        return lines.joined(separator: "\n")
    }
}
