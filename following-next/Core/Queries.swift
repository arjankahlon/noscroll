import Foundation

/// Instagram's own requests, by name: the id it goes by now, and the switches it wants. The defaults
/// were current in December 2026; newer ones are learned from Instagram's pages (`learn`).
struct Query: Codable, Equatable {
    var doc: String
    var url = "/api/graphql"
    /// Variables besides the ones the app fills in, as JSON.
    var extra = "{}"
    var variables: Obj { (try? JSONSerialization.jsonObject(with: Data(extra.utf8))) as? Obj ?? [:] }
}

enum QueryName: String, CaseIterable {
    case feed = "PolarisFeedTimelineRootV2Query"
    case reels = "PolarisStoriesV3ReelPageStandaloneQuery"
    case like = "usePolarisLikeMediaXIGLikeMutation"
    case unlike = "usePolarisLikeMediaXIGUnlikeMutation"
    case storySeen = "PolarisStoriesV3SeenMutation"
    case storyLike = "usePolarisStoriesV4LikeMutationLikeMutation"
    case storyUnlike = "usePolarisStoriesV4LikeMutationUnlikeMutation"
    case storyReply = "IGDirectStoryShareReplyMutation"
    case save = "usePolarisSaveMediaSaveMutation"
    case unsave = "usePolarisSaveMediaUnsaveMutation"
    case profile = "PolarisProfilePageContentQuery"

    var fallback: Query {
        let p = "__relay_internal__pv__Polaris", s = "relayprovider"
        func switches(_ d: [String: Bool]) -> String {
            JSONText.string(Dictionary(uniqueKeysWithValues: d.map { (p + $0.key + s, $0.value) }))
        }
        switch self {
        case .feed: return Query(doc: "30119249694430012", url: "/graphql/query", extra: switches([
            "ShortDramaEnabled": true, "ProductTagIndicatorEnabled": false, "LinksInMediaEnabled": true, "MultiCaptionCarouselEnabled": false,
            "FeaturesViewCountEnabled": true, "ThreadsStyleCommentsEnabled": false, "ReelsRecoDebugOverlayEnabled": false,
            "LegalReportEnabled": false, "AdDebugToolEnabled": false, "SuggestedUserFeedUnitCardsEnabled": true]))
        case .reels: return Query(doc: "39989351314045574", extra: switches(["CommunityNoteStoriesLabelEnabled": false]))
        case .like: return Query(doc: "29239450962377927", extra: #"{"include_hidden_likes_string_variant":false}"#)
        case .unlike: return Query(doc: "29985658267787028", extra: #"{"include_hidden_likes_string_variant":false}"#)
        case .storySeen: return Query(doc: "26234228992942885")
        case .storyLike: return Query(doc: "29577847088514176")
        case .storyUnlike: return Query(doc: "29090384550662151")
        case .storyReply: return Query(doc: "29327482173525974")
        case .save: return Query(doc: "27365486596441074")
        case .unsave: return Query(doc: "27371251859134880")
        case .profile: return Query(doc: "40158838120366999", extra: {
            var o = (try? JSONSerialization.jsonObject(with: Data(switches(["CannesGuardianExperienceEnabled": true, "CASB976ProfileEnabled": false,
                "ProfileInformTreatmentBannerEnabled": false, "WebSchoolsEnabled": false, "ProfileRingsGradientEnabled": true,
                "RepostsConsumptionEnabled": true, "ShortDramaEnabled": true]).utf8))) as? Obj ?? [:]
            o["enable_integrity_filters"] = true
            return JSONText.string(o)
        }())
        }
    }
}

extension QueryName {
    /// Whether an answer says it was done. An outdated request still gets an ordinary-looking answer,
    /// without the part that says so (story likes did, December 2026).
    func accepted(_ answer: Obj) -> Bool {
        guard let d = answer.obj("data") else { return false }
        switch self {
        case .storyLike: return d.obj("xig_send_story_like")?.bool("status") == true
        case .storyUnlike: return d.obj("xig_unsend_story_like")?.bool("status") == true
        case .storyReply: return d.obj("direct_story_share_reply_with_slide_message_response") != nil
        default: return true
        }
    }
}

/// What's known about each request, defaults replaced by anything newer the pages have shown.
struct QueryBook: Codable, Equatable {
    private var learned: [String: Query] = [:]
    subscript(_ n: QueryName) -> Query { learned[n.rawValue] ?? n.fallback }

    /// A request seen in one of Instagram's pages: `variables` as it was sent, or nil if only the id
    /// is known, with the names of the switches it takes. Returns true if that's news.
    @discardableResult
    mutating func learn(_ name: String, doc: String, url: String?, variables: Obj?, takes: [String] = []) -> Bool {
        guard let q = QueryName(rawValue: name), !doc.isEmpty, doc.allSatisfy(\.isNumber) else { return false }
        var now = self[q]
        let before = now
        now.doc = doc
        if let url, url.hasPrefix("/") { now.url = url }
        var extra = now.variables
        // Only yes/no switches are kept: anything else belongs to that one request.
        for (k, v) in variables ?? [:] where !QueryBook.own.contains(k) { if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { extra[k] = n.boolValue } }
        for k in takes where !QueryBook.own.contains(k) && extra[k] == nil && (k.hasPrefix("__relay") || k.hasPrefix("include_") || k.hasPrefix("enable_")) { extra[k] = false }
        now.extra = JSONText.string(extra)
        guard now != before else { return false }
        learned[name] = now
        return true
    }
    mutating func forget(_ n: QueryName) { learned[n.rawValue] = nil }
    private static let own: Set<String> = ["input", "data", "after", "before", "first", "last", "variant", "id", "reel_ids_arr", "media_id", "is_highlight",
        "send_data", "reelId", "reelMediaId", "reelMediaOwnerId", "reelMediaTakenAt", "viewSeenAt"]
}
