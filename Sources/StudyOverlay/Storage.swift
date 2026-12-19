import Foundation
import Security
import Darwin

struct Preferences: Codable, Equatable {
    var model = RouterConfig.defaultModel
    var web = false
    var percent = 100
    var count = 60
    // Missing in versions through 1.2. An explicit choice of the old values
    // made after migration must survive subsequent launches.
    private var appearanceRevision: Int? = 2
    var size = 10.0
    var hex = "#c4c4c4"
    var corner = "bottomRight"
    var insetX = 0.0
    var insetY = 0.0
    var autoHide = false
    var seconds = 8
    var keys = Dictionary(uniqueKeysWithValues: HotAction.allCases.map { ($0, Shortcut.standard($0)) })

    static func load(_ defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: "settings"),
              var prefs = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        if prefs.appearanceRevision == nil {
            let fresh = Self()
            if prefs.size == 12 { prefs.size = fresh.size }
            if prefs.insetX == 12 { prefs.insetX = fresh.insetX }
            if prefs.insetY == 12 { prefs.insetY = fresh.insetY }
            prefs.appearanceRevision = fresh.appearanceRevision
            prefs.save(defaults)
        }
        prefs.percent = min(100, max(0, prefs.percent))
        prefs.count = min(1000, max(1, prefs.count))
        prefs.seconds = min(600, max(1, prefs.seconds))
        prefs.size = min(42, max(8, prefs.size))
        for key in HotAction.allCases where prefs.keys[key] == nil { prefs.keys[key] = .standard(key) }
        return prefs
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: "settings") }
    }

    func sequence(_ defaults: UserDefaults) -> QuizSequence {
        if let data = defaults.data(forKey: "sequence"),
           let value = try? JSONDecoder().decode(QuizSequence.self, from: data),
           value.count == count, value.percent == percent { return value }
        return QuizSequence(count: count, percent: percent)
    }
}

enum KeyStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.sandric.StudyOverlay.OpenRouter",
        kSecAttrAccount as String: "API key"
    ]

    static func read() throws -> String {
        var attrs = query
        attrs[kSecReturnData as String] = true
        attrs[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(attrs as CFDictionary, &item)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { throw Issue.keychain }
        return value
    }

    static func save(_ secret: String) throws {
        if secret.isEmpty {
            let code = SecItemDelete(query as CFDictionary)
            guard code == errSecSuccess || code == errSecItemNotFound else { throw Issue.keychain }
            return
        }
        let changes = [kSecValueData as String: Data(secret.utf8)]
        var status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var attrs = query
            attrs[kSecValueData as String] = Data(secret.utf8)
            status = SecItemAdd(attrs as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Issue.keychain }
    }
}

/// Whitelist the fields that can leave memory. No screenshot, header, URL or window title.
struct LogEntry: Encodable {
    let time = Date()
    let id: UUID
    let event: String
    var model: String?
    var browser: String?
    var imageBytes: Int?
    var prompt: String?
    var rawAnswer: String?
    var rows: [Answer]?
    var code: String?
    var elapsedMS: Int?
    var detail: String?
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    func redacting(_ secret: String) -> Self {
        guard !secret.isEmpty else { return self }
        func clean(_ text: String) -> String {
            text.replacingOccurrences(of: secret, with: "[redacted]")
        }
        var copy = self
        copy.rawAnswer = rawAnswer.map(clean)
        copy.model = model.map(clean)
        copy.browser = browser.map(clean)
        copy.prompt = prompt.map(clean)
        copy.rows = rows?.map {
            Answer(number: $0.number, correct: clean($0.correct), text: clean($0.text), marked: $0.marked)
        }
        return copy
    }
}

struct LogFile {
    static var folder: URL {
        URL.documentsDirectory.appendingPathComponent("StudyOverlay", isDirectory: true)
    }
    let file: URL

    init(folder: URL = Self.folder) {
        file = folder.appendingPathComponent("log.jsonl")
    }

    // One writer, append-only. Reject symlinks, pipes and files owned by other users.
    func append(_ entry: LogEntry?, redacting secret: String = "") throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let dir = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { throw failure }
        defer { close(dir) }
        let fd = openat(dir, file.lastPathComponent, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw failure }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_nlink == 1,
              (info.st_mode & S_IFMT) == S_IFREG, fchmod(fd, 0o600) == 0 else { throw failure }
        guard let entry else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var record = try encoder.encode(entry.redacting(secret))
        record.append(0x0A)
        try record.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let n = write(fd, bytes.baseAddress!.advanced(by: done), bytes.count - done)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw failure }
                done += n
            }
        }
    }

    private var failure: Issue { Issue("LOG", "Не удалось записать журнал в Документы.") }
}
