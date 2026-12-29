import CryptoKit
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

// The apps named in issue 4, and one of each kind that was already on the list.
let offByDefault = ["com.jetbrains.intellij", "com.jetbrains.pycharm", "com.jetbrains.WebStorm", "com.vscodium", "org.alacritty", "com.github.wez.wezterm",
                    "org.keepassxc.keepassxc", "com.agilebits.onepassword7", "com.apple.Terminal", "com.apple.dt.Xcode", "com.apple.Passwords"]
check("known editors, terminals and password managers are off by default", offByDefault.allSatisfy { AppChoices.isSkipped($0, choices: [:]) })
check("early access JetBrains editors are off by default", AppChoices.isSkipped("com.jetbrains.goland-EAP", choices: [:])
    && !AppChoices.isSkipped("com.jetbrains.goland-EAP", choices: ["com.jetbrains.goland-EAP": true]))
check("other apps are on by default", !AppChoices.isSkipped("com.apple.TextEdit", choices: [:]) && !AppChoices.isSkipped(nil, choices: [:]))
check("an app the user turned on stays on", !AppChoices.isSkipped("org.alacritty", choices: ["org.alacritty": true]))
check("an app the user turned off stays off", AppChoices.isSkipped("com.apple.TextEdit", choices: ["com.apple.TextEdit": false])
    && AppChoices.isSkipped("org.alacritty", choices: ["org.alacritty": false]))
check("a choice for one app does not affect others", AppChoices.isSkipped("com.vscodium", choices: ["org.alacritty": true]))

check("strips tags", Prompts.accept("<text>\nI went home.\n</text>", for: "I goed home.", kind: .fix) == "I went home.")
check("rejects an answer instead of a fix", Prompts.accept("Paris, of course!!!", for: "what is capital of France", kind: .fix) == nil)
check("rejects runaway output", Prompts.accept(String(repeating: "a ", count: 99), for: "short text here", kind: .improve) == nil)

// Downloads, against a local server.
let model = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ ($0 >> 8)) })
let server = try await TestServer(body: model)
let digest = SHA256.hash(data: model).map { String(format: "%02x", $0) }.joined()
let scratch = FileManager.default.temporaryDirectory.appending(path: "proofly-checks-\(UUID().uuidString)")
func attempt(_ folder: String, sha256: String = digest) async -> Error? {
    let file = ModelFile(name: "m.gguf", url: server.url, size: Int64(model.count), sha256: sha256)
    do { try await ModelDownloader.download(file, to: scratch.appending(path: folder)) { _ in }; return nil } catch { return error }
}
func saved(_ folder: String, _ name: String = "m.gguf") -> Data? { try? Data(contentsOf: scratch.appending(path: "\(folder)/\(name)")) }

var problem = await attempt("a")
check("downloads a file", problem == nil && saved("a") == model && saved("a", "m.gguf.part") == nil)
server.mode = .cutShort
problem = await attempt("b")
check("reports a cut connection", problem != nil && saved("b") == nil)
let kept = saved("b", "m.gguf.part")?.count ?? 0
server.mode = .ranges
problem = await attempt("b")
check("continues where it stopped", kept > 0 && kept < model.count && problem == nil && saved("b") == model
    && server.requests.last!.lowercased().contains("range: bytes=\(kept)-"))
server.mode = .cutShort
_ = await attempt("c")
server.mode = .noRanges
problem = await attempt("c")
check("starts over if the server cannot continue", problem == nil && saved("c") == model)
server.mode = .ranges
problem = await attempt("d", sha256: "00")
check("removes a damaged file", problem as? DownloadError == .wrongChecksum && saved("d") == nil && saved("d", "m.gguf.part") == nil)
server.mode = .missing
problem = await attempt("e")
check("reports a server error", problem as? DownloadError == .http(404))
server.mode = .stall
let stopped = Task { await attempt("f") }
try await Task.sleep(for: .milliseconds(500))
stopped.cancel()
problem = await stopped.value
check("can be cancelled and keeps its progress", problem is CancellationError && (saved("f", "m.gguf.part")?.count ?? 0) > 0)
try? FileManager.default.removeItem(at: scratch)

print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
