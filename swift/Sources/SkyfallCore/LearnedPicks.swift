import Foundation

// ---------------------------------------------------------------------------
// LearnedPicks: what worked before, asked for again
//
// The model picks a control for a request, Skyfall clicks it, and the person
// lets the request finish. That is noted: these words, in this app, this
// control. The second time in a row it is learned, and from then on the same
// words in the same app get the same control at once, without the model, as
// long as the screen shows exactly one such control.
//
// It is a rule like the others: the click still asks about its app and about
// anything risky. And it is quick to unlearn. A learned pick whose request
// does not end as done is forgotten, and a control the person clicks
// themselves instead takes its place and has to be seen twice like any other.
//
// Only a request that was one click on a control of the app itself is
// learned. A page in a browser, or in an app built on one, is another page
// tomorrow; its controls are left to the model.
//
// Stored as JSON under Application Support, on this Mac only, in a file only
// the person can read: the words of the request, the app, and the control's
// role and name.
// ---------------------------------------------------------------------------

public struct LearnedPick: Codable, Sendable, Equatable {
    /// The app's bundle identifier, or its name where it has none.
    public var app: String
    /// The request as it is compared: its words (`LearnedPicks.key`).
    public var request: String
    /// nil while only the person's own click is known: that names no role.
    public var role: String?
    public var label: String
    /// How often in a row these words led to this control.
    public var times: Int
    public var last: Date

    public init(app: String, request: String, role: String?, label: String, times: Int, last: Date) {
        self.app = app
        self.request = request
        self.role = role
        self.label = label
        self.times = times
        self.last = last
    }
}

/// The first step of a request, when it can teach or was taught: a click on
/// one control of the app itself.
public struct LearnablePick: Sendable, Equatable {
    public var app: String
    public var role: String
    public var label: String
    /// The pick came from what was learned, not from the model.
    public var wasLearned: Bool

    public init(app: String, role: String, label: String, wasLearned: Bool) {
        self.app = app
        self.role = role
        self.label = label
        self.wasLearned = wasLearned
    }
}

public final class LearnedPicks: @unchecked Sendable {
    public static let enabledKey = "skyfall.learnPicks"
    public static let fileName = "learned-picks.json"
    public static let maxEntries = 300
    /// A pick is used once the same words led to it this often in a row.
    public static let usedAfter = 2
    /// The note of a decision that came from here.
    public static let note = "rule: learned pick"

    public static let shared = LearnedPicks()

    private let fileURL: URL
    private let enabled: @Sendable () -> Bool
    private let lock = NSLock()

    /// `isOn`: nil reads the person's setting, which is on until they turn it
    /// off (tests say so themselves).
    public init(directory: URL? = nil, isOn: (@Sendable () -> Bool)? = nil) {
        let base = directory ?? FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first!.appendingPathComponent("Skyfall")
        fileURL = base.appendingPathComponent(Self.fileName)
        enabled = isOn ?? { UserDefaults.standard.object(forKey: LearnedPicks.enabledKey) as? Bool ?? true }
    }

    public var url: URL { fileURL }
    public var isOn: Bool { enabled() }

    /// How a request is compared: its words, whatever its case and punctuation.
    /// Every word counts: "open the note" and "delete the note" are two requests.
    public static func key(_ request: String) -> String {
        words(request).joined(separator: " ")
    }

    /// What an app is called here: its bundle identifier, or its name.
    public static func app(_ frontApp: FrontAppInfo?) -> String? {
        guard let frontApp else { return nil }
        if let bundleId = frontApp.bundleId, !bundleId.isEmpty { return bundleId }
        return frontApp.name.isEmpty ? nil : frontApp.name
    }

    // MARK: Using what was learned

    /// The control to click for these words in this app: learned, enabled, and
    /// on the screen exactly once. `inPage` says whether a control is part of
    /// a web page; those are never used.
    public func control(
        for request: String, app: String, on screen: [Element], inPage: (Element) -> Bool = isInWebArea
    ) -> Element? {
        guard enabled() else { return nil }
        let asked = Self.key(request)
        guard !asked.isEmpty,
            let pick = all().first(where: { $0.app == app && $0.request == asked }),
            pick.times >= Self.usedAfter
        else { return nil }
        let found = screen.filter {
            $0.enabled && $0.menu == nil && $0.label == pick.label && (pick.role == nil || $0.role == pick.role)
        }
        guard found.count == 1, !inPage(found[0]) else { return nil }
        return found[0]
    }

