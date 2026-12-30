import Foundation

/// A post (or reel) that 3 or more people you follow shared to their stories: one bubble.
struct Stack: Codable, Equatable, Identifiable {
    struct Member: Codable, Equatable, Identifiable {
        let user: Account
        let reelId: String
        let item: StoryItem
        let seen: Bool
        /// Their only story is this post (so they have no bubble of their own).
        let only: Bool
        /// Reposted since you last opened this stack.
        var isNew = false
        var id: String { user.username }
        var username: String { user.username }
    }
    let code: String
    var members: [Member]
    /// The person whose place in the row it takes ('' if everyone in it has other stories too).
    let slot: String
    var id: String { code }
    var unseen = false
    var ordered: [Member] { members.filter(\.isNew) + members.filter { !$0.isNew } }
}

enum StoryMark: String, Codable { case none, repost, video }

struct RowItem: Equatable, Identifiable {
    enum Kind: Equatable { case person(StoryPerson), stack(Stack) }
    let kind: Kind
    let unseen: Bool
    let mark: StoryMark
    let red: Bool
    let saved: Bool
    let dimmed: Bool
    /// Something unseen of theirs is for Close Friends only: a green ring.
    var close = false
    /// Can be opened as things are now.
    let opens: Bool
    var id: String { switch kind { case .person(let p): return p.id; case .stack(let s): return "stack " + s.code } }
}

struct StoryRow: Equatable {
    var items: [RowItem] = []
    var mine: StoryPerson?
    var seen = 0
    var total = 0
}

/// Works out the whole story row from what's known. No state of its own, so the same facts always
/// give the same row.
struct RowFacts {
    /// How many people have to share a post before it gets one bubble.
    var stackSize = 3
    var row: [StoryPerson] = []
    var reels: [String: Reel] = [:]
    var me = ""
    var offline = false
    /// Stories watched in this app (Instagram may not know yet).
    var watched: Set<String> = []
    /// Watched with the eye off: these stay unseen everywhere, whatever Instagram's count says.
    var hidden: Set<String> = []
    /// Saved for offline: username to whether all of theirs have been watched, in the saved order.
    var saved: [(name: String, done: Bool)] = []
    var downloading = false
    var planned: Set<String> = []
    var stacksOn = true
    /// Who was in each stack when you last opened it.
    var openedStacks: [String: [String]] = [:]

    func seen(_ i: StoryItem, by reelSeen: Int) -> Bool { !hidden.contains(i.pk) && (i.takenAt <= reelSeen || watched.contains(i.pk)) }
    func hides(_ p: StoryPerson) -> Bool {
        !hidden.isEmpty && (p.pks.contains(where: hidden.contains) || reels[p.id]?.items.contains { hidden.contains($0.pk) } ?? false)
    }

    func allSeen(_ p: StoryPerson) -> Bool {
        // Instagram's time per person would count a hidden one as seen once a newer one is.
        if hides(p) { return false }
        if p.latest > 0 && p.seen >= p.latest { return true }
        if let r = reels[p.id], let last = r.items.last {
            // Instagram keeps one time per person: seeing the newest counts as seeing them all.
            let upTo = max(p.seen, r.seen)
            return seen(last, by: upTo) || r.items.allSatisfy { seen($0, by: upTo) }
        }
        return p.pks.last.map(watched.contains) ?? false
    }

    func closeFriends(_ p: StoryPerson) -> Bool {
        if let r = reels[p.id], (r.items.last?.takenAt ?? 0) >= p.latest, r.items.contains(where: { $0.closeFriends != nil }) {
            let upTo = max(p.seen, r.seen)
            return r.items.contains { $0.closeFriends == true && !seen($0, by: upTo) }
        }
        return (p.latestClose ?? 0) > p.seen
    }

    func mark(_ p: StoryPerson) -> StoryMark {
        guard let r = reels[p.id] else { return .none }
        if r.items.contains(where: \.isShare) { return .repost }
        return r.items.contains(where: \.isVideo) ? .video : .none
    }

