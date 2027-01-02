import Foundation

struct Account: Codable, Equatable, Hashable {
    var id: String
    var username: String
    var picURL: String
    var isPrivate: Bool?
    var following: Bool?

    init(id: String, username: String, picURL: String = "", isPrivate: Bool? = nil, following: Bool? = nil) {
        self.id = id; self.username = username; self.picURL = picURL; self.isPrivate = isPrivate; self.following = following
    }
    init?(_ o: Obj?) {
        guard let o, let name = o.str("username"), !name.isEmpty else { return nil }
        id = o.str("pk") ?? o.str("id") ?? ""
        username = name
        picURL = o.str("profile_pic_url") ?? ""
        isPrivate = o.bool("is_private")
        following = o.obj("friendship_status")?.bool("following")
    }
}

struct Tag: Equatable { let username: String; let x: Double; let y: Double }

struct Picture: Codable, Equatable { let url: String; let width: Int; let height: Int }

/// One photo or video of a post.
struct Media: Equatable, Identifiable {
    let id: String
    let pictures: [Picture]
    let videoURL: String?
    let width: Int
    let height: Int
    let tags: [Tag]
    let alt: String
    /// Only when the post has a different caption for each photo.
    var caption: String?

    init(id: String, pictures: [Picture], videoURL: String? = nil, width: Int = 1080, height: Int = 1080, tags: [Tag] = [], alt: String = "") {
        self.id = id; self.pictures = pictures; self.videoURL = videoURL; self.width = width; self.height = height; self.tags = tags; self.alt = alt
    }
    init(_ m: Obj) {
        id = m.str("pk") ?? m.str("id") ?? UUID().uuidString
        var pics = Media.pictures(m)
        if pics.isEmpty, let d = m.str("display_uri") { pics = [Picture(url: d, width: 1080, height: 1080)] }
        pictures = pics
        videoURL = m.arr("video_versions").first?.str("url")
        width = m.int("original_width") ?? pics.first?.width ?? 1080
        height = m.int("original_height") ?? pics.first?.height ?? 1080
        alt = m.str("accessibility_caption") ?? ""
        caption = m.obj("caption")?.str("text")
        tags = (m.obj("usertags")?.arr("in") ?? []).compactMap { t in
            guard let name = t.obj("user")?.str("username") else { return nil }
            let p = (t["position"] as? [NSNumber])?.map(\.doubleValue) ?? [0.5, 0.5]
            return Tag(username: name, x: p.first ?? 0.5, y: p.count > 1 ? p[1] : 0.5)
        }
    }
    static func pictures(_ m: Obj) -> [Picture] {
        (m.obj("image_versions2")?.arr("candidates") ?? []).compactMap { c in
            c.str("url").map { Picture(url: $0, width: c.int("width") ?? 0, height: c.int("height") ?? 0) }
        }
    }
    /// The smallest picture at least this wide with the post's own shape (Instagram also sends square
    /// crops), else the largest there is.
    func picture(minWidth: Int) -> Picture? {
        let shape = Double(width) / Double(max(1, height))
        let same = pictures.filter { p in p.height > 0 && abs(Double(p.width) / Double(p.height) - shape) < 0.06 * max(1, shape) }
        let pool = same.isEmpty ? pictures : same
        return pool.filter { $0.width >= minWidth }.min { $0.width < $1.width } ?? pool.max { $0.width < $1.width }
    }
}

struct Post: Equatable, Identifiable {
    let pk: String
    let mediaId: String
    let code: String
    var user: Account
    let media: [Media]
    let caption: String
    let takenAt: Int
    var likeCount: Int?
    let likesHidden: Bool
    let topLiker: String?
    let commentCount: Int
    let commentsDisabled: Bool
    var liked: Bool
    var saved: Bool
    let seenOnInstagram: Bool
    let isAd: Bool
    let token: String
    let place: String?
    let placeId: String?
    var id: String { code }
    /// Whether each photo has a caption of its own. Instagram says so: a photo of any other album has none.
    /// The post's caption is then all of them one after another.
    var captionPerPhoto: Bool { media.count > 1 && media.contains { $0.caption != nil } }
    func caption(at slide: Int) -> String {
        guard captionPerPhoto else { return caption }
        return media.indices.contains(slide) ? media[slide].caption ?? "" : ""
    }
    var ratio: Double {
        let m = media.first
        return min(max(Double(m?.width ?? 1) / Double(max(1, m?.height ?? 1)), 0.8), 1.91)
    }

