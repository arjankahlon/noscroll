import Foundation

enum FeedSource: String { case following, home }

enum FeedMode: String, CaseIterable, Codable {
    case friends, following, all
    var title: String { switch self { case .friends: return "Friends"; case .following: return "Following"; case .all: return "All" } }
    /// Where its new posts come from.
    var source: FeedSource { self == .friends ? .following : .home }
    /// Pages in a row of only seen posts that mean "caught up". Friends is newest first, so one is enough.
    var seenPages: Int { self == .friends ? 1 : 2 }
    func keeps(_ p: Post) -> Bool {
        if p.isAd { return false }
        switch self {
        case .friends: return p.user.isPrivate == true
        case .following: return p.user.following == true
        case .all: return true
        }
    }
}

/// One Home feed: what's shown, and which page to ask for next. New posts first; once caught up, a
/// divider and then earlier posts (seen, not liked).
struct Feed {
    enum Footer: Equatable { case looking, loading, end, none, failed, hidden }
    struct Need: Equatable { let source: FeedSource; let cursor: String? }
    private struct Cursor { var next: String?; var more = true; var started = false; var asked: Set<String> = [] }

    let mode: FeedMode
    let hideLiked: Bool
    private(set) var fresh: [Post] = []
    private(set) var earlier: [Post] = []
    private(set) var caughtUp = false
    /// Nothing new at the top: earlier posts stay folded until asked for.
    private(set) var folded = false
    private(set) var failed = false
    private var held: [Post] = []
    private var known: Set<String> = []
    private var seenRun = 0
    private var emptyRun = 0
    private var cursors: [FeedSource: Cursor] = [:]
    private static let emptyLimit = 15

    init(mode: FeedMode, hideLiked: Bool) { self.mode = mode; self.hideLiked = hideLiked }

    /// Where the next page comes from. Friends' earlier posts: on back through the accounts you follow,
    /// then Instagram's suggested order once those run out.
    private var phaseSource: FeedSource { caughtUp && mode == .friends && !(cursors[.following]?.more ?? true) ? .home : mode.source }
    var started: Bool { cursors[mode.source]?.started ?? false }
    var ready: Bool { !fresh.isEmpty || caughtUp }
    var isEmpty: Bool { fresh.isEmpty && earlier.isEmpty }

    var need: Need? {
        if failed || (caughtUp && folded) || emptyRun >= Feed.emptyLimit { return nil }
        let c = cursors[phaseSource] ?? Cursor()
        return c.more ? Need(source: phaseSource, cursor: c.next) : nil
    }

    mutating func add(_ page: FeedPage, for need: Need, wasSeen: (Post) -> Bool) {
        var c = cursors[need.source] ?? Cursor()
        // An answer to a question asked before (a slow one arriving twice) changes nothing.
        guard need.source == phaseSource, need.cursor == c.next, c.more else { return }
        failed = false
        c.started = true
        if let k = need.cursor { c.asked.insert(k) }
        c.next = page.next
        // A cursor that leads back to one already used would go round forever.
        c.more = page.more && page.next != nil && !c.asked.contains(page.next!)
        cursors[need.source] = c

        var added = 0
        let kept = page.posts.filter(mode.keeps)
        if !caughtUp {
            var keptSeen = 0
            for p in kept {
                let seen = wasSeen(p)
                if seen { keptSeen += 1 }
                guard known.insert(p.code).inserted else { continue }
                if seen { held.append(p) } else { fresh.append(p); added += 1 }
            }
            if !kept.isEmpty { seenRun = keptSeen == kept.count ? seenRun + 1 : 0 }
            if seenRun >= mode.seenPages || !c.more { reachEnd() }
        } else {
            for p in kept {
                if known.contains(p.code) { continue }
                if p.liked && hideLiked { continue }
                if earlier.contains(where: { $0.code == p.code }) { continue }
                known.insert(p.code)
                earlier.append(p)
                added += 1
            }
        }
        emptyRun = added > 0 ? 0 : emptyRun + 1
    }

    private mutating func reachEnd() {
        caughtUp = true
        folded = fresh.isEmpty
        emptyRun = 0
        earlier = held.filter { !($0.liked && hideLiked) }
    }

    mutating func unfold() { folded = false }
    mutating func fail() { failed = true }
    mutating func retry() { failed = false; emptyRun = 0 }
    /// Scrolling at the end after a long run of nothing: look a little further.
    mutating func nudge() { if emptyRun >= Feed.emptyLimit { emptyRun = Feed.emptyLimit - 5 } }

    mutating func remove(author id: String) {
        fresh.removeAll { $0.user.id == id }
        earlier.removeAll { $0.user.id == id }
        held.removeAll { $0.user.id == id }
    }
    mutating func update(_ code: String, _ change: (inout Post) -> Void) {
        if let i = fresh.firstIndex(where: { $0.code == code }) { change(&fresh[i]) }
        if let i = earlier.firstIndex(where: { $0.code == code }) { change(&earlier[i]) }
    }

    var footer: Footer {
        if failed { return .failed }
        if caughtUp && fresh.isEmpty && held.isEmpty && earlier.isEmpty && !(cursors[mode.source]?.more ?? true) && mode != .friends { return .none }
        if caughtUp && folded { return .hidden }
        if need != nil { return isEmpty && !caughtUp ? .looking : .loading }
        return caughtUp ? .end : .looking
    }
}
