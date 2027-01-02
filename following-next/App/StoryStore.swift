import SwiftUI

/// The story row, what's been watched, and the stories saved for offline.
@MainActor
final class StoryStore: ObservableObject {
    static let shared = StoryStore()
    @Published private(set) var row = StoryRow()
    @Published private(set) var loaded = false
    /// "Finding stories…", before the download starts.
    @Published private(set) var finding = false
    @Published private(set) var problem: String?
    @Published private(set) var libraryTick = 0
    let library = OfflineLibrary(folder: Places.file("OfflineStories"))

    private(set) var people: [StoryPerson] = []
    private var reels: [String: Reel] = [:]
    private var gettingReels = false
    /// People Instagram only gave the ids of, still to be asked about.
    private var others: [String] = []
    /// People kept in the row though Instagram's list has dropped them: when they were last asked about.
    private var left: [String: Date] = [:]
    /// Stories watched here: pk to when they were posted. Two days is longer than any story lasts.
    private var watched: [String: Int]
    private var opened: [String: [String]]
    @Published private(set) var quiet: Set<String>
    private struct SavedRow: Codable { let people: [StoryPerson]; let reels: [Reel]; let at: Date }
    private let rowFile = JSONFile<SavedRow>(Places.file("story-row.json"))
    private let watchedFile = JSONFile<[String: Int]>(Places.file("watched.json"))
    private let openedFile = JSONFile<[String: [String]]>(Places.file("stacks-opened.json"))
    private let quietFile = JSONFile<Set<String>>(Places.file("not-reported.json"))
    private(set) var viewing = false