    init?(_ m: Obj) {
        guard let c = m.str("code"), let u = Account(m.obj("user")) else { return nil }
        code = c
        user = u
        mediaId = m.str("id") ?? ""
        pk = m.str("pk") ?? String(mediaId.prefix { $0 != "_" })
        let album = m.arr("carousel_media")
        // The first photo of an album has no shape of its own in some answers: the post's counts.
        media = album.isEmpty ? [Media(m)] : album.map(Media.init)
        caption = m.obj("caption")?.str("text") ?? ""
        takenAt = m.int("taken_at") ?? 0
        likeCount = m.int("like_count")
        likesHidden = m.bool("like_and_view_counts_disabled") ?? false
        topLiker = (m["top_likers"] as? [Any])?.first as? String ?? m.arr("facepile_top_likers").first?.str("username")
        commentCount = m.int("comment_count") ?? 0
        commentsDisabled = m.bool("comments_disabled") ?? false
        liked = m.bool("has_liked") ?? false
        saved = m.bool("has_viewer_saved") ?? false
        seenOnInstagram = m.bool("is_seen") ?? false
        isAd = ["ad_id", "ad_action", "ad_header_style", "ad_metadata"].contains { k in
            guard let v = m[k], !(v is NSNull) else { return false }
            return !((v as? String)?.isEmpty ?? false)
        } || (m.bool("is_ad") ?? false)
        token = m.str("organic_tracking_token") ?? ""
        place = m.obj("location")?.str("name")
        placeId = m.obj("location")?.str("pk")
    }
}

struct FeedPage: Equatable {
    var posts: [Post]
    var next: String?
    var more: Bool

    init(posts: [Post], next: String?, more: Bool) { self.posts = posts; self.next = next; self.more = more }
    /// nil when this isn't a feed answer at all.
    init?(answer: Obj) {
        guard let c = answer.obj("data")?.obj("xdt_api__v1__feed__timeline__connection") else { return nil }
        posts = c.arr("edges").compactMap { $0.obj("node")?.obj("media") }.compactMap(Post.init)
        let info = c.obj("page_info")
        next = info?.str("end_cursor")
        more = (info?.bool("has_next_page") ?? false) && next != nil
    }
}

// MARK: Stories

/// Someone in the story row.
struct StoryPerson: Codable, Equatable, Identifiable {
    let id: String          // Instagram's id for their set of stories
    var user: Account
    var seen: Int           // when the last story you saw of theirs was posted
    var latest: Int         // when their newest was posted
    var pks: [String]       // their stories, oldest first
    var latestClose: Int?   // when their newest for Close Friends was posted

    init(id: String, user: Account, seen: Int, latest: Int, pks: [String]) {
        self.id = id; self.user = user; self.seen = seen; self.latest = latest; self.pks = pks
    }
    init?(_ r: Obj) {
        guard let id = r.str("id"), let u = Account(r.obj("user")) else { return nil }
        self.id = id
        user = u
        seen = r.int("seen") ?? 0
        latest = r.int("latest_reel_media") ?? 0
        latestClose = r.int("latest_besties_reel_media")
        pks = (r["media_ids"] as? [Any])?.compactMap { ($0 as? NSNumber)?.stringValue ?? $0 as? String } ?? []
    }
    static func row(_ answer: Obj) -> [StoryPerson]? {
        guard answer["tray"] is [Any] else { return nil }
        return answer.arr("tray").filter { !($0.bool("muted") ?? false) }.compactMap(StoryPerson.init)
    }
    /// Instagram describes 120 people at most; asked for more, it names up to 30 others.
    static func others(_ answer: Obj) -> [String] {
        (answer["remaining_reel_ids_to_fetch"] as? [Any])?.compactMap { ($0 as? NSNumber)?.stringValue ?? $0 as? String } ?? []
    }
    /// One page of the people you follow: those with a story up, and where the next page starts.
    static func withStories(_ page: Obj, since: Int) -> (people: [Account], next: String?)? {
        guard page["users"] is [Any] else { return nil }
        let next = page.str("next_max_id").flatMap { $0.isEmpty ? nil : $0 }
        return (page.arr("users").filter { ($0.int("latest_reel_media") ?? 0) > since }.compactMap { Account($0) }, next)
    }
    /// From their stories, for someone the row didn't describe.
    init?(_ r: Reel) {
        guard let last = r.items.last else { return nil }
        self.init(id: r.id, user: r.user, seen: r.seen, latest: last.takenAt, pks: r.items.map(\.pk))
        latestClose = r.items.last { $0.closeFriends == true }?.takenAt
    }
    /// People Instagram's row leaves out, added to it: after its last unseen one, or at the end if seen.
    static func add(_ more: [StoryPerson], to row: [StoryPerson], seen: (StoryPerson) -> Bool) -> [StoryPerson] {
        let have = Set(row.map(\.id))
        let new = more.filter { !have.contains($0.id) }
        var out = row
        out.insert(contentsOf: new.filter { !seen($0) }, at: (row.lastIndex { !seen($0) } ?? -1) + 1)
        return out + new.filter(seen)
    }
}

