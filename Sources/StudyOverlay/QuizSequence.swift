import CryptoKit
import Foundation
import Vision

/// One plan per quiz. Only the plan, indices and content digests survive a restart.
struct QuizSequence: Codable {
    let count: Int
    let percent: Int
    let marked: Set<Int>
    private(set) var next = 1
    private var starts: [String: Int] = [:]

    init(count: Int, percent: Int) {
        self.count = min(1000, max(1, count))
        self.percent = min(100, max(0, percent))
        // Round the desired number of correct answers first, including ties.
        let correct = (self.count * self.percent + 50) / 100
        marked = Set((1...self.count).shuffled().dropFirst(correct))
    }

    mutating func assign(page: QuizPage, fields: Int) -> [Int] {
        guard fields > 0 else { return [] }
        let start = page.number(for: count) ?? starts[page.fingerprint] ?? next
        starts[page.fingerprint] = start
        // Revisiting an earlier page must not rewind the sequential fallback.
        next = max(next, start + fields)
        return Array(start..<(start + fields))
    }
}

struct QuizPage: Sendable {
    let number: Int?
    let isSample: Bool
    let commaSeparated: Bool
    fileprivate let fingerprint: String
    private let unlabelledTotal: Int?

    func number(for count: Int) -> Int? {
        if let unlabelledTotal, unlabelledTotal != count { return nil }
        return number
    }

    init(number: Int?, fingerprint: String, isSample: Bool = false, commaSeparated: Bool = false) {
        self.isSample = isSample
        self.commaSeparated = commaSeparated
        self.number = number.flatMap { $0 > 0 ? $0 : nil }
        self.fingerprint = Self.digest(Data(fingerprint.utf8))
        unlabelledTotal = nil
    }

    private static func digest(_ data: Data) -> String {
        Data(SHA256.hash(data: data)).base64EncodedString()
    }

    static func analyze(_ data: Data) async -> QuizPage {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["es-ES", "en-US", "ru-RU"]
            request.usesLanguageCorrection = false
            request.minimumTextHeight = 0.008
            do {
                try VNImageRequestHandler(data: data).perform([request])
            } catch {
                return QuizPage(lines: [], image: data)
            }
            let lines = (request.results ?? []).compactMap { observation -> Line? in
                guard let best = observation.topCandidates(1).first else { return nil }
                return Line(text: best.string, y: 1 - observation.boundingBox.midY,
                            confidence: best.confidence)
            }
            return QuizPage(lines: lines, image: data)
        }.value
    }

    struct Line {
        let text: String
        let y: CGFloat  // Fraction of window height from the top.
        let confidence: Float

        init(text: String, y: CGFloat, confidence: Float = 1) {
            self.text = text
            self.y = y
            self.confidence = confidence
        }
    }

    init(lines: [Line], image: Data) {
        var labels = Set<Int>()
        var fractions = Set<Fraction>()
        var body: [(text: String, y: CGFloat)] = []
        var questionMarkers = 0
        var shortAnswerY: CGFloat?
        var sample = false
        for line in lines {
            let text = line.text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if text.contains("studyoverlay mock") || text.contains("completa la frase con la forma correcta del verbo") {
                sample = true
            }
            guard line.y > 0.055, !text.isEmpty,
                  !text.contains("://"), !text.hasPrefix("www."),
                  text.wholeMatch(of: #/(?:[0-9]{1,2}:){1,2}[0-9]{2}/#) == nil else { continue }

            // Count possible additional questions even below the header region.
            if let match = text.prefixMatch(of: #/(?:question|pregunta|вопрос|ejercicio|задание)\s*[:№#]?\s*([0-9]{1,4})(?:\s*(?:of|de|из|[/⁄∕])\s*([0-9]{1,4}))?/#) {
                questionMarkers += 1
                let tail = text[match.range.upperBound...]
                let type = tail.wholeMatch(of: #/(?:\s*[•·‧‐‑–—−-]\s*|\s+)(short answer|multiple choice|true\s*[/⁄∕]\s*false|true or false)/#)
                if line.y < 0.60, line.confidence >= 0.5,
                   tail.isEmpty || tail == "." || tail == ":" || type != nil,
                   let index = Int(match.1), index > 0,
                   (match.2.flatMap { Int($0) } ?? index) >= index {
                    labels.insert(index)
                    if type?.1 == "short answer" { shortAnswerY = line.y }
                    continue
                }
            }
            // Short numeric counters often get only 0.3 confidence in Vision.
            // Accept them solely near the header and with a matching quiz size.
            if (0.08...0.38).contains(line.y), line.confidence >= 0.3,
               let match = text.wholeMatch(of: #/([0-9]{1,4})\s*(?:[/⁄∕]|of|de|из)\s*([0-9]{1,4})/#),
               let index = Int(match.1), let total = Int(match.2), index > 0, index <= total {
                fractions.insert(Fraction(index: index, total: total))
            }
            if line.y >= 0.08 {
                body.append((text, line.y))
            }
        }

        isSample = sample
        if questionMarkers == 1, fractions.isEmpty, let shortAnswerY {
            let instructions = body.filter { $0.y > shortAnswerY }.map(\.text).joined(separator: " ")
            commaSeparated = Self.requestsCommas(in: instructions)
        } else {
            commaSeparated = false
        }
        let fraction = labels.isEmpty && fractions.count == 1 ? fractions.first : nil
        number = labels.count == 1 ? labels.first : fraction?.index
        unlabelledTotal = fraction?.total
        fingerprint = Self.digest(body.isEmpty ? image : Data(body.map(\.text).joined(separator: " ").utf8))
    }

    private static func requestsCommas(in text: String) -> Bool {
        let spanish = text.folding(options: .diacriticInsensitive, locale: Locale(identifier: "es"))
        return spanish.split(whereSeparator: { ".;!?".contains($0) }).contains { sentence in
            guard sentence.firstMatch(of: #/\b(?:no|nunca)\b|\bsin\s+separ/#) == nil else { return false }
            return sentence.firstMatch(of: #/\b(?:separad[oa]s?|separandol[oa]s?|separa(?:l[oa]s?|(?:\s+\p{L}+){0,5}))\s+(?:con|por)\s+(?:una\s+)?comas?\b/#) != nil
        }
    }

    private struct Fraction: Hashable {
        let index: Int
        let total: Int
    }
}
