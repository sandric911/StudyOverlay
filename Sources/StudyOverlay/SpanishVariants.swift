import Foundation

/// A local, repeatable change of person, number or gender. No second paid request.
enum SpanishVariants {
    // Keep the intended meaning and tense where possible.
    private static let inflections: [String: String] = {
        let paradigms = [
            "soy eres es somos sois son", "estoy estás está estamos estáis están",
            "tengo tienes tiene tenemos tenéis tienen", "hay había", "voy vas va vamos vais van",
            "doy das da damos dais dan", "sé sabes sabe sabemos sabéis saben",
            "hago haces hace hacemos hacéis hacen", "he has ha hemos habéis han",
            "veo ves ve vemos veis ven", "salgo sales sale salimos salís salen",
            "puedo puedes puede podemos podéis pueden", "quiero quieres quiere queremos queréis quieren",
            "digo dices dice decimos decís dicen", "vengo vienes viene venimos venís vienen",
            "pongo pones pone ponemos ponéis ponen", "oigo oyes oye oímos oís oyen",
            "fui fuiste fue fuimos fuisteis fueron", "tuve tuviste tuvo tuvimos tuvisteis tuvieron",
            "hice hiciste hizo hicimos hicisteis hicieron", "estuve estuviste estuvo estuvimos estuvisteis estuvieron",
            "era eras éramos erais eran", "iba ibas íbamos ibais iban", "sea seas seamos seáis sean",
            "me te se nos os", "yo tú él nosotros vosotros ellos", "ella ellas", "nosotras vosotras",
            "usted ustedes", "mi mis", "tu tus", "su sus", "el los", "la las", "un unos", "una unas",
            "este estos", "esta estas", "ese esos", "esa esas", "le les", "lo los",
            "muy mucho", "más menos", "por para", "a en", "de con", "bien bueno", "sí no",
            "verdadero falso", "true false", "correcto incorrecto", "ser estar", "saber conocer"
        ]
        var table = [String: String]()
        for paradigm in paradigms {
            let forms = paradigm.split(separator: " ").map(String.init)
            for (index, word) in forms.enumerated() {
                table[word] = forms[(index + 1) % forms.count]
            }
        }
        return table
    }()

    private static let endings = [
        ("ábamos", "aban"), ("íamos", "ían"), ("aban", "aba"), ("abas", "aba"), ("aba", "abas"),
        ("ían", "ía"), ("ías", "ía"), ("ía", "ían"), ("aron", "ó"), ("ieron", "ió"),
        ("asteis", "aste"), ("isteis", "iste"), ("aste", "ó"), ("iste", "ió"),
        ("amos", "an"), ("emos", "en"), ("imos", "en"), ("áis", "amos"), ("éis", "emos"),
        ("an", "a"), ("en", "e"), ("ar", "ando"), ("er", "iendo"), ("ir", "iendo"),
        ("as", "a"), ("es", "e"), ("os", "o"), ("a", "as"), ("e", "es"), ("o", "a"),
        ("ó", "aron"), ("é", "aste"), ("í", "iste"), ("s", "")
    ]

    static func change(_ text: String) -> String {
        if let n = Int(text), n < Int.max { return String(n + 1) }
        if text.count == 1, let pos = ["A","B","C","D"].firstIndex(of: text.uppercased()) {
            return keepCase(text, ["b","c","d","a"][pos])
        }
        var words = text.matches(of: #/\p{L}+/#)
        guard !words.isEmpty else { return text + "s" }
        // Prefer a conjugated verb to changing an explicit subject.
        if words.count > 1 {
            let subjects = ["yo","tú","él","ella","nosotros","nosotras","usted","ustedes","ellos","ellas","vosotros","vosotras"]
            if subjects.contains(words[0].output.lowercased()) { words.removeFirst() }
        }
        let target = words.first { inflections[$0.output.lowercased()] != nil } ?? words.last!
        let original = String(target.output)
        let lower = original.lowercased()
        let replacement: String
        if let changed = inflections[lower] {
            replacement = changed
        } else if let (from, to) = endings.first(where: { lower.hasSuffix($0.0) && lower.count > $0.0.count }) {
            replacement = String(lower.dropLast(from.count)) + to
        } else {
            replacement = lower + "es"
        }
        return text.replacingCharacters(in: target.range, with: keepCase(original, replacement))
    }

    private static func keepCase(_ original: String, _ replacement: String) -> String {
        if original == original.uppercased() { return replacement.uppercased() }
        if original.first?.isUppercase == true { return replacement.prefix(1).uppercased() + replacement.dropFirst() }
        return replacement
    }
}

extension QuizSequence {
    mutating func answers(for page: QuizPage, lines: [String]) -> [Answer] {
        zip(assign(page: page, fields: lines.count), lines).map { number, correct in
            let flag = marked.contains(number)
            return Answer(number: number, correct: correct,
                          text: flag ? SpanishVariants.change(correct) : correct, marked: flag)
        }
    }
}
