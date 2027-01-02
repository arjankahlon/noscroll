#if DEBUG
import Foundation

/// Debug builds only: commands from the Mac (dbg.sh). Never in the GitHub build.
@MainActor
enum DebugHooks {
    private static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static func start() {
        let began = Date()
        // Anything that holds the screen up for more than a quarter second is worth knowing about.
        Task.detached {
            while true {
                let t = Date()
                await MainActor.run {}
                let d = Date().timeIntervalSince(t)
                if d > 0.25 { NSLog("[following] HELD UP %.0f ms", d * 1000) }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        Task {
            while !HomeStore.shared.feed.ready { try? await Task.sleep(nanoseconds: 20_000_000); if HomeStore.shared.feed.failed { break } }
            NSLog("[following] FEED READY %.0f ms", Date().timeIntervalSince(began) * 1000)
        }
        Task {
            while !StoryStore.shared.loaded { try? await Task.sleep(nanoseconds: 20_000_000) }
            NSLog("[following] ROW READY %.0f ms", Date().timeIntervalSince(began) * 1000)
        }
        Task {
            let f = docs.appendingPathComponent("cmd.txt")
            while true {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard let c = try? String(contentsOf: f, encoding: .utf8) else { continue }
                try? FileManager.default.removeItem(at: f)
                let r = await run(c.trimmingCharacters(in: .whitespacesAndNewlines))
                try? r.write(to: docs.appendingPathComponent("cmd.out"), atomically: true, encoding: .utf8)
            }
        }
    }
    private static func run(_ c: String) async -> String {
        let p = c.split(separator: " ", maxSplits: 1).map(String.init), a = p.count > 1 ? p[1] : ""
        switch p.first {
        case "offline": Signal.shared.forced = a == "on"; return "ok"
        case "open": Nav.shared.open(a); return "ok"
        // openat <seconds> <path>: a page whose video goes on from there, at 2×.
        case "openat": let q = a.split(separator: " ").map(String.init); if q.count == 2 { Nav.shared.open(q[1], at: Double(q[0]), fast: true) }; return "ok"
        case "tab": Nav.shared.tab = Tab(rawValue: a) ?? .home; return "ok"
        case "settings": Nav.shared.showSettings = true; return "ok"
        case "close": Nav.shared.closeAll(); Nav.shared.showSettings = false; Guide.shared.show = false; return "ok"
        case "story": StoryStore.shared.testing = true; let r = StoryStore.shared.row.items; if let i = Int(a) ?? r.firstIndex(where: { if case .person(let p) = $0.kind { return p.user.username == a }; return false }), r.indices.contains(i) { Nav.shared.open(r[i]) }; return "ok"
        // guest <username> [pk]: a story as if from their profile. testing: the next one opened by a tap marks nothing.
        case "guest": StoryStore.shared.testing = true; let q = a.split(separator: " ").map(String.init); if let n = q.first { Nav.shared.openStory(n, pk: q.count > 1 ? q[1] : nil) }; return "ok"
        case "testing": StoryStore.shared.testing = true; return "ok"
        case "stack": StoryStore.shared.testing = true; if let r = StoryStore.shared.row.items.first(where: { if case .stack(let g) = $0.kind { return g.members.count >= (Int(a) ?? 1) }; return false }) { Nav.shared.open(r) }; return "ok"
        case "repost": if let r = StoryStore.shared.row.items.first(where: { $0.mark == .repost && $0.unseen }) { Nav.shared.open(r) }; return "ok"
        case "feed": HomeStore.shared.show(FeedMode(rawValue: a) ?? .friends); return "ok"
        case "posts": let f = HomeStore.shared.feed; return (f.fresh + f.earlier).map { "\($0.code) \($0.user.username) \($0.media.filter { $0.videoURL != nil }.count)v/\($0.media.count)" }.joined(separator: ", ")
        // Really saves (private, undone with "unsave"): the one thing a debug copy can be told to send.
        case "save", "unsave":
            do { let o = try await DryRun.$off.withValue(true) { try await Instagram.shared.ask(p[0] == "save" ? .save : .unsave, ["input": ["client_mutation_id": "7", "media_id": a]]) }; return JSONText.string(o) } catch { return "\(error)" }
        // mutestory|unmute <username>: really (private, undone with the other). muted: what Instagram says.
        case "muted": return "\(String(describing: await HomeStore.shared.muted(a)))"
        case "mutestory", "unmute":
            guard let now = await HomeStore.shared.muted(a) else { return "no answer" }
            return await DryRun.$off.withValue(true) { p[0] == "unmute" ? "\(await HomeStore.shared.unmute(now))" : "\(await HomeStore.shared.mute(Account(id: now.id, username: a), posts: false, story: true))" }
        case "captions": return HomeStore.shared.feeds.values.flatMap { $0.fresh + $0.earlier }.map { "\($0.user.username) \($0.code.prefix(11)) per photo: \($0.captionPerPhoto) \($0.media.map { $0.caption ?? "-" })" }.joined(separator: "\n")
        // who: how many are in the row, and any named here. reel <id>: what Instagram says someone has up.
        case "who": let s = StoryStore.shared; return "row \(s.people.count), seen last \(s.people.suffix(5).map { "\($0.user.username) \($0.seen >= $0.latest)" }), " + s.people.filter { !a.isEmpty && $0.user.username.contains(a) }.map { "\($0.user.username) seen=\($0.seen) latest=\($0.latest)" }.joined(separator: ", ")
        case "everyone": Task { await StoryStore.shared.findEveryone(now: true) }; return "ok"
        case "reel": guard let o = try? await Instagram.shared.ask(.reels, ["reel_ids_arr": [a], "is_highlight": false, "media_id": NSNull()]) else { return "no answer" }; return (Reel.list(o) ?? []).map { "\($0.user.username) seen=\($0.seen) \($0.items.map(\.takenAt))" }.joined()
        case "greens": return StoryStore.shared.greens
        case "goto": Nav.shared.scrollTo = a; return "ok"
        case "block": usleep(600_000); return "ok"
        case "guide": Guide.shared.show = true; return "ok"
        // Where Instagram says the tags and the shared post are on someone's stories. Asking isn't a view.
        case "spots":
            guard let r = StoryStore.shared.people.first(where: { $0.user.username == a }) else { return "nobody" }
            guard let o = try? await Instagram.shared.ask(.reels, ["reel_ids_arr": [r.id], "is_highlight": false, "media_id": NSNull()]) else { return "no answer" }
            func find(_ v: Any) -> [Obj] {
                if let d = v as? Obj { return (d["reel_mentions"] != nil || d["story_feed_media"] != nil ? [d] : []) + d.values.flatMap(find) }
                return (v as? [Any])?.flatMap(find) ?? []
            }
            return JSONText.string(["items": find(o).map { m in
                Dictionary(uniqueKeysWithValues: ["pk", "original_width", "original_height", "media_type", "reel_mentions", "story_feed_media", "story_bloks_stickers"].compactMap { k in m[k].map { (k, $0) } })
            }] as Obj)
        // refuse on|off: likes are turned down, as when Instagram changes how it wants to be asked.
        case "refuse": UserDefaults.standard.set(a == "on", forKey: "debug.refuse"); return "ok"
        case "raw":
            guard let r = StoryStore.shared.people.first(where: { $0.user.username == a }) else { return "nobody" }
            guard let o = try? await Instagram.shared.ask(.reels, ["reel_ids_arr": [r.id], "is_highlight": false, "media_id": NSNull()]) else { return "no answer" }
            let i = o.obj("data")?.obj("xdt_api__v1__feed__reels_media")?.arr("reels_media").first?.arr("items") ?? []
            return i.map { m in m.keys.sorted().filter { $0.hasPrefix("story_") || $0.contains("poll") || $0 == "audience" }.map { "\($0)=\(String(JSONText.string(["v": m[$0]!]).prefix(700)))" }.joined(separator: "\n") }.joined(separator: "\n----\n")
        case "actor": return Instagram.shared.actorNow
        case "learn": return await Instagram.shared.testLearning()
        case "eval":
            let q = a.split(separator: " ", maxSplits: 1).map(String.init)
            guard q.count == 2, let w = q[0] == "over" ? Nav.shared.page?.web : Tab(rawValue: q[0]).flatMap({ Nav.shared.tabs[$0]?.web }) else { return "no page" }
            do { return String(describing: try await w.evaluateJavaScript(q[1]) ?? "nil") } catch { return "error \(error)" }
        default:
            let s = StoryStore.shared, h = HomeStore.shared, f = h.feed
            let items = s.row.items
            var o: Obj = [:]
            o["signedIn"] = "\(Instagram.shared.signIn)"
            o["offline"] = Signal.shared.offline
            o["gentle"] = Signal.shared.gentle
            o["counter"] = s.counter
            o["row"] = items.count
            o["stacks"] = items.filter { if case .stack = $0.kind { return true }; return false }.count
            o["repostMarks"] = items.filter { $0.mark == .repost }.count
            o["videoMarks"] = items.filter { $0.mark == .video }.count
            o["redMarks"] = items.filter(\.red).count
            o["saved"] = s.savedCount
            o["todo"] = s.library.todo.count
            o["outbox"] = Actions.shared.box.entries.count
            o["feed"] = h.mode.rawValue
            o["fresh"] = f.fresh.count
            o["earlier"] = f.earlier.count
            o["footer"] = "\(f.footer)"
            o["folded"] = f.folded
            o["bios"] = h.profiles.count
            o["badge"] = Nav.shared.badge
            var pages: [String: String] = [:]
            for (t, w) in Nav.shared.tabs { pages[t.rawValue] = "\(w.state) \(w.path)" }
            o["pages"] = pages
            o["feeds"] = HomeStore.shared.feeds.map { "\($0.key) \($0.value.fresh.count)+\($0.value.earlier.count)" }.sorted().joined(separator: ", ")
            o["spare"] = Nav.shared.spare.map { "\($0.state)" } ?? "none"
            o["over"] = Nav.shared.page.map { "\($0.state) \($0.path)" } ?? ""
            o["layers"] = Nav.shared.over.count
            o["viewer"] = Nav.shared.viewer != nil
            return JSONText.string(o)
        }
    }
}
#endif
