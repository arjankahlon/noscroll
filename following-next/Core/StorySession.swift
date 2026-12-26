import Foundation

/// One sitting in the story viewer: a fixed list of people, and where you are in it.
///
/// Nothing outside can take a story out, put one in or reorder them while you watch; the only change
/// from outside is `fill`, which hands someone their stories once. Moving takes one call per step.
struct StorySession: Equatable {
    struct Person: Equatable, Identifiable {
        let id: String
        let user: Account
        private(set) var items: [StoryItem]?
        var failed = false
        fileprivate mutating func set(_ i: [StoryItem]) { items = i }
        init(id: String, user: Account, items: [StoryItem]? = nil) { self.id = id; self.user = user; self.items = items }
    }
    enum Move: Equatable { case moved, stayed, pastEnd, beforeStart }

    private(set) var people: [Person]
    private(set) var at = 0
    private(set) var index = 0
    private var watched: Set<String>
    /// Goes up with every move, so a timer started for one story can't move another.
    private(set) var turn = 0

    init(people: [Person], start: String?, watched: Set<String> = []) {
        self.people = people
        self.watched = watched
        at = people.firstIndex { $0.id == start } ?? 0
        index = firstUnwatched(at)
    }

    var person: Person? { people.indices.contains(at) ? people[at] : nil }
    var item: StoryItem? {
        guard let i = person?.items, i.indices.contains(index) else { return nil }
        return i[index]
    }
    /// Who to load ahead of time: this person and the two after.
    var wanted: [String] { people[min(at, people.count)..<min(at + 3, people.count)].filter { $0.items == nil }.map(\.id) }
    /// The stories coming up, for loading their pictures early.
    var upcoming: [StoryItem] {
        guard let here = person?.items else { return [] }
        var out = Array(here.dropFirst(index + 1).prefix(3))
        if at + 1 < people.count, let n = people[at + 1].items { out += n.dropFirst(firstUnwatched(at + 1)).prefix(2) }
        return out
    }

    private func firstUnwatched(_ p: Int) -> Int {
        guard people.indices.contains(p) else { return 0 }
        return people[p].items?.firstIndex { !watched.contains($0.pk) } ?? 0
    }

    /// Someone's stories arrived. Only the first time: what's on screen never changes under you.
    mutating func fill(_ id: String, _ items: [StoryItem], seen: Set<String> = []) {
        guard let i = people.firstIndex(where: { $0.id == id }), people[i].items == nil else { return }
        people[i].set(items)
        people[i].failed = false
        watched.formUnion(seen)
        if i == at { index = firstUnwatched(at); turn += 1 }
    }
    mutating func fail(_ id: String, _ failed: Bool = true) {
        if let i = people.firstIndex(where: { $0.id == id }), people[i].items == nil { people[i].failed = failed }
    }
    /// Opened from a link to one story.
    mutating func go(to pk: String) { if let i = person?.items?.firstIndex(where: { $0.pk == pk }), i != index { index = i; turn += 1 } }
    mutating func didWatch(_ pk: String) { watched.insert(pk) }

    mutating func next() -> Move {
        if let n = person?.items?.count, index + 1 < n { index += 1; turn += 1; return .moved }
        return nextPerson()
    }
    mutating func back() -> Move {
        if index > 0 { index -= 1; turn += 1; return .moved }
        guard at > 0 else { return .beforeStart }
        at -= 1
        index = max(0, (people[at].items?.count ?? 1) - 1)
        turn += 1
        return .moved
    }
    mutating func nextPerson() -> Move {
        guard at + 1 < people.count else { return .pastEnd }
        at += 1; index = firstUnwatched(at); turn += 1
        return .moved
    }
    mutating func previousPerson() -> Move {
        guard at > 0 else { return .beforeStart }
        at -= 1; index = firstUnwatched(at); turn += 1
        return .moved
    }
}
