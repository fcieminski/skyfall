import Foundation
import Testing
@testable import SkyfallCore

@Suite struct LearnedPicksTests {
    private let notes = "com.apple.Notes"
    private let screen = [
        ("AXButton", "New Note"), ("AXRow", "Trackpad"), ("AXButton", "Share"), ("AXButton", "Delete"),
    ].enumerated().map { index, control in
        Element(
            id: "?", role: control.0, label: control.1, x: 100, y: 100 + Double(index * 40), width: 80, height: 20,
            enabled: true
        )
    }
    private var trackpad: LearnablePick {
        LearnablePick(app: notes, role: "AXRow", label: "Trackpad", wasLearned: false)
    }

    private func store(on: Bool = true, in directory: URL? = nil) -> LearnedPicks {
        LearnedPicks(
            directory: directory ?? FileManager.default.temporaryDirectory
                .appendingPathComponent("skyfall-picks-\(UUID().uuidString)"),
            isOn: { on }
        )
    }

    private func control(_ role: String, _ label: String, enabled: Bool = true, menu: [String]? = nil) -> Element {
        var element = Element(id: "?", role: role, label: label, x: 0, y: 0, width: 80, height: 20, enabled: enabled)
        element.menu = menu
        return element
    }

    @Test("Seen once a pick is only noted; the second time in a row it is learned")
    func learnedTheSecondTime() {
        let picks = store()
        let request = "Open the trackpad settings"
        #expect(picks.control(for: request, app: notes, on: screen) == nil)
        picks.learn(request: request, pick: trackpad, done: true, steps: ["click Trackpad"], personClicked: [])
        #expect(picks.control(for: request, app: notes, on: screen) == nil)
        // The same words, however they are written, and the step with its row.
        picks.learn(
            request: "open the Trackpad settings.", pick: trackpad, done: true, steps: ["click Trackpad (Settings)"],
            personClicked: []
        )
        #expect(picks.control(for: request, app: notes, on: screen)?.label == "Trackpad")
        #expect(picks.all().map(\.request) == ["open the trackpad settings"])
        #expect(picks.all().map(\.times) == [2])
        #expect(picks.all().first?.role == "AXRow")
    }

    @Test("Other words and another app do not get the pick")
    func onlyTheseWordsInThisApp() {
        let picks = store()
        for _ in 0..<2 { picks.saw(request: "open the trackpad settings", app: notes, role: "AXRow", label: "Trackpad") }
        #expect(picks.control(for: "close the trackpad settings", app: notes, on: screen) == nil)
        #expect(picks.control(for: "open the trackpad settings", app: "com.apple.finder", on: screen) == nil)
        #expect(picks.control(for: "...", app: notes, on: screen) == nil)
    }

    @Test("The screen must show the control once, enabled, of that role, and not in a menu or a page")
    func theControlMustBeThere() {
        let picks = store()
        let request = "open the trackpad settings"
        for _ in 0..<2 { picks.saw(request: request, app: notes, role: "AXRow", label: "Trackpad") }
        #expect(picks.control(for: request, app: notes, on: screen + [control("AXRow", "Trackpad")]) == nil)
        #expect(picks.control(for: request, app: notes, on: [control("AXRow", "Trackpad", enabled: false)]) == nil)
        #expect(picks.control(for: request, app: notes, on: [control("AXButton", "Trackpad")]) == nil)
        #expect(picks.control(for: request, app: notes, on: [control("AXRow", "Trackpad", menu: ["View"])]) == nil)
        #expect(picks.control(for: request, app: notes, on: screen, inPage: { _ in true }) == nil)
        #expect(picks.control(for: request, app: notes, on: []) == nil)
    }

    @Test("A learned pick that is done is seen again; one that does not end as done is forgotten")
    func forgottenWhenNotDone() {
        let picks = store()
        let request = "open the trackpad settings"
        for _ in 0..<2 { picks.saw(request: request, app: notes, role: "AXRow", label: "Trackpad") }
        var learned = trackpad
        learned.wasLearned = true
        picks.learn(request: request, pick: learned, done: true, steps: ["click Trackpad"], personClicked: [])
        #expect(picks.all().map(\.times) == [3])
        picks.learn(request: request, pick: learned, done: false, steps: ["click Trackpad"], personClicked: [])
        #expect(picks.all().isEmpty)
    }

    @Test("A stopped request, more than the one click, another click or the person's own teach nothing")
    func whatTeachesNothing() {
        let picks = store()
        picks.learn(request: "open it", pick: trackpad, done: false, steps: [], personClicked: [])
        picks.learn(request: "open it", pick: trackpad, done: true, steps: ["click Trackpad", "type"], personClicked: [])
        picks.learn(request: "open it", pick: trackpad, done: true, steps: ["click Share"], personClicked: [])
        picks.learn(request: "open it", pick: trackpad, done: true, steps: ["click Trackpad"], personClicked: ["Trackpad"])
        picks.learn(
            request: "open it", pick: trackpad, done: true, steps: ["click Trackpad"], personClicked: ["Share", "Delete"]
        )
        picks.learn(request: "...", pick: trackpad, done: true, steps: ["click Trackpad"], personClicked: [])
        #expect(picks.all().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: picks.url.path))
    }

