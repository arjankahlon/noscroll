import AVKit
import SwiftUI

struct PostCard: View, Equatable {
    let post: Post; let width: CGFloat; let bio: String?; let menu: () -> Void
    static func == (a: PostCard, b: PostCard) -> Bool { a.post == b.post && a.width == b.width && a.bio == b.bio }
    /// The slide on screen, worked out from where the photos really are rather than from iOS's own report of
    /// it (`scrollPosition`). The dots, the count and the tags all use it.
    @State private var slide = 0
    @State private var tags = false
    @State private var heart = 0
    @State private var open = false
    @State private var counting = true
    @State private var looked: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            media
            if post.media.count > 1 { dots }
            buttons
            words
        }
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) { Divider() }
        .onVisible(0.5) { on in
            looked?.cancel()
            if on { looked = Task { try? await Task.sleep(nanoseconds: 1_000_000_000); if !Task.isCancelled { HomeStore.shared.saw(post) } } }
        }
    }
    private func profile(_ n: String) { Nav.shared.open("/\(n)/") }

    private var top: some View {
        HStack(spacing: 10) {
            Button { profile(post.user.username) } label: { Face(post.user.picURL, 32) }.accessibilityLabel(post.user.username + "'s profile")
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Button { profile(post.user.username) } label: { Text(post.user.username).fontWeight(.semibold).fixedSize() }
                    if let bio { Text(bio).foregroundStyle(.secondary) }
                }
                if let place = post.place {
                    Button { if let id = post.placeId { Nav.shared.open("/explore/locations/\(id)/") } } label: { Text(place).font(.system(size: 12)) }
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.system(size: 14)).buttonStyle(.plain).padding(.horizontal, 12).padding(.vertical, 10)
    }

    private var media: some View {
        let h = width / post.ratio
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(Array(post.media.enumerated()), id: \.offset) { i, m in
                    Slide(media: m, width: width, height: h, tags: tags && slide == i, current: slide == i) { tags.toggle() } like: { like() }
                        .frame(width: width, height: h).clipped().id(i)
                }
            }
            .scrollTargetLayout()
            .background(GeometryReader { g in
                let at = min(post.media.count - 1, max(0, Int((-g.frame(in: .named("slides")).minX / max(1, width)).rounded())))
                Color.clear.onChange(of: at, initial: true) { _, n in slide = n }
            })
        }
        .scrollTargetBehavior(.paging).scrollDisabled(post.media.count < 2)
        .coordinateSpace(name: "slides")
        .frame(width: width, height: h).background(.black)
        .overlay(alignment: .topTrailing) {
            if post.media.count > 1 {
                Text("\(slide + 1)/\(post.media.count)").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 4).background(.black.opacity(0.65), in: Capsule()).padding(12)
                    .opacity(counting ? 1 : 0).animation(.easeInOut(duration: 0.3), value: counting).allowsHitTesting(false)
            }
        }
        .overlay { BigHeart(count: heart).allowsHitTesting(false) }
        .task(id: slide) { counting = true; try? await Task.sleep(nanoseconds: 3_000_000_000); if !Task.isCancelled { counting = false } }
    }
    /// Double tap only ever likes.
    private func like() { heart += 1; HomeStore.shared.setLike(post, true) }

    private var dots: some View {
        HStack(spacing: 4) { ForEach(post.media.indices, id: \.self) { i in Circle().fill(i == slide ? Color(red: 0, green: 0.58, blue: 0.96) : Color(.systemGray4)).frame(width: 6, height: 6) } }
            .frame(maxWidth: .infinity).padding(.top, 8)
    }

    private var buttons: some View {
        HStack(spacing: 14) {
            Button { HomeStore.shared.setLike(post, !post.liked) } label: {
                PostIcon(.heart, filled: post.liked).foregroundStyle(post.liked ? Color(red: 1, green: 0.19, blue: 0.25) : .primary)
            }.accessibilityLabel(post.liked ? "Unlike" : "Like")
            Button { Nav.shared.open("/p/\(post.code)/comments/") } label: {
                HStack(spacing: 6) {
                    PostIcon(.comment)
                    if post.commentCount > 0 && !post.commentsDisabled { Text(Format.count(post.commentCount)).font(.system(size: 14, weight: .semibold)) }
                }
            }.accessibilityLabel("Comments")
            Button { share() } label: { PostIcon(.plane) }.accessibilityLabel("Share")
            Button(action: menu) { PostIcon(.lines) }
                .accessibilityLabel("More options")
            Spacer()
            Button { HomeStore.shared.setSaved(post, !post.saved) } label: { PostIcon(.bookmark, filled: post.saved) }
                .accessibilityLabel(post.saved ? "Remove from saved" : "Save")
        }
        .font(.system(size: 22)).buttonStyle(.plain).frame(height: 40).padding(.horizontal, 12).padding(.top, 2)
    }
    /// Instagram's own "Send to" for public posts; its site has none for private ones, so those get
    /// the iPhone's share sheet with the link.
    private func share() {
        if post.user.isPrivate != true { Nav.shared.open("/p/\(post.code)/?fl_share=1"); return }
        ShareSheet.show(URL(string: "https://www.instagram.com/p/\(post.code)/")!)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            let likes = Format.likes(post)
            if !likes.isEmpty { likes.reduce(Text("")) { $0 + Text($1.0).fontWeight($1.1 ? .semibold : .regular) } }
            if !post.caption.isEmpty {
                let long = post.caption.count > 90 || post.caption.contains("\n")
                (Text(post.user.username).fontWeight(.semibold) + Text(" " + (open || !long ? post.caption : post.caption.split(whereSeparator: \.isNewline).joined(separator: " ")))).lineLimit(open || !long ? nil : 2).fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle()).onTapGesture { open = true }
                if long && !open { Button("more") { open = true }.foregroundStyle(.secondary) }
            }
            if post.commentCount > 0 && !post.commentsDisabled {
                Button(post.commentCount == 1 ? "View 1 comment" : "View all \(Format.count(post.commentCount)) comments") { Nav.shared.open("/p/\(post.code)/comments/") }.foregroundStyle(.secondary)
            }
            if post.takenAt > 0 {
                let old = AppSettings.shared.isOn("oldDates") && Format.isOld(post.takenAt, days: AppSettings.shared.oldDays)
                Text(Format.ago(post.takenAt)).font(.system(size: 12, weight: old ? .bold : .regular)).foregroundStyle(old ? Color(red: 0.93, green: 0.29, blue: 0.34) : .secondary)
            }
        }
        .font(.system(size: 14)).buttonStyle(.plain).padding(.horizontal, 12)
    }
}

