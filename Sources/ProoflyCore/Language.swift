import Foundation
import NaturalLanguage

/// A language Proofly can check. To add one, append it to `Language.enabled`.
public struct Language: Equatable, Sendable {
    public let code: String
    public let name: String

    public init(code: String, name: String) {
        self.code = code
        self.name = name
    }

    public static let english = Language(code: "en", name: "English")
    public static let enabled: [Language] = [.english]

    /// Returns the enabled language the text is written in, or nil if it should be left alone.
    public static func detect(_ text: String, among languages: [Language] = enabled) -> Language? {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return nil }
        let latin = letters.filter { $0.value < 0x250 }.count
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let guesses = recognizer.languageHypotheses(withMaximum: 5)
        // Misspelled short text confuses the recognizer, so the bar is low for short input.
        let bar = text.count < 60 ? 0.15 : 0.5
        return languages.first { language in
            if language.code == "en", Double(latin) / Double(letters.count) < 0.8 { return false }
            return (guesses[NLLanguage(language.code)] ?? 0) >= bar
        }
    }

    /// Whether `result` is clearly in another language than `original`. False when the recognizer is unsure.
    static func changed(from original: String, to result: String) -> Bool {
        guard let new = bestGuess(result), new.confidence >= 0.8 else { return false }
        // Typos can hide the language of a short original. It is then taken to be one that Proofly checks.
        let expected = detect(original).map { [$0] } ?? enabled
        func isExpected(_ language: NLLanguage) -> Bool { expected.contains { $0.code == language.rawValue } }
        if isExpected(new.language) { return false }
        // A foreign name or greeting can mislead the recognizer. Then it misreads both texts the same way,
        // or the words that were added are in the right language.
        if bestGuess(original)?.language == new.language { return false }
        guard let added = bestGuess(Wording.added(to: original, in: result)) else { return false }
        return !isExpected(added.language)
    }

    private static func bestGuess(_ text: String) -> (language: NLLanguage, confidence: Double)? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.languageHypotheses(withMaximum: 1).first.map { ($0.key, $0.value) }
    }
}
