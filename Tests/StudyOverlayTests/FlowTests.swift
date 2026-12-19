import XCTest
@testable import StudyOverlay

/// Only installed on the fixture's ephemeral session. No request can leave the process.
private final class FlowProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var total = 0
    static var requests: Int { lock.withLock { total } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lock.withLock { Self.total += 1 }
        let status = request.value(forHTTPHeaderField: "Authorization") == "Bearer limited" ? 429 : 200
        let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                       httpVersion: nil, headerFields: nil)!
        let body: String
        if request.value(forHTTPHeaderField: "Authorization") == "Bearer long-response-fixture" {
            let long = String(repeating: "ñ", count: 23_995) + "FINAL"
            body = #"{"choices":[{"message":{"content":"\#(long)"}}]}"#
        } else {
            body = #"{"choices":[{"message":{"content":"1. tengo\n2. estás"}}]}"#
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
private final class FlowProbe: HintDisplay {
    let shot = BrowserShot(data: Data([1, 2, 3]), mimeType: "image/jpeg",
                           frame: CGRect(x: 35, y: 20, width: 900, height: 600), bundleID: "com.apple.Safari")
    private let baseline = FlowProtocol.requests
    var requests: Int { FlowProtocol.requests - baseline }
    var page = QuizPage(number: 1, fingerprint: "one")
    var failure: CaptureFailure?
    var captures = 0
    var prepared = 0
    var changeDuringLog = false
    var current = true
    var pauseAnalysis = false
    var pending: CheckedContinuation<QuizPage, Never>?
    var frames: [CGRect] = []
    var shows: [Hints.Rows] = []
    var text: [String] { shows.last?.map(\.0) ?? [] }
    var hides: [Bool] = []
    var log: [LogEntry] = []
    var commits: [QuizSequence] = []
    var remainingPages = 0

    func advancePage() -> Bool {
        guard remainingPages > 0 else { return false }
        remainingPages -= 1
        return true
    }

    func target(windowFrame: CGRect) { frames.append(windowFrame) }
    func show(_ rows: Hints.Rows) { shows.append(rows) }
    func hide(immediate: Bool) { hides.append(immediate) }

    private func capture() throws -> BrowserShot {
        captures += 1
        if let failure { throw failure }
        return shot
    }

    private func analyze(_ data: Data) async -> QuizPage {
        XCTAssertEqual(data, shot.data)
        if pauseAnalysis {
            pauseAnalysis = false
            return await withCheckedContinuation { pending = $0 }
        }
        return page
    }

    func make(quiz: QuizSequence = .init(count: 60, percent: 100)) -> Hints {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FlowProtocol.self]
        let router = OpenRouter(session: URLSession(configuration: config))
        let hints = Hints(display: self, quiz: quiz, router: router,
                          prepare: {
                              self.prepared += 1
                              return { try self.capture() }
                          },
                          isCurrent: { _ in self.current },
                          analyze: { await self.analyze($0) })
        hints.onCommit = { self.commits.append($0) }
        hints.onLog = {
            self.log.append($0)
            if self.changeDuringLog { self.current = false }
        }
        return hints
    }
}

