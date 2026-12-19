import Foundation
import XCTest
@testable import StudyOverlay

final class IntegrationTests: XCTestCase {
    func testDefaultsAndAssignments() {
        let p = Preferences()
        XCTAssertEqual(p.count, 60)
        XCTAssertEqual(p.percent, 100)
        XCTAssertEqual(p.hex, "#c4c4c4")
        XCTAssertEqual(p.size, 10)
        XCTAssertEqual(p.insetX, 0)
        XCTAssertEqual(p.insetY, 0)
        XCTAssertEqual(p.corner, "bottomRight")
        XCTAssertFalse(p.web)
        XCTAssertFalse(p.autoHide)
        XCTAssertEqual(p.keys[.request]?.label, "⌃⌥Space")
        XCTAssertEqual(p.keys[.settings]?.label, "⌃⌥,")
        XCTAssertEqual(p.keys[.toggle]?.label, "F6")
        XCTAssertEqual(p.model, "google/gemini-3.1-flash-lite")
    }

    func testLegacyAppearanceMigratesOnceAndHonorsCustomChoices() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func legacy(_ size: Double, _ x: Double, _ y: Double) throws {
            var old = Preferences()
            old.size = size
            old.insetX = x
            old.insetY = y
            old.model = "owner/vision"
            old.percent = 75
            old.hex = "#aaddef"
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String:Any])
            json.removeValue(forKey: "appearanceRevision")
            defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: "settings")
        }
        try legacy(12, 12, 12)
        var current = Preferences.load(defaults)
        XCTAssertEqual([current.size,current.insetX,current.insetY], [10,0,0])
        XCTAssertEqual(current.model, "owner/vision")
        XCTAssertEqual(current.percent, 75)
        XCTAssertEqual(current.hex, "#aaddef")
        current.size = 12
        current.insetX = 12
        current.save(defaults)
        XCTAssertEqual(Preferences.load(defaults), current)
        try legacy(17, 100, 8)
        let manual = Preferences.load(defaults)
        XCTAssertEqual([manual.size,manual.insetX,manual.insetY], [17,100,8])
    }

    func testLongResponsesAreCompleteOrGiveExplicitSizeErrors() throws {
        func parse(_ text: String, reason: String = "stop") throws -> Reply {
            let choice: [String: Any] = ["finish_reason": reason, "message": ["content": text]]
            let data = try JSONSerialization.data(withJSONObject: ["choices": [choice]])
            return try OpenRouter.parse(data, status: 200)
        }
        for n in [300, 301, 6_000, 24_000] {
            let answer = String(repeating: "ñ", count: n)
            XCTAssertEqual(try parse(answer).lines, [answer])
        }
        let rows = (1...1_000).map { "Pregunta \($0)" }
        XCTAssertEqual(try parse(rows.joined(separator: "\n")).lines, rows)
        for overflow in [String(repeating: "a", count: 24_001), String(repeating: "ñ\n", count: 1_001)] {
            XCTAssertThrowsError(try parse(overflow)) { XCTAssertEqual($0 as? Issue, Issue.oversized) }
        }
        XCTAssertThrowsError(try parse("incompleto", reason: "length")) {
            XCTAssertEqual($0 as? Issue, Issue.incomplete)
        }
    }

    func testWireRequestIsVisionWithOneInlineImageAndExactPrompt() throws {
        let cfg = try RouterConfig(model: " google/gemini-3.1-flash-lite:online:online ", web: true, apiKey: "test-key-not-sent")
        let bytes = Data([255, 216, 1, 2, 22, 99])
        let request = try OpenRouter.request(config: cfg, image: bytes, mimeType: "image/jpeg")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key-not-sent")
        let body = try XCTUnwrap(request.httpBody)
        XCTAssertFalse(String(decoding: body, as: UTF8.self).contains(cfg.key))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "google/gemini-3.1-flash-lite:online")
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0]["role"] as? String, "system")
        XCTAssertEqual(messages[0]["content"] as? String, "Ты преподаватель испанского. На скриншоте упражнения из квиза. Реши их и верни только краткие ответы, каждый с новой строкой, в порядке полей ввода, в том виде, в котором их нужно вписать. Без объяснений")
        let parts = try XCTUnwrap(messages[1]["content"] as? [[String: Any]])
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[1]["type"] as? String, "image_url")
        XCTAssertEqual((parts[1]["image_url"] as? [String:String])?["url"], "data:image/jpeg;base64," + bytes.base64EncodedString())
        XCTAssertEqual(try RouterConfig(model:"abc/de:online", web:false, apiKey:"x").model, "abc/de")
    }

    func testRejectsBrokenConfigAndResponses() throws {
        for slug in ["bad model", "", "abc/sk-or-fake", "sk-fake", "abc/sk-OR-fake"] {
            XCTAssertThrowsError(try RouterConfig(model:slug,web:false,apiKey:"abc"))
        }
        XCTAssertThrowsError(try RouterConfig(model:"a/b",web:false,apiKey:"k\r\ninjection"))
        for fixture in ["", "{}", "[]", #"{"choices":[]}"#, #"{"choices":[{"finish_reason":"length","message":{"content":"half"}}]}"#] {
            XCTAssertThrowsError(try OpenRouter.parse(Data(fixture.utf8), status:200))
        }
        XCTAssertThrowsError(try OpenRouter.parse(Data(#"{"error":{"code":404}}"#.utf8), status:200)) {
            XCTAssertEqual(($0 as? Issue)?.code, "E404")
        }
        XCTAssertThrowsError(try OpenRouter.parse(Data(), status:401)) {
            XCTAssertEqual(($0 as? Issue)?.code, "E401")
        }
    }

    func testAnswerFormattingAndVariants() throws {
        let json = #"{"choices":[{"message":{"content":"1. **hablo**\n\n  2) estás\r\n3 → niños\n4. 3.14"}}]}"#
        let lines = try OpenRouter.parse(Data(json.utf8), status:200).lines
        XCTAssertEqual(lines, ["hablo","estás","niños","3.14"])
        let page = QuizPage(number:1,fingerprint:"example")
        var quiz = QuizSequence(count:4,percent:0)
        let values = quiz.answers(for:page,lines:lines)
        XCTAssertTrue(values.allSatisfy { $0.marked && $0.correct != $0.text })
        XCTAssertEqual(SpanishVariants.change("Yo tengo dos hermanos."), "Yo tienes dos hermanos.")
        XCTAssertEqual(SpanishVariants.change("Soy"), "Eres")
        XCTAssertEqual(Sample.keys.count, 60)
        for word in Sample.keys { XCTAssertNotEqual(word, SpanishVariants.change(word)) }
    }

    func testImageCheckDoesNotModifyAnswerOrQuizEvenWhenEverySlotMarked() {
        let single = QuizPage(number: 7, fingerprint: "one", commaSeparated: true)
        let plan = QuizSequence(count: 15, percent: 0)
        let reply = Reply(raw: "de\nen\na", lines: ["de","en","a"])
        let rows = reply.testRows(on: single, quiz: plan)
        XCTAssertEqual(rows, [Answer(number: 7, correct: "de, en, a", text: "de, en, a", marked: false)])
        XCTAssertEqual(plan.next, 1)
    }

    func testCommaSeparatedInputPreservesSingleAndMultipleFieldFormats() {
        let single = QuizPage(number: 1, fingerprint: "one", commaSeparated: true)
        let many = QuizPage(number: 1, fingerprint: "many")
        for parts in [["de", "en", "a"], ["de, en, a"], ["de,en,a"], ["de,", "en,", "a"]] {
            let reply = Reply(raw: parts.joined(separator:"\n"), lines:parts)
            XCTAssertEqual(reply.fields(on: single), ["de, en, a"])
            XCTAssertEqual(reply.fields(on: many), parts)
        }
    }

    @MainActor
    func testOptionalImagePrepDoesNotUploadOrWriteFilenameInOutput() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try Sample.picture().write(to: url)
        let prepared = try await Sample.selectedImage(url)
        XCTAssertEqual(prepared.prefix(2), Data([255, 216]))
        XCTAssertFalse(prepared.contains(Data(url.lastPathComponent.utf8)))
    }

    func testLogIsAppendOnlyJSONLAndNoSecrets() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = LogFile(folder:folder)
        let secret = "sk-or-offline_fixture"
        try log.append(LogEntry(id:UUID(),event:"request",model:"model",imageBytes:1234),redacting:"1")
        try log.append(LogEntry(id:UUID(),event:"answer",rawAnswer:"estoy\n"+secret,
                                 rows:[Answer(number:2, correct:secret, text:"estás", marked:true)]),redacting:secret)
        let contents = try String(contentsOf:log.file,encoding:.utf8)
        XCTAssertFalse(contents.contains(secret))
        XCTAssertTrue(contents.contains("[redacted]"))
        let entries = try contents.split(separator:"\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String:Any])
        }
        XCTAssertEqual(entries.count,2)
        XCTAssertEqual(entries.first?["imageBytes"] as? Int,1234)
        XCTAssertEqual((entries.last?["rows"] as? [[String:Any]])?.first?["marked"] as? Bool,true)
        let attrs = try FileManager.default.attributesOfItem(atPath:log.file.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int,0o600)
        try FileManager.default.removeItem(at:log.file)
        let destination = folder.appendingPathComponent("untouched")
        try Data().write(to:destination)
        try FileManager.default.createSymbolicLink(at:log.file, withDestinationURL:destination)
        XCTAssertThrowsError(try log.append(LogEntry(id:UUID(),event:"reject")))
        XCTAssertEqual(try Data(contentsOf:destination).count,0)
    }

    @MainActor
    func testKeyAccidentallyPastedIntoModelIsNotPersisted() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let model = StudyModel(defaults:defaults)
        model.setModel("custom/vision")
        model.setModel("google/Sk-OR-fake")
        XCTAssertNotNil(model.keyIssue)
        XCTAssertEqual(Preferences.load(defaults).model, "custom/vision")
        model.draft = "123"
        XCTAssertFalse(model.saveKey())
    }
}