private struct BigHeart: View {
    let count: Int
    @State private var on = false
    var body: some View {
        Image(systemName: "heart.fill").font(.system(size: 90)).foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 8)
            .scaleEffect(on ? 1 : 0.2).opacity(on ? 1 : 0)
            .onChange(of: count) { _, n in
                withAnimation(.spring(duration: 0.28, bounce: 0.5)) { on = true }
                Task { try? await Task.sleep(nanoseconds: 700_000_000); if n == count { withAnimation(.easeOut(duration: 0.2)) { on = false } } }
            }
    }
}

private struct Slide: View {
    let media: Media; let width: CGFloat; let height: CGFloat; let tags: Bool; let current: Bool
    let tap: () -> Void; let like: () -> Void
    @ObservedObject private var signal = Signal.shared
    @State private var playing = false

    var body: some View {
        ZStack {
            // Smaller pictures on a weak signal.
            Pic(media.picture(minWidth: signal.gentle ? 480 : 1080).flatMap { URL(string: $0.url) }, size: max(width, height), spinner: true)
                .frame(width: width, height: height).clipped().accessibilityLabel(media.alt)
            if let v = media.videoURL, let url = URL(string: v) {
                if playing { FeedVideo(url: url, current: current) } else {
                    Image(systemName: "play.fill").font(.system(size: 30)).foregroundStyle(.white).frame(width: 68, height: 68).background(.black.opacity(0.5), in: Circle())
                }
            }
            if !media.tags.isEmpty && !playing {
                if tags {
                    ForEach(media.tags, id: \.username) { t in
                        Button { Nav.shared.open("/\(t.username)/") } label: {
                            Text(t.username).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 6)
                                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain).position(x: width * min(0.88, max(0.12, t.x)), y: height * min(0.92, max(0.04, t.y)) + 18)
                    }
                }
                Button(action: tap) { Image(systemName: "person.fill").font(.system(size: 13)).foregroundStyle(.white).frame(width: 28, height: 28).background(.black.opacity(0.6), in: Circle()) }
                    .buttonStyle(.plain).accessibilityLabel("Tags").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(10)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: like)
        .onTapGesture { if media.videoURL != nil { playing = true } else if !media.tags.isEmpty { tap() } }
    }
}

