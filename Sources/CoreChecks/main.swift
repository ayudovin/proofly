import CoreGraphics
import CryptoKit
import Foundation
import ProoflyCore

if CommandLine.arguments.dropFirst().first == "--own-signature" { readOwnSignature(replacedBy: CommandLine.arguments.dropFirst(2).first) }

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

let typed = String(repeating: "I am working in this company since 5 years and we was planning a report. ", count: 17).prefix(1190)
let better = typed.replacingOccurrences(of: "am working in this company since 5", with: "have worked at this company for five").replacingOccurrences(of: "was planning", with: "planned")
let changes = WordDiff.parts(from: String(typed), to: better)
check("diff of a long better version rebuilds both sides", rebuild(changes, old: true) == typed && rebuild(changes, old: false) == better)
check("diff highlights every change in a better version", changes.filter { $0 == .added("planned") }.count == better.components(separatedBy: "planned").count - 1
    && changes.contains(.removed("was planning")) && changes.contains(.added("for five")))

// Popup layout, on a normal, a small and a second display.
let areas = [CGRect(x: 8, y: 8, width: 1496, height: 930), CGRect(x: 8, y: 8, width: 1008, height: 560), CGRect(x: -1912, y: 208, width: 1264, height: 640)]
var inside = true, uncovered = true, tallEnough = true
for area in areas {
    for x in stride(from: area.minX - 20, through: area.maxX + 20, by: 40) {
        for y in stride(from: area.minY - 20, through: area.maxY + 20, by: 20) {
            let anchor = CGRect(x: x, y: y, width: 7, height: 17)
            let most = PopupLayout.fit(near: anchor, in: area) { _ in 2000 }.maxHeight
            tallEnough = tallEnough && most >= 240
            for height in [60, 240, most] {
                let frame = PopupLayout.frame(size: CGSize(width: 620, height: height), near: anchor, in: area)
                inside = inside && area.contains(frame) && frame.height == height
                uncovered = uncovered && !frame.intersects(anchor)
            }
        }
    }
}
check("popup stays on screen near every edge", inside)
check("popup does not cover the line being typed", uncovered)
check("popup always has room to read", tallEnough)
let tiny = CGRect(x: 0, y: 0, width: 300, height: 200)
check("popup shrinks to a tiny display", tiny.contains(PopupLayout.frame(size: CGSize(width: 620, height: 900), near: tiny, in: tiny))
    && PopupLayout.fit(near: tiny, in: tiny) { _ in 900 } == .init(width: 300, needed: 900, maxHeight: 200))
let field = CGRect(x: 100, y: 60, width: 1300, height: 820)
check("popup uses the whole screen height over a large text field", PopupLayout.fit(near: field, in: areas[0]) { _ in 700 }.maxHeight == areas[0].height
    && areas[0].contains(PopupLayout.frame(size: CGSize(width: 620, height: 700), near: field, in: areas[0])))

/// The popup for a text that needs these heights at the three widths, near a field with this much room below it and less above.
func popup(needing heights: [CGFloat], room: CGFloat, in area: CGRect) -> (fit: PopupLayout.Fit, covers: Bool) {
    let field = CGRect(x: area.minX + 200, y: area.minY + room + 8, width: 500, height: area.height - room - 16 - min(room, 100))
    let fit = PopupLayout.fit(near: field, in: area) { heights[PopupLayout.widths.firstIndex(of: $0)!] }
    let size = CGSize(width: fit.width, height: min(fit.needed, fit.maxHeight))
    return (fit, PopupLayout.frame(size: size, near: field, in: area).intersects(field))
}
let halfway = CGRect(x: 262, y: 228, width: 500, height: 120)  // issue 18: 212 pt free below and above
let beside = PopupLayout.fit(near: halfway, in: areas[1]) { [380: 258, 500: 210, 620: 178][$0]! }
check("popup gets wider to fit beside a text field", beside == .init(width: 500, needed: 210, maxHeight: 212)
    && !PopupLayout.frame(size: CGSize(width: 500, height: 210), near: halfway, in: areas[1]).intersects(halfway))
check("popup gets wider beside a tall text field", [215, 230, 239.5].allSatisfy {
    let result = popup(needing: [258, 210, 178], room: $0, in: areas[0])
    return result.fit.width == 500 && !result.covers
})
check("popup covers a text field only if no width fits", popup(needing: [300, 250, 215], room: 215, in: areas[0]).fit.width == 620
    && !popup(needing: [300, 250, 215], room: 215, in: areas[0]).covers
    && popup(needing: [300, 250, 216], room: 215, in: areas[0]) == (.init(width: 380, needed: 300, maxHeight: 930), true))
