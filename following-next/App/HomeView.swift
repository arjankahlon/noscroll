import SwiftUI

struct HomeView: View {
    @ObservedObject private var home = HomeStore.shared
    @ObservedObject private var nav = Nav.shared
    @ObservedObject private var signal = Signal.shared
    @State private var menu: Post?

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        VStack(spacing: 0) { TopLine(); StoryRowView() }.id("top")
                        Section {
                            FeedList(feed: home.feed, width: geo.size.width, menu: $menu)
                        } header: { header }
                    }
                }
                .refreshable { await Nav.refreshHome() }
                #if DEBUG
                .onChange(of: nav.scrollTo) { _, c in scroll.scrollTo(c, anchor: .top) }
                #endif
                .onChange(of: nav.toTop) { _, _ in withAnimation { scroll.scrollTo("top", anchor: .top) } }
            }
        }
        .background(Color(.systemBackground))
        // Photos pass under the top bar, not behind the clock.
        .overlay(alignment: .top) { Color(.systemBackground).frame(height: 0).background(Color(.systemBackground).ignoresSafeArea(edges: .top)) }
        .sheet(item: $menu) { PostMenu(post: $0) }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            ForEach(FeedMode.allCases.filter { AppSettings.shared.enabledFeeds.contains($0.rawValue) }, id: \.self) { m in
                Button { home.show(m) } label: {
                    Text(m.title).font(.system(size: 24, weight: .bold)).foregroundStyle(home.mode == m ? Color.primary : Color(.systemGray2))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(home.mode == m ? .isSelected : [])
            }
            Spacer()
            Button { Haptic.tap(); nav.open("/notifications/") } label: { Image(systemName: "heart").font(.system(size: 24)).frame(width: 44, height: 36) }
                .buttonStyle(.plain).accessibilityLabel("Notifications")
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 4)
        .background(Color(.systemBackground))
    }
}

/// "12/120 stories seen" and the offline stories button.
private struct TopLine: View {
    @ObservedObject private var s = StoryStore.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var signal = Signal.shared

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                if settings.isOn("storyCount") { Text(s.counter).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
                Spacer()
                if settings.isOn("offlineStories") {
                    let l = label
                    Button {
                        if let id = s.buttonTapped(), let r = s.row.items.first(where: { $0.id == id }) { Nav.shared.open(r) }
                    } label: {
                        HStack(spacing: 5) { Image(systemName: l.1); Text(l.0) }.font(.system(size: 14, weight: .semibold)).foregroundStyle(l.2).frame(height: 28)
                    }
                    .buttonStyle(.plain)
                } else {
                    if signal.offline { Label("Offline", systemImage: "wifi.slash").font(.system(size: 14, weight: .semibold)).foregroundStyle(Self.orange) }
                    else { Text("Following " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")).font(.system(size: 12)).foregroundStyle(.secondary) }
                }
            }
        }
        // Over the gap below, so nothing moves when it comes and goes.
        .overlay(alignment: .bottom) {
            if let p = s.library.progress, p.total > 0 {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(.systemFill))
                        Capsule().fill(Color.accentColor).frame(width: g.size.width * Double(p.done) / Double(p.total))
                    }
                }.frame(height: 3).offset(y: 2)
            }
        }
        .padding(.horizontal, 14)
    }
    private static let orange = Color(red: 0.88, green: 0.48, blue: 0)
    private var label: (String, String, Color) {
        let n = s.savedCount
        if s.finding { return ("Finding stories…", "icloud.and.arrow.down", .primary) }
        if let p = s.library.progress { return ("Loading \(p.done) of \(p.total)", "icloud.and.arrow.down", .primary) }
        if let e = s.problem { return (e, "icloud.and.arrow.down", .red) }
        if signal.offline { return (n > 0 ? "Offline · \(n) available" : "Offline", "wifi.slash", Self.orange) }
        if n > 0 { return ("\(n) available offline", "arrow.down.circle", Color(red: 0.12, green: 0.62, blue: 0.33)) }
        return ("Load offline stories", "icloud.and.arrow.down", .primary)
    }
}

