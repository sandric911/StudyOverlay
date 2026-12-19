import AppKit
import Combine
import ServiceManagement
import UniformTypeIdentifiers

enum Pane: String, CaseIterable {
    case connection = "Подключение"
    case quiz = "Квиз"
    case overlay = "Подсказка"
    case shortcuts = "Клавиши"
    case system = "Приложение"

    var icon: String {
        switch self {
        case .connection: return "bolt.horizontal.circle"
        case .quiz: return "checklist"
        case .overlay: return "textformat.size"
        case .shortcuts: return "keyboard"
        case .system: return "gearshape"
        }
    }
}

@MainActor
final class StudyModel: ObservableObject {
    @Published var pane: Pane = .connection
    @Published var prefs: Preferences {
        didSet {
            guard prefs != oldValue else { return }
            prefs.save(defaults)
            if oldValue.keys != prefs.keys && !recording { registerShortcuts() }
            if oldValue.percent != prefs.percent || oldValue.count != prefs.count { resetQuiz() }
            if oldValue.model != prefs.model || oldValue.web != prefs.web {
                testResult = nil
                hints?.clear()
            }
            if oldValue.autoHide != prefs.autoHide || oldValue.seconds != prefs.seconds {
                hints?.setDelay(prefs.autoHide ? prefs.seconds : nil)
            }
            if oldValue.size != prefs.size || oldValue.hex != prefs.hex || oldValue.corner != prefs.corner ||
                oldValue.insetX != prefs.insetX || oldValue.insetY != prefs.insetY { updateStyle() }
        }
    }
    @Published var access = false
    @Published var hasKey = false
    @Published var draft = "" { didSet { testResult = nil } }
    @Published var login = false
    @Published var loginHelp: String?
    @Published var logFailed = false
    @Published var shortcuts: [HotAction: String] = [:]
    @Published var testResult: Issue?
    @Published var testing = false
    @Published var nextIndex = 1
    @Published var isLocal = false {
        didSet {
            if isLocal != oldValue {
                hints?.clear()
                testResult = nil
            }
        }
    }
    @Published var keyIssue: String?
    @Published var mockIssue: String?
    @Published var requested: Bool
    @Published var lastError: String?
    private var key = ""
    private var logPrepared = false
    private var queued: [LogEntry] = []
    private let defaults: UserDefaults
    private let log = LogFile()
    private var hotKeys: HotKeys?
    private var overlay: Overlay?
    private var hints: Hints?
    private var recording = false
    private var testingTask: Task<Void, Never>?
    var onOpen: () -> Void = {}
    var onClose: () -> Void = {}

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.prefs = Preferences.load(defaults)
        requested = defaults.bool(forKey: "requestedScreen")
    }

    var markCount: Int { prefs.count - (prefs.count * prefs.percent + 50) / 100 }

    func start() {
        let overlay = Overlay { [weak self] in self?.dot() }
        self.overlay = overlay
        updateStyle()
        let quiz = prefs.sequence(defaults)
        commit(quiz)
        let hints = Hints(display: overlay, quiz: quiz)
        overlay.onDwellChanged = { [weak hints] active in hints?.dwellChanged(active) }
        hints.onCommit = { [weak self] in self?.commit($0) }
        hints.onLog = { [weak self] entry in self?.record(entry) }
        hints.setDelay(prefs.autoHide ? prefs.seconds : nil)
        self.hints = hints
        hotKeys = HotKeys { [weak self] action in self?.handle(action) }
        registerShortcuts()
        do {
            key = try KeyStore.read()
            hasKey = !key.isEmpty
        } catch { keyIssue = Issue.keychain.message }
        checkPermission()
        refreshLogin()
    }

    func prepareLog() {
        // Resolve Documents access at setup time, never in the middle of the first quiz.
        do {
            try log.append(nil)
            logPrepared = true
            while let first = queued.first {
                try log.append(first, redacting: key)
                queued.removeFirst()
            }
            logFailed = false
        } catch { logFailed = true }
    }

    func checkPermission() { access = CGPreflightScreenCaptureAccess() }

    func requestPermission() {
        requested = true
        defaults.set(true, forKey: "requestedScreen")
        access = CGRequestScreenCaptureAccess()
        checkPermission()
    }

    func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshLogin() {
        let status = SMAppService.mainApp.status
        login = status == .enabled || status == .requiresApproval
        loginHelp = status == .requiresApproval ? "Подтвердите автозапуск в разделе «Объекты входа»." : nil
    }

    func changeLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refreshLogin()
        } catch {
            refreshLogin()
            loginHelp = "Не удалось изменить автозапуск. Проверьте раздел «Объекты входа»."
        }
    }

    func registerShortcuts() { shortcuts = hotKeys?.apply(prefs.keys) ?? [:] }

    func recordingChanged(_ enabled: Bool) {
        recording = enabled
        if enabled { hotKeys?.apply([:]) }
        else { registerShortcuts() }
    }

    func resetQuiz() {
        hints?.reset(QuizSequence(count: prefs.count, percent: prefs.percent))
    }

    private func commit(_ quiz: QuizSequence) {
        nextIndex = quiz.next
        if let data = try? JSONEncoder().encode(quiz) { defaults.set(data, forKey: "sequence") }
    }

    private func updateStyle() {
        overlay?.configure(size: prefs.size, hex: prefs.hex, corner: prefs.corner,
                           insetX: prefs.insetX, insetY: prefs.insetY)
    }

    func preview() { hints?.preview() }

    private func handle(_ action: HotAction) {
        switch action {
        case .request: request()
        case .toggle: hints?.toggle()
        case .settings: onOpen()
        }
    }

    private func dot() {
        hints?.handleHover(preferences: prefs, key: key, local: isLocal)
    }

    private func request() {
        hints?.start(preferences: prefs, key: key, local: isLocal)
    }

    func setModel(_ value: String) {
        guard !RouterConfig.resemblesKey(value), key.isEmpty || !value.contains(key) else {
            keyIssue = "Вставьте ключ в поле «API-ключ»."
            return
        }
        keyIssue = nil
        prefs.model = value
    }

    func saveKey(remove: Bool = false) -> Bool {
        guard remove || !draft.isEmpty else { return true }
        let secret = remove ? "" : draft.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if !remove {
                guard secret.utf8.count >= 12 else { throw Issue("KEY", "Похоже, API-ключ введён не полностью.") }
                _ = try RouterConfig(model: RouterConfig.defaultModel, web: false, apiKey: secret)
            }
            try KeyStore.save(secret)
            hints?.clear()
            key = secret
            draft = ""
            hasKey = !secret.isEmpty
            keyIssue = nil
            return true
        } catch {
            keyIssue = (error as? Issue ?? .keychain).message
            pane = .connection
            return false
        }
    }

    func chooseTestImage() {
        guard !testing, !isLocal, saveKey() else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.png, .jpeg]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.message = "Выбранный снимок будет отправлен в OpenRouter. Счётчик квиза не изменится."
        picker.prompt = "Отправить снимок"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        test(file: url)
    }

    func test(file: URL? = nil) {
        guard !testing, !isLocal, saveKey() else { return }
        prepareLog()
        testing = true
        testResult = nil
        let config = prefs
        let secret = key
        testingTask = Task { [weak self] in
            guard let self else { return }
            defer { testing = false; mockIssue = nil }
            let id = UUID()
            let start = Date()
            do {
                let router = try RouterConfig(model: config.model, web: config.web, apiKey: secret)
                let picture: Data
                if let file { picture = try await Sample.selectedImage(file) }
                else { picture = try Sample.picture() }
                try Task.checkCancellation()
                let source = file == nil ? "fixture" : "file"
                record(LogEntry(id: id, event: "test-request", model: router.model,
                                imageBytes: picture.count, prompt: OpenRouter.prompt, detail: source))
                let mime = file == nil ? "image/png" : "image/jpeg"
                let reply = try await OpenRouter().solve(config: router, image: picture, mimeType: mime)
                guard !Task.isCancelled else { return }
                if file != nil {
                    let page = await QuizPage.analyze(picture)
                    guard !Task.isCancelled else { return }
                    let rows = reply.testRows(on: page, quiz: prefs.sequence(defaults))
                    record(LogEntry(id: id, event: "test-answer", model: router.model, rawAnswer: reply.raw,
                                    rows: rows, elapsedMS: Int(Date().timeIntervalSince(start) * 1000), detail: source))
                    let summary = rows.map { $0.line.0 }.joined(separator: " · ")
                    testResult = Issue("OK", summary)
                    return
                }
                record(LogEntry(id: id, event: "test-answer", model: router.model, rawAnswer: reply.raw,
                                elapsedMS: Int(Date().timeIntervalSince(start) * 1000), detail: source))
                let result = reply.lines.joined(separator: " · ")
                testResult = result.lowercased() == "tengo"
                    ? Issue("OK", "Ответ получен — tengo")
                    : Issue("CHECK", "Ожидалось tengo. Получено «\(result.prefix(60))».")
            } catch {
                guard !Task.isCancelled else { return }
                let problem = error as? Issue ?? .network
                record(LogEntry(id: id, event: "test-error", code: problem.code,
                                elapsedMS: Int(Date().timeIntervalSince(start) * 1000)))
                testResult = problem
            }
        }
    }

    func record(_ entry: LogEntry) {
        if logPrepared {
            do { try log.append(entry, redacting: key); logFailed = false }
            catch { logFailed = true }
        } else {
            // Access to Documents may require consent. Never prompt from a hotkey.
            if queued.count < 200 { queued.append(entry.redacting(key)) }
        }
        if entry.event == "error" {
            let code = entry.code ?? "?"
            let help = CaptureFailure(rawValue: code)?.message ??
                [Issue.oversized, .incomplete].first(where: { $0.code == code })?.message
            lastError = help.map { "\(code) · \($0)" } ?? code
        } else if entry.event == "answer" { lastError = nil }
    }

    func openLog() {
        prepareLog()
        if !logFailed { NSWorkspace.shared.activateFileViewerSelecting([log.file]) }
    }

    func openSample() {
        guard !testing else { mockIssue = "Дождитесь окончания проверки запроса."; return }
        guard saveKey() else { return }
        guard let url = Sample.page, NSWorkspace.shared.open(url) else {
            mockIssue = "Не удалось открыть mock.html в браузере."
            return
        }
        mockIssue = nil
        isLocal = true
        onClose()
    }

    func finish() {
        hints?.hide(immediate: true)
        testingTask?.cancel()
        hotKeys?.apply([:])
    }
}