struct StoryLink: Codable, Equatable { let url: String; let x: Double; let y: Double; let w: Double; let h: Double }

/// Where a tag or shared post is on a story, as parts of its width and height (x, y: the middle).
struct StorySpot: Codable, Equatable {
    enum Target: Codable, Equatable { case person(String), post(String) }
    let target: Target
    let x: Double, y: Double, w: Double, h: Double
    var angle = 0.0   // part of a full turn

    /// Instagram sends no size for a tag that can't be seen, and exactly the middle half of the screen
    /// when it doesn't know: neither is a place.
    init?(_ t: Target, _ o: Obj) {
        let x = o.double("x") ?? 0, y = o.double("y") ?? 0, w = o.double("width") ?? 0, h = o.double("height") ?? 0
        guard w > 0, h > 0, !(x == 0.5 && y == 0.5 && w == 0.5 && h == 0.5) else { return nil }
        self.init(target: t, x: x, y: y, w: w, h: h, angle: o.double("rotation") ?? 0)
    }
    init(target: Target, x: Double, y: Double, w: Double, h: Double, angle: Double = 0) {
        self.target = target; self.x = x; self.y = y; self.w = w; self.h = h; self.angle = angle
    }
    /// Is this point (in points, on a picture this big) on it? At least a fingertip in size.
    func holds(_ px: Double, _ py: Double, width: Double, height: Double) -> Bool {
        let dx = px - x * width, dy = py - y * height, a = -angle * 2 * Double.pi
        let along = dx * cos(a) - dy * sin(a), across = dx * sin(a) + dy * cos(a)
        return abs(along) <= max(w * width / 2, 22) && abs(across) <= max(h * height / 2, 22)
    }
}

struct StoryItem: Codable, Equatable, Identifiable {
    let id: String          // "pk_ownerId"
    let pk: String
    let takenAt: Int
    let expiresAt: Int
    let imageURL: String
    let videoURL: String?   // nil for a photo, a photo with a song included
    let duration: Double
    let width: Int
    let height: Int
    var liked: Bool
    let music: String?
    let sharedCode: String? // the post or reel it shares
    let extras: [String]    // Instagram's add-ons on it: Poll, Link, Music...
    let mentions: [String]
    let links: [StoryLink]
    let canReply: Bool
    var closeFriends: Bool? = nil   // posted to Close Friends only; nil if Instagram didn't say
    var spots: [StorySpot]? = nil   // tags and the shared post you can tap on the story itself
    /// Who to list under the story: tags that can't be tapped on it. Never the poster.
    func tagsBelow(poster: String) -> [String] {
        let onIt = (spots ?? []).compactMap { s -> String? in if case .person(let n) = s.target { return n }; return nil }
        return mentions.filter { $0.lowercased() != poster.lowercased() && !onIt.contains($0) }
    }
    /// What's at this point: a person's tag before the post it may lie on.
    func spot(_ px: Double, _ py: Double, width: Double, height: Double) -> StorySpot? {
        let here = (spots ?? []).filter { $0.holds(px, py, width: width, height: height) }
        return here.first { if case .person = $0.target { return true }; return false } ?? here.first
    }
    var isVideo: Bool { videoURL != nil }
    var isShare: Bool { sharedCode != nil }
    /// Has something to answer that only Instagram's own viewer can send.
    var interactive: Bool { !Set(extras).isDisjoint(with: ["Poll", "Question", "Quiz", "Slider"]) }

    init(id: String, pk: String, takenAt: Int, expiresAt: Int = 0, imageURL: String = "", videoURL: String? = nil, duration: Double = 0,
         width: Int = 1080, height: Int = 1920, liked: Bool = false, music: String? = nil, sharedCode: String? = nil, extras: [String] = [],
         mentions: [String] = [], links: [StoryLink] = [], canReply: Bool = true) {
        self.id = id; self.pk = pk; self.takenAt = takenAt; self.expiresAt = expiresAt; self.imageURL = imageURL; self.videoURL = videoURL
        self.duration = duration; self.width = width; self.height = height; self.liked = liked; self.music = music; self.sharedCode = sharedCode
        self.extras = extras; self.mentions = mentions; self.links = links; self.canReply = canReply
    }