    @Test("The control the person clicks themselves takes the pick's place, and has to be seen twice too")
    func thePersonsClickReplacesThePick() {
        let picks = store()
        let wrong = LearnablePick(app: notes, role: "AXButton", label: "New Note", wasLearned: false)
        for _ in 0..<2 {
            picks.learn(request: "share it", pick: wrong, done: true, steps: ["click New Note"], personClicked: [])
        }
        #expect(picks.control(for: "share it", app: notes, on: screen)?.label == "New Note")
        var used = wrong
        used.wasLearned = true
        picks.learn(request: "share it", pick: used, done: false, steps: [], personClicked: ["Share"])
        #expect(picks.control(for: "share it", app: notes, on: screen) == nil)
        #expect(picks.all().map(\.label) == ["Share"])
        #expect(picks.all().map(\.times) == [1])
        #expect(picks.all().first?.role == nil)
        // The model then picks it too: the role is filled in, and it is learned.
        let right = LearnablePick(app: notes, role: "AXButton", label: "Share", wasLearned: false)
        picks.learn(request: "share it", pick: right, done: true, steps: ["click Share"], personClicked: [])
        #expect(picks.all().first?.role == "AXButton")
        #expect(picks.control(for: "Share it!", app: notes, on: screen)?.label == "Share")
    }

    @Test("Off, nothing is noted and nothing is used; clearing forgets everything")
    func offAndCleared() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("skyfall-picks-\(UUID().uuidString)")
        let on = store(in: directory)
        for _ in 0..<2 { on.saw(request: "open the trackpad settings", app: notes, role: "AXRow", label: "Trackpad") }
        let off = store(on: false, in: directory)
        #expect(off.control(for: "open the trackpad settings", app: notes, on: screen) == nil)
        off.saw(request: "share it", app: notes, role: "AXButton", label: "Share")
        off.learn(request: "share it", pick: trackpad, done: true, steps: ["click Trackpad"], personClicked: [])
        #expect(on.all().count == 1)
        on.clear()
        #expect(on.all().isEmpty)
        #expect(on.control(for: "open the trackpad settings", app: notes, on: screen) == nil)
        // The person's own setting, which is on until they turn it off.
        #expect(LearnedPicks(directory: directory).isOn)
    }

    @Test("The file is the person's alone and holds no more than the limit: the oldest go first")
    func privateAndBounded() throws {
        let picks = store()
        let then = Date(timeIntervalSince1970: 1_800_000_000)
        for number in 0..<(LearnedPicks.maxEntries + 20) {
            picks.saw(
                request: "request \(number)", app: notes, role: "AXButton", label: "Share",
                at: then.addingTimeInterval(Double(number))
            )
        }
        let all = picks.all()
        #expect(all.count == LearnedPicks.maxEntries)
        #expect(!all.contains { $0.request == "request 0" })
        #expect(all.contains { $0.request == "request \(LearnedPicks.maxEntries + 19)" })
        let mode = try FileManager.default.attributesOfItem(atPath: picks.url.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }

    @Test("An app is known by its bundle identifier, or by its name where it has none")
    func appKey() {
        #expect(LearnedPicks.app(FrontAppInfo(name: "Notes", bundleId: "com.apple.Notes")) == "com.apple.Notes")
        #expect(LearnedPicks.app(FrontAppInfo(name: "Notepad", bundleId: nil)) == "Notepad")
        #expect(LearnedPicks.app(FrontAppInfo(name: "", bundleId: "")) == nil)
        #expect(LearnedPicks.app(nil) == nil)
    }

    @Test("A learned pick is a rule click on its control, and a risky one still asks")
    func decision() throws {
        let picks = store()
        let front = FrontAppInfo(name: "Notes", bundleId: notes)
        for _ in 0..<2 {
            picks.saw(request: "show the trackpad page", app: notes, role: "AXRow", label: "Trackpad")
            picks.saw(request: "get rid of this note", app: notes, role: "AXButton", label: "Delete")
        }
        let plain = try #require(learnedDecision(
            "Show the trackpad page", screen: screen, frontApp: front, picks: picks, timings: Timings(),
            totalStarted: DispatchTime.now(), inPage: { _ in false }
        ))
        #expect(plain.stage == .rule)
        #expect(plain.note == LearnedPicks.note)
        #expect(plain.element?.label == "Trackpad")
        #expect(plain.actions.count == 1)
        #expect(!plain.needsConfirmation)
        let risky = try #require(learnedDecision(
            "Get rid of this note", screen: screen, frontApp: front, picks: picks, timings: Timings(),
            totalStarted: DispatchTime.now(), inPage: { _ in false }
        ))
        #expect(risky.element?.label == "Delete")
        #expect(risky.needsConfirmation)
        // Not learned, another app, or the control gone: the model's turn.
        #expect(learnedDecision(
            "Open the note", screen: screen, frontApp: front, picks: picks, timings: Timings(),
            totalStarted: DispatchTime.now(), inPage: { _ in false }
        ) == nil)
        #expect(learnedDecision(
            "Show the trackpad page", screen: screen, frontApp: FrontAppInfo(name: "Finder", bundleId: nil),
            picks: picks, timings: Timings(), totalStarted: DispatchTime.now(), inPage: { _ in false }
        ) == nil)
        #expect(learnedDecision(
            "Show the trackpad page", screen: [], frontApp: front, picks: picks, timings: Timings(),
            totalStarted: DispatchTime.now(), inPage: { _ in false }
        ) == nil)
    }
}