    private init() {
        let old = Int(Date().timeIntervalSince1970) - 2 * 86400
        watched = (watchedFile.read() ?? [:]).filter { $0.value > old }
        opened = openedFile.read() ?? [:]
        quiet = (quietFile.read() ?? []).intersection(watched.keys)
        // The row as it was, until Instagram answers (or for as long as there's no signal).
        if let r = rowFile.read(), r.at.timeIntervalSinceNow > -86400 {
            people = r.people.filter { $0.latest > Int(Date().timeIntervalSince1970) - 86400 }
            reels = Dictionary(r.reels.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        guests = guestFile.read() ?? [:]
        library.changed = { [weak self] in self?.libraryTick += 1; self?.rebuild() }
        library.dropExpired()
        rebuild()
    }

    // MARK: The row

    private var facts: RowFacts {
        var f = RowFacts()
        f.row = people; f.reels = reels; f.me = Instagram.shared.me; f.offline = Signal.shared.offline
        f.watched = Set(watched.keys); f.hidden = quiet
        if AppSettings.shared.isOn("offlineStories") {
            f.saved = library.people.map { p in (p.user.username, p.stories.allSatisfy { isWatched($0.item.pk) }) }
            f.downloading = library.downloading || finding
            f.planned = library.planned
        }
        f.stacksOn = AppSettings.shared.isOn("sharedPosts")
        f.openedStacks = opened
        #if DEBUG
        if let n = UserDefaults.standard.object(forKey: "debug.stackSize") as? Int { f.stackSize = n }
        #endif
        return f
    }
    func rebuild() { let r = facts.build(); if r != row { row = r } }
    var counter: String { row.total > 0 ? "\(row.seen)/\(row.total) stories seen" : "" }

    func refresh() async {
        do {
            let o = try await Instagram.shared.get("/api/v1/feed/reels_tray/?page_size=300")
            guard let r = StoryPerson.row(o) else { return }
            // Instagram lists 150 people at most and drops ones you've seen for ones you haven't. Everyone
            // who was in the row stays, until their last story is a day old or turns out to be gone.
            let listed = Set(r.map(\.id)), now = Int(Date().timeIntervalSince1970)
            let kept = people.filter { !listed.contains($0.id) && $0.latest > now - 86400 && !isMuted($0.user) }
            let f = facts
            people = StoryPerson.add(kept, to: r, seen: f.allSeen)
            let known = Set(people.map(\.id))
            let more = StoryPerson.others(o)
            others = (more + others.filter { !more.contains($0) }).filter { !known.contains($0) }
            left = Dictionary(kept.map { ($0.id, left[$0.id] ?? .distantPast) }, uniquingKeysWith: { a, _ in a })
            let ids = known.union(guests.values)
            reels = reels.filter { ids.contains($0.key) }
            loaded = true
            // Seen on another phone: those copies aren't needed.
            library.seenElsewhere(Dictionary(r.map { ($0.id, $0.seen) }, uniquingKeysWith: max), waiting: unsent)
            rebuild()
            keep()
        } catch { if !people.isEmpty { loaded = true }; rebuild() }
    }
    private func keep() { rowFile.write(SavedRow(people: people, reels: Array(reels.values), at: Date())) }

    /// Everyone's stories (what the marks, the reposts and the viewer need), 20 people at a time.
    /// Asking doesn't tell Instagram you watched anything.
    func fillReels() async {
        guard !gettingReels else { return }
        gettingReels = true
        // The search takes care of the ones it finds itself.
        if !adding { Task { await addOthers() } }
        await askForReels()
        gettingReels = false
        keep()
        await keepPictures()
    }
    private func askForReels() async {
        while true {
            let need = people.filter { p in reels[p.id].map { ($0.items.last?.takenAt ?? 0) < p.latest } ?? true }.prefix(60).map(\.id)
            if need.isEmpty { break }
            guard await getMany(need) else { break }
        }
        // The ones Instagram's list has dropped: have they posted more, or taken theirs down? Every half hour.
        while true {
            let old = left.filter { $0.value.timeIntervalSinceNow < -1800 }.prefix(60).map(\.key)
            if old.isEmpty || Signal.shared.gentle { break }
            guard await getMany(old) else { break }
            for id in old { left[id] = Date() }
        }
    }
    // MARK: Everyone you follow

    /// Instagram's row stops at 150 people. The list of who you follow says who has a story up, 25 people
    /// a page, so it's read through out of sight as the app opens, every 3 hours; anyone missing joins the row.
    /// Called every 15 s: it does nothing until it's due, and cut short, it goes on where it was.
    private var searching = false
    private var collecting = false
    func findEveryone(now force: Bool = false) async {
        let key = "next.everyone", d = UserDefaults.standard, me = Instagram.shared.me
        var s = d.data(forKey: key).flatMap { try? JSONDecoder().decode(EveryoneSearch.self, from: $0) } ?? EveryoneSearch()
        func save() { s.found = others; d.set(try? JSONEncoder().encode(s), forKey: key) }
        guard !searching, !me.isEmpty, canAsk else { return }
        searching = true
        defer { searching = false }
        // Found before, but the app was closed or the signal went before they were added.
        queue(s.found ?? [])
        guard force || s.due(now: Date(), row: people.count) else {
            if loaded, !others.isEmpty { await addOthers(); save() }
            return
        }
        collecting = true
        defer { collecting = false }
        if force { s.page = nil }
        Instagram.shared.log("everyone: from \(s.page ?? "the start"), \(people.count) in the row")
        // Their stories are asked for while the next pages come in.
        Task { await addOthers() }
        do {
            let width = s.width(gentle: Signal.shared.gentle)
            if width > 1, let w = PageWindow(from: s.page) {
                try await readPages(me, w, atOnce: width) { s.page = $0; save() }
            } else {
                for _ in 0..<400 {
                    let next = try await followedWithStories(me, from: s.page)
                    if next == nil || next == s.page { break }
                    s.page = next; save()
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            // The row itself can be later than all of that.
            for _ in 0..<400 where !loaded { try? await Task.sleep(nanoseconds: 50_000_000) }
            guard loaded, me == Instagram.shared.me else { save(); return }
        } catch IGError.noSignal { save(); return } catch IGError.signedOut { return } catch {
            s.failed(now: Date()); save()
            Instagram.shared.log("everyone: stopped at \(s.page ?? "the start"), \(error)")
            return
        }
        collecting = false
        await addOthers()
        s.finished(now: Date(), row: people.count); save()
        Instagram.shared.log("everyone: done, \(people.count) people in the row")
        keep()
        Task { await fillReels(); await keepPictures() }
    }
    private var canAsk: Bool { !Signal.shared.offline && UIApplication.shared.applicationState != .background }
    private func queue(_ ids: [String]) {
        let known = Set(people.map(\.id) + others)
        others += ids.filter { !known.contains($0) }
    }
    /// The rest of the list, several pages at once: as soon as one is in, the next goes out.
    private func readPages(_ me: String, _ from: PageWindow, atOnce: Int, reached: @escaping (String) -> Void) async throws {
        var w = from
        try await withThrowingTaskGroup(of: (Int, String?).self) { g in
            func ask(_ n: Int?) {
                guard let n else { return }
                g.addTask { @MainActor in
                    let p = n == 0 ? nil : String(n)
                    // One that hangs is asked for once more, rather than holding up the rest.
                    do { return (n, try await self.followedWithStories(me, from: p, seconds: 3)) }
                    catch IGError.noSignal { return (n, try await self.followedWithStories(me, from: p)) }
                }
            }
            for _ in 0..<atOnce { ask(w.next()) }
            while let (n, next) = try await g.next() {
                // Named some other way from now on: one at a time does work then.
                if let next, Int(next) == nil { throw IGError.refused("page \(next)") }
                w.got(n, last: next == nil)
                if w.start > 0 { reached(String(w.start)) }
                if w.finished { g.cancelAll(); return }
                if n > 400 * PageWindow.size { throw IGError.refused("no end") }
                if canAsk { ask(w.next()) }
            }
            throw IGError.noSignal   // left the app, or no signal
        }
    }
    /// One page of who you follow: those with a story up join the queue. Gives the next page's name.
    private func followedWithStories(_ me: String, from page: String?, seconds: Double = 25) async throws -> String? {
        let o = try await Instagram.shared.get("/api/v1/friendships/\(me)/following/?count=200" + (page.map { "&max_id=" + ($0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") } ?? ""), seconds: seconds)
        guard let p = StoryPerson.withStories(o, since: Int(Date().timeIntervalSince1970) - 86400) else { throw IGError.refused("no list") }
        queue(p.people.filter { $0.id != me && !isMuted($0) }.map(\.id))
        return p.next
    }

    /// The people in the queue join the row once their stories are in: 20 a request, six requests at once.
    /// While the search is still finding people it stays on, and sends mostly full requests.
    private var adding = false
    private var addFailed = false
    private var asking: Set<String> = []
    private func addOthers() async {
        while adding { try? await Task.sleep(nanoseconds: 50_000_000) }
        adding = true; addFailed = false
        defer { adding = false }
        while true {
            var free = others.filter { !asking.contains($0) }
            while loaded, !addFailed, asking.count < (Signal.shared.gentle ? 20 : 120), free.count >= (!collecting ? 1 : asking.isEmpty ? 5 : 20) {
                let some = Array(free.prefix(20))
                free.removeFirst(some.count)
                asking.formUnion(some)
                Task {
                    if await getReels(some) {
                        others.removeAll(where: some.contains)
                        for id in some { left[id] = Date() }
                        people = StoryPerson.add(some.compactMap { reels[$0].flatMap(StoryPerson.init) }.filter { !isMuted($0.user) }, to: people, seen: facts.allSeen)
                        rebuild()
                    } else { addFailed = true }
                    asking.subtract(some)
                }
            }
            if asking.isEmpty, addFailed || !collecting { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        keep()
    }

    /// Every picture in the row, also for people whose stories aren't saved, so the row looks the same
    /// with no signal. On a weak signal only once you've asked for offline stories.
    private func keepPictures() async {
        guard !Signal.shared.offline, !Signal.shared.gentle || finding || savedCount > 0 || !library.todo.isEmpty else { return }
        var all = people.map(\.user.picURL)
        for r in row.items { if case .stack(let g) = r.kind { all.append(Self.cover(g).item.imageURL) } }
        await Pictures.shared.keep(all.compactMap { URL(string: $0) })
    }
    /// The copy whose picture stands for a reposted post.
    static func cover(_ g: Stack) -> Stack.Member {
        g.members.first { $0.username == PlainCopies.shared.name(g.code) } ?? g.members.first { $0.item.extras.isEmpty && !$0.item.isVideo } ?? g.members[0]
    }
    /// Up to three requests of 20 people at once.
    private func getMany(_ ids: [String]) async -> Bool {
        let asked = stride(from: 0, to: ids.count, by: 20).map { i in Task { await getReels(Array(ids[i..<min(i + 20, ids.count)])) } }
        var all = true
        for t in asked where !(await t.value) { all = false }
        return all
    }
    @discardableResult
    private func getReels(_ ids: [String]) async -> Bool {
        guard let o = try? await Instagram.shared.ask(.reels, ["reel_ids_arr": ids, "is_highlight": false, "media_id": NSNull()]),
              let list = await Self.read(o) else { return false }
        // Nothing at all for this many people is Instagram not answering, not all of them taking theirs down.
        if list.isEmpty && ids.count >= 5 { return false }
        for r in list {
            reels[r.id] = r
            if let i = people.firstIndex(where: { $0.id == r.id }) {
                people[i].seen = max(people[i].seen, r.seen)
                people[i].latest = r.items.last?.takenAt ?? people[i].latest
            }
        }
        // Someone who took theirs down since: nothing to show, and not asked for again.
        for id in ids where !list.contains(where: { $0.id == id && !$0.items.isEmpty }) { people.removeAll { $0.id == id }; reels[id] = nil }
        rebuild()
        return true
    }
    nonisolated private static func read(_ o: Obj) async -> [Reel]? { Reel.list(o) }
    private func isMuted(_ u: Account) -> Bool { AppSettings.shared.mutedAccounts.contains { ($0.id == u.id || $0.username == u.username) && $0.what?.lowercased().contains("stor") == true } }
    /// The muted list was just read again.
    func dropMuted() { let n = people.count; people.removeAll { isMuted($0.user) }; if people.count != n { rebuild(); keep() } }
    func drop(_ userId: String) { people.removeAll { $0.user.id == userId }; rebuild(); keep() }

    // MARK: Watching

    func isWatched(_ pk: String) -> Bool { watched[pk] != nil }
    private var unsent: Set<String> {
        Set(Actions.shared.box.entries.compactMap { if case let .storySeen(_, pk, _, _, _) = $0.action { return pk } else { return nil } })
    }

    #if DEBUG
    var greens: String { row.items.filter(\.close).map { "\($0.id) \(reels[$0.id]?.items.map { "\($0.closeFriends.map(String.init) ?? "?")" } ?? [])" }.joined(separator: ", ") + " | reels with the field: \(reels.values.filter { $0.items.contains { $0.closeFriends != nil } }.count)/\(reels.count)" }
    /// Opened by a test command, not by you: nothing is marked as seen until the viewer closes.
    var testing = false
    #endif
    /// The story of each person's that was on screen last, by person.
    private var lastShown: [String: String] = [:]
    func didWatch(_ i: StoryItem, _ p: StorySession.Person) {
        lastShown[p.id] = i.pk
        #if DEBUG
        if testing { holding = known(i, p) || quiet.contains(i.pk) ? nil : (i, p); return }
        #endif
        let first = watched[i.pk] == nil
        if first { watched[i.pk] = i.takenAt; watchedFile.write(watched) }
        guard first, !quiet.contains(i.pk) else { return }
        // Already seen by Instagram's count: nothing to tell.
        if known(i, p) { return }
        holding = (i, p)
        rebuild()
    }
    /// The view of the story on screen. Instagram hears about it when you move on (or leave the app),
    /// so that the eye can still stop it.
    @Published private var holding: (item: StoryItem, person: StorySession.Person)?
    func letGo(except pk: String? = nil) {
        guard let h = holding, h.item.pk != pk else { return }
        holding = nil
        #if DEBUG
        if testing { Instagram.shared.log("TEST would tell \(h.item.pk)"); return }
        #endif
        tell(h.item, h.person)
    }
    private func known(_ i: StoryItem, _ p: StorySession.Person) -> Bool { i.takenAt <= seenUpTo(p.id) }
    /// Instagram's own count for someone, also for people who aren't in the row.
    private func seenUpTo(_ id: String) -> Int { max(people.first { $0.id == id }?.seen ?? 0, reels[id]?.seen ?? 0) }
    enum View { case willTell, wontTell, told }
    /// What the eye shows. Told can't be taken back, so then there's no eye.
    func view(_ i: StoryItem) -> View {
        if quiet.contains(i.pk) { return .wontTell }
        return holding?.item.pk == i.pk || Actions.shared.box.waiting("seen " + i.pk) ? .willTell : .told
    }
    func bringOver(_ o: [String: Obj]) {
        let now = Int(Date().timeIntervalSince1970)
        for v in (o["viewedIds"] ?? [:]).values { for pk in v as? [String] ?? [] where watched[pk] == nil { watched[pk] = now } }
        watchedFile.write(watched)
        rebuild()
    }
    private func tell(_ i: StoryItem, _ p: StorySession.Person) {
        Actions.shared.add(.storySeen(reelId: p.id, pk: i.pk, ownerId: p.user.id, takenAt: i.takenAt, seenAt: Int(Date().timeIntervalSince1970)))
    }
    /// The eye: don't tell Instagram about this view, or do after all. Says how it is now.
    func toggleQuiet(_ i: StoryItem, _ p: StorySession.Person) -> View {
        switch view(i) {
        case .told: return .told
        case .wontTell: quiet.remove(i.pk); holding = (i, p)
        case .willTell:
            if holding?.item.pk == i.pk { holding = nil }
            else if !Actions.shared.box.cancel(slot: "seen " + i.pk) { return .told }
            quiet.insert(i.pk)
        }
        quietFile.write(quiet)
        keepGuests()
        rebuild()
        return view(i)
    }
    func finished(_ a: Action) { if case let .storySeen(_, pk, _, _, _) = a { library.forget([pk]) } }

    func isLiked(_ i: StoryItem) -> Bool { likes[i.pk] ?? Actions.shared.box.pending("storylike " + i.pk)?.on ?? i.liked }
    @Published private var likes: [String: Bool] = [:]
    func setLike(_ i: StoryItem, _ on: Bool) {
        likes[i.pk] = on
        remember(i.pk, on)
        if on { Haptic.like() }
        Actions.shared.add(.storyLike(pk: i.pk, liked: on))
    }
    func likeRefused(_ pk: String, _ on: Bool) {
        likes[pk] = !on
        remember(pk, !on)
        Haptic.failed()
        let who = reels.values.first { $0.items.contains { $0.pk == pk } }.map { "@\($0.user.username)'s story" } ?? "that story"
        Actions.shared.say(on ? "Like not sent to \(who). Try again" : "\(who) is still liked. Try again")
    }
    /// So the heart is right after a restart too.
    private func remember(_ pk: String, _ on: Bool) {
        for (id, r) in reels { if let n = r.items.firstIndex(where: { $0.pk == pk }) { reels[id]?.items[n].liked = on; keep(); return } }
    }

    /// A sitting that starts with someone in the row. Offline (or for someone saved): the saved ones.
    /// back: came to them by going back, so it starts at the story of theirs you saw last.
    func session(from id: String, in items: [RowItem], back: Bool = false) -> StorySession? {
        let seen = Set(watched.keys).subtracting(quiet)
        let off = Signal.shared.offline
        let savedNames = Set(library.people.map(\.user.username))
        let start = items.first { $0.id == id }
        let startSaved = start?.saved ?? false
        var list: [StorySession.Person] = []
        var on = false
        for r in items {
            if r.id == id { on = true }
            guard on else { continue }
            // Up to the next stack, which has its own viewer.
            guard case .person(let p) = r.kind else { break }
            let isSaved = savedNames.contains(p.user.username)
            if off || startSaved { guard isSaved else { continue } }
            // Started on someone unseen: only unseen people follow, as in Instagram.
            else if r.id != id, start?.unseen == true, !r.unseen { continue }
            if off || startSaved, isSaved, let s = library.person(p.user.username) {
                list.append(.init(id: s.id, user: s.user, items: s.stories.map(\.item)))
            } else {
                list.append(.init(id: p.id, user: p.user, items: reels[p.id].flatMap { ($0.items.last?.takenAt ?? 0) >= p.latest ? $0.items : nil }))
            }
        }
        guard !list.isEmpty else { return nil }
        // Seen in Instagram's own app counts for where to start.
        var known = seen
        for p in list { if let r = people.first(where: { $0.id == p.id }) { for i in p.items ?? [] where i.takenAt <= r.seen && !quiet.contains(i.pk) { known.insert(i.pk) } } }
        // Hidden ones count here: you did see them.
        var last = lastShown
        for p in list where last[p.id] == nil { last[p.id] = p.items?.last { known.contains($0.pk) || isWatched($0.pk) }?.pk }
        return StorySession(people: list, start: list.first?.id, watched: known, last: last, back: back)
    }
    func reel(_ id: String) async -> (items: [StoryItem], seen: Set<String>)? {
        if reels[id] == nil || (reels[id]?.items.last?.takenAt ?? 0) < (people.first { $0.id == id }?.latest ?? 0) { guard await getReels([id]) else { return nil } }
        guard let r = reels[id] else { return ([], []) }
        let upTo = seenUpTo(id)
        return (r.items, Set(r.items.filter { ($0.takenAt <= upTo || isWatched($0.pk)) && !quiet.contains($0.pk) }.map(\.pk)))
    }

    /// Ids of people whose story was opened from a page, by username. They needn't be in the row.
    /// Kept while a story of theirs is hidden, so its ring stays red after a restart too.
    private var guests: [String: String] = [:]
    private let guestFile = JSONFile<[String: String]>(Places.file("guests.json"))
    private func keepGuests() {
        guestFile.write(guests.filter { g in reels[g.value]?.items.contains { quiet.contains($0.pk) } ?? false })
        keep()
    }
    enum GuestError: Error { case noSignal, gone }
    /// Someone's story opened from a profile, search, a chat...: the same stories and the same marks as
    /// in the row. pk: one story in particular.
    func guest(_ name: String, pk: String?) async throws -> StorySession {
        var id = people.first { $0.user.username == name }?.id ?? guests[name]
        if id == nil {
            do { id = try await HomeStore.shared.idOf(name) } catch { throw GuestError.noSignal }
        }
        guard let id else { throw GuestError.gone }
        guests[name] = id
        // Always the newest: asking isn't a view.
        let r = await getReels([id])
        guard let all = reels[id], !all.items.isEmpty else { throw r ? GuestError.gone : GuestError.noSignal }
        guard let now = await reel(id) else { throw GuestError.noSignal }
        var s = StorySession(people: [.init(id: id, user: all.user, items: now.items)], start: id, watched: now.seen)
        if let pk { s.go(to: pk) }
        return s
    }
    /// How someone's ring should look on Instagram's own pages: nil if nothing was watched here.
    func ring(_ name: String) -> Bool? {
        guard let id = people.first(where: { $0.user.username == name })?.id ?? guests[name], let r = reels[id], !r.items.isEmpty else { return nil }
        if r.items.contains(where: { quiet.contains($0.pk) }) { return true }
        guard r.items.contains(where: { isWatched($0.pk) }) else { return nil }
        let upTo = seenUpTo(id)
        return !(r.items.last.map { $0.takenAt <= upTo || isWatched($0.pk) } ?? false || r.items.allSatisfy { $0.takenAt <= upTo || isWatched($0.pk) })
    }
    /// Whether that ring is a Close Friends one.
    func ringIsClose(_ name: String) -> Bool {
        guard let id = people.first(where: { $0.user.username == name })?.id ?? guests[name], let r = reels[id] else { return false }
        let upTo = seenUpTo(id)
        return r.items.contains { $0.closeFriends == true && (quiet.contains($0.pk) || $0.takenAt > upTo && !isWatched($0.pk)) }
    }
    func openedStack(_ s: Stack) { letGo(); opened[s.code] = s.members.map(\.username); openedFile.write(opened) }

    func viewerOpened() { guard !viewing else { return }; viewing = true; library.viewerOpened() }
    func viewerClosed() {
        viewing = false
        letGo()
        #if DEBUG
        let wasTesting = testing
        testing = false
        if wasTesting { quiet.formIntersection(watched.keys); quietFile.write(quiet) }
        #endif
        library.viewerClosed(waiting: unsent)
        tidy()
        rebuild()
    }
    /// Online: stories watched without telling Instagram go too.
    func tidy() {
        guard !Signal.shared.offline, !quiet.isEmpty else { return }
        library.forget(quiet)
    }

    // MARK: Load offline stories

    var savedCount: Int { library.people.count }

    func buttonTapped() -> String? {
        if Signal.shared.offline { return row.items.first { $0.saved }?.id }
        if finding || library.downloading { return nil }
        if savedCount > 0 { library.clear(except: unsent); return nil }
        Task { await saveStories() }
        return nil
    }
    private func saveStories() async {
        finding = true; problem = nil; rebuild()
        await refresh()
        while gettingReels || !asking.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
        await fillReels()
        let list = facts.toSave()
        finding = false
        if people.isEmpty || (list.isEmpty && Signal.shared.offline) { return fail("Couldn't load stories") }
        if list.isEmpty { return fail("No new photo stories") }
        library.plan(list)
        await resume()
    }
    private func fail(_ s: String) {
        problem = s; rebuild()
        Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if problem == s { problem = nil } }
    }
    func resume() async {
        guard AppSettings.shared.isOn("offlineStories"), !Signal.shared.offline else { return }
        Task { await keepPictures() }
        await library.run { address in
            guard let u = URL(string: address) else { return .gone }
            var r = URLRequest(url: u); r.timeoutInterval = 20
            guard let (d, a) = try? await URLSession.shared.data(for: r) else {
                await Signal.shared.gotNothing()
                return .noSignal
            }
            return (a as? HTTPURLResponse)?.statusCode == 200 && !d.isEmpty ? .data(d) : .gone
        }
    }
    func settingsChanged() { if !AppSettings.shared.isOn("offlineStories"), savedCount > 0 || !library.todo.isEmpty { library.clear(except: unsent) }; rebuild() }

    /// Swiped away in the app switcher: saved stories go, except views Instagram hasn't heard of.
    func quitting() { library.clear(except: unsent); library.saveNow() }
    func signalChanged() {
        rebuild()
        guard !Signal.shared.offline else { return }
        tidy()
        Task { await resume() }
        if !loaded { Task { await refresh(); await fillReels() } }
    }
}