    private static let addOns = ["story_polls": "Poll", "story_questions": "Question", "story_quizs": "Quiz", "story_sliders": "Slider",
        "story_countdowns": "Countdown", "story_link_stickers": "Link", "reel_mentions": "Mention", "story_hashtags": "Hashtag",
        "story_locations": "Location", "story_music_stickers": "Music", "story_bloks_stickers": "Sticker", "story_cta": "Link"]

    init?(_ m: Obj) {
        guard let pk = m.str("pk") else { return nil }
        self.pk = pk
        id = m.str("id") ?? pk
        takenAt = m.int("taken_at") ?? 0
        expiresAt = m.int("expiring_at") ?? 0
        let pic = Media.pictures(m).first
        imageURL = pic?.url ?? ""
        width = m.int("original_width") ?? pic?.width ?? 1080
        height = m.int("original_height") ?? pic?.height ?? 1920
        liked = m.bool("has_liked") ?? false
        canReply = m.bool("can_reply") ?? true
        closeFriends = m["audience"].map { $0 as? String == "besties" }
        let song = m.arr("story_music_stickers").first?.obj("music_asset_info")
        let photo = StoryItem.isPhoto(m)
        videoURL = photo ? nil : m.arr("video_versions").first?.str("url")
        duration = photo ? 0 : (m.double("video_duration") ?? 0)
        if let t = song?.str("title"), !t.isEmpty {
            music = [t, song?.str("display_artist") ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        } else { music = nil }
        let share = m.arr("story_feed_media").first
        let code = share?.str("media_code") ?? share?.str("media_id")
        sharedCode = (code?.isEmpty ?? true) ? nil : code
        var found: [String] = []
        for k in m.keys.sorted() where k != "story_feed_media" && (k.hasPrefix("story_") || k == "reel_mentions") && !m.arr(k).isEmpty {
            let label = StoryItem.addOns[k] ?? k.replacingOccurrences(of: "story_", with: "").replacingOccurrences(of: "_", with: " ")
            if !found.contains(label) { found.append(label) }
        }
        extras = found
        let tags = m.arr("reel_mentions").compactMap { t in t.obj("user")?.str("username").map { ($0, t) } }
            + m.arr("story_bloks_stickers").compactMap { t in t.obj("bloks_sticker")?.obj("sticker_data")?.obj("ig_mention")?.str("username").map { ($0, t) } }
        let names = tags.map(\.0)
        var places = tags.compactMap { StorySpot(.person($0.0), $0.1) }
        if let c = sharedCode {
            // Usually not said where: the middle, where a shared post is. The sides still go back and on.
            places.append(share.flatMap { StorySpot(.post(c), $0) } ?? StorySpot(target: .post(c), x: 0.5, y: 0.5, w: 0.6, h: 0.56))
        }
        spots = places
        mentions = names.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        links = m.arr("story_link_stickers").compactMap { l in
            guard let u = l.obj("story_link")?.str("url") else { return nil }
            return StoryLink(url: u, x: l.double("x") ?? 0.5, y: l.double("y") ?? 0.5, w: l.double("width") ?? 0, h: l.double("height") ?? 0)
        }
    }

    /// A photo with a song is stored as a video of the still picture (about 1 frame a second).
    static func isPhoto(_ m: Obj) -> Bool {
        if m.int("media_type") == 1 { return true }
        guard m.int("media_type") == 2, !m.arr("story_music_stickers").isEmpty, let dash = m.str("video_dash_manifest"),
              let r = dash.range(of: #"frameRate="\d+/\d+""#, options: .regularExpression) else { return false }
        let n = dash[r].split { !$0.isNumber }.compactMap { Double($0) }
        return n.count == 2 && n[1] > 0 && n[0] / n[1] <= 2
    }
}

/// Everything someone has up, with their stories.
struct Reel: Codable, Equatable, Identifiable {
    let id: String
    var user: Account
    var seen: Int
    var items: [StoryItem]

    init(id: String, user: Account, seen: Int = 0, items: [StoryItem]) { self.id = id; self.user = user; self.seen = seen; self.items = items }
    static func list(_ answer: Obj) -> [Reel]? {
        guard let box = answer.obj("data")?.obj("xdt_api__v1__feed__reels_media") else { return nil }
        return box.arr("reels_media").compactMap { r in
            guard let id = r.str("id"), let u = Account(r.obj("user")) else { return nil }
            return Reel(id: id, user: u, seen: r.int("seen") ?? 0, items: r.arr("items").compactMap(StoryItem.init).sorted { $0.takenAt < $1.takenAt })
        }
    }
}
