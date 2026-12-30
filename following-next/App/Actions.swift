import Foundation
import UIKit
import BackgroundTasks

/// Everything you do that Instagram has to hear about goes through here: at once if there's signal,
/// else when it's back, also with the app in the background if iOS allows.
@MainActor
final class Actions: ObservableObject {
    static let shared = Actions()
    static let taskId = "com.arjankahlon.following.sync"
    let box = Outbox(file: Places.file("outbox.json"))
    /// A short message at the bottom of the screen.
    @Published var note: String?

    private init() {
        box.send = { a in
            do {
                switch a {
                case let .storySeen(reel, pk, owner, taken, at):
                    _ = try await Instagram.shared.ask(.storySeen, ["reelId": reel, "reelMediaId": pk, "reelMediaOwnerId": owner, "reelMediaTakenAt": taken, "viewSeenAt": at])
                case let .storyLike(pk, on):
                    _ = try await Instagram.shared.ask(on ? .storyLike : .storyUnlike, ["input": ["media_id": pk]])
                case let .storyReply(id, reel, owner, text, key):
                    // The story's own number: "number_owner" isn't accepted.
                    let media = String(id.prefix { $0 != "_" })
                    _ = try await Instagram.shared.ask(.storyReply, [
                        "data": ["is_shh_mode": false, "media_id": media, "reaction_emoji": NSNull(), "reel_id": reel, "sampled": false,
                                 "share_client_context": key, "text": ["sensitive_string_value": text]] as Obj,
                        "send_data": ["forwarded_from_thread_id": NSNull(), "is_forwarded_from_own_message": NSNull(), "offline_threading_id": key,
                                      "recipient_users": "[\"\(owner)\"]", "thread_id": NSNull()] as Obj])
                case let .postLike(pk, on, token):
                    var input: Obj = ["client_mutation_id": "\(Int.random(in: 1...9999))", "media_id": pk, "tracking_token": token]
                    if on { input["container_module"] = "feed_timeline" }
                    _ = try await Instagram.shared.ask(on ? .like : .unlike, ["input": input])
                case let .postSave(pk, on):
                    var input: Obj = ["client_mutation_id": "\(Int.random(in: 1...9999))", "media_id": pk]
                    if on { input["container_module"] = "feed_timeline"; input["inventory_source"] = NSNull(); input["logging_info_token"] = NSNull() }
                    _ = try await Instagram.shared.ask(on ? .save : .unsave, ["input": input])
                }
                return .sent
            } catch IGError.refused(let why) { Instagram.shared.log("refused \(a): \(why)"); return .refused }
            catch { self.waits(a); return .noSignal }
        }
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in Task { @MainActor in Actions.shared.send() } }
    }

    /// Online, but Instagram gave no answer: the like or reply is kept and tried again. Said once.
    private var saidWaiting: Set<String> = []
    private func waits(_ a: Action) {
        guard !Signal.shared.offline, saidWaiting.insert(a.slot).inserted else { return }
        switch a {
        case .storyLike(_, true), .postLike(_, true, _): say("Like not sent yet. Still trying")
        case .storyReply: say("Reply not sent yet. Still trying")
        default: break
        }
    }

    func add(_ a: Action) { box.add(a); send() }
    func send() { guard !box.isEmpty, !Signal.shared.offline else { return }; Task { await box.flush() } }

    /// One message id per reply, so it can't be delivered twice.
    static func messageKey() -> String { String((UInt64(Date().timeIntervalSince1970 * 1000) << 22) | UInt64.random(in: 0..<4_194_304)) }

    func say(_ s: String) {
        note = s
        Task { try? await Task.sleep(nanoseconds: 2_400_000_000); if note == s { note = nil } }
    }

    func leavingApp() {
        guard !box.isEmpty else { return }
        box.saveNow()
        askForLater()
        guard !Signal.shared.offline else { return }
        var id = UIBackgroundTaskIdentifier.invalid
        id = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(id); id = .invalid }
        Task { await box.flush(); if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
    }
    private func askForLater() {
        let r = BGAppRefreshTaskRequest(identifier: Self.taskId)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }
    func background(_ task: BGAppRefreshTask) {
        let work = Task { await box.flush(); if !box.isEmpty { askForLater() }; task.setTaskCompleted(success: box.isEmpty) }
        task.expirationHandler = { work.cancel() }
    }
}
