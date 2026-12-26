import Foundation

/// What Instagram says under "About this account": a list of titles, most with a value.
struct AboutAccount: Equatable {
    struct Line: Equatable { let title: String; let value: String }
    var lines: [Line] = []

    /// Reads Instagram's answer, which describes a screen rather than facts, with field names that are
    /// scrambled and can change. So it goes by shape: a line is a list of nothing but texts, the first in
    /// the titles' size and weight. Nil if this isn't that screen at all.
    init?(_ answer: Obj) {
        guard let box = answer.obj("payload")?.obj("layout")?.obj("bloks_payload"), let tree = box["tree"] else { return nil }
        var switches: [String: Bool] = [:]
        for d in box.arr("data") { if let id = d.str("id"), let on = d.obj("data")?.bool("initial") { switches[id] = on } }
        walk(tree, switches)
    }

    private struct Words { var text = "", size = 0, bold = false }

    private mutating func walk(_ x: Any, _ switches: [String: Bool]) {
        if let a = x as? [Any] {
            let w = a.compactMap { Self.words($0, switches) }
            if let t = w.first, w.count == a.count, t.size >= 16, !t.bold, !t.text.isEmpty {
                let l = Line(title: t.text, value: w.dropFirst().map(\.text).filter { !$0.isEmpty }.joined(separator: "\n"))
                if !lines.contains(l) { lines.append(l) }
                return
            }
            a.forEach { walk($0, switches) }
        } else if let o = x as? Obj { o.values.forEach { walk($0, switches) } }
    }

    /// One text: a size ("16sp"), a weight, and the words, or a rule that picks between two of them
    /// ("United States" or "Not shared", by whether they share it).
    private static func words(_ x: Any, _ switches: [String: Bool]) -> Words? {
        guard let o = x as? Obj, o.count == 1, let inner = o.values.first as? Obj else { return nil }
        var w = Words()
        for v in inner.values {
            if let s = v as? String {
                if s.hasSuffix("sp"), let n = Int(s.dropLast(2)) { w.size = n }
                else if ["bold", "semibold", "medium", "normal"].contains(s) { w.bold = s != "normal" }
                else if !s.hasPrefix("\t") { w.text = s }
            } else if let a = v as? [Any], let rule = a.compactMap({ $0 as? String }).first(where: { $0.hasPrefix("\t") }), let t = pick(rule, switches) { w.text = t }
        }
        return w.size > 0 ? w : nil
    }

    private static func pick(_ rule: String, _ switches: [String: Bool]) -> String? {
        let q = rule.components(separatedBy: "\"")
        // (if (variable "id") "one" "other")
        guard q.count == 7, let on = switches[q[1]] else { return nil }
        return on ? q[3] : q[5]
    }
}
