import XCTest
@testable import StudyOverlay

final class QuizSequenceTests: XCTestCase {
    private typealias Line = QuizPage.Line

    private func page(_ text: String, y: CGFloat = 0.2, confidence: Float = 1) -> QuizPage {
        QuizPage(lines: [Line(text: text, y: y, confidence: confidence)], image: Data())
    }

    func testPlanSizeRoundsCorrectAnswersFirst() {
        for (count, percent, marks) in [(1, 50, 0), (3, 50, 1), (10, 85, 1),
                                       (60, 83, 10), (1000, 100, 0), (1000, 0, 1000)] {
            let plan = QuizSequence(count: count, percent: percent)
            XCTAssertEqual(plan.marked.count, marks)
            XCTAssertTrue(plan.marked.allSatisfy { (1...count).contains($0) })
        }
    }

    func testExplicitHeaders() {
        for (text, index) in [("Question 1 of 60", 1), ("PREGUNTA 2 DE 60", 2),
                              ("Вопрос № 3 из 60", 3), ("Question #04 / 60", 4),
                              ("Pregunta 5", 5), ("Ejercicio 6:", 6)] {
            XCTAssertEqual(page(text).number(for: 3), index, text)
        }
    }

    func testBareProgressRequiresPositionAndMatchingTotal() {
        for text in ["4 / 60", "4/60", "4 de 60", "4 из 60"] {
            XCTAssertEqual(page(text).number(for: 60), 4, text)
            XCTAssertNil(page(text).number(for: 30))
            XCTAssertNil(page(text, y: 0.7).number)
            XCTAssertNil(page(text, y: 0.03).number)
        }
    }

    func testSocrativeHeaderRecognizesOnlyKnownTypes() {
        for separator in [" • ", " · ", "—", " – ", " - ", " "] {
            for type in ["Short Answer", "Multiple Choice", "True/False", "True / False", "True or False"] {
                let heading = "Question 1 of 15\(separator)\(type)"
                XCTAssertEqual(page(heading, confidence: 0.5).number, 1, heading)
            }
        }
        for text in ["Question 1 of 15 • Short Answer 8", "Question 3 of 10 • Short Answer key",
                     "Question 4 of 15 • Matching", "Question 6 of 15 2026",
                     "Question 19 of 15 • Short Answer", "Question 1 of 15True/False",
                     "https://example.test/Question 2 of 15 • Multiple Choice"] {
            XCTAssertNil(page(text).number, text)
        }
    }

    func testSingleShortAnswerWithExplicitCommaInstruction() {
        let header = Line(text: "Question 1 of 15 • Short Answer", y: 0.2, confidence: 0.5)
        for text in ["Escribe las tres preposiciones en orden, separadas por comas.",
                     "Escribe los verbos separados con una coma, sin espacios.",
                     "Sepáralas con comas.", "Separa las respuestas por comas."] {
            let result = QuizPage(lines: [header, Line(text: text, y: 0.4)], image: Data())
            XCTAssertTrue(result.commaSeparated, text)
        }
        let wrapped = QuizPage(lines: [header, Line(text: "Escribe las palabras separadas", y: 0.3),
                                       Line(text: "por comas.", y: 0.35)], image: Data())
        XCTAssertTrue(wrapped.commaSeparated)
    }

    func testCommaInstructionCannotChangeOtherQuestions() {
        let header = Line(text: "Question 1 of 15 • Short Answer", y: 0.2)
        let instruction = Line(text: "Escribe las palabras separadas por comas.", y: 0.4)
        for other in ["Question 1 of 15", "Question 1 of 15 • Multiple Choice",
                      "Question 1 of 15 • True/False", "Short Answer"] {
            let lines = [Line(text: other, y: 0.2), instruction]
            XCTAssertFalse(QuizPage(lines: lines, image: Data()).commaSeparated, other)
        }
        for more in ["Question 2 of 15 • Short Answer", "Pregunta 2: completa la frase."] {
            let lines = [header, instruction, Line(text: more, y: 0.78)]
            XCTAssertFalse(QuizPage(lines: lines, image: Data()).commaSeparated, more)
        }
        for text in ["Escribe una frase.", "¿Qué son las comas?", "No las escribas separadas por comas."] {
            let lines = [header, Line(text: text, y: 0.4)]
            XCTAssertFalse(QuizPage(lines: lines, image: Data()).commaSeparated, text)
        }
    }

    func testRejectsUnrelatedNumbersAndConflictingHeaders() {
        for text in ["Pregunta 0", "Question 61 of 60", "60/0", "42", "1. Completa la frase",
                     "https://example.test/4/60", "2 / 60 de los estudiantes", "Faltan 4 de 60.",
                     "Me llamaron el 5 de mayo", "9:25", "Pregunta 3 de 60 en clase"] {
            XCTAssertNil(page(text).number, text)
        }
        XCTAssertNil(page("Question 3 of 60", confidence: 0.1).number)
        let first = Line(text: "Pregunta 2", y: 0.2)
        let second = Line(text: "Pregunta 3", y: 0.35)
        XCTAssertNil(QuizPage(lines: [first, second], image: Data()).number)
    }

    func testMultiFieldAssignmentAndRevisitingEarlierItems() {
        var plan = QuizSequence(count: 6, percent: 0)
        let a = page("Completa la oración")
        let b = page("Pregunta 5 de 6")
        XCTAssertEqual(plan.assign(page: a, fields: 0), [])
        XCTAssertEqual(plan.assign(page: a, fields: 2), [1, 2])
        XCTAssertEqual(plan.assign(page: b, fields: 3), [5, 6, 7])
        XCTAssertEqual(plan.assign(page: a, fields: 2), [1, 2])
        XCTAssertEqual(plan.next, 8)
        XCTAssertEqual(plan.assign(page: page("Otra oración"), fields: 1), [8])
        XCTAssertEqual(plan.marked, Set(1...6))
    }

    func testRepeatAfterRestartKeepsPlanWithoutPersistingText() throws {
        var plan = QuizSequence(count: 60, percent: 77)
        func sample(_ timer: String, _ body: String) -> QuizPage {
            QuizPage(lines: [
                Line(text: "Tab \(timer)", y: 0.02),
                Line(text: timer, y: 0.2),
                Line(text: body, y: 0.5)
            ], image: Data(timer.utf8))
        }
        let question = "Marta tiene quince libros"
        XCTAssertEqual(plan.assign(page: sample("01:21", question), fields: 2), [1, 2])
        let data = try JSONEncoder().encode(plan)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).lowercased().contains("marta"))
        var loaded = try JSONDecoder().decode(QuizSequence.self, from: data)
        XCTAssertEqual(loaded.marked, plan.marked)
        XCTAssertEqual(loaded.assign(page: sample("00:59", " MARTA tiene   quince libros "), fields: 2), [1, 2])
        XCTAssertEqual(loaded.next, 3)
        XCTAssertEqual(loaded.assign(page: sample("00:48", "Marta tiene seis libros"), fields: 1), [3])
    }

    func testMissingTextUsesImageDigest() {
        var plan = QuizSequence(count: 3, percent: 100)
        let pageA = QuizPage(lines: [], image: Data([1]))
        let pageB = QuizPage(lines: [], image: Data([2]))
        XCTAssertEqual(plan.assign(page: pageA, fields: 1), [1])
        XCTAssertEqual(plan.assign(page: pageA, fields: 1), [1])
        XCTAssertEqual(plan.assign(page: pageB, fields: 1), [2])
    }
}