check("popup scrolls beside a text field if there is enough room", popup(needing: [900, 800, 700], room: 240, in: areas[0]) == (.init(width: 620, needed: 700, maxHeight: 240), false))
let line = CGRect(x: 300, y: 930, width: 7, height: 17)
check("popup widens only for long text", PopupLayout.fit(near: line, in: areas[0]) { _ in 100 }.width == 380
    && PopupLayout.fit(near: line, in: areas[0]) { 200_000 / $0 }.width == 500 && PopupLayout.fit(near: line, in: areas[0]) { _ in 800 }.width == 620)
check("short text is shown whole, long text gets the rest", PopupLayout.share(300, between: [50, 600]) == [50, 250]
    && PopupLayout.share(300, between: [600, 400]) == [150, 150] && PopupLayout.share(300, between: [100, 200]) == [100, 200])
let displays = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: 0, width: 1920, height: 1080)]
check("finds the display, also for an empty rectangle", PopupLayout.screen(for: CGRect(x: 2000, y: 500, width: 0, height: 0), in: displays) == 1
    && PopupLayout.screen(for: CGRect(x: 40, y: -30, width: 5, height: 10), in: displays) == 0 && PopupLayout.screen(for: .zero, in: []) == nil)

// What the popup shows: suggestions, and notices about a replacement.
var queue = PopupQueue<String, String>()
check("takes no shortcut while nothing is shown", queue.shortcuts.isEmpty)
queue.set("suggestion")
check("a suggestion takes all shortcuts", queue.shortcuts == [.fix, .improve, .dismiss])
queue.add("copy 1")
check("a notice comes before a suggestion and takes only its close shortcut", queue.notice == "copy 1" && queue.shortcuts == [.dismiss])
queue.set("newer")
queue.add("copy 2")
queue.add("restore", first: true)
check("notices are not replaced, and restoring comes first", queue.notices == ["restore", "copy 1", "copy 2"])
queue.removeNotices { $0 == "restore" }
queue.closeNotice()
check("closing a notice shows the next one", queue.notice == "copy 2" && queue.suggestion == "newer")
queue.closeNotice()
check("closing the last notice shows the newest suggestion", queue.notice == nil && queue.suggestion == "newer" && queue.shortcuts.count == 3)
queue.add("copy 3")
queue.set(nil)
queue.closeNotice()
queue.closeNotice()
check("an outdated suggestion does not come back", queue.suggestion == nil && queue.shortcuts.isEmpty)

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

checkAnswers()
checkReplacement()
await checkPasteKey()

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
/// Downloads until the first half is on disk, then breaks the connection.
/// URLSession drops bytes it has received but not handed over when a connection breaks, so an earlier cut can save less, or nothing.
func attemptHalf(_ folder: String, stop: (Task<Error?, Never>) -> Void = { _ in server.cut() }) async -> Error? {
    server.mode = .stall
    let download = Task { await attempt(folder) }
    let deadline = Date().addingTimeInterval(30)
    while saved(folder, "m.gguf.part")?.count != model.count / 2, Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    stop(download)
    return await download.value
}

var problem = await attempt("a")
check("downloads a file", problem == nil && saved("a") == model && saved("a", "m.gguf.part") == nil)
problem = await attemptHalf("b")
check("reports a cut connection", problem != nil && saved("b") == nil)
check("keeps what it saved before the cut", saved("b", "m.gguf.part") == model.prefix(model.count / 2))
server.mode = .ranges
problem = await attempt("b")
check("continues where it stopped", problem == nil && saved("b") == model
    && server.requests.last!.lowercased().contains("range: bytes=\(model.count / 2)-"))
// Cut while data is still arriving, again and again: how much is saved differs, but it is never wrong.
server.mode = .cutShort
var exact = true
for _ in 0..<10 {
    let before = saved("g", "m.gguf.part")?.count ?? 0
    problem = await attempt("g")
    let after = saved("g", "m.gguf.part") ?? Data()
    let request = server.requests.last!.lowercased()
    exact = exact && problem != nil && after.count >= before && after == model.prefix(after.count)
        && (before > 0 ? request.contains("range: bytes=\(before)-") : !request.contains("range:"))
}
server.mode = .ranges
problem = await attempt("g")
check("survives cuts at any moment", exact && problem == nil && saved("g") == model)
_ = await attemptHalf("c")
server.mode = .noRanges
problem = await attempt("c")
check("starts over if the server cannot continue", problem == nil && saved("c") == model
    && server.requests.last!.lowercased().contains("range: bytes=\(model.count / 2)-"))
server.mode = .ranges
problem = await attempt("d", sha256: "00")
check("removes a damaged file", problem as? DownloadError == .wrongChecksum && saved("d") == nil && saved("d", "m.gguf.part") == nil)
server.mode = .missing
problem = await attempt("e")
check("reports a server error", problem as? DownloadError == .http(404))
problem = await attemptHalf("f") { $0.cancel() }
check("can be cancelled and keeps its progress", problem is CancellationError && saved("f", "m.gguf.part") == model.prefix(model.count / 2))
try? FileManager.default.removeItem(at: scratch)

checkSignature()
checkOldSettings()
checkPermission()
checkUpdates()
checkPlace()

print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
