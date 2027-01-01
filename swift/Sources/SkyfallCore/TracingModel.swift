import Foundation

// ---------------------------------------------------------------------------
// TracingModel: passes every call on to the model, and writes down what it
// was asked (Traces.swift). It changes no answer and adds no call.
//
// Every requirement of `Model` is passed on by name. One that was left to the
// protocol's defaults would quietly turn a model that can judge, stream or
// score shortcuts into one that cannot.
// ---------------------------------------------------------------------------

public final class TracingModel: Model, @unchecked Sendable {
    private let base: any Model
    private let log: TraceLog
    private let lock = NSLock()
    /// The app of the router prompt that is prepared now.
    private var routerApp: String?

    public init(_ base: any Model, log: TraceLog = .shared) {
        self.base = base
        self.log = log
    }

    public var name: String { base.name }
    public var loadMs: Double { base.loadMs }
    public func ensureReady() throws -> Double { try base.ensureReady() }

    // MARK: Written down

    public func decide(_ elements: [ModelElement], task: String, shortlist: Int?) throws -> ModelDecision {
        let result = try base.decide(elements, task: task, shortlist: shortlist)
        note(.decide, elements, task, shortlist, result)
        return result
    }

    public func decideShuffled(_ elements: [ModelElement], task: String, shortlist: Int?) throws -> ModelDecision {
        let result = try base.decideShuffled(elements, task: task, shortlist: shortlist)
        note(.shuffled, elements, task, shortlist, result)
        return result
    }

    public func prepareRouter(appName: String?, summary: String) throws -> Double {
        lock.withLock { routerApp = appName }
        return try base.prepareRouter(appName: appName, summary: summary)
    }

    public func route(_ task: String) throws -> RouteDecision {
        let result = try base.route(task)
        if log.isOn {
            let app = lock.withLock { routerApp }
            log.record(TraceRecord(.route, text: task, app: app, answer: result.route?.rawValue, p: result.p))
        }
        return result
    }

    public func verify(label: String, role: String, task: String) throws -> VerifyResult {
        let result = try base.verify(label: label, role: role, task: task)
        if log.isOn {
            log.record(TraceRecord(
                .verify, text: task, elements: [TraceElement(role: role, label: label)], p: result.pYes
            ))
        }
        return result
    }

    /// The rows are those of the prompt, in its order, and the pick is its
    /// place among them: what the model saw, not the tree it was cut from.
    private func note(
        _ kind: TraceRecord.Kind, _ elements: [ModelElement], _ task: String, _ shortlist: Int?,
        _ result: ModelDecision
    ) {
        guard log.isOn else { return }
        let shown = preparedSelection(elements, task: task, shortlist: shortlist)
        log.record(TraceRecord(
            kind, text: task,
            // The other order is of the same rows; the decide before it has them.
            elements: kind == .decide
                ? zip(shown.candidates, shown.indices).map { candidate, index in
                    TraceElement(role: candidate.role, label: candidate.label, hint: elements[index].hint)
                } : nil,
            pick: result.index.flatMap { shown.indices.firstIndex(of: $0) }, p: result.p
        ))
    }

    // MARK: Only passed on

    public func prepare(_ elements: [ModelElement]) throws -> Double { try base.prepare(elements) }
    public func prepareShuffled(_ elements: [ModelElement]) throws -> Double { try base.prepareShuffled(elements) }

    public func decideShortcuts(_ elements: [ModelElement], task: String, shortlist: Int?) throws -> ModelDecision {
        try base.decideShortcuts(elements, task: task, shortlist: shortlist)
    }

    public func ground(image: URL, target: String) throws -> GroundPoint {
        try base.ground(image: image, target: target)
    }

    public func generate(_ prompt: String, maxTokens: Int) throws -> String {
        try base.generate(prompt, maxTokens: maxTokens)
    }

    public func generate(_ prompt: String, maxTokens: Int, progress: ReplyProgress?) throws -> String {
        try base.generate(prompt, maxTokens: maxTokens, progress: progress)
    }

    public func answer(image: URL, question: String) throws -> AnswerResult {
        try base.answer(image: image, question: question)
    }

    public func answer(image: URL, question: String, progress: ReplyProgress?) throws -> AnswerResult {
        try base.answer(image: image, question: question, progress: progress)
    }

    public func judge(instructions: String, question: String, answers: [String]) throws -> [Double] {
        try base.judge(instructions: instructions, question: question, answers: answers)
    }

    public func setSpeculativeDecoding(_ on: Bool) throws { try base.setSpeculativeDecoding(on) }

    public var recordedCallCount: Int { base.recordedCallCount }
    public func resetRecordedCallCount() { base.resetRecordedCallCount() }
}
