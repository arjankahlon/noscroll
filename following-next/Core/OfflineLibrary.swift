import Foundation

/// Stories saved on the phone, and the ones still to download.
@MainActor
final class OfflineLibrary {
    struct Saved: Codable, Equatable { let item: StoryItem; let file: String }
    struct Person: Codable, Equatable, Identifiable { let id: String; let user: Account; var picFile: String?; var stories: [Saved] }
    struct Todo: Codable, Equatable { let reelId: String; let user: Account; let item: StoryItem }
    private struct Contents: Codable { var people: [Person] = []; var todo: [Todo] = [] }
    enum Fetched { case data(Data), gone, noSignal }

    private var box: Contents
    private let index: JSONFile<Contents>
    let folder: URL
    private(set) var downloading = false
    private(set) var progress: (done: Int, total: Int)?
    private(set) var planned: Set<String> = []
    private var viewing = false
    private var toForget: Set<String> = []
    private var clearWhenDone = false
    /// Bumped by "clear", so a download still arriving is thrown away.
    private var generation = 0
    var changed: () -> Void = {}

    var people: [Person] { box.people }
    var todo: [Todo] { box.todo }
    var isEmpty: Bool { box.people.isEmpty }

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        index = JSONFile(folder.appendingPathComponent("index.json"))
        box = index.read() ?? Contents()
        // A file that went missing is no longer saved.
        for i in box.people.indices { box.people[i].stories.removeAll { !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.file).path) } }
        box.people.removeAll { $0.stories.isEmpty }
    }

    func person(_ username: String) -> Person? { box.people.first { $0.user.username == username } }
    func file(_ pk: String) -> URL? {
        for p in box.people { if let s = p.stories.first(where: { $0.item.pk == pk }) { return folder.appendingPathComponent(s.file) } }
        return nil
    }
    func picture(_ username: String) -> URL? { person(username)?.picFile.map { folder.appendingPathComponent($0) } }

    // MARK: Downloading

    /// Photos first, then shared posts, then videos (the big ones).
    func plan(_ list: [(reel: Reel, items: [StoryItem])]) {
        let have = Set(box.people.flatMap { $0.stories.map(\.item.pk) } + box.todo.map(\.item.pk))
        var all = box.todo
        for r in list { all += r.items.filter { !have.contains($0.pk) }.map { Todo(reelId: r.reel.id, user: r.reel.user, item: $0) } }
        func rank(_ t: Todo) -> Int { t.item.isVideo ? 2 : t.item.isShare ? 1 : 0 }
        box.todo = (0...2).flatMap { k in all.filter { rank($0) == k } }
        planned = Set(box.todo.map(\.user.username))
        save()
    }

    /// Downloads what's waiting, one at a time; each can be watched as soon as it's in. Stops on no
    /// signal (the rest waits) and picks up where it left off next time.
    func run(now: @escaping () -> Date = Date.init, fetch: (String) async -> Fetched) async {
        guard !downloading, !box.todo.isEmpty else { return }
        downloading = true
        planned = Set(box.todo.map(\.user.username))
        let total = Set(box.todo.map(\.reelId)).count
        progress = (0, total)
        changed()
        let mine = generation
        defer { downloading = false; progress = nil; planned = []; changed() }
        while mine == generation, let t = box.todo.first {
            let t0 = Int(now().timeIntervalSince1970)
            var kept: Data?
            if t.item.expiresAt == 0 || t.item.expiresAt > t0 {
                switch await fetch(t.item.videoURL ?? t.item.imageURL) {
                case .noSignal: return
                case .gone: break
                case .data(let d): kept = d
                }
            }
            guard mine == generation else { return }
            if let kept {
                let name = t.item.pk + (t.item.isVideo ? ".mp4" : ".jpg")
                let url = folder.appendingPathComponent(name)
                let ok = await Task.detached { (try? kept.write(to: url, options: .atomic)) != nil }.value
                guard mine == generation else { try? FileManager.default.removeItem(at: url); return }
                if ok {
                    var pic = box.people.first { $0.id == t.reelId }?.picFile
                    if pic == nil, !t.user.picURL.isEmpty, case .data(let d) = await fetch(t.user.picURL), mine == generation {
                        let n = "pic_\(t.user.id).jpg"
                        if (try? d.write(to: folder.appendingPathComponent(n), options: .atomic)) != nil { pic = n }
                    }
                    guard mine == generation else { try? FileManager.default.removeItem(at: url); return }
                    insert(Saved(item: t.item, file: name), for: t, pic: pic)
                }
            }
            box.todo.removeAll { $0.item.pk == t.item.pk }
            progress = (total - Set(box.todo.map(\.reelId)).count, total)
            save()
        }
    }

    private func insert(_ s: Saved, for t: Todo, pic: String?) {
        let i: Int
        if let found = box.people.firstIndex(where: { $0.id == t.reelId }) { i = found } else {
            box.people.append(Person(id: t.reelId, user: t.user, picFile: nil, stories: []))
            i = box.people.count - 1
        }
        box.people[i].picFile = pic ?? box.people[i].picFile
        guard !box.people[i].stories.contains(where: { $0.item.pk == s.item.pk }) else { return }
        box.people[i].stories.append(s)
        box.people[i].stories.sort { $0.item.takenAt < $1.item.takenAt }
    }

    // MARK: Forgetting

    /// While the viewer is open nothing is deleted; it's done when it closes.
    func viewerOpened() { viewing = true }
    func viewerClosed(waiting: Set<String> = []) {
        viewing = false
        let gone = toForget
        toForget = []
        if clearWhenDone { clearWhenDone = false; clear(except: waiting) }
        forget(gone)
    }

    func forget(_ pks: Set<String>) {
        guard !pks.isEmpty else { return }
        if viewing { toForget.formUnion(pks); return }
        remove { pks.contains($0.item.pk) }
    }
    func dropExpired(now: Date = Date()) {
        let t = Int(now.timeIntervalSince1970)
        forget(Set(box.people.flatMap(\.stories).filter { $0.item.expiresAt > 0 && $0.item.expiresAt < t }.map(\.item.pk)))
    }
    /// Seen some other way (another phone): everything of theirs up to that time.
    func seenElsewhere(_ times: [String: Int], waiting: Set<String>) {
        forget(Set(box.people.flatMap { p in p.stories.filter { $0.item.takenAt <= times[p.id] ?? 0 && !waiting.contains($0.item.pk) }.map(\.item.pk) }))
    }
    /// Everything, except stories Instagram hasn't been told about yet.
    func clear(except waiting: Set<String>) {
        generation += 1
        box.todo = []
        if viewing { clearWhenDone = true; save(); return }
        remove { !waiting.contains($0.item.pk) }
    }
    private func remove(_ gone: (Saved) -> Bool) {
        for i in box.people.indices {
            for s in box.people[i].stories where gone(s) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(s.file)) }
            box.people[i].stories.removeAll(where: gone)
        }
        for p in box.people where p.stories.isEmpty { if let f = p.picFile { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f)) } }
        box.people.removeAll { $0.stories.isEmpty }
        save()
    }
    private func save() { index.write(box); changed() }
    func saveNow() { index.writeNow(box) }
}
