import Foundation

// ---------------------------------------------------------------------------
// Traces: what the model was shown, what it chose, and how the request ended
//
// Off unless the person turns it on. One JSON object per line in
// Application Support/Skyfall/traces.jsonl, on this Mac only:
//
//   request   a request began: its words and the app in front
//   route     the kind of step the model chose
//   decide    the controls the model was shown, in the prompt's order, and
//             its pick
//   shuffled  its pick from the same controls in another order
//   verify    whether it thought a control does what was asked
//   outcome   how the request ended, the steps done, and the controls the
//             person clicked themselves meanwhile
//
// Two uses. Where the model gets lost can be read off the file, with the very
// list it saw. And `trainingRows` turns what the person let finish, and what
// they corrected by clicking another control, into rows in the prompt the
// model is trained on.
//
// The file holds the person's requests and the names of the controls on the
// screen, so it is as private as the screen was. No screenshot, no text of a
// window and none of the text Skyfall typed is written.
// ---------------------------------------------------------------------------

public struct TraceElement: Codable, Sendable, Equatable {
    public var role: String
    public var label: String
    /// What the control does, when the prompt said so after its name
    /// (ControlHints.swift). Left out of the file when there was none.
    public var hint: String?

    public init(role: String, label: String, hint: String? = nil) {
        self.role = role
        self.label = label
        self.hint = hint
    }
}

public struct TraceRecord: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case request, route, decide, shuffled, verify, outcome
        /// The control the person clicked in the app right after a request
        /// that asked for a control and did not end as done.
        case after
    }

    public var time: Date
    public var kind: Kind
    /// The words the model was asked with. For `request` and `outcome`, the
    /// person's own.
    public var text: String
    /// request, route: the app in front.
    public var app: String?
    /// decide: the rows of the prompt, in its order. verify: the one control
    /// asked about.
    public var elements: [TraceElement]?
    /// decide, shuffled: the position of the pick in the decide's `elements`;
    /// nil when the model answered none.
    public var pick: Int?
    /// route: the route. outcome: `TraceRecord.done`, or how else it ended.
    public var answer: String?
    /// The model's probability of its answer; for verify, of yes.
    public var p: Double?
    /// outcome: the steps done, as the planner names them ("click Share").
    public var steps: [String]?
    /// outcome: the controls the person clicked themselves while it ran.
    public var personClicked: [String]?

    /// The outcome of a request whose steps were all carried out.
    public static let done = "done"

    /// The steps as the trace keeps them: a click with its control, anything
    /// else by its verb alone, so that no typed text and no address is written.
    public static func kept(steps: [String]) -> [String] {
        steps.map { $0.hasPrefix("click ") ? $0 : String($0.prefix { $0 != " " }) }
    }

    public init(
        _ kind: Kind, text: String, time: Date = Date(), app: String? = nil, elements: [TraceElement]? = nil,
        pick: Int? = nil, answer: String? = nil, p: Double? = nil, steps: [String]? = nil,
        personClicked: [String]? = nil
    ) {
        self.time = time
        self.kind = kind
        self.text = text
        self.app = app
        self.elements = elements
        self.pick = pick
        self.answer = answer
        self.p = p
        self.steps = steps
        self.personClicked = personClicked
    }
}

/// The local trace file (append-only JSONL; clearable).
public final class TraceLog: @unchecked Sendable {
    public static let enabledKey = "skyfall.saveTraces"
    public static let fileName = "traces.jsonl"
    /// The file does not grow past this: its older half goes first.
    public static let maxBytes = 8 * 1024 * 1024

    public static let shared = TraceLog()

