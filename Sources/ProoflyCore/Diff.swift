import Foundation

public enum DiffPart: Equatable, Sendable {
    case same(String), removed(String), added(String)
}

public enum WordDiff {
    public static func parts(from old: String, to new: String) -> [DiffPart] {
        let a = tokens(old), b = tokens(new)
        var lcs = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in a.indices.reversed() {
            for j in b.indices.reversed() {
                lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var result: [DiffPart] = []
        var removed = "", added = ""
        func flush() {
            if !removed.isEmpty { result.append(.removed(removed)) }
            if !added.isEmpty { result.append(.added(added)) }
            removed = ""; added = ""
        }
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] {
                let changedOnBothSides = !removed.isEmpty && !added.isEmpty
                    && i + 1 < a.count && j + 1 < b.count && a[i + 1] != b[j + 1]
                if a[i].allSatisfy(\.isWhitespace), changedOnBothSides {
                    removed += a[i]; added += b[j]  // keep neighbouring changes as one phrase
                } else {
                    flush()
                    if case .same(let s)? = result.last { result[result.count - 1] = .same(s + a[i]) }
                    else { result.append(.same(a[i])) }
                }
                i += 1; j += 1
            } else if j >= b.count || (i < a.count && lcs[i + 1][j] >= lcs[i][j + 1]) {
                removed += a[i]; i += 1
            } else {
                added += b[j]; j += 1
            }
        }
        flush()
        return result
    }

    static func tokens(_ s: String) -> [String] {
        enum Kind { case word, space, mark }
        func kind(_ c: Character) -> Kind {
            if c.isWhitespace { return .space }
            return c.isLetter || c.isNumber || c == "'" || c == "’" ? .word : .mark
        }
        var out: [String] = []
        var last: Kind?
        for c in s {
            let k = kind(c)
            if k == last, k != .mark { out[out.count - 1].append(c) } else { out.append(String(c)) }
            last = k
        }
        return out
    }
}
