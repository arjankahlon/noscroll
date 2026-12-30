import Foundation

/// Something you did that Instagram has to be told about.
enum Action: Codable, Equatable {
    case storySeen(reelId: String, pk: String, ownerId: String, takenAt: Int, seenAt: Int)
    case storyLike(pk: String, liked: Bool)
    /// key: one per message, so sending it again after a lost answer isn't a second message.
    case storyReply(mediaId: String, reelId: String, ownerId: String, text: String, key: String)
    case postLike(pk: String, liked: Bool, token: String)
    case postSave(pk: String, saved: Bool)

    /// Two actions with the same slot replace each other (like, then unlike).
    var slot: String {
        switch self {
        case .storySeen(_, let pk, _, _, _): return "seen " + pk
        case .storyLike(let pk, _): return "storylike " + pk
        case .storyReply(_, _, _, _, let key): return "reply " + key
        case .postLike(let pk, _, _): return "like " + pk
        case .postSave(let pk, _): return "save " + pk
        }
    }
    /// Shown as done the moment you tap, so if Instagram turns it down you should know at once: no
    /// second try later.
    var undoneAtOnce: Bool {
        switch self { case .storyLike, .postLike: return true; default: return false }
    }
    /// On or off, for the ones that can be undone.
    var on: Bool? {
        switch self {
        case .storyLike(_, let v), .postLike(_, let v, _), .postSave(_, let v): return v
        default: return nil
        }
    }
}

enum SendResult { case sent, noSignal, refused }

/// Kept on the phone and sent in order. No signal: everything waits. Refused: that one is dropped
/// after a second try (a like at once), so it never holds up the rest.
@MainActor
final class Outbox {
    struct Entry: Codable, Equatable { let id: UUID; let action: Action; var refusals = 0 }

    private(set) var entries: [Entry] = []
    private let file: JSONFile<[Entry]>
    private var running = false
    private var sendingNow: UUID?
    var send: (Action) async -> SendResult = { _ in .noSignal }
    /// Each action as it leaves: sent, or given up on.
    var finished: (Action, _ sent: Bool) -> Void = { _, _ in }
    var changed: () -> Void = {}

    init(file: URL) {
        self.file = JSONFile(file)
        entries = self.file.read() ?? []
    }
    var isEmpty: Bool { entries.isEmpty }

    func add(_ a: Action) {
        // One still waiting is replaced; if it was only undoing it, neither needs sending.
        if let i = entries.firstIndex(where: { $0.action.slot == a.slot && $0.id != sendingNow }) {
            let old = entries.remove(at: i).action
            let inFlight = entries.contains { $0.action.slot == a.slot }
            if let o = old.on, let n = a.on, o != n, !inFlight { save(); return }
        }
        entries.append(Entry(id: UUID(), action: a))
        save()
    }
    /// False if it's already on its way.
    @discardableResult
    func cancel(slot: String) -> Bool {
        let n = entries.count
        entries.removeAll { $0.action.slot == slot && $0.id != sendingNow }
        save()
        return entries.count < n
    }
    /// Still here, and not being sent this moment.
    func waiting(_ slot: String) -> Bool { entries.contains { $0.action.slot == slot && $0.id != sendingNow } }
    func pending(_ slot: String) -> Action? { entries.last { $0.action.slot == slot }?.action }

    func flush() async {
        guard !running else { return }
        running = true
        defer { running = false; sendingNow = nil }
        while let e = entries.first {
            sendingNow = e.id
            let r = await send(e.action)
            sendingNow = nil
            guard let i = entries.firstIndex(where: { $0.id == e.id }) else { continue }
            switch r {
            case .noSignal: return
            case .sent:
                entries.remove(at: i)
                save()
                finished(e.action, true)
            case .refused:
                // (Changed again meanwhile: the newer one speaks for it.)
                let newer = entries.contains { $0.id != e.id && $0.action.slot == e.action.slot }
                if newer || e.refusals >= 1 || e.action.undoneAtOnce {
                    entries.remove(at: i)
                    save()
                    if !newer { finished(e.action, false) }
                } else {
                    // Once more, after the others.
                    var again = entries.remove(at: i)
                    again.refusals += 1
                    entries.append(again)
                    save()
                }
            }
        }
    }
    private func save() { file.write(entries); changed() }
    func saveNow() { file.writeNow(entries) }
}