/// A video with Apple's own controls (scrubber, Picture in Picture), looping, with a 1x/2x button.
private struct FeedVideo: View {
    let url: URL; let current: Bool
    @StateObject private var p = LoopPlayer()
    var body: some View {
        PlayerBox(player: p)
            .overlay(alignment: .topTrailing) {
                if AppSettings.shared.isOn("speedButton") {
                    Button { p.fast.toggle() } label: {
                        Text(p.fast ? "2×" : "1×").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(minWidth: 44, minHeight: 32)
                            .background(p.fast ? Color(red: 0.88, green: 0.19, blue: 0.42).opacity(0.9) : .black.opacity(0.6), in: Capsule())
                    }.buttonStyle(.plain).padding(10).padding(.top, 38)
                }
            }
            .onAppear { p.start(url) }
            .onChange(of: current) { _, on in if !on { p.pause() } }
            .onVisible(0.3) { on in if !on { p.pause() } }
    }
}

@MainActor
final class LoopPlayer: ObservableObject {
    let player = AVPlayer()
    var inPiP = false
    @Published var fast = false { didSet { player.defaultRate = fast ? 2 : 1; if player.timeControlStatus != .paused { player.rate = player.defaultRate } } }
    private var end: NSObjectProtocol?
    func start(_ url: URL) {
        guard player.currentItem == nil else { return }
        let i = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: i)
        end = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: i, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.player.seek(to: .zero); self?.player.play() }
        }
        player.play()
    }
    func pause() { if !inPiP { player.pause() } }
    deinit { if let end { NotificationCenter.default.removeObserver(end) } }
}
struct PlayerBox: UIViewControllerRepresentable {
    let player: LoopPlayer
    func makeCoordinator() -> C { C(player) }
    /// Holds the player, so a playing video can't hide the clock.
    final class Holder: UIViewController {
        let inside: AVPlayerViewController
        init(_ v: AVPlayerViewController) { inside = v; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { nil }
        override func viewDidLoad() {
            super.viewDidLoad()
            addChild(inside)
            inside.view.frame = view.bounds
            inside.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(inside.view)
            inside.didMove(toParent: self)
        }
        override var childForStatusBarHidden: UIViewController? { nil }
        override var prefersStatusBarHidden: Bool { false }
    }
    func makeUIViewController(context: Context) -> Holder {
        let v = AVPlayerViewController()
        v.player = player.player; v.allowsPictureInPicturePlayback = true; v.canStartPictureInPictureAutomaticallyFromInline = true
        v.videoGravity = .resizeAspect; v.delegate = context.coordinator
        return Holder(v)
    }
    func updateUIViewController(_ v: Holder, context: Context) {}
    static func dismantleUIViewController(_ v: Holder, coordinator: C) { coordinator.p.pause() }
    final class C: NSObject, AVPlayerViewControllerDelegate {
        let p: LoopPlayer
        init(_ p: LoopPlayer) { self.p = p }
        func playerViewControllerWillStartPictureInPicture(_ v: AVPlayerViewController) { MainActor.assumeIsolated { p.inPiP = true } }
        func playerViewControllerDidStopPictureInPicture(_ v: AVPlayerViewController) { MainActor.assumeIsolated { p.inPiP = false } }
    }
}

@MainActor
enum ShareSheet {
    static func show(_ url: URL) {
        guard var top = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.rootViewController else { return }
        while let p = top.presentedViewController { top = p }
        top.present(UIActivityViewController(activityItems: [url], applicationActivities: nil), animated: true)
    }
}