@MainActor
final class FlowTests: XCTestCase {
    private func eventually(file: StaticString = #filePath, line: UInt = #line,
                            _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !ready() {
            if ContinuousClock.now >= deadline {
                XCTFail("Timed out waiting for hint state", file: file, line: line)
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testMultiFieldRetryKeepsNumbersAndMarksAndToggleUsesCache() async throws {
        let probe = FlowProbe()
        probe.page = QuizPage(number: nil, fingerprint: "two fields")
        let plan = QuizSequence(count: 2, percent: 50)
        let hints = probe.make(quiz: plan)
        for attempt in 1...2 {
            hints.start(preferences: Preferences(), key: "fake", local: false)
            XCTAssertEqual(probe.text, ["…"])
            try await eventually { probe.commits.count == attempt }
            let rows = try XCTUnwrap(probe.log.last?.rows)
            XCTAssertEqual(rows.map(\.number), [1, 2])
            XCTAssertEqual(rows.map(\.correct), ["tengo", "estás"])
            XCTAssertEqual(rows.map(\.marked), [plan.marked.contains(1), plan.marked.contains(2)])
            XCTAssertEqual(probe.shows.last?.map(\.1), rows.map(\.marked))
            XCTAssertEqual(probe.text, [plan.marked.contains(1) ? "1 → tienes" : "1 → tengo",
                                        plan.marked.contains(2) ? "2 → está" : "2 → estás"])
            XCTAssertEqual(probe.commits.last?.next, 3)
            XCTAssertEqual(probe.frames.last, probe.shot.frame)
        }
        XCTAssertEqual(probe.log.map(\.event), ["request", "answer", "request", "answer"])
        XCTAssertEqual(probe.log.first?.id, probe.log.dropFirst().first?.id)
        XCTAssertNotEqual(probe.log.first?.id, probe.log.last?.id)
        XCTAssertEqual(probe.log.dropFirst().first?.rows, probe.log.last?.rows)
        let last = probe.text
        hints.toggle() // F6
        XCTAssertFalse(hints.visible)
        XCTAssertEqual(probe.hides, [false])
        hints.toggle()
        XCTAssertTrue(hints.visible)
        XCTAssertEqual(probe.text, last)
        XCTAssertEqual(probe.captures, 2)
        XCTAssertEqual(probe.requests, 2)
        hints.clear()
        hints.toggle()
        XCTAssertFalse(hints.visible)
    }

    func testSocrativeCommaSeparatedAnswerUsesOneSlot() async throws {
        let probe = FlowProbe()
        probe.page = QuizPage(number: 7, fingerprint: "single field", commaSeparated: true)
        let hints = probe.make()
        hints.start(preferences: Preferences(), key: "fake", local: false)
        try await eventually { probe.log.last?.event == "answer" }
        XCTAssertEqual(probe.text, ["7 → tengo, estás"])
        XCTAssertEqual(probe.commits.last?.next, 8)
        XCTAssertEqual(probe.log.last?.rows?.count, 1)
        XCTAssertEqual(probe.requests, 1)
    }

    func testFullLengthReplyAndPageTurnsDoNotRepeatCaptureOrRequest() async throws {
        let probe = FlowProbe()
        let hints = probe.make()
        hints.dwellChanged(true)
        XCTAssertEqual(probe.prepared, 1)
        XCTAssertEqual(probe.captures, 0)
        hints.handleHover(preferences: Preferences(), key: "long-response-fixture", local: false)
        hints.dwellChanged(false)
        try await eventually { probe.log.last?.event == "answer" }
        let content = try XCTUnwrap(probe.log.last?.rows?.first?.text)
        XCTAssertEqual(content.count, OpenRouter.maxCharacters)
        XCTAssertTrue(content.hasSuffix("FINAL"))
        XCTAssertEqual(probe.text, ["1 → " + content])
        probe.remainingPages = 3
        for _ in 1...3 {
            completeDwell(on: hints)
            XCTAssertTrue(hints.visible)
        }
        completeDwell(on: hints)
        XCTAssertFalse(hints.visible)
        XCTAssertEqual(probe.hides, [true])
        hints.toggle()
        XCTAssertEqual(probe.text, ["1 → " + content])
        XCTAssertEqual(probe.captures, 1)
        XCTAssertEqual(probe.requests, 1)
        XCTAssertEqual(probe.commits.count, 1)
        XCTAssertEqual(hints.quiz.next, 2)
    }

    func testPageTurnRestartsAutoHide() async throws {
        let probe = FlowProbe()
        let hints = probe.make()
        hints.setDelay(1)
        hints.start(preferences: Preferences(), key: "fake", local: false)
        try await eventually { probe.log.last?.event == "answer" }
        probe.remainingPages = 1
        try await Task.sleep(for: .milliseconds(200))
        hints.dwellChanged(true)
        try await Task.sleep(for: .milliseconds(1010))
        XCTAssertTrue(hints.visible)
        hints.handleHover(preferences: Preferences(), key: "fake", local: false)
        hints.dwellChanged(false)
        XCTAssertEqual(probe.remainingPages, 0)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(hints.visible)
        try await eventually { !hints.visible }
        XCTAssertEqual(probe.hides, [false])
        XCTAssertEqual(probe.requests, 1)
        XCTAssertEqual(probe.captures, 1)
    }

    func testHoverWhileLoadingCancelsOnce() async throws {
        let probe = FlowProbe()
        let hints = probe.make()
        hints.start(preferences: Preferences(), key: "fake", local: false)
        completeDwell(on: hints)
        hints.handleHover(preferences: Preferences(), key: "fake", local: false)
        await Task { @MainActor in }.value
        XCTAssertEqual(probe.log.map(\.event), ["cancelled"])
        XCTAssertEqual(probe.hides, [true])
        XCTAssertEqual(probe.captures, 0)
    }

    private func completeDwell(on hints: Hints) {
        hints.dwellChanged(true)
        hints.handleHover(preferences: Preferences(), key: "fake", local: false)
        hints.dwellChanged(false)
    }

    func testDwellCancelledOrHiddenWithF6CannotStartRequest() async throws {
        let probe = FlowProbe()
        let hints = probe.make()
        hints.dwellChanged(true)
        hints.dwellChanged(false)
        hints.handleHover(preferences: Preferences(), key: "fake", local: false)
        XCTAssertEqual(probe.captures, 0)
        XCTAssertTrue(probe.log.isEmpty)
        completeDwell(on: hints)
        try await eventually { probe.log.last?.event == "answer" }
        hints.dwellChanged(true)
        hints.toggle()
        hints.handleHover(preferences: Preferences(), key: "fake", local: false)
        hints.dwellChanged(false)
        await Task { @MainActor in }.value
        XCTAssertFalse(hints.visible)
        XCTAssertEqual(probe.prepared, 2)
        XCTAssertEqual(probe.captures, 1)
        XCTAssertEqual(probe.requests, 1)
    }

    func testLocalAutoHideAndToggleNeverTouchRealQuizOrNetwork() async throws {
        let probe = FlowProbe()
        probe.page = QuizPage(number: 8, fingerprint: "demo", isSample: true)
        let hints = probe.make()
        hints.setDelay(1)
        hints.start(preferences: Preferences(), key: "", local: true)
        try await eventually { probe.log.last?.event == "answer" }
        XCTAssertTrue(hints.visible)
        XCTAssertEqual(probe.text, ["8 → eres"])
        XCTAssertNil(probe.log.first?.prompt)
        try await eventually { !hints.visible }
        XCTAssertEqual(probe.hides, [false])
        hints.setDelay(nil)
        hints.toggle()
        XCTAssertTrue(hints.visible)
        XCTAssertEqual(probe.text, ["8 → eres"])
        XCTAssertEqual(probe.captures, 1)
        XCTAssertEqual(hints.quiz.next, 1)
        XCTAssertTrue(probe.commits.isEmpty)
        XCTAssertEqual(probe.requests, 0)
    }

    func testLocalModeRejectsRegularPageWithoutSendingIt() async throws {
        let probe = FlowProbe()
        let hints = probe.make()
        hints.start(preferences: Preferences(), key: "fake", local: true)
        try await eventually { probe.text == ["MOCK"] }
        XCTAssertEqual(probe.requests, 0)
        XCTAssertTrue(probe.commits.isEmpty)
    }

    func testMissingKeyAndCaptureFailureDoNotSend() async throws {
        let probe = FlowProbe()
        let hints = probe.make()
        hints.start(preferences: Preferences(), key: " ", local: false)
        try await eventually { probe.text == ["KEY"] }
        XCTAssertEqual(probe.captures, 0)
        probe.failure = .permission
        hints.start(preferences: Preferences(), key: "fake", local: false)
        try await eventually { probe.text == ["SCR"] }
        XCTAssertEqual(probe.captures, 1)
        XCTAssertEqual(probe.log.compactMap(\.code), ["KEY", "SCR"])
        XCTAssertEqual(probe.requests, 0)
        XCTAssertTrue(probe.commits.isEmpty)
        hints.toggle()
        hints.toggle()
        XCTAssertFalse(hints.visible)
    }

    func testRouterErrorDoesNotReplaceLastAnswer() async throws {
        let probe = FlowProbe()
        let hints = probe.make()
        hints.start(preferences: Preferences(), key: "fake", local: false)
        try await eventually { probe.log.last?.event == "answer" }
        let last = probe.text
        hints.start(preferences: Preferences(), key: "limited", local: false)
        try await eventually { probe.text == ["E429"] }
        XCTAssertEqual(probe.log.last?.code, "E429")
        hints.toggle()
        hints.toggle()
        XCTAssertEqual(probe.text, last)
        XCTAssertEqual(probe.commits.count, 1)
        XCTAssertEqual(probe.requests, 2)
    }

    func testImmediateHideBeforeCaptureCancelsRequest() async throws {
        let probe = FlowProbe()
        let hints = probe.make()
        hints.start(preferences: Preferences(), key: "fake", local: false)
        hints.hide(immediate: true)
        await Task { @MainActor in }.value
        XCTAssertFalse(hints.visible)
        XCTAssertEqual(probe.hides, [true])
        XCTAssertEqual(probe.log.map(\.event), ["cancelled"])
        XCTAssertEqual(probe.captures, 0)
        XCTAssertEqual(probe.requests, 0)
    }

    func testTargetFrozenSynchronouslyAndRecheckedAfterLog() async throws {
        let probe = FlowProbe()
        probe.changeDuringLog = true
        let hints = probe.make()
        hints.start(preferences: Preferences(), key: "fake", local: false)
        XCTAssertEqual(probe.prepared, 1)
        XCTAssertEqual(probe.captures, 0)
        try await eventually { !hints.visible }
        XCTAssertEqual(probe.log.compactMap(\.code), ["CHG"])
        XCTAssertEqual(probe.log.compactMap(\.detail), ["beforeSend"])
        XCTAssertEqual(probe.requests, 0)
    }

    func testWindowChangeBeforeSendingOrWhileWaitingDiscardsResult() async throws {
        let probe = FlowProbe()
        let hints = probe.make()
        probe.current = false
        hints.start(preferences: Preferences(), key: "fake", local: false)
        try await eventually { !hints.visible }
        XCTAssertEqual(probe.requests, 0)
        probe.current = true
        probe.pauseAnalysis = true
        hints.start(preferences: Preferences(), key: "fake", local: false)
        try await eventually { probe.pending != nil && probe.requests == 1 }
        probe.current = false
        probe.pending?.resume(returning: probe.page)
        try await eventually { !hints.visible }
        XCTAssertEqual(probe.hides, [true, true])
        XCTAssertEqual(probe.log.compactMap(\.code), [Issue.changed.code, Issue.changed.code])
        XCTAssertEqual(probe.log.compactMap(\.detail), ["beforeSend", "beforeDisplay"])
        XCTAssertTrue(probe.commits.isEmpty)
        XCTAssertEqual(hints.quiz.next, 1)
        hints.toggle()
        XCTAssertFalse(hints.visible)
    }

    func testLateAnalysisAfterF6CannotOverwriteNewAnswer() async throws {
        try await checkSupersededRequest(toggleFirst: true)
    }

    func testRepeatedRequestSupersedesPendingAnalysis() async throws {
        try await checkSupersededRequest(toggleFirst: false)
    }

    private func checkSupersededRequest(toggleFirst: Bool) async throws {
        let probe = FlowProbe()
        probe.pauseAnalysis = true
        var hints: Hints? = probe.make()
        let released = { [weak hints] in hints == nil }
        hints?.start(preferences: Preferences(), key: "fake", local: false)
        try await eventually { probe.pending != nil && probe.requests == 1 }
        if toggleFirst {
            hints?.toggle()
            XCTAssertEqual(hints?.visible, false)
        }
        probe.page = QuizPage(number: 1, fingerprint: "demo", isSample: true)
        hints?.start(preferences: Preferences(), key: "", local: true)
        try await eventually { probe.log.last?.event == "answer" }
        probe.pending?.resume(returning: QuizPage(number: 7, fingerprint: "old"))
        // The outstanding load retains Hints until its last callback has run.
        hints = nil
        try await eventually(released)
        XCTAssertEqual(probe.log.map(\.event), ["request", "cancelled", "request", "answer"])
        XCTAssertEqual(probe.log.first?.id, probe.log.dropFirst().first?.id)
        XCTAssertNotEqual(probe.log.first?.id, probe.log.last?.id)
        XCTAssertEqual(probe.text, ["1 → tengo"])
        XCTAssertEqual(probe.shows.count, 3)
        XCTAssertTrue(probe.commits.isEmpty)
        XCTAssertEqual(probe.requests, 1)
    }
}
