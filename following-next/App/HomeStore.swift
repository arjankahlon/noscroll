import SwiftUI

/// The Home feeds: loading, likes, saves, mutes and bios.
@MainActor
final class HomeStore: ObservableObject {
    static let shared = HomeStore()
    @Published private(set) var feeds: [FeedMode: Feed] = [:]
    @Published var mode: FeedMode
    @Published private(set) var refreshing = false
    @Published private(set) var profiles: [String: ProfileInfo] = [:]
    @Published private(set) var bios = BioRules()
    /// A saved post Instagram's feed doesn't say is saved.
    private var saved: [String: Bool] = [:]
    private var loading: Set<FeedMode> = []
    /// Asked for more while a page was on its way.
    private var again: Set<FeedMode> = []
    private var generation = 0

    private var seen: [String: Double]
    private let seenFile = JSONFile<[String: Double]>(Places.file("seen-posts.json"))
    private let profileFile = JSONFile<[String: ProfileInfo]>(Places.file("profiles.json"))
    private struct BioChoices: Codable { var hidden: Set<String> = []; var shown: Set<String> = [] }
    private let bioFile = JSONFile<BioChoices>(Places.file("bios.json"))
    private var wanted: [Account] = []
    private var asked: Set<String> = []
    private var asking = false

    private init() {
        mode = FeedMode(rawValue: AppSettings.shared.startFeed) ?? .friends
        let old = Date().timeIntervalSince1970 - 14 * 86400
        seen = (seenFile.read() ?? [:]).filter { $0.value > old }
        profiles = (profileFile.read() ?? [:]).filter { $0.value.at.timeIntervalSinceNow > -7 * 86400 }
        let b = bioFile.read() ?? BioChoices()
        bios.hidden = b.hidden; bios.shown = b.shown
        readSettings()
    }
    var feed: Feed { feeds[mode] ?? Feed(mode: mode, hideLiked: AppSettings.shared.isOn("hideLikedEarlier")) }

    func readSettings() {
        let s = AppSettings.shared
        bios.on = s.isOn("bios"); bios.publicOn = s.isOn("bioPublic"); bios.limit = s.bioLimit
        if !s.enabledFeeds.contains(mode.rawValue) { mode = FeedMode(rawValue: s.startFeed) ?? .friends }
    }
    func settingsChanged() { readSettings(); feeds = [:]; generation += 1; loadMore() }

    // MARK: Loading

    func show(_ m: FeedMode) { guard m != mode else { return }; mode = m; Haptic.tap(); if feed.isEmpty { loadMore() } }

