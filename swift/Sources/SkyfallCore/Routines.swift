import Foundation

// ---------------------------------------------------------------------------
// Routines: one name for several requests
//
//     morning start
//         open Mail
//         open Calendar
//
// Stored as plain text under Application Support: a name on a line of its
// own, its steps indented below it. The name, said or typed as a request,
// stands for the steps. The session runs them one after another, each as a
// request of its own, so a step asks about its app and about anything risky
// exactly as it would when asked for alone. A routine allows nothing.
// ---------------------------------------------------------------------------

public struct Routine: Sendable, Equatable {
    public var name: String
    public var steps: [String]

    public init(name: String, steps: [String]) {
        self.name = name
        self.steps = steps
    }
}

public enum Routines {
    public static let maxEntries = 20
    public static let maxSteps = 10
    public static let maxLength = 120
    public static let fileName = "routines.txt"

    public static func fileURL(directory: URL? = nil) -> URL {
        let base = directory ?? FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first!.appendingPathComponent("Skyfall")
        return base.appendingPathComponent(fileName)
    }

    /// A line that starts at the margin is a name; an indented one is a step
    /// of the name above it. `#` starts a comment.
    public static func parse(_ raw: String) -> [Routine] {
        var found: [Routine] = []
        for line in raw.components(separatedBy: .newlines) {
            let text = cap(line)
            if text.isEmpty || text.hasPrefix("#") { continue }
            if line.first?.isWhitespace == true {
                // A step above the first name belongs to nothing.
                if let last = found.indices.last { found[last].steps.append(text) }
            } else {
                found.append(Routine(name: text, steps: []))
            }
        }
        return usable(found)
    }

    public static func load(directory: URL? = nil) -> [Routine] {
        guard let raw = try? String(contentsOf: fileURL(directory: directory), encoding: .utf8) else { return [] }
        return parse(raw)
    }

    public static func save(_ routines: [Routine], directory: URL? = nil) throws {
        let url = fileURL(directory: directory)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let blocks = usable(routines).map { routine in
            ([routine.name] + routine.steps.map { "    " + $0 }).joined(separator: "\n") + "\n"
        }
        try blocks.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// The routine this request is the name of, and nothing but the name:
    /// "morning start" runs it, "what is my morning start" is a question.
    public static func named(_ request: String, in routines: [Routine]) -> Routine? {
        let asked = key(request)
        guard !asked.isEmpty else { return nil }
        return routines.first { key($0.name) == asked }
    }

    /// What can run: a name with letters in it and at least one step. Of two
    /// names that are heard as the same, the first counts.
    static func usable(_ routines: [Routine]) -> [Routine] {
        var names: Set<String> = []
        var kept: [Routine] = []
        for routine in routines {
            let name = cap(routine.name)
            let steps = routine.steps.map(cap).filter { !$0.isEmpty && !$0.hasPrefix("#") }
            let heard = key(name)
            guard !heard.isEmpty, !name.hasPrefix("#"), !steps.isEmpty, !names.contains(heard) else { continue }
            names.insert(heard)
            kept.append(Routine(name: name, steps: Array(steps.prefix(maxSteps))))
            if kept.count == maxEntries { break }
        }
        return kept
    }

    /// How a name is compared: its letters and digits only, without case or
    /// accents. A recognizer writes "Morning start." and puts spaces where it
    /// likes; "wlacz prace" is how "Włącz pracę" is typed without Polish letters.
    static func key(_ text: String) -> String {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "ł", with: "l")
        return words(plain).joined()
    }

    /// One line, of no more than `maxLength` characters.
    private static func cap(_ text: String) -> String {
        let line = text.components(separatedBy: .newlines).joined(separator: " ")
        return String(line.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLength))
    }
}
