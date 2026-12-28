import Foundation

/// The piece of a text field that gets checked: the paragraph around the caret.
public struct TextTarget: Equatable, Sendable {
    public let text: String
    /// UTF-16 range inside the whole field, as the Accessibility API counts.
    public let range: NSRange

    public static let maxLength = 1200

    public static func around(caret: Int, in full: String) -> TextTarget? {
        let ns = full as NSString
        guard ns.length > 0 else { return nil }
        let caret = min(max(caret, 0), ns.length)
        var range = ns.paragraphRange(for: NSRange(location: caret, length: 0))
        if range.length > maxLength { range = sentences(around: caret, in: ns, paragraph: range) }
        range = trim(range, in: ns)
        guard range.length > 0, range.length <= maxLength else { return nil }
        let text = ns.substring(with: range)
        guard text.split(whereSeparator: \.isWhitespace).count >= 3 else { return nil }
        return TextTarget(text: text, range: range)
    }

    /// Where the original text is now, or nil if it was edited or is ambiguous.
    public func locate(in full: String) -> NSRange? {
        let ns = full as NSString
        if NSMaxRange(range) <= ns.length, ns.substring(with: range) == text { return range }
        let first = ns.range(of: text, options: .literal)
        guard first.location != NSNotFound else { return nil }
        let rest = NSRange(location: first.location + 1, length: ns.length - first.location - 1)
        return ns.range(of: text, options: .literal, range: rest).location == NSNotFound ? first : nil
    }

    private static func sentences(around caret: Int, in ns: NSString, paragraph: NSRange) -> NSRange {
        var all: [NSRange] = []
        ns.enumerateSubstrings(in: paragraph, options: [.bySentences, .substringNotRequired]) { _, r, _, _ in all.append(r) }
        guard let index = all.lastIndex(where: { $0.location < caret }) ?? all.indices.first else { return paragraph }
        var result = all[index]
        for previous in all[..<index].reversed() {
            let union = NSUnionRange(previous, result)
            if union.length > maxLength { break }
            result = union
        }
        return result
    }

    private static func trim(_ range: NSRange, in ns: NSString) -> NSRange {
        let blank = CharacterSet.whitespacesAndNewlines
        func isBlank(_ i: Int) -> Bool { UnicodeScalar(ns.character(at: i)).map(blank.contains) ?? false }
        var start = range.location, end = NSMaxRange(range)
        while start < end, isBlank(start) { start += 1 }
        while end > start, isBlank(end - 1) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }
}