    /// Asks again from the top; what's on screen stays until the new posts are in.
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        var f = Feed(mode: mode, hideLiked: AppSettings.shared.isOn("hideLikedEarlier"))
        let m = mode
        generation += 1
        let mine = generation
        while !f.ready, let n = f.need, mine == generation {
            do { f.add(try await page(n, first: 4), for: n, wasSeen: wasSeen) } catch {
                // Nothing came: keep what's there.
                if feeds[m]?.isEmpty ?? true { f.fail(); feeds[m] = f } else if case IGError.noSignal = error { Actions.shared.say("No signal") }
                return
            }
        }
        guard mine == generation else { return }
        feeds = [m: f]
        wantBios(f.fresh)
        Task { preload() }   // once this refresh is over
    }

    /// The first posts of the feed you're not on (Friends or Following), so switching is instant.
    private func preload() {
        let other: FeedMode = mode == .friends ? .following : .friends
        guard !Signal.shared.gentle, !Signal.shared.offline, feeds[other] == nil, AppSettings.shared.enabledFeeds.contains(other.rawValue) else { return }
        loadMore(other)
    }

    /// The next page, if there's more to show. Safe to call as often as you like.
    func loadMore(_ which: FeedMode? = nil) {
        let m = which ?? mode
        if feeds[m] == nil { feeds[m] = Feed(mode: m, hideLiked: AppSettings.shared.isOn("hideLikedEarlier")) }
        guard !refreshing, feeds[m]?.need != nil else { return }
        guard loading.insert(m).inserted else { again.insert(m); return }
        again.remove(m)
        let mine = generation
        Task {
            defer { loading.remove(m) }
            // Pages with nothing for this feed are followed by the next one at once.
            while mine == generation, let n = feeds[m]?.need {
                let before = count(m), was = feeds[m]?.caughtUp
                do {
                    let p = try await page(n, first: n.cursor == nil && before == 0 ? 4 : 8)
                    guard mine == generation else { break }
                    feeds[m]?.add(p, for: n, wasSeen: wasSeen)
                } catch {
                    guard mine == generation else { break }
                    if case IGError.signedOut = error { break }
                    // One loaded ahead of time starts over when you switch to it.
                    if m == mode { feeds[m]?.fail() } else { feeds[m] = nil }
                    break
                }
                if count(m) > before + 1 || (count(m) > before && feeds[m]?.caughtUp != was) { break }
            }
            if let f = feeds[m] { wantBios(f.fresh + f.earlier) }
            if mine == generation, m == mode, feeds[m]?.ready ?? false { preload() }
            // Settings changed or a refresh started meanwhile: that one's own load.
            if mine != generation, feeds[mode]?.isEmpty ?? true { loading.remove(m); loadMore() }
            else if again.remove(m) != nil, feeds[m]?.failed == false { loading.remove(m); loadMore(m) }
        }
    }
    private func count(_ m: FeedMode) -> Int { (feeds[m]?.fresh.count ?? 0) + (feeds[m]?.earlier.count ?? 0) }

    private static let device: String = {
        if let d = UserDefaults.standard.string(forKey: "next.device") { return d }
        let d = UUID().uuidString; UserDefaults.standard.set(d, forKey: "next.device"); return d
    }()

    private func page(_ n: Feed.Need, first: Int) async throws -> FeedPage {
        var data: Obj = ["device_id": Self.device, "is_async_ads_double_request": "0", "is_async_ads_in_headload_enabled": "0",
                         "is_async_ads_rti": "0", "rti_delivery_backend": "0"]
        if n.source == .following { data["pagination_source"] = "following" }
        let o = try await Instagram.shared.ask(.feed, ["data": data, "first": first, "variant": n.source.rawValue,
                                                       "after": n.cursor as Any? ?? NSNull(), "before": NSNull()])
        guard var p = await Self.read(o) else { throw IGError.refused("not a feed") }
        for i in p.posts.indices {
            let pk = p.posts[i].pk
            if case let .postLike(_, on, _)? = Actions.shared.box.pending("like " + pk) { p.posts[i].liked = on }
            if let s = saved[pk] { p.posts[i].saved = s }
        }
        return p
    }
    nonisolated private static func read(_ o: Obj) async -> FeedPage? { FeedPage(answer: o) }

    private func wasSeen(_ p: Post) -> Bool { seen[p.code] != nil || p.seenOnInstagram || p.liked }
    /// On screen for about a second.
    func saw(_ p: Post) {
        guard seen[p.code] == nil else { return }
        seen[p.code] = Date().timeIntervalSince1970
        seenFile.write(seen)
    }
    func unfold() { feeds[mode]?.unfold(); loadMore() }
    func retry() { feeds[mode]?.retry(); loadMore() }
    func nudge() { feeds[mode]?.nudge(); loadMore() }
    func signalReturned() { if feeds[mode]?.failed ?? true { retry() } }

    // MARK: Doing things

    private func change(_ code: String, _ f: (inout Post) -> Void) { for m in feeds.keys { feeds[m]?.update(code, f) } }

    func setLike(_ p: Post, _ on: Bool) {
        guard p.liked != on else { return }
        change(p.code) { $0.liked = on; if let n = $0.likeCount { $0.likeCount = max(0, n + (on ? 1 : -1)) } }
        if on { Haptic.like() }
        Actions.shared.add(.postLike(pk: p.pk, liked: on, token: p.token))
    }
    func setSaved(_ p: Post, _ on: Bool) {
        saved[p.pk] = on
        change(p.code) { $0.saved = on }
        Actions.shared.add(.postSave(pk: p.pk, saved: on))
    }
    /// Instagram turned one down: put it back how it was, and say so.
    func refused(_ a: Action) {
        guard let f = feeds.values.flatMap({ $0.fresh + $0.earlier }) as [Post]? else { return }
        switch a {
        case let .postLike(pk, on, _):
            if let p = f.first(where: { $0.pk == pk }) { change(p.code) { $0.liked = !on; if let n = $0.likeCount { $0.likeCount = max(0, n + (on ? -1 : 1)) } } }
            Haptic.failed()
            Actions.shared.say(on ? "That like didn't go through. Try again" : "That post is still liked. Try again")
        case let .postSave(pk, on):
            saved[pk] = !on
            if let p = f.first(where: { $0.pk == pk }) { change(p.code) { $0.saved = !on } }
            Actions.shared.say("Couldn't save that post")
        default: break
        }
    }

    func mute(_ u: Account, posts: Bool = true, story: Bool = false) async -> Bool {
        var f: [String: String] = [:]
        if posts { f["target_posts_author_id"] = u.id }
        if story { f["target_reel_author_id"] = u.id }
        guard (try? await Instagram.shared.post("/api/v1/friendships/mute_posts_or_story_from_follow/", f)) != nil else { return false }
        if posts { drop(u.id) }
        if story { StoryStore.shared.drop(u.id) }
        AppSettings.shared.setMuted(id: u.id, username: u.username, muted: true)
        return true
    }
    func unmute(_ id: String) async -> Bool {
        (try? await Instagram.shared.post("/api/v1/friendships/unmute_posts_or_story_from_follow/", ["target_posts_author_id": id, "target_reel_author_id": id])) != nil
    }
    /// Someone's number, from their profile page. nil: there's no such profile.
    func idOf(_ username: String) async throws -> String? {
        let html = try await Instagram.shared.page("/" + (username.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "._"))) ?? "") + "/")
        return Instagram.match(#""page_id":"profilePage_(\d+)""#, html) ?? Instagram.match(#""profile_id":"(\d+)""#, html)
    }
    func mute(username: String, posts: Bool, story: Bool) async -> Bool {
        guard let id = try? await idOf(username) else { return false }
        return await mute(Account(id: id, username: username), posts: posts, story: story)
    }
    func unfollow(_ u: Account) async -> Bool {
        guard (try? await Instagram.shared.post("/api/v1/friendships/destroy/\(u.id)/", ["user_id": u.id])) != nil else { return false }
        drop(u.id)
        return true
    }
    func drop(_ id: String) { for m in feeds.keys { feeds[m]?.remove(author: id) } }

    // MARK: Bios

    func bio(_ u: Account) -> String? { bios.line(u, profiles[u.id]) }
    func bioIfShown(_ u: Account) -> String? { bios.line(u, profiles[u.id], forced: true) }
    func setBio(_ u: Account, hidden: Bool) {
        if hidden { bios.hidden.insert(u.id); bios.shown.remove(u.id) } else { bios.hidden.remove(u.id); bios.shown.insert(u.id) }
        bioFile.write(BioChoices(hidden: bios.hidden, shown: bios.shown))
    }
    private func wantBios(_ posts: [Post]) {
        for p in posts where profiles[p.user.id] == nil && !p.user.id.isEmpty && asked.insert(p.user.id).inserted { wanted.append(p.user) }
        guard !asking, !wanted.isEmpty else { return }
        asking = true
        Task {
            var fails = 0
            while !wanted.isEmpty, fails < 4 {
                // The feed comes first on a weak signal.
                if Signal.shared.gentle || !loading.isEmpty { try? await Task.sleep(nanoseconds: Signal.shared.gentle ? 3_000_000_000 : 300_000_000) }
                let u = wanted.removeFirst()
                do {
                    let o = try await Instagram.shared.ask(.profile, ["id": u.id])
                    if let x = o.obj("data")?.obj("user"), let n = x.int("follower_count") {
                        profiles[u.id] = ProfileInfo(followers: n, bio: x.str("biography") ?? "", at: Date())
                        profileFile.write(profiles)
                    }
                    fails = 0
                } catch { fails += 1; asked.remove(u.id); try? await Task.sleep(nanoseconds: UInt64(fails) * 4_000_000_000) }
            }
            if fails >= 4 { for u in wanted { asked.remove(u.id) }; wanted = [] }
            asking = false
        }
    }
    /// From the first version of the app: posts already seen (ms), bios hidden or shown by hand (by id).
    func bringOver(_ o: [String: Obj]) {
        let old = Date().timeIntervalSince1970 - 14 * 86400
        for (code, v) in o["seen"] ?? [:] { if let t = (v as? NSNumber)?.doubleValue, t / 1000 > old, seen[code] == nil { seen[code] = t / 1000 } }
        bios.hidden.formUnion((o["hiddenBios"] ?? [:]).keys); bios.shown.formUnion((o["shownBios"] ?? [:]).keys)
        bios.shown.subtract(bios.hidden)
        seenFile.write(seen)
        bioFile.write(BioChoices(hidden: bios.hidden, shown: bios.shown))
    }
    func save() { seenFile.writeNow(seen) }
}
