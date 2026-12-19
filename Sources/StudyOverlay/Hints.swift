import Foundation

@MainActor
protocol HintDisplay: AnyObject {
    func show(_ rows: [(String, Bool)])
    func hide(immediate: Bool)
    func target(windowFrame: CGRect)
    func advancePage() -> Bool
}

extension Overlay: HintDisplay {}

/// The engine never talks to NSApplication or opens an interactive permission dialog.
@MainActor
final class Hints {
    typealias Rows = [(String, Bool)]
    private let display: HintDisplay
    typealias Capture = @MainActor () async throws -> BrowserShot
    private let prepare: @MainActor () -> Capture
    private let isCurrent: @MainActor (BrowserShot) -> Bool
    private let analyze: (Data) async -> QuizPage
    private let router: OpenRouter
    private var activeID: UUID?
    private var request: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var last: Rows = []
    private(set) var visible = false
    private(set) var quiz: QuizSequence
    private var demoQuiz: QuizSequence
    private var seconds: Int?
    private var dwellActive = false
    private var dwellCapture: Capture?
    private var lifetimeOverride: Int?
    var onCommit: (QuizSequence) -> Void = { _ in }
    var onLog: (LogEntry) -> Void = { _ in }

    init(display: HintDisplay, quiz: QuizSequence, router: OpenRouter = .init(),
         prepare: @escaping @MainActor () -> Capture = { BrowserCapture.prepare() },
         isCurrent: @escaping @MainActor (BrowserShot) -> Bool = { BrowserCapture.isFrontmost($0) },
         analyze: @escaping (Data) async -> QuizPage = { await QuizPage.analyze($0) }) {
        self.display = display
        self.quiz = quiz
        self.demoQuiz = quiz
        self.prepare = prepare
        self.isCurrent = isCurrent
        self.analyze = analyze
        self.router = router
    }

    func reset(_ newQuiz: QuizSequence) {
        hide(immediate: true)
        last = []
        quiz = newQuiz
        demoQuiz = newQuiz
        onCommit(quiz)
    }

    func clear() {
        hide(immediate: true)
        last = []
    }

    func setDelay(_ seconds: Int?) {
        self.seconds = seconds
        if visible && activeID == nil { armTimer() }
    }

    func dwellChanged(_ active: Bool) {
        guard active != dwellActive else { return }
        dwellActive = active
        // Freeze the window identity at entry. No pixels are captured until
        // the full dwell completes, and capture() rechecks the same window.
        dwellCapture = active && !visible ? prepare() : nil
        if active {
            timeout?.cancel()
        } else if visible && activeID == nil {
            armTimer()
        }
    }

    func toggle() {
        if visible {
            hide(immediate: false)
        } else if !last.isEmpty {
            present(last)
        }
    }

    /// The gesture's intent cannot change from reading to sending mid-dwell.
    func handleHover(preferences prefs: Preferences, key: String, local: Bool) {
        guard dwellActive else { return }
        if let shot = dwellCapture {
            dwellCapture = nil
            guard !visible else { return }
            begin(preferences: prefs, key: key, local: local, capture: shot)
        } else if visible {
            if activeID == nil, display.advancePage() { return }
            hide(immediate: true)
        }
    }

    func hide(immediate: Bool) {
        visible = false
        lifetimeOverride = nil
        display.hide(immediate: immediate)
        timeout?.cancel()
        cancelPending()
    }

    func preview() {
        cancelPending()
        present([("1 → tengo", false), ("2 → estás", true)], lifetime: 4)
    }

    private func cancelPending() {
        if let id = activeID { onLog(LogEntry(id: id, event: "cancelled")) }
        request?.cancel()
        request = nil
        activeID = nil
    }

    private func present(_ rows: Rows, lifetime: Int? = nil) {
        lifetimeOverride = lifetime
        display.show(rows)
        visible = true
        armTimer()
    }

    private func armTimer() {
        timeout?.cancel()
        guard !dwellActive, let delay = lifetimeOverride ?? seconds else { return }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled, self?.dwellActive == false else { return }
            self?.hide(immediate: false)
        }
    }

    func start(preferences prefs: Preferences, key: String, local: Bool) {
        begin(preferences: prefs, key: key, local: local, capture: prepare())
    }

    private func begin(preferences prefs: Preferences, key: String, local: Bool, capture takeShot: @escaping Capture) {
        cancelPending()
        timeout?.cancel()
        let id = UUID()
        activeID = id
        visible = true
        display.show([("…", false)])
        request = Task { [weak self] in
            guard let self, self.activeID == id else { return }
            await self.load(id: id, prefs: prefs, key: key, local: local, capture: takeShot)
        }
    }

    private func load(id: UUID, prefs: Preferences, key: String, local: Bool, capture: Capture) async {
        let start = Date()
        var model: String?
        var phase = "prepare"
        do {
            let config = try local ? nil : RouterConfig(model: prefs.model, web: prefs.web, apiKey: key)
            model = config?.model ?? "local/mock"
            phase = "capture"
            let shot = try await capture()
            try Task.checkCancellation()
            guard id == activeID else { return }
            phase = "beforeSend"
            display.target(windowFrame: shot.frame)
            guard isCurrent(shot) else { throw Issue.changed }
            onLog(LogEntry(id: id, event: "request", model: model, browser: shot.bundleID,
                           imageBytes: shot.data.count, prompt: local ? nil : OpenRouter.prompt))
            try Task.checkCancellation()
            guard id == activeID, isCurrent(shot) else { throw Issue.changed }
            phase = local ? "local" : "router"
            async let analysis = analyze(shot.data)
            let reply: Reply
            if let config {
                reply = try await router.solve(config: config, image: shot.data, mimeType: shot.mimeType)
            } else {
                let info = await analysis
                guard info.isSample, let number = info.number(for: 60), let answer = Sample.key(number) else {
                    throw Issue("MOCK", "Откройте mock.html или завершите локальный тест.")
                }
                reply = Reply(raw: answer, lines: [answer])
            }
            phase = "beforeDisplay"
            let page = await analysis
            try Task.checkCancellation()
            guard id == activeID else { return }
            guard isCurrent(shot) else { throw Issue.changed }
            let answers: [Answer]
            if local {
                answers = demoQuiz.answers(for: page, lines: reply.fields(on: page))
            } else {
                answers = quiz.answers(for: page, lines: reply.fields(on: page))
                onCommit(quiz)
            }
            onLog(LogEntry(id: id, event: "answer", model: model, rawAnswer: reply.raw,
                           rows: answers, elapsedMS: Int(Date().timeIntervalSince(start) * 1000)))
            activeID = nil
            request = nil
            last = answers.map(\.line)
            present(last)
        } catch {
            guard id == activeID, !Task.isCancelled else { return }
            let issue: Issue
            if let captureError = error as? CaptureFailure {
                issue = Issue(captureError.code, captureError.message)
            } else {
                issue = error as? Issue ?? .network
            }
            onLog(LogEntry(id: id, event: "error", model: model, code: issue.code,
                           elapsedMS: Int(Date().timeIntervalSince(start) * 1000),
                           detail: (error as? CaptureFailure)?.detail ?? phase))
            activeID = nil
            request = nil
            if issue == .changed || (error as? CaptureFailure) == .changed {
                hide(immediate: true)
            } else {
                present([(issue.code, false)])
            }
        }
    }
}
