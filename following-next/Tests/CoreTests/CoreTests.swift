import XCTest
@testable import FollowingCore

private func story(_ pk: String, _ t: Int, video: Bool = false, share: String? = nil, expires: Int = 0) -> StoryItem {
    StoryItem(id: pk + "_1", pk: pk, takenAt: t, expiresAt: expires, imageURL: "https://x/\(pk).jpg", videoURL: video ? "https://x/\(pk).mp4" : nil, sharedCode: share)
}
private func person(_ n: String, seen: Int = 0, latest: Int = 10, pks: [String] = []) -> StoryPerson {
    StoryPerson(id: "r" + n, user: Account(id: "u" + n, username: n), seen: seen, latest: latest, pks: pks)
}
private func reel(_ n: String, _ items: [StoryItem], seen: Int = 0) -> Reel { Reel(id: "r" + n, user: Account(id: "u" + n, username: n), seen: seen, items: items) }
private func post(_ code: String, priv: Bool = true, following: Bool = true, liked: Bool = false, seen: Bool = false, ad: Bool = false) -> Post {
    var m: Obj = ["code": code, "pk": code, "has_liked": liked, "is_seen": seen,
                  "user": ["pk": "1", "username": "a", "is_private": priv, "friendship_status": ["following": following]] as Obj]
    if ad { m["ad_id"] = "9" }
    return Post(m)!
}
private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