/// The posts, the caught-up divider, and what's at the end.
private struct FeedList: View {
    let feed: Feed
    let width: CGFloat
    @Binding var menu: Post?
    @ObservedObject private var home = HomeStore.shared
    @ObservedObject private var stories = StoryStore.shared
    @ObservedObject private var signal = Signal.shared

    var body: some View {
        ForEach(feed.fresh) { p in card(p, last: p.id == feed.fresh.dropLast(2).last?.id || p.id == feed.fresh.last?.id) }
        if feed.caughtUp && feed.footer != .none {
            CaughtUp(mode: feed.mode, folded: feed.folded, nothingMore: feed.earlier.isEmpty && feed.footer == .end, count: AppSettings.shared.isOn("storyCount") ? stories.counter : "")
        }
        if !feed.folded { ForEach(feed.earlier) { p in card(p, last: p.id == feed.earlier.dropLast(2).last?.id || p.id == feed.earlier.last?.id) } }
        footer
    }
    private func card(_ p: Post, last: Bool) -> some View {
        PostCard(post: p, width: width, bio: home.bio(p.user)) { menu = p }
            .equatable()
            .onAppear { if last { home.loadMore() } }
    }
    @ViewBuilder private var footer: some View {
        Group {
            switch feed.footer {
            case .looking:
                if signal.offline { offline } else {
                    VStack(spacing: 14) {
                        ProgressView().controlSize(.large)
                        Text(feed.mode == .friends ? "Looking for recent posts from private accounts you follow…" : "Loading your feed…")
                    }.padding(.top, 60)
                }
            case .loading: ProgressView().id(feed.fresh.count + feed.earlier.count).onAppear { home.loadMore() }
            case .end: Text("That's everything for now.").onAppear { home.nudge() }
            case .none: Text(feed.mode == .all ? "No recent posts." : "No recent posts from accounts you follow.")
            case .failed:
                if signal.offline { offline } else {
                    VStack(spacing: 8) { Text("Couldn't load posts."); Button("Try again") { home.retry() }.fontWeight(.semibold) }
                }
            case .hidden: EmptyView()
            }
        }
        .font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        .frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.vertical, 28)
        .padding(.bottom, 40)
    }
    private var offline: some View {
        VStack(spacing: 8) {
            Image(systemName: "wifi.slash").font(.system(size: 28))
            Text(feed.isEmpty ? "No connection" : "No connection. More posts load when it's back.").fontWeight(.semibold)
            if feed.isEmpty && stories.savedCount > 0 { Text("You have \(stories.savedCount) \(stories.savedCount == 1 ? "person's" : "people's") stories saved above.") }
        }.padding(.top, feed.isEmpty ? 50 : 0)
    }
}

/// The green check, drawn in each time it comes into view.
private struct CaughtUp: View {
    let mode: FeedMode; let folded: Bool; let nothingMore: Bool; let count: String
    @State private var ring = 0.0
    @State private var tick = 0.0
    @State private var visible = false
    private static let blue = Color(red: 0, green: 0.584, blue: 0.965)   // #0095f6
    private static let green = Color(red: 0.122, green: 0.616, blue: 0.333)

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().trim(from: 0, to: ring).stroke(Self.green, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                Path { p in p.move(to: CGPoint(x: 17, y: 29)); p.addLine(to: CGPoint(x: 24.3, y: 36.4)); p.addLine(to: CGPoint(x: 39, y: 20.4)) }
                    .trim(from: 0, to: tick).stroke(Self.green, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 56, height: 56).padding(.bottom, 4)
            .onVisible(0.7) { on in if on { draw() } else if visible { visible = false; ring = 0; tick = 0 } }
            Text("You're all caught up").font(.system(size: 20, weight: .bold)).foregroundStyle(Self.green)
            words.font(.system(size: 14)).foregroundStyle(.secondary)
            if folded { Button("View earlier posts") { HomeStore.shared.unfold() }.font(.system(size: 14, weight: .semibold)).tint(Self.blue).buttonStyle(.borderless).padding(.top, 8) }
            if !count.isEmpty { Text(count).font(.system(size: 16, weight: .semibold)).padding(.top, 8) }
        }
        .multilineTextAlignment(.center).padding(.horizontal, 24).padding(.vertical, 28).frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Divider() }
        .onChange(of: Nav.shared.tab) { _, t in if t == .home, visible { visible = false; draw() } }
    }
    private func draw() {
        guard !visible else { return }
        visible = true; ring = 0; tick = 0
        withAnimation(.easeInOut(duration: 0.38).delay(0.08)) { ring = 1 }
        withAnimation(.easeInOut(duration: 0.3).delay(0.42)) { tick = 1 }
        Task { try? await Task.sleep(nanoseconds: 700_000_000); if visible { Haptic.done() } }
    }
    private var words: Text {
        let a: Text
        switch mode {
        case .friends: a = Text("You've seen all new posts from ") + Text("private").bold() + Text(" accounts.")
        case .following: a = Text("You've seen all new posts from accounts you ") + Text("follow").bold() + Text(".")
        case .all: a = Text("You've seen all new posts in ") + Text("All").bold() + Text(".")
        }
        if folded || nothingMore { return a }
        return a + Text(" Here are earlier ones" + (AppSettings.shared.isOn("hideLikedEarlier") ? " you haven't liked yet." : "."))
    }
}