    func stacks() -> [Stack] {
        guard stacksOn else { return [] }
        var by: [String: [Stack.Member]] = [:], order: [String] = []
        for p in row where p.user.id != me {
            guard let r = reels[p.id] else { continue }
            var done: Set<String> = []
            for i in r.items {
                guard let c = i.sharedCode, done.insert(c).inserted else { continue }
                if by[c] == nil { order.append(c) }
                by[c, default: []].append(.init(user: p.user, reelId: p.id, item: i, seen: seen(i, by: max(p.seen, r.seen)),
                                                only: r.items.allSatisfy { $0.sharedCode == c }))
            }
        }
        return order.compactMap { c in
            guard var ms = by[c], ms.count >= stackSize else { return nil }
            let before = openedStacks[c]
            for i in ms.indices { ms[i].isNew = before.map { !$0.contains(ms[i].username) } ?? false }
            var s = Stack(code: c, members: ms, slot: ms.first(where: \.only)?.username ?? "")
            s.unseen = ms.contains { !$0.seen && !(before ?? []).contains($0.username) }
            return s
        }
    }

    func build() -> StoryRow {
        var out = StoryRow()
        let groups = stacks().filter { !$0.slot.isEmpty }
        let slotOf = Dictionary(groups.map { ($0.slot, $0) }, uniquingKeysWith: { a, _ in a })
        var stackOf: [String: Stack] = [:]
        for g in groups { for m in g.members where m.only { stackOf[m.username] = g } }
        let done = Dictionary(saved.map { ($0.name, $0.done) }, uniquingKeysWith: { a, _ in a })
        // Red: what you'd miss offline, from the start of a download until everything saved is watched.
        let marksRed = downloading || saved.contains { !$0.done }

        var people: [StoryPerson] = []
        for p in row {
            if p.user.id == me { out.mine = p; continue }
            out.total += 1
            let inStack = stackOf[p.user.username].map { (openedStacks[$0.code] ?? []).contains(p.user.username) } ?? false
            if allSeen(p) || !hides(p) && (done[p.user.username] == true || inStack) { out.seen += 1 }
            people.append(p)
        }

        func item(_ p: StoryPerson) -> RowItem? {
            let name = p.user.username
            let have = done[name]
            // Saved people keep their own bubble even if they're in a stack.
            if have == nil, let g = stackOf[name] {
                guard slotOf[name] != nil else { return nil }
                return RowItem(kind: .stack(g), unseen: g.unseen, mark: .repost, red: false, saved: false, dimmed: offline, opens: !offline)
            }
            let unseen = hides(p) || (have.map { !$0 } ?? !allSeen(p))
            let m = mark(p)
            let red = m != .none && unseen && marksRed && have == nil && !(downloading && planned.contains(name))
            return RowItem(kind: .person(p), unseen: unseen, mark: m, red: red, saved: have != nil, dimmed: offline && have == nil, close: unseen && closeFriends(p), opens: have != nil || !offline)
        }

        if saved.isEmpty {
            out.items = people.compactMap(item)
            return out
        }
        // While any are saved: saved to watch, saved and watched, only shared posts, only videos, seen.
        let byName = Dictionary(people.map { ($0.user.username, $0) }, uniquingKeysWith: { a, _ in a })
        let inRow = people.map(\.user.username).filter { done[$0] != nil }
        let names = inRow + saved.map(\.name).filter { byName[$0] == nil }
        let savedItems = names.compactMap { n in item(byName[n] ?? StoryPerson(id: "saved " + n, user: Account(id: "", username: n), seen: 0, latest: 0, pks: [])) }
        let rest = people.filter { done[$0.user.username] == nil }.compactMap(item)
        func rank(_ i: RowItem) -> Int { !i.unseen ? 2 : i.mark == .repost ? 0 : 1 }
        out.items = savedItems.filter(\.unseen) + savedItems.filter { !$0.unseen }
            + (0...2).flatMap { k in rest.filter { rank($0) == k } }
        return out
    }

    /// What "Load offline stories" saves: for everyone with an unwatched photo of their own, all of
    /// their unwatched stories, except posts that are in a stack.
    func toSave() -> [(reel: Reel, items: [StoryItem])] {
        let codes = Set(stacks().map(\.code))
        return row.compactMap { p in
            guard p.user.id != me, !allSeen(p), let r = reels[p.id] else { return nil }
            let left = r.items.filter { !seen($0, by: max(p.seen, r.seen)) && !hidden.contains($0.pk) }   // you've watched the hidden ones
            guard left.contains(where: { !$0.isVideo && !$0.isShare }) else { return nil }
            let items = left.filter { i in !(i.sharedCode.map(codes.contains) ?? false) && !(i.videoURL ?? i.imageURL).isEmpty }
            return items.isEmpty ? nil : (r, items)
        }
    }
}
