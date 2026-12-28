import Foundation
import ProoflyCore

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { failures += 1 }
}

let doc = "First paragraph here.\n\n  I has a 🐱 cat.  \nLast one is here."
let caret = (doc as NSString).range(of: "cat").location
let target = TextTarget.around(caret: caret, in: doc)
check("takes the paragraph at the caret, trimmed", target?.text == "I has a 🐱 cat.")
check("range matches in UTF-16", target.map { (doc as NSString).substring(with: $0.range) } == target?.text)
check("caret at the end of the field", TextTarget.around(caret: 9999, in: doc)?.text == "Last one is here.")
check("skips fewer than three words", TextTarget.around(caret: 1, in: "Hi there") == nil)
check("skips empty text", TextTarget.around(caret: 0, in: "") == nil)
let long = String(repeating: "This is a sentence. ", count: 200)
check("limits long paragraphs", (TextTarget.around(caret: (long as NSString).length, in: long)?.range.length ?? 9999) <= TextTarget.maxLength)
check("finds text after it moved", target?.locate(in: "New. " + doc)?.location == target!.range.location + 5)
check("refuses edited text", target?.locate(in: doc.replacingOccurrences(of: "has", with: "had")) == nil)
check("refuses ambiguous text", target?.locate(in: "x \(target!.text) \(target!.text)") == nil)

func rebuild(_ parts: [DiffPart], old: Bool) -> String {
    parts.map { part in
        switch part {
        case .same(let s): return s
        case .removed(let s): return old ? s : ""
        case .added(let s): return old ? "" : s
        }
    }.joined()
}
let pairs = [("I has went to store", "I went to the store"), ("a b c", "a b c"), ("their going", "they're going."), ("", "x"), ("foo bar baz", "one two baz")]
check("diff rebuilds both sides", pairs.allSatisfy { rebuild(WordDiff.parts(from: $0.0, to: $0.1), old: true) == $0.0 && rebuild(WordDiff.parts(from: $0.0, to: $0.1), old: false) == $0.1 })
check("diff of equal text has no changes", WordDiff.parts(from: "a b", to: "a b") == [.same("a b")])

check("detects English", Language.detect("The meeting starts at five tomorrow") == .english)
check("detects misspelled English", Language.detect("I has went to teh store yestarday") == .english)
check("ignores Russian", Language.detect("Привет, как у тебя дела сегодня") == nil)
check("ignores German", Language.detect("Ich möchte morgen mit dir ins Kino gehen, wenn du Zeit hast und das Wetter schlecht ist") == nil)

check("strips tags", Prompts.accept("<text>\nI went home.\n</text>", for: "I goed home.", kind: .fix) == "I went home.")
check("rejects an answer instead of a fix", Prompts.accept("Paris, of course!!!", for: "what is capital of France", kind: .fix) == nil)
check("rejects runaway output", Prompts.accept(String(repeating: "a ", count: 99), for: "short text here", kind: .improve) == nil)

print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