final class StorySessionTests: XCTestCase {
    func session() -> StorySession {
        StorySession(people: [.init(id: "a", user: Account(id: "1", username: "a"), items: [story("1", 1), story("2", 2)]),
                              .init(id: "b", user: Account(id: "2", username: "b"), items: nil),
                              .init(id: "c", user: Account(id: "3", username: "c"), items: [story("5", 5)])], start: "a", watched: ["1"])
    }
    func testStartsAtFirstUnwatchedAndMovesOneStepPerCall() {
        var s = session()
        XCTAssertEqual(s.item?.pk, "2")
        XCTAssertEqual(s.next(), .moved)
        XCTAssertEqual(s.person?.id, "b")
        XCTAssertNil(s.item)
        XCTAssertEqual(s.next(), .moved)
        XCTAssertEqual(s.item?.pk, "5")
        XCTAssertEqual(s.next(), .pastEnd)
        XCTAssertEqual(s.item?.pk, "5")
    }
    func testStoriesArriveOnceAndNeverChange() {
        var s = session()
        _ = s.nextPerson()
        s.fill("b", [story("3", 3), story("4", 4)], seen: ["3"])
        XCTAssertEqual(s.item?.pk, "4")
        s.fill("b", [story("9", 9)])
        XCTAssertEqual(s.item?.pk, "4")
        s.fill("a", [])
        XCTAssertEqual(s.people[0].items?.count, 2)
    }
    func testBackAcrossPeopleAndBeforeStart() {
        var s = session()
        while let pk = s.item?.pk { s.didWatch(pk); if s.next() == .pastEnd { break } }
        while s.at < 2, s.nextPerson() == .moved {}
        XCTAssertEqual(s.back(), .moved)
        XCTAssertEqual(s.back(), .moved)
        XCTAssertEqual(s.item?.pk, "2")
        XCTAssertEqual(s.back(), .moved)
        XCTAssertEqual(s.back(), .beforeStart)
    }
    private func three() -> [StorySession.Person] {
        [.init(id: "a", user: Account(id: "1", username: "a"), items: [story("1", 1), story("2", 2), story("3", 3)]),
         .init(id: "b", user: Account(id: "2", username: "b"), items: [story("4", 4), story("5", 5)])]
    }
    func testGoingBackLandsOnTheStorySeenLast() {
        for tap in [true, false] {
            var s = StorySession(people: three(), start: "a")
            s.didWatch("1"); _ = s.next(); s.didWatch("2")
            _ = s.nextPerson(); s.didWatch("4")
            XCTAssertEqual(tap ? s.back() : s.previousPerson(), .moved)
            XCTAssertEqual(s.item?.pk, "2")
        }
        // All watched: the last one, not the first.
        var s = StorySession(people: three(), start: "a")
        for pk in ["1", "2", "3"] { s.didWatch(pk); _ = s.next() }
        s.didWatch("4"); _ = s.previousPerson()
        XCTAssertEqual(s.item?.pk, "3")
    }
    func testOpenedByGoingBack() {
        XCTAssertEqual(StorySession(people: three(), start: "a", watched: ["1", "2", "3"], back: true).item?.pk, "3")
        XCTAssertEqual(StorySession(people: three(), start: "a", watched: ["1", "2", "3"], last: ["a": "2"], back: true).item?.pk, "2")
        XCTAssertEqual(StorySession(people: three(), start: "a", watched: ["1"], back: false).item?.pk, "2")
        XCTAssertEqual(StorySession(people: three(), start: "a", back: true).item?.pk, "1")
        // Their stories arrive later.
        var s = StorySession(people: [.init(id: "a", user: Account(id: "1", username: "a"))], start: "a", last: ["a": "2"], back: true)
        s.fill("a", three()[0].items!)
        XCTAssertEqual(s.item?.pk, "2")
    }
    func testAnswersThatSaySoCount() {
        func a(_ s: String) -> Obj { JSONText.first(s)! }
        XCTAssertTrue(QueryName.storyLike.accepted(a(#"{"data":{"xig_send_story_like":{"status":true}}}"#)))
        XCTAssertFalse(QueryName.storyLike.accepted(a(#"{"data":{"xig_send_story_like":{"status":false}}}"#)))
        XCTAssertFalse(QueryName.storyLike.accepted(a(#"{"data":{"xig_send_story_like":{"__typename":"X"}}}"#)))
        XCTAssertTrue(QueryName.storyUnlike.accepted(a(#"{"data":{"xig_unsend_story_like":{"status":true}}}"#)))
        XCTAssertFalse(QueryName.storyReply.accepted(a(#"{"data":{"direct_story_share_reply_with_slide_message_response":null}}"#)))
        XCTAssertTrue(QueryName.storyReply.accepted(a(#"{"data":{"direct_story_share_reply_with_slide_message_response":{"message_id":"1"}}}"#)))
        XCTAssertTrue(QueryName.storySeen.accepted(a(#"{"data":{}}"#)))
    }
    func testPeopleLeftOutOfInstagramsRow() {
        func p(_ n: String, seen: Bool) -> StoryPerson { StoryPerson(id: n, user: Account(id: n, username: n), seen: seen ? 5 : 0, latest: 5, pks: []) }
        let isSeen = { (x: StoryPerson) in x.seen >= x.latest }
        let row = [p("a", seen: false), p("b", seen: true), p("c", seen: false), p("d", seen: true)]
        let all = StoryPerson.add([p("x", seen: true), p("y", seen: false), p("a", seen: true)], to: row, seen: isSeen)
        XCTAssertEqual(all.map(\.id), ["a", "b", "c", "y", "d", "x"])   // nobody twice, Instagram's order kept
        XCTAssertEqual(StoryPerson.add([p("y", seen: false)], to: [p("b", seen: true)], seen: isSeen).map(\.id), ["y", "b"])
        XCTAssertEqual(StoryPerson.others(["remaining_reel_ids_to_fetch": ["12", 34]]), ["12", "34"])
        XCTAssertEqual(StoryPerson.others([:]), [])
        XCTAssertNil(StoryPerson(Reel(id: "1", user: Account(id: "1", username: "a"), items: [])))
        XCTAssertEqual(StoryPerson(Reel(id: "1", user: Account(id: "1", username: "a"), seen: 1, items: [story("1", 1), story("2", 2)]))?.latest, 2)
    }
    func testWhoYouFollowHasAStoryUp() {
        let page: Obj = ["next_max_id": "25", "users": [["pk": "1", "username": "a", "latest_reel_media": 50], ["pk": "2", "username": "b", "latest_reel_media": 0],
                                                        ["pk": "3", "username": "c"], ["pk": "4", "username": "d", "latest_reel_media": 9]]]
        XCTAssertEqual(StoryPerson.withStories(page, since: 10)?.people.map(\.id), ["1"])
        XCTAssertEqual(StoryPerson.withStories(page, since: 10)?.next, "25")
        XCTAssertNil(StoryPerson.withStories(["users": [Obj]()], since: 10)?.next)
        XCTAssertNil(StoryPerson.withStories(["status": "fail"], since: 10))
    }
    func testPagesAskedForTogether() {
        var w = PageWindow(from: nil)!
        XCTAssertEqual([w.next(), w.next(), w.next()], [0, 25, 50])
        w.got(25, last: false); XCTAssertEqual(w.start, 0)                  // the first isn't in yet
        w.got(0, last: false); XCTAssertEqual(w.start, 50)
        XCTAssertEqual([w.next(), w.next()], [75, 100])
        w.got(100, last: true); w.got(75, last: true)                       // both past the end
        XCTAssertNil(w.next()); XCTAssertFalse(w.finished)                  // one before it is still out
        w.got(50, last: false); XCTAssertTrue(w.finished)
        // Cut short: on from there. A name that isn't a number: one page at a time.
        var again = PageWindow(from: "150"); XCTAssertEqual(again?.next(), 150)
        XCTAssertNil(PageWindow(from: "QVFE"))
        var s = EveryoneSearch()
        XCTAssertEqual(s.width(gentle: false), 12); XCTAssertEqual(s.width(gentle: true), 1)
        s.failed(now: Date()); XCTAssertEqual(s.width(gentle: false), 1)
        s.finished(now: Date(), row: 9); XCTAssertEqual(s.width(gentle: false), 12)
    }
    func testWhenToLookForEveryone() {
        let t = Date(timeIntervalSince1970: 1_000_000)
        var s = EveryoneSearch()
        XCTAssertTrue(s.due(now: t, row: 149))
        s.page = "50"; s.failed(now: t)
        XCTAssertEqual(s.page, "50")                                        // goes on from there
        XCTAssertFalse(s.due(now: t.addingTimeInterval(299), row: 149))
        XCTAssertTrue(s.due(now: t.addingTimeInterval(300), row: 149))
        for _ in 0..<9 { s.failed(now: t) }
        XCTAssertEqual(s.next, t.addingTimeInterval(6 * 3600))
        s.finished(now: t, row: 229)
        XCTAssertFalse(s.due(now: t.addingTimeInterval(60), row: 225))
        XCTAssertTrue(s.due(now: t.addingTimeInterval(60), row: 149))       // people went missing
        XCTAssertTrue(s.due(now: t.addingTimeInterval(3 * 3600), row: 225))
        // As 2.0.4 saved it.
        let old = try? JSONDecoder().decode(EveryoneSearch.self, from: Data(#"{"next":900000000,"page":"25","found":["1"]}"#.utf8))
        XCTAssertEqual(old?.due(now: t, row: 149), true)
    }
    func testCloseFriendsRing() {
        var pub = story("1", 1), close = story("2", 2)
        pub.closeFriends = false; close.closeFriends = true
        let u = Account(id: "9", username: "a")
        var p = StoryPerson(id: "9", user: u, seen: 0, latest: 2, pks: ["1", "2"])
        p.latestClose = 2
        var f = RowFacts(); f.row = [p]
        XCTAssertTrue(f.build().items[0].close)                 // before their stories are in
        f.reels = ["9": Reel(id: "9", user: u, items: [pub, close])]
        XCTAssertTrue(f.build().items[0].close)
        f.watched = ["2"]; XCTAssertFalse(f.build().items[0].close)
        f.hidden = ["2"]; XCTAssertTrue(f.build().items[0].close)   // watched but left unseen: still green
        // Only an ordinary one is left to see.
        f.watched = []; f.hidden = []
        pub = story("3", 3); pub.closeFriends = false
        f.row[0].latest = 3; f.row[0].seen = 2; f.reels = ["9": Reel(id: "9", user: u, items: [close, pub])]
        XCTAssertTrue(f.build().items[0].unseen); XCTAssertFalse(f.build().items[0].close)
        XCTAssertEqual(StoryItem(["pk": "1", "audience": "besties"])?.closeFriends, true)
        XCTAssertEqual(StoryItem(["pk": "1", "audience": NSNull()])?.closeFriends, false)
        XCTAssertNil(StoryItem(["pk": "1"])?.closeFriends)
    }
    func testOpensAtOneStory() {
        var s = StorySession(people: [.init(id: "a", user: Account(id: "1", username: "a"), items: [story("1", 1), story("2", 2), story("3", 3)])], start: "a")
        s.go(to: "3"); XCTAssertEqual(s.item?.pk, "3")
        s.go(to: "gone"); XCTAssertEqual(s.item?.pk, "3")
    }
    func testTurnChangesWithEveryMove() {
        var s = session(); let t = s.turn
        _ = s.next(); XCTAssertNotEqual(s.turn, t)
    }
}

@MainActor
final class OfflineTests: XCTestCase {
    func library(_ stories: [StoryItem]) async -> OfflineLibrary {
        let l = OfflineLibrary(folder: temp())
        l.plan([(reel("a", stories), stories)])
        await l.run { _ in .data(Data([1])) }
        return l
    }
    /// The old app's bug: signal came back while watching, each sent story was deleted, and the viewer
    /// ran through a dozen stories by itself.
    func testSendingWhileWatchingNeverMovesTheViewer() async {
        let all = (1...12).map { story("\($0)", $0) }
        let l = await library(all)
        var s = StorySession(people: l.people.map { .init(id: $0.id, user: $0.user, items: $0.stories.map(\.item)) }, start: nil)
        l.viewerOpened()
        for _ in 1...4 { _ = s.next() }
        XCTAssertEqual(s.item?.pk, "5")
        l.forget(["1", "2", "3", "4", "5"])
        l.dropExpired(now: Date(timeIntervalSince1970: 1e10))
        XCTAssertEqual(s.item?.pk, "5")
        XCTAssertNotNil(l.file("5"), "still on the phone while the viewer is open")
        l.viewerClosed()
        XCTAssertEqual(l.people.first?.stories.count, 7)
        XCTAssertNil(l.file("5"))
    }
    func testOrderAndResumeAfterSignalLoss() async {
        let l = OfflineLibrary(folder: temp())
        let items = [story("v", 1, video: true), story("s", 2, share: "X"), story("p", 3)]
        l.plan([(reel("a", items), items)])
        XCTAssertEqual(l.todo.map(\.item.pk), ["p", "s", "v"])
        var n = 0
        await l.run { _ in n += 1; return n > 1 ? .noSignal : .data(Data([1])) }
        XCTAssertEqual(l.people.first?.stories.map(\.item.pk), ["p"])
        XCTAssertEqual(l.todo.map(\.item.pk), ["s", "v"])
        await l.run { _ in .data(Data([1])) }
        XCTAssertEqual(l.people.first?.stories.map(\.item.pk), ["v", "s", "p"])
        XCTAssertTrue(l.todo.isEmpty)
    }
    func testClearKeepsUnsentAndStopsDownload() async {
        let l = await library([story("1", 1), story("2", 2)])
        l.clear(except: ["2"])
        XCTAssertEqual(l.people.first?.stories.map(\.item.pk), ["2"])
    }
    func testClearDuringDownloadThrowsTheRestAway() async {
        let l = OfflineLibrary(folder: temp()); let items = [story("1", 1), story("2", 2)]
        l.plan([(reel("a", items), items)])
        await l.run { _ in await MainActor.run { l.clear(except: []) }; return .data(Data([1])) }
        XCTAssertTrue(l.isEmpty); XCTAssertTrue(l.todo.isEmpty)
    }
    func testSurvivesRestart() async {
        let l = await library([story("1", 1)]); l.saveNow()
        XCTAssertEqual(OfflineLibrary(folder: l.folder).people, l.people)
    }
}

@MainActor
final class OutboxTests: XCTestCase {
    func testLikeThenUnlikeSendsNothing() {
        let o = Outbox(file: temp())
        o.add(.postLike(pk: "1", liked: true, token: "")); o.add(.postLike(pk: "1", liked: false, token: ""))
        XCTAssertTrue(o.isEmpty)
    }
    func testNoSignalKeepsEverythingInOrder() async {
        let o = Outbox(file: temp())
        o.add(.storyLike(pk: "1", liked: true)); o.add(.storyLike(pk: "2", liked: true))
        o.send = { _ in .noSignal }
        await o.flush()
        XCTAssertEqual(o.entries.count, 2)
        var sent: [Action] = []
        o.send = { sent.append($0); return .sent }
        await o.flush()
        XCTAssertEqual(sent, [.storyLike(pk: "1", liked: true), .storyLike(pk: "2", liked: true)])
    }
    func testRefusedLikeIsGivenUpAtOnce() async {
        let o = Outbox(file: temp()); var tries = 0, gone: [Bool] = []
        o.send = { _ in tries += 1; return .refused }
        o.finished = { gone.append($1) }
        o.add(.storyLike(pk: "1", liked: true)); await o.flush()
        XCTAssertEqual(tries, 1); XCTAssertEqual(gone, [false]); XCTAssertTrue(o.isEmpty)
        // A reply gets its second try.
        o.add(.storyReply(mediaId: "1", reelId: "1", ownerId: "1", text: "x", key: "k")); await o.flush()
        XCTAssertEqual(tries, 3); XCTAssertEqual(gone, [false, false])
    }
    func testRefusedOneDoesNotBlockTheRest() async {
        let o = Outbox(file: temp()); var gone: [(Action, Bool)] = []
        o.add(.storyLike(pk: "bad", liked: true)); o.add(.storyLike(pk: "ok", liked: true))
        o.send = { $0.slot.contains("bad") ? .refused : .sent }
        o.finished = { gone.append(($0, $1)) }
        await o.flush()
        XCTAssertTrue(o.isEmpty)
        XCTAssertEqual(gone.map(\.1), [false, true])
    }
    func testUnlikeWhileLikeIsOnItsWay() async {
        let o = Outbox(file: temp()); var sent: [Bool?] = []
        o.add(.postLike(pk: "1", liked: true, token: ""))
        o.send = { a in
            sent.append(a.on)
            if a.on == true { await MainActor.run { o.add(.postLike(pk: "1", liked: false, token: "")) } }
            return .sent
        }
        await o.flush()
        XCTAssertEqual(sent, [true, false])
    }
    func testRestart() {
        let f = temp(); let o = Outbox(file: f)
        o.add(.storyReply(mediaId: "1", reelId: "2", ownerId: "3", text: "hi", key: "k")); o.saveNow()
        XCTAssertEqual(Outbox(file: f).entries, o.entries)
    }
}

final class RowTests: XCTestCase {
    func facts() -> RowFacts {
        var f = RowFacts()
        f.row = [person("a"), person("b"), person("c"), person("d", seen: 10), person("e")]
        f.reels = ["ra": reel("a", [story("1", 10, share: "P")]), "rb": reel("b", [story("2", 10, share: "P")]),
                   "rc": reel("c", [story("3", 9, share: "P"), story("4", 10)]), "rd": reel("d", [story("5", 10)]), "re": reel("e", [story("6", 10, video: true)])]
        return f
    }
    func names(_ r: StoryRow) -> [String] { r.items.map { if case .person(let p) = $0.kind { return p.user.username } else { return "stack" } } }
    func testStackTakesOnePlaceAndKeepsPeopleWithOtherStories() {
        let r = facts().build()
        XCTAssertEqual(names(r), ["stack", "c", "d", "e"])
        XCTAssertEqual(r.total, 5); XCTAssertEqual(r.seen, 1)
    }
    func testStacksOff() { var f = facts(); f.stacksOn = false; XCTAssertEqual(names(f.build()), ["a", "b", "c", "d", "e"]) }
    func testOpeningAStackCountsItsPeopleAndNewRepostersReopenIt() {
        var f = facts(); f.openedStacks = ["P": ["a", "b"]]
        let r = f.build()
        XCTAssertEqual(r.seen, 3)
        guard case .stack(let s) = r.items[0].kind else { return XCTFail() }
        XCTAssertTrue(r.items[0].unseen)
        XCTAssertEqual(s.ordered.first?.username, "c")
    }
    func testWatchingNewestCountsAtOnce() {
        var f = facts(); f.watched = ["6"]
        XCTAssertEqual(f.build().seen, 2)
        XCTAssertFalse(f.build().items.last!.unseen)
    }
    func testHiddenStoryStaysUnseenWhateverInstagramSays() {
        // c watched both, the first with the eye off; Instagram then counts everything up to the newest as seen.
        var f = facts(); f.watched = ["3", "4"]; f.hidden = ["3"]
        f.row[2] = person("c", seen: 10)
        XCTAssertTrue(f.build().items.first { $0.id == "rc" }!.unseen)
        XCTAssertEqual(f.build().seen, 1)
        // Also while it's saved for offline, and it isn't saved a second time.
        f.saved = [("c", true)]
        XCTAssertTrue(f.build().items.first { $0.id == "rc" }!.unseen)
        f.saved = []; f.hidden = ["4"]
        XCTAssertTrue(f.toSave().isEmpty)
        // Eye back on: seen again.
        f.hidden = []
        XCTAssertFalse(f.build().items.first { $0.id == "rc" }!.unseen)
    }
    func testMarksAndRed() {
        var f = facts(); f.saved = [("c", false)]
        let r = f.build()
        XCTAssertEqual(names(r), ["c", "stack", "e", "d"])
        XCTAssertTrue(r.items[2].red); XCTAssertEqual(r.items[2].mark, .video)
        XCTAssertFalse(r.items[0].red)
        f.saved = [("c", true)]
        XCTAssertFalse(f.build().items.contains(where: \.red))
    }
    func testOfflineOnlySavedOpen() {
        var f = facts(); f.offline = true; f.saved = [("c", false)]
        XCTAssertEqual(f.build().items.filter(\.opens).count, 1)
    }
    func testDownloadPicksPeopleWithAPhotoOfTheirOwnAndSkipsStacks() {
        let s = facts().toSave()
        XCTAssertEqual(s.map(\.reel.user.username), ["c"])
        XCTAssertEqual(s[0].items.map(\.pk), ["4"])
    }
    func testMyOwnStoryIsApart() { var f = facts(); f.me = "ue"; let r = f.build(); XCTAssertEqual(r.mine?.user.username, "e"); XCTAssertEqual(r.total, 4) }
}

final class FeedTests: XCTestCase {
    let seen: (Post) -> Bool = { $0.seenOnInstagram || $0.liked }
    func testFriendsKeepsPrivateAndStopsAtSeenThenLooksForEarlier() {
        var f = Feed(mode: .friends, hideLiked: true)
        XCTAssertEqual(f.need, .init(source: .following, cursor: nil))
        f.add(FeedPage(posts: [post("1"), post("2", priv: false), post("3", ad: true)], next: "c1", more: true), for: f.need!, wasSeen: seen)
        XCTAssertEqual(f.fresh.map(\.code), ["1"])
        f.add(FeedPage(posts: [post("4", seen: true)], next: "c2", more: true), for: f.need!, wasSeen: seen)
        XCTAssertTrue(f.caughtUp); XCTAssertFalse(f.folded)
        // The seen one is there at once; more come from further back, then from Instagram's own order.
        XCTAssertEqual(f.earlier.map(\.code), ["4"])
        XCTAssertEqual(f.need, .init(source: .following, cursor: "c2"))
        f.add(FeedPage(posts: [post("4", seen: true), post("5", liked: true, seen: true), post("6")], next: nil, more: false), for: f.need!, wasSeen: seen)
        XCTAssertEqual(f.earlier.map(\.code), ["4", "6"])
        XCTAssertEqual(f.need, .init(source: .home, cursor: nil))
        f.add(FeedPage(posts: [post("6"), post("7", priv: false)], next: nil, more: false), for: f.need!, wasSeen: seen)
        XCTAssertEqual(f.earlier.map(\.code), ["4", "6"])
        XCTAssertNil(f.need); XCTAssertEqual(f.footer, .end)
    }
    func testNothingNewIsFoldedUntilAsked() {
        var f = Feed(mode: .friends, hideLiked: true)
        f.add(FeedPage(posts: [post("1", seen: true)], next: "c", more: true), for: f.need!, wasSeen: seen)
        XCTAssertTrue(f.folded); XCTAssertNil(f.need)
        f.unfold(); XCTAssertNotNil(f.need)
    }
    func testFollowingNeedsTwoSeenPages() {
        var f = Feed(mode: .following, hideLiked: true)
        f.add(FeedPage(posts: [post("1", seen: true)], next: "a", more: true), for: f.need!, wasSeen: seen); XCTAssertFalse(f.caughtUp)
        f.add(FeedPage(posts: [post("2", seen: true), post("3", following: false)], next: "b", more: true), for: f.need!, wasSeen: seen)
        XCTAssertTrue(f.caughtUp); XCTAssertEqual(f.earlier.map(\.code), ["1", "2"])
    }
    func testLateOrRepeatedAnswersAndLoopsAreIgnored() {
        var f = Feed(mode: .all, hideLiked: true); let first = f.need!
        f.add(FeedPage(posts: [post("1")], next: "a", more: true), for: first, wasSeen: seen)
        f.add(FeedPage(posts: [post("9")], next: "z", more: true), for: first, wasSeen: seen)
        XCTAssertEqual(f.fresh.map(\.code), ["1"])
        f.add(FeedPage(posts: [post("2")], next: "a", more: true), for: f.need!, wasSeen: seen)
        XCTAssertNil(f.need)
    }
    func testStopsAfterManyEmptyPagesThenNudges() {
        var f = Feed(mode: .friends, hideLiked: true)
        for i in 0..<40 { guard let n = f.need else { break }; f.add(FeedPage(posts: [post("p\(i)", priv: false)], next: "c\(i)", more: true), for: n, wasSeen: seen) }
        XCTAssertNil(f.need); f.nudge(); XCTAssertNotNil(f.need)
    }
    func testFailureWaitsForRetry() { var f = Feed(mode: .all, hideLiked: true); f.fail(); XCTAssertNil(f.need); XCTAssertEqual(f.footer, .failed); f.retry(); XCTAssertNotNil(f.need) }
}

final class TextTests: XCTestCase {
    func testBio() {
        XCTAssertEqual(BioRules.clean("NYC | doctor\nwww.site.com me@x.com"), "NYC | doctor")
        XCTAssertNil(BioRules.clean("🎄✨ linktr.ee/abc".replacingOccurrences(of: "linktr.ee/abc", with: "")))
        let pub = Account(id: "1", username: "a", isPrivate: false), big = ProfileInfo(followers: 9000, bio: "hello", at: Date())
        XCTAssertNil(BioRules().line(pub, big))
        XCTAssertEqual(BioRules(shown: ["1"]).line(pub, big), "hello")
        XCTAssertEqual(BioRules(on: false).line(pub, big, forced: true), "hello")
    }
    func testNumbersAndTimes() {
        XCTAssertEqual(Format.count(1234), "1,234"); XCTAssertEqual(Format.count(1_200_000), "1.2M"); XCTAssertEqual(Format.count(15_400), "15K")
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(Format.ago(1_000_000 - 3600, now: now), "1 hour ago")
        XCTAssertTrue(Format.isOld(1_000_000 - 3 * 86400, days: 3, now: now)); XCTAssertFalse(Format.isOld(1_000_000 - 86400, days: 3, now: now))
    }
    func testPhotoWithASongIsAPhoto() {
        var m: Obj = ["pk": "1", "media_type": 2, "video_versions": [["url": "v"]], "story_music_stickers": [["music_asset_info": ["title": "T", "display_artist": "A"]]],
                      "video_dash_manifest": #"<x frameRate="15360/15360"/>"#]
        XCTAssertFalse(StoryItem(m)!.isVideo); XCTAssertEqual(StoryItem(m)!.music, "T · A")
        m["video_dash_manifest"] = #"<x frameRate="15360/512"/>"#
        XCTAssertTrue(StoryItem(m)!.isVideo)
    }
    func testBigIdsKeepEveryDigit() {
        let o = JSONText.first(#"for (;;);{"tray":[{"id":"9","user":{"pk":"1","username":"a"},"media_ids":[4060168248640225123]}]}"#)!
        XCTAssertEqual(StoryPerson.row(o)?.first?.pks, ["4060168248640225123"])
    }
    func testCaptionPerPhoto() {
        func post(_ a: Any, _ b: Any) -> Post? {
            Post(["code": "x", "user": ["username": "a", "pk": "1"], "caption": ["text": "one\n\ntwo"],
                  "carousel_media": [["pk": "1", "caption": a], ["pk": "2", "caption": b]]] as Obj)
        }
        let each = post(["text": "one"], ["text": "two"])!
        XCTAssertTrue(each.captionPerPhoto); XCTAssertEqual(each.caption(at: 0), "one"); XCTAssertEqual(each.caption(at: 1), "two")
        // Left empty on one photo: nothing there, not everyone else's.
        XCTAssertEqual(post(["text": "one"], NSNull())!.caption(at: 1), "")
        // One caption for the whole album.
        let whole = post(NSNull(), NSNull())!
        XCTAssertFalse(whole.captionPerPhoto); XCTAssertEqual(whole.caption(at: 1), "one\n\ntwo")
        // Asked for even after Instagram's own page, which has it off, taught the request.
        let k = "__relay_internal__pv__PolarisMultiCaptionCarouselEnabledrelayprovider"
        var b = QueryBook(); b.learn(QueryName.feed.rawValue, doc: "9", url: nil, variables: [k: false])
        XCTAssertEqual(b[.feed].doc, "9"); XCTAssertEqual(b[.feed].variables[k] as? Bool, true)
    }
    func testFollowsYou() {
        func say(_ them: Bool, _ you: Bool) -> String? { FollowsYou(profile: ["data": ["user": ["friendship_status": ["followed_by": them, "following": you]]]])?.words }
        XCTAssertEqual(say(true, true), "Follows you back"); XCTAssertEqual(say(false, true), "Doesn't follow you back")
        XCTAssertEqual(say(true, false), "Follows you"); XCTAssertEqual(say(false, false), "Doesn't follow you")
        XCTAssertNil(FollowsYou(profile: ["data": ["user": NSNull()]]))
    }
    func testMutingCountsOnlyIfInstagramSaysSo() {
        XCTAssertTrue(QueryName.muteStory.accepted(["data": ["xdt_user_mute_story": ["muted_user": ["id": "1"]]]]))
        XCTAssertFalse(QueryName.muteStory.accepted(["data": ["xdt_user_mute_story": NSNull()]]))
        XCTAssertFalse(QueryName.unfollow.accepted(["data": Obj()]))
    }
    func testLearningARequestKeepsOnlySwitches() {
        var b = QueryBook()
        XCTAssertTrue(b.learn("usePolarisLikeMediaXIGLikeMutation", doc: "77", url: nil, variables: ["input": ["media_id": "5"], "x_flag": true, "count": 3], takes: ["input", "include_new"]))
        XCTAssertEqual(b[.like].doc, "77")
        XCTAssertEqual(b[.like].variables["include_new"] as? Bool, false)
        XCTAssertNil(b[.like].variables["count"]); XCTAssertNil(b[.like].variables["input"])
        XCTAssertFalse(b.learn("Other", doc: "1", url: nil, variables: nil))
    }
    @MainActor func testCancelOnlyWhatIsStillWaiting() async {
        let b = Outbox(file: temp())
        let a = Action.storySeen(reelId: "1", pk: "9", ownerId: "1", takenAt: 1, seenAt: 2)
        XCTAssertFalse(b.cancel(slot: a.slot))
        b.add(a)
        XCTAssertTrue(b.waiting(a.slot)); XCTAssertTrue(b.cancel(slot: a.slot)); XCTAssertFalse(b.waiting(a.slot))
        // Being sent this moment: too late.
        b.add(a)
        var early: Bool?
        b.send = { x in early = await MainActor.run { b.waiting(x.slot) || b.cancel(slot: x.slot) }; return .sent }
        await b.flush()
        XCTAssertEqual(early, false); XCTAssertTrue(b.isEmpty)
    }
    func testTagsOnStories() {
        func tag(_ n: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Obj {
            ["x": x, "y": y, "width": w, "height": h, "rotation": 0.0, "bloks_sticker": ["sticker_data": ["ig_mention": ["username": n]]]]
        }
        let i = StoryItem(["pk": "1", "media_type": 1, "story_bloks_stickers": [tag("Me", 0, 0, 0, 0), tag("hidden", 0.5, 0.5, 0.5, 0.5), tag("seen", 0.9, 0.8, 0.1, 0.01)],
                           "story_feed_media": [["media_code": "ABC", "x": 0.5, "y": 0.5, "width": 0.5, "height": 0.5]]] as Obj)!
        XCTAssertEqual(i.tagsBelow(poster: "me"), ["hidden"])
        XCTAssertEqual(i.spot(360, 640 + 15, width: 400, height: 800)?.target, .person("seen"))
        XCTAssertEqual(i.spot(200, 400, width: 400, height: 800)?.target, .post("ABC"))
        XCTAssertNil(i.spot(350, 400, width: 400, height: 800))
        // Rows saved before this was known still open.
        var old = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(i)) as! Obj
        old["spots"] = nil
        let back = try! JSONDecoder().decode(StoryItem.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(back.spots); XCTAssertEqual(back.tagsBelow(poster: "me"), ["hidden", "seen"])
    }
    func testConnection() {
        var c = Connectivity()
        XCTAssertTrue(c.gotNothing()); c.checked(false); XCTAssertTrue(c.offline)
        c.answered(after: 1); XCTAssertFalse(c.offline)
        c.path(false); XCTAssertTrue(c.offline)
    }

    func testAboutThisAccount() throws {
        func text(_ t: String, _ size: String, _ weight: String = "normal") -> Obj { ["T": ["a": t, "b": size, "c": weight, "d": ["C": ["x": "#FF000000"]]] as Obj] }
        func answer(shares: Bool, _ rows: [Any]) -> Obj {
            ["payload": ["layout": ["bloks_payload": ["data": [["id": "v1", "type": "gs", "data": ["key": "k", "initial": shares] as Obj] as Obj],
                                                      "tree": ["F": ["kids": [["F": ["kids": [text("made.up", "16sp", "bold")]]] as Obj, ["F": ["kids": rows]] as Obj]]] as Obj] as Obj]]]
        }
        let country: Obj = ["T": ["b": "14sp", "c": "normal", "e": ["a", "\t(e2a (dnt \"v1\") \"Norway\" \"Not shared\")"]] as Obj]
        let rows: [Any] = [["F": ["kids": [text("Date joined", "16sp"), text("May 2015", "14sp")]]] as Obj,
                           ["F": ["kids": [text("Account based in", "16sp"), country]]] as Obj,
                           ["F": ["kids": [text("Verified", "16sp")]]] as Obj,
                           ["F": ["kids": [text("A long explanation.", "12sp")]]] as Obj]
        XCTAssertEqual(AboutAccount(answer(shares: true, rows))?.lines, [.init(title: "Date joined", value: "May 2015"),
            .init(title: "Account based in", value: "Norway"), .init(title: "Verified", value: "")])
        XCTAssertEqual(AboutAccount(answer(shares: false, rows))?.lines[1].value, "Not shared")
        XCTAssertEqual(AboutAccount(answer(shares: true, []))?.lines, [])
        XCTAssertNil(AboutAccount(["error": 1]))
    }
}
