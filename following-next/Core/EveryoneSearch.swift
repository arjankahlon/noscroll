import Foundation

/// Where the search for everyone with a story up has got to, and when it's due again.
struct EveryoneSearch: Codable, Equatable {
    var next = Date.distantPast
    /// The page to go on from.
    var page: String?
    /// Found, but not in the row yet.
    var found: [String]?
    /// How many were in the row when it last finished.
    var total: Int?
    var fails: Int?

    /// Twelve pages at a time; one by one on a weak signal, or after Instagram has turned it down.
    func width(gentle: Bool) -> Int { gentle || (fails ?? 0) > 0 ? 1 : 12 }
    /// At once if it has never finished (2.0.4 could save a long wait without that). Also early if the row has lost many since: people are missing again.
    func due(now: Date, row: Int) -> Bool { now >= next || (total == nil && fails == nil) || ((fails ?? 0) == 0 && row * 5 < (total ?? 0) * 4) }
    mutating func finished(now: Date, row: Int) { next = now.addingTimeInterval(3 * 3600); page = nil; total = row; fails = nil }
    /// Turned down: 5 minutes, then 20, 80, and at most 6 hours. It goes on from the same page.
    mutating func failed(now: Date) {
        let n = fails ?? 0
        next = now.addingTimeInterval(min(6 * 3600, 300 * pow(4, Double(min(n, 5)))))
        fails = n + 1
        if n >= 2 { page = nil }
    }
}

/// Which pages of the list are asked for, when several are at once: as soon as one is in, the next one
/// goes out. A page is named by how many people come before it, and holds 25.
struct PageWindow {
    static let size = 25
    /// Everything before this page is in: where to go on from if it's cut short.
    private(set) var start: Int
    private var ahead: Int
    private var end: Int?
    private var early: Set<Int> = []
    /// nil if the page is named in some way that can't be counted on from.
    init?(from page: String?) {
        guard let n = page == nil ? 0 : Int(page!) else { return nil }
        start = n; ahead = n
    }
    /// The next page to ask for, or nil if the end of the list is known.
    mutating func next() -> Int? {
        if let end, ahead > end { return nil }
        defer { ahead += Self.size }
        return ahead
    }
    mutating func got(_ page: Int, last: Bool) {
        if last { end = min(end ?? page, page) }
        early.insert(page)
        while early.remove(start) != nil { start += Self.size }
    }
    var finished: Bool { end.map { start > $0 } ?? false }
}
