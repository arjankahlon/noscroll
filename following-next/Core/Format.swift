import Foundation

enum Format {
    static func count(_ n: Int) -> String {
        if n >= 1_000_000 {
            let s = String(format: "%.1f", Double(n) / 1e6)
            return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s) + "M"
        }
        if n >= 10_000 { return "\(Int((Double(n) / 1e3).rounded()))K" }
        var out = "", digits = Array(String(n))
        while digits.count > 3 { out = "," + String(digits.suffix(3)) + out; digits.removeLast(3) }
        return String(digits) + out
    }

    static func ago(_ t: Int, now: Date = Date()) -> String {
        let d = max(0, now.timeIntervalSince1970 - Double(t))
        func s(_ n: Int, _ unit: String) -> String { "\(n) \(unit)\(n == 1 ? "" : "s") ago" }
        if d < 3600 { return s(max(1, Int((d / 60).rounded())), "minute") }
        if d < 86400 { return s(Int((d / 3600).rounded()), "hour") }
        let days = Int((d / 86400).rounded())
        if days < 7 { return s(days, "day") }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMMd")
        return f.string(from: Date(timeIntervalSince1970: Double(t)))
    }
    static func shortAgo(_ t: Int, now: Date = Date()) -> String {
        let s = max(0, Int(now.timeIntervalSince1970) - t)
        return s < 3600 ? "\(max(1, s / 60))m" : "\(s / 3600)h"
    }
    static func isOld(_ t: Int, days: Int, now: Date = Date()) -> Bool {
        t > 0 && Int(((now.timeIntervalSince1970 - Double(t)) / 86400).rounded()) >= max(1, days)
    }

    /// The line under the buttons, as (words, bold) pieces.
    static func likes(_ p: Post) -> [(String, Bool)] {
        if p.likesHidden {
            // The real count isn't sent when the poster hid it.
            if let top = p.topLiker { return [("Liked by ", false), (top, true), (" and ", false), ("others", true)] }
            return p.liked ? [("Liked by ", false), ("you", true)] : []
        }
        guard let n = p.likeCount else { return [] }
        if let top = p.topLiker, n > 1 {
            return [("Liked by ", false), (top, true), (" and ", false), (count(n - 1) + (n == 2 ? " other" : " others"), true)]
        }
        return [(count(n) + (n == 1 ? " like" : " likes"), true)]
    }
}

struct ProfileInfo: Codable, Equatable { let followers: Int; let bio: String; let at: Date }

struct BioRules {
    var on = true
    var publicOn = true
    var limit = 4000
    var hidden: Set<String> = []
    var shown: Set<String> = []

    /// The bio to show next to a name. forced: as it would show if switched on for this account.
    func line(_ u: Account, _ p: ProfileInfo?, forced: Bool = false) -> String? {
        let asked = forced || shown.contains(u.id)
        if !forced && hidden.contains(u.id) { return nil }
        guard let p, on || asked else { return nil }
        if u.isPrivate != true && !asked && !(publicOn && p.followers < limit) { return nil }
        return BioRules.clean(p.bio)
    }

    /// One line, without links or emails; nil if there are no words.
    static func clean(_ bio: String) -> String? {
        var b = bio
        for p in [#"(?i)\b(?:https?://|www\.)\S+"#, #"\S+@\S+\.\S+"#,
                  #"(?i)\b[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:com|net|org|io|co|me|app|ly|gg|tv|us|edu|link|bio|page|shop|store)\b(?:/\S*)?"#] {
            b = b.replacingOccurrences(of: p, with: "", options: .regularExpression)
        }
        b = b.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        b = b.trimmingCharacters(in: CharacterSet(charactersIn: " |•·,;:-\n"))
        return b.contains { $0.isLetter || $0.isNumber } ? b : nil
    }
}
