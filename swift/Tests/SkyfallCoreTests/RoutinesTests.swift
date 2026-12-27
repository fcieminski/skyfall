import Foundation
import Testing
@testable import SkyfallCore

@Suite struct RoutinesTests {
    private let morning = Routine(name: "morning start", steps: ["open Mail", "open Calendar"])
    private let work = Routine(name: "Włącz pracę", steps: ["open Notes"])

    @Test("A name at the margin, its steps indented below it")
    func parse() {
        let raw = """
        # my routines
            a step above the first name
        morning start
            open Mail
        \topen Calendar

            # not a step
        Włącz pracę
          open Notes
        no steps
        Morning  Start.
            open Safari
        """
        // The second "morning start" is heard as the first one, which counts.
        #expect(Routines.parse(raw) == [morning, work])
    }

    @Test("The name is the request, whatever its case, punctuation, spaces or accents", arguments: [
        ("Morning start.", "morning start"), ("morning-start", "morning start"), ("MORNINGSTART", "morning start"),
        ("wlacz prace", "Włącz pracę"), ("Włącz pracę!", "Włącz pracę"), ("WŁĄCZ PRACĘ", "Włącz pracę"),
    ])
    func named(said: String, name: String) {
        #expect(Routines.named(said, in: [morning, work])?.name == name)
    }

    @Test("A request that only mentions a name is no routine", arguments: [
        "", "...", "morning", "start my morning start", "what is my morning start", "open Mail",
    ])
    func notNamed(said: String) {
        #expect(Routines.named(said, in: [morning, work]) == nil)
    }

    @Test("A name written without spaces is found when the recognizer adds one")
    func unspacedName() {
        #expect(Routines.named("打开工作", in: Routines.parse("打开 工作\n  open Notes")) != nil)
    }

    @Test("What is saved is what is loaded, without the rows that cannot run")
    func roundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skyfall-routines-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(Routines.load(directory: dir).isEmpty)
        try Routines.save([
            morning, work,
            // A step may hold any character; a second line of a name, an
            // empty step and a comment are not kept as they are.
            Routine(name: "two\nlines", steps: ["type a; b = c", "  ", "# note"]),
            Routine(name: "#hidden", steps: ["open Notes"]),
            Routine(name: "!!!", steps: ["open Notes"]),
            Routine(name: "nothing to do", steps: []),
        ], directory: dir)
        #expect(Routines.load(directory: dir) == [morning, work, Routine(name: "two lines", steps: ["type a; b = c"])])
        try Routines.save([], directory: dir)
        #expect(Routines.load(directory: dir).isEmpty)
    }

    @Test("No more routines, steps or characters than the limits")
    func limits() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skyfall-routines-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let many = (1...Routines.maxEntries + 5).map { number in
            Routine(name: "routine \(number)", steps: (1...Routines.maxSteps + 5).map { "step \($0)" })
        }
        try Routines.save(many, directory: dir)
        let loaded = Routines.load(directory: dir)
        #expect(loaded.count == Routines.maxEntries)
        #expect(loaded.allSatisfy { $0.steps.count == Routines.maxSteps })
        let long = String(repeating: "a", count: Routines.maxLength * 2)
        let capped = try #require(Routines.parse("\(long)\n  \(long)").first)
        #expect(capped.name.count == Routines.maxLength)
        #expect(capped.steps == [String(long.prefix(Routines.maxLength))])
    }
}