    // MARK: Learning

    /// What a request that has ended teaches.
    ///
    /// - The person clicked one control themselves while it ran, another one
    ///   than the pick: that control takes the pick's place, seen once.
    /// - It was done, in the one click that was picked, and the person clicked
    ///   nothing themselves: the pick was seen once more.
    /// - It was a learned pick and did not end as done: it is forgotten.
    ///
    /// `steps` are the steps done as the planner names them ("click Share").
    public func learn(
        request: String, pick: LearnablePick, done: Bool, steps: [String], personClicked: [String],
        at now: Date = Date()
    ) {
        guard enabled() else { return }
        if personClicked.count == 1, personClicked[0] != pick.label {
            saw(request: request, app: pick.app, role: nil, label: personClicked[0], at: now)
        } else if done, personClicked.isEmpty, steps.count == 1, Self.isClick(steps[0], on: pick.label) {
            saw(request: request, app: pick.app, role: pick.role, label: pick.label, at: now)
        } else if pick.wasLearned, !done {
            forget(request: request, app: pick.app)
        }
    }

    /// As NextStep.swift tells a click on a control from the steps done.
    static func isClick(_ step: String, on label: String) -> Bool {
        step == "click \(label)" || step.hasPrefix("click \(label) (")
    }

    /// These words led to this control once more; another control than the one
    /// noted before starts again at one.
    public func saw(request: String, app: String, role: String?, label: String, at now: Date = Date()) {
        let asked = Self.key(request)
        guard enabled(), !asked.isEmpty, !app.isEmpty, !label.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var picks = readLocked()
        if let index = picks.firstIndex(where: { $0.app == app && $0.request == asked }) {
            let known = picks[index]
            if known.label == label, known.role == nil || role == nil || known.role == role {
                picks[index].times = min(known.times + 1, 1_000_000)
                picks[index].role = known.role ?? role
                picks[index].last = now
            } else {
                picks[index] = LearnedPick(app: app, request: asked, role: role, label: label, times: 1, last: now)
            }
        } else {
            picks.append(LearnedPick(app: app, request: asked, role: role, label: label, times: 1, last: now))
        }
        if picks.count > Self.maxEntries {
            // The ones not seen for the longest go first.
            picks.sort { $0.last > $1.last }
            picks.removeLast(picks.count - Self.maxEntries)
        }
        writeLocked(picks)
    }

    public func forget(request: String, app: String) {
        let asked = Self.key(request)
        lock.lock()
        defer { lock.unlock() }
        var picks = readLocked()
        let before = picks.count
        picks.removeAll { $0.app == app && $0.request == asked }
        if picks.count != before { writeLocked(picks) }
    }

    /// Everything noted, also what was seen only once.
    public func all() -> [LearnedPick] {
        lock.lock()
        defer { lock.unlock() }
        return readLocked()
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: The file

    private func readLocked() -> [LearnedPick] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([LearnedPick].self, from: data)) ?? []
    }

    private func writeLocked(_ picks: [LearnedPick]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(picks) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
        // Only this user reads it: it holds requests and names from the screen.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

// MARK: The rule

/// A click on the control these very words led to in this app before
/// (`LearnedPicks`), when the screen shows it exactly once. Like any rule
/// click it says whether it needs a confirmation.
public func learnedDecision(
    _ request: String, screen: [Element], frontApp: FrontAppInfo?, picks: LearnedPicks, timings: Timings,
    totalStarted: DispatchTime, inPage: (Element) -> Bool = isInWebArea
) -> Decision? {
    guard let app = LearnedPicks.app(frontApp),
        let element = picks.control(for: request, app: app, on: screen, inPage: inPage)
    else { return nil }
    let (x, y) = element.center
    var decision = baseDecision(
        task: request, stage: .rule, element: element, click: Click(x: x, y: y), p: 1.0,
        timings: timings, note: LearnedPicks.note
    )
    decision.actions = [.click(element: element, x: x, y: y)]
    return finish(decision, totalStarted: totalStarted, frontApp: frontApp)
}
