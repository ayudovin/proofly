import Foundation

/// Compares words the way a reader would: accents, apostrophes, small typos and chat abbreviations do not make a new word.
enum Wording {
    /// Common chat abbreviations and the words they stand for.
    static let abbreviations = [
        "u": "you", "ur": "your you are", "r": "are", "y": "why", "b": "be", "c": "see", "n": "and", "w": "with",
        "2": "to too", "4": "for", "b4": "before", "l8r": "later", "gr8": "great",
        "2day": "today", "2nite": "tonight", "2moro": "tomorrow", "tmrw": "tomorrow", "wknd": "weekend",
        "thx": "thanks thank you", "thnx": "thanks thank you", "pls": "please", "plz": "please", "sry": "sorry",
        "wat": "what", "abt": "about", "ppl": "people", "smth": "something", "msg": "message", "cuz": "because",
        "gonna": "going to", "wanna": "want to", "gotta": "have to", "dunno": "do not know", "idk": "i do not know",
        "btw": "by the way", "lmk": "let me know", "asap": "as soon as possible",
    ]

    /// The different words of a text, in lower case and without accents and apostrophes. "5kg" is "5" and "kg".
    static func words(_ text: String) -> Set<String> {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0 != "'" && $0 != "’" }
        var result = Set<String>()
        for word in plain.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) {
            let unit = word.drop(while: \.isNumber)
            if abbreviations[word] == nil, !unit.isEmpty, unit.count < word.count {
                result.formUnion([String(word.dropLast(unit.count)), String(unit)])
            } else {
                result.insert(word)
            }
        }
        return result
    }

    /// The parts of `rewrite` with words that are not in `original`.
    static func added(to original: String, in rewrite: String) -> String {
        let old = words(original)
        return rewrite.split(whereSeparator: \.isWhitespace).filter { !words(String($0)).isSubset(of: old) }.joined(separator: " ")
    }

    /// Whether `typed` is probably a misspelling of `word`: one wrong letter in a short word, up to three in a long one.
    static func isTypo(_ typed: String, of word: String) -> Bool {
        let a = Array(typed), b = Array(word), longest = max(a.count, b.count)
        // Another form of the same word is not a typo: a reply often has "closes" where the question had "close".
        guard min(a.count, b.count) >= 3, !["s", "d", "ed", "ing"].contains(where: { typed + $0 == word }) else { return false }
        let allowed = min(3, max(1, longest / 3))
        guard abs(a.count - b.count) <= allowed else { return false }
        // Edit distance in which two swapped letters count once.
        var rows = [Array(0...b.count)]
        for i in 1...a.count {
            var row = [i]
            for j in 1...b.count {
                var best = min(rows[i - 1][j] + 1, row[j - 1] + 1, rows[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { best = min(best, rows[i - 2][j - 2] + 1) }
                row.append(best)
            }
            rows.append(row)
        }
        return rows[a.count][b.count] <= allowed
    }
}