/// Mute, unfollow and the bio, from a post's menu.
private struct PostMenu: View {
    let post: Post
    @Environment(\.dismiss) private var dismiss
    @State private var sure = false
    @State private var busy: String?
    @State private var said: String?

    var body: some View {
        VStack(spacing: 0) {
            Text("@" + post.user.username).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary).padding(.vertical, 14)
            if let said { Text(said).font(.system(size: 14)).foregroundStyle(.secondary).padding(20) } else {
                let home = HomeStore.shared, showing = home.bio(post.user) != nil
                if showing || home.bioIfShown(post.user) != nil {
                    row(showing ? "Hide bio for this user" : "Show bio for this user") { home.setBio(post.user, hidden: showing); dismiss() }
                }
                row(busy == "mute" ? "Muting…" : "Mute posts") {
                    run("mute") { await home.mute(post.user) } done: { $0 ? "Muted @\(post.user.username)'s posts. Unmute in App settings or their profile's menu." : "Couldn't mute. Try again from their profile." }
                }
                // Not for private accounts: you'd lose access to their posts.
                if post.user.isPrivate != true {
                    row(busy == "unfollow" ? "Unfollowing…" : sure ? "Tap again to unfollow @\(post.user.username)" : "Unfollow", red: true) {
                        guard sure else { sure = true; return }
                        run("unfollow") { await home.unfollow(post.user) } done: { $0 ? "Unfollowed @\(post.user.username)." : "Couldn't unfollow. Try again from their profile." }
                    }
                }
                row("Cancel") { dismiss() }
            }
            Spacer(minLength: 0)
        }
        .presentationDetents([.height(290)]).presentationDragIndicator(.visible)
    }
    private func row(_ t: String, red: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(t).font(.system(size: 16, weight: red ? .semibold : .regular)).foregroundStyle(red ? Color.red : .primary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 14).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(busy != nil)
    }
    private func run(_ what: String, _ f: @escaping () async -> Bool, done: @escaping (Bool) -> String) {
        busy = what
        Task { said = done(await f()); try? await Task.sleep(nanoseconds: 1_400_000_000); dismiss() }
    }
}

/// Tells when at least this much of a view is on screen, and when it no longer is.
struct VisibleModifier: ViewModifier {
    let part: Double; let change: (Bool) -> Void
    @State private var on = false
    func body(content: Content) -> some View {
        content.background(GeometryReader { g in
            let f = g.frame(in: .global), h = UIScreen.main.bounds.height
            let shown = max(0, min(f.maxY, h) - max(f.minY, 0)) / max(1, min(f.height, h))
            Color.clear.onChange(of: shown >= part, initial: true) { _, v in if v != on { on = v; change(v) } }
        }).onDisappear { if on { on = false; change(false) } }
    }
}
extension View { func onVisible(_ part: Double, _ change: @escaping (Bool) -> Void) -> some View { modifier(VisibleModifier(part: part, change: change)) } }
