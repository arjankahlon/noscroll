import Foundation

/// Whether someone follows you, as their story's menu says it. "Back" only if you follow them.
struct FollowsYou: Equatable {
    let yes: Bool
    let youFollow: Bool
    /// From Instagram's answer about a profile. nil if it doesn't say.
    init?(profile answer: Obj) {
        guard let f = answer.obj("data")?.obj("user")?.obj("friendship_status"), let y = f.bool("followed_by"), let i = f.bool("following") else { return nil }
        yes = y; youFollow = i
    }
    var words: String { (yes ? "Follows you" : "Doesn't follow you") + (youFollow ? " back" : "") }
}