    private let fileURL: URL
    private let maxBytes: Int
    private let enabled: @Sendable () -> Bool
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    /// `isOn`: nil reads the person's setting, which is off until they turn
    /// it on (tests say so themselves).
    public init(directory: URL? = nil, maxBytes: Int = TraceLog.maxBytes, isOn: (@Sendable () -> Bool)? = nil) {
        let base = directory ?? FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first!.appendingPathComponent("Skyfall")
        fileURL = base.appendingPathComponent(Self.fileName)
        self.maxBytes = maxBytes
        enabled = isOn ?? { UserDefaults.standard.bool(forKey: TraceLog.enabledKey) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    public var url: URL { fileURL }
    public var isOn: Bool { enabled() }

    /// Append one line, if traces are on. Never throws: a trace that cannot
    /// be written must not stop a request.
    public func record(_ record: TraceRecord) {
        guard enabled(), var data = try? encoder.encode(record) else { return }
        data.append(0x0A)
        lock.lock()
        defer { lock.unlock() }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            guard let end = try? handle.seekToEnd() else { return }
            try? handle.write(contentsOf: data)
            if Int(end) + data.count > maxBytes { trimLocked() }
        } else {
            try? FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            // Only this user reads it: it names what was on the screen.
            FileManager.default.createFile(atPath: fileURL.path, contents: data, attributes: [.posixPermissions: 0o600])
        }
    }

    /// Every line that can be read, in order.
    public func records() -> [TraceRecord] {
        lock.lock()
        defer { lock.unlock() }
        return Self.read(fileURL, decoder: decoder)
    }

    /// The lines of any trace file: a copy, or one from another Mac. A line
    /// that is no trace, or one of a later version, is left out.
    public static func read(_ url: URL) -> [TraceRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return read(url, decoder: decoder)
    }

    private static func read(_ url: URL, decoder: JSONDecoder) -> [TraceRecord] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            try? decoder.decode(TraceRecord.self, from: Data(line.utf8))
        }
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Keep the newer half, from the first request in it: a request without
    /// its beginning says nothing.
    private func trimLocked() {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        var kept = lines[...]
        var bytes = text.utf8.count
        while let first = kept.first, bytes > maxBytes / 2 {
            bytes -= first.utf8.count + 1
            kept = kept.dropFirst()
        }
        let opening = "\"kind\":\"\(TraceRecord.Kind.request.rawValue)\""
        kept = kept.drop { !$0.contains(opening) }
        let rest = kept.joined(separator: "\n") + (kept.isEmpty ? "" : "\n")
        try? Data(rest.utf8).write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

// MARK: Requests, and what they teach

/// One request: what the model was asked for it, and how it ended.
public struct TraceEpisode: Sendable, Equatable {
    public var request: TraceRecord
    public var calls: [TraceRecord] = []
    /// nil when Skyfall quit before the request ended.
    public var outcome: TraceRecord?
    /// What the person clicked right after it, when it did not end as done.
    public var after: TraceRecord?

    /// The requests of a log, in order. What the model was asked while a
    /// request was still being said belongs to it when the words are the same.
    public static func all(in records: [TraceRecord]) -> [TraceEpisode] {
        var finished: [TraceEpisode] = []
        var open: TraceEpisode?
        var early: [TraceRecord] = []
        for record in records {
            switch record.kind {
            case .request:
                if let open { finished.append(open) }
                let asked = words(record.text)
                open = TraceEpisode(request: record, calls: early.filter { words($0.text) == asked })
                early = []
            case .outcome:
                guard var episode = open else { continue }
                episode.outcome = record
                finished.append(episode)
                open = nil
            case .route, .decide, .shuffled, .verify:
                if open == nil { early.append(record) } else { open?.calls.append(record) }
            case .after:
                // It belongs to the request that ended last, by its words.
                guard open == nil, let last = finished.indices.last, finished[last].outcome != nil,
                    finished[last].after == nil, finished[last].request.text == record.text
                else { continue }
                finished[last].after = record
            }
        }
        if let open { finished.append(open) }
        return finished
    }

    /// True when every step was carried out and the person clicked nothing
    /// themselves: they let Skyfall finish.
    public var wasLeftToFinish: Bool {
        outcome?.answer == TraceRecord.done && (outcome?.personClicked ?? []).isEmpty
    }
}

/// One example for the next fine-tune, in the decide prompt of `Model.swift`.
public struct TrainingRow: Codable, Sendable, Equatable {
    public enum Source: String, Codable, Sendable {
        /// The model picked it, Skyfall clicked it, and the person let the
        /// request finish. Weak: not stopping is not the same as agreeing.
        case confirmed
        /// The person clicked this control themselves instead of the pick.
        case corrected
        /// The person clicked this control right after the request had ended
        /// without being done. Weaker than a correction: they may have gone
        /// on to something else.
        case afterwards
    }

    public var prompt: String
    /// The id of the right control, as the model is to answer.
    public var target: String
    public var source: Source
    public var app: String?
}

extension TraceEpisode {
    /// What this request teaches. A pick that was clicked in a request the
    /// person let finish is taken as right. A control the person clicked
    /// themselves is the answer for the last list that shows exactly one
    /// control of that name, when the model had picked another one there.
    /// A request that was stopped teaches nothing here: the pick may have
    /// been wrong, but nobody said what was right.
    public var trainingRows: [TrainingRow] {
        lessons.compactMap { Self.row($0.call, answer: $0.answer, $0.source, app: request.app) }
    }

    /// The questions behind the rows: a list the model was shown, and the
    /// place of the right control in it.
    var lessons: [(call: TraceRecord, answer: Int, source: TrainingRow.Source)] {
        guard let outcome else { return [] }
        let decides = askedOnce
        var found: [(call: TraceRecord, answer: Int, source: TrainingRow.Source)] = []
        for name in outcome.personClicked ?? [] {
            for call in decides.reversed() {
                let places = (call.elements ?? []).indices.filter { call.elements?[$0].label == name }
                guard places.count == 1 else { continue }
                if call.pick != places[0] { found.append((call, places[0], .corrected)) }
                break
            }
        }
        // The same for a click right after a request that did not get there.
        if outcome.answer != TraceRecord.done, (outcome.personClicked ?? []).isEmpty {
            for name in after?.personClicked ?? [] {
                for call in decides.reversed() {
                    let places = (call.elements ?? []).indices.filter { call.elements?[$0].label == name }
                    guard places.count == 1 else { continue }
                    if call.pick != places[0] { found.append((call, places[0], .afterwards)) }
                    break
                }
            }
        }
        guard wasLeftToFinish else { return found }
        let steps = outcome.steps ?? []
        for call in decides {
            guard let pick = call.pick, let label = call.elements?[safe: pick]?.label,
                // As NextStep.swift tells a click on a control from the steps done.
                steps.contains(where: { $0 == "click \(label)" || $0.hasPrefix("click \(label) (") })
            else { continue }
            found.append((call, pick, .confirmed))
        }
        return found
    }

    /// The decide calls, each step once. A pick the model was not sure of is
    /// asked for again by names alone (ControlHints.swift): the same step,
    /// and the prompt with what the controls do is the one to learn from.
    private var askedOnce: [TraceRecord] {
        var kept: [TraceRecord] = []
        for call in calls where call.kind == .decide {
            if let first = kept.last, first.text == call.text,
                first.elements?.contains(where: { $0.hint != nil }) == true,
                first.elements?.map(\.role) == call.elements?.map(\.role),
                first.elements?.map(\.label) == call.elements?.map(\.label),
                call.elements?.allSatisfy({ $0.hint == nil }) == true {
                continue
            }
            kept.append(call)
        }
        return kept
    }

    private static func row(
        _ call: TraceRecord, answer: Int, _ source: TrainingRow.Source, app: String?
    ) -> TrainingRow? {
        let ids = modelIds()
        guard let elements = call.elements, elements.count <= ids.count, elements.indices.contains(answer) else {
            return nil
        }
        let lines = prefixLines(
            elements.enumerated().map { (String(ids[$0.offset]), $0.element.role, $0.element.label) },
            hints: elements.map(\.hint)
        )
        return TrainingRow(
            prompt: prefixText(lines) + suffixText(call.text), target: String(ids[answer]), source: source, app: app
        )
    }
}

/// Where requests end, for one app or for all: the first thing to read when
/// asking where the model gets lost.
public struct TraceSummary: Sendable, Equatable {
    public var requests = 0
    /// Every step carried out, nothing clicked by the person.
    public var leftToFinish = 0
    /// The person clicked a control themselves while the request ran.
    public var corrected = 0
    /// Ended any other way: stopped, asked, declined, failed, or cut short.
    public var other = 0
    /// Picks where the same controls in another order gave another answer.
    public var disagreed = 0

    public init() {}

    public static func of(_ episodes: [TraceEpisode]) -> TraceSummary {
        var summary = TraceSummary()
        for episode in episodes {
            summary.requests += 1
            if !(episode.outcome?.personClicked ?? []).isEmpty {
                summary.corrected += 1
            } else if episode.wasLeftToFinish {
                summary.leftToFinish += 1
            } else {
                summary.other += 1
            }
            var last: TraceRecord?
            for call in episode.calls {
                if call.kind == .decide { last = call }
                if call.kind == .shuffled, let decide = last, decide.text == call.text, decide.pick != call.pick {
                    summary.disagreed += 1
                }
            }
        }
        return summary
    }

    /// What `skyfall traces summary` prints: all apps, each app, and how
    /// many rows the requests give for a fine-tune.
    public static func report(_ episodes: [TraceEpisode]) -> String {
        func line(_ name: String, _ summary: TraceSummary) -> String {
            "\(name): \(summary.requests) requests, \(summary.leftToFinish) left to finish, "
                + "\(summary.corrected) corrected, \(summary.other) ended another way, "
                + "\(summary.disagreed) picks that changed with the order"
        }
        var lines = [line("All apps", of(episodes))]
        lines += byApp(episodes).map { line($0.app.isEmpty ? "(no app)" : $0.app, $0.summary) }
        let rows = episodes.flatMap(\.trainingRows)
        func count(_ source: TrainingRow.Source) -> Int { rows.filter { $0.source == source }.count }
        lines.append(
            "Training rows: \(count(.confirmed)) confirmed, \(count(.corrected)) corrected"
                + (count(.afterwards) > 0 ? ", \(count(.afterwards)) clicked afterwards" : "")
        )
        return lines.joined(separator: "\n")
    }

    /// One summary for each app, the app with the most requests first.
    public static func byApp(_ episodes: [TraceEpisode]) -> [(app: String, summary: TraceSummary)] {
        Dictionary(grouping: episodes) { $0.request.app ?? "" }
            .map { (app: $0.key, summary: of($0.value)) }
            .sorted { ($0.summary.requests, $1.app) > ($1.summary.requests, $0.app) }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
