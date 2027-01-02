import AVFoundation
import BackgroundTasks
import SwiftUI

/// Following: Instagram with four tabs and nothing else. See FEATURES.md for what it does and how.
@main
struct FollowingApp: App {
    init() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Actions.taskId, using: nil) { t in
            guard let t = t as? BGAppRefreshTask else { return }
            Task { @MainActor in Actions.shared.background(t) }
        }
        MainActor.assumeIsolated { Instagram.shared.prepare() }
        // Video sound plays with the silent switch on, and Picture in Picture outside the app.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }
    var body: some Scene { WindowGroup { RootView() } }
}

enum Tab: String, CaseIterable, Identifiable {
    case home, search, messages, profile
    var id: String { rawValue }
    var symbol: String { switch self { case .home: return "house"; case .search: return "magnifyingglass"; default: return "person.crop.circle" } }
    @MainActor var start: URL {
        let b = "https://www.instagram.com"
        switch self {
        case .home: return URL(string: b)!
        case .search: return URL(string: AppSettings.shared.isOn("explorePage") ? b + "/explore/" : b + "/explore/search/")!
        case .messages: return URL(string: b + "/direct/inbox/")!
        case .profile: return URL(string: Me.shared.username.isEmpty ? b + "/accounts/edit/" : b + "/\(Me.shared.username)/")!
        }
    }
}

/// What's open on top of the tabs. The only place that decides it.
@MainActor
final class Nav: ObservableObject {
    static let shared = Nav()
    enum Viewer: Identifiable {
        case story(StorySession, from: String), stack(Stack)
        var id: String { "viewer" }
    }
    @Published var tab: Tab = .home
    @Published var viewer: Viewer?
    /// On top of the tabs, or of the viewer: pages, and stories opened from pages, in the order they
    /// were opened. Each waits under the next, so going back lands where you were.
    enum Over: Identifiable {
        case page(WebPage), story(GuestStory)
        var id: ObjectIdentifier { switch self { case .page(let p): return ObjectIdentifier(p); case .story(let g): return ObjectIdentifier(g) } }
    }
    @Published private(set) var over: [Over] = []
    var page: WebPage? { if case .page(let p)? = over.last { return p }; return nil }
    /// The story viewer is what's on screen: it shows messages itself.
    var storyOnTop: Bool {
        if let o = over.last { if case .story = o { return true }; return false }
        if case .story? = viewer { return true }
        return false
    }
    /// Goes up when Home should go back to the top.
    @Published var toTop = 0
    @Published var badge = 0
    #if DEBUG
    @Published var scrollTo = ""
    #endif
    @Published var showSettings = false
    private(set) var tabs: [Tab: WebPage] = [:]

    func web(_ t: Tab) -> WebPage {
        if let w = tabs[t] { return w }
        let w = WebPage(.tab(t))
        tabs[t] = w
        w.open(t.start)
        return w
    }

    /// A post, profile or comments, full screen over the tabs, or over the story you opened it from
    /// (which waits underneath).
    /// at, fast: where a video is, and whether it's at 2×, to go on from there on the page.
    func open(_ path: String, at: Double? = nil, fast: Bool = false) {
        guard let u = URL(string: "https://www.instagram.com" + path) else { return }
        // Instagram's story pages always load in full: the rest can use the page that's waiting.
        let p = spare ?? WebPage(.over)
        spare = nil
        p.resume = at.map { ($0, fast) }
        if path.hasPrefix("/stories/") { p.open(u) } else { p.turn(to: u) }
        withAnimation(.easeOut(duration: 0.22)) { if page != nil { over.removeLast() }; over.append(.page(p)) }
    }
    func closePage() {
        guard page != nil else { return }
        withAnimation(.easeIn(duration: 0.18)) { _ = over.removeLast() }
        Task { try? await Task.sleep(nanoseconds: 300_000_000); makeSpare() }
    }
    /// Someone's story from a page (their ring on a profile, a link, a chat): in the app's own viewer.
    func openStory(_ name: String, pk: String? = nil) {
        if case .story? = over.last { return }   // a second tap while it opens
        StoryStore.shared.viewerOpened()
        withAnimation(.easeOut(duration: 0.2)) { over.append(.story(GuestStory(name, pk))) }
    }
    func closeStory(_ g: GuestStory) {
        guard over.last?.id == ObjectIdentifier(g) else { return }
        withAnimation(.easeIn(duration: 0.2)) { _ = over.removeLast() }
        let more = viewer != nil || over.contains { if case .story = $0 { return true }; return false }
        if more { StoryStore.shared.letGo(); StoryStore.shared.rebuild() } else { StoryStore.shared.viewerClosed() }
        page?.showRings()
        for t in tabs.values { t.showRings() }
    }
    #if DEBUG
    func closeAll() { while !over.isEmpty { if case .story(let g)? = over.last { closeStory(g) } else { closePage() } }; viewer = nil }
    #endif
    /// One page kept warm, so a profile or post opens at once.
    @Published private(set) var spare: WebPage?
    func makeSpare() {
        guard over.isEmpty, Instagram.shared.signIn == .yes, !Signal.shared.gentle, !Signal.shared.offline else { return }
        if let s = spare, s.state != .failed, Date().timeIntervalSince(s.made) < 1800 { return }
        let s = WebPage(.over)
        s.warm()
        spare = s
    }
    func dropSpare() { spare = nil }

    /// The row as it was when the viewer opened: watching someone can move their bubble, and the
    /// viewer shouldn't lose its place.
    private var trail: [RowItem] = []

    /// A bubble in the story row.
    func open(_ r: RowItem, back: Bool = false) {
        if viewer == nil { trail = StoryStore.shared.row.items }
        switch r.kind {
        case .stack(let s): StoryStore.shared.openedStack(s); viewer = .stack(s)
        case .person: if let s = StoryStore.shared.session(from: r.id, in: trail, back: back) { viewer = .story(s, from: r.id) }
        }
        if viewer != nil { StoryStore.shared.viewerOpened() }
    }
    /// Past the end of a viewer: the next bubble. Forward from there closes at the end of the row;
    /// back at the start stays put (false).
    @discardableResult
    func step(from id: String, _ dir: Int, unseenOnly: Bool = false) -> Bool {
        var i = (trail.firstIndex { $0.id == id } ?? -1) + dir
        while trail.indices.contains(i), !trail[i].opens || (unseenOnly && !trail[i].unseen) { i += dir }
        if id != "", trail.indices.contains(i) { open(trail[i], back: dir < 0); return true }
        if dir > 0 { viewer = nil }
        return false
    }
    func viewerGone() {
        StoryStore.shared.viewerClosed()
    }

    func tapped(_ t: Tab) {
        Haptic.tap()
        guard t == tab else { tab = t; return }
        switch t {
        case .home: toTop += 1; Task { await Self.refreshHome() }
        case .profile: web(t).backToOwnProfile()
        default: web(t).open(t.start)
        }
    }
    static func refreshHome() async {
        NotificationCenter.default.post(name: RefreshReminder.checkNow, object: nil)
        async let a: Void = HomeStore.shared.refresh()
        async let b: Void = StoryStore.shared.refresh()
        _ = await (a, b)
        Task { await StoryStore.shared.fillReels() }
    }
    func settingsChanged() {
        HomeStore.shared.settingsChanged()
        StoryStore.shared.settingsChanged()
        for t in tabs.values { t.settingsChanged() }
        spare = nil
        makeSpare()
    }
    func signedIn() { tabs = [:]; spare = nil; Task { await Launch.begin() } }
}

@MainActor
enum Launch {
    private static var looking = false
    /// Everyone you follow with a story up, whatever else is going on (downloads can take many minutes).
    private static func lookForEveryone() {
        guard !looking else { return }
        looking = true
        // The saved list is used until this is in.
        Task { try? await Task.sleep(nanoseconds: 20_000_000_000); await MutedSync.shared.refresh(); StoryStore.shared.dropMuted() }
        Task {
            while true {
                await StoryStore.shared.findEveryone()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }
    /// Once, after updating from 1.x: what you've seen and which bios you hid. Its saved stories are
    /// deleted two days later, when the last of them has expired.
    private static func comeFromOldVersion() async {
        let d = UserDefaults.standard, k = "next.broughtOver"
        if let t = d.object(forKey: k) as? Date {
            let old = Places.base.deletingLastPathComponent().appendingPathComponent("OfflineStories")
            if Date().timeIntervalSince(t) > 2 * 86400, FileManager.default.fileExists(atPath: old.path) { try? FileManager.default.removeItem(at: old) }
            return
        }
        d.set(Date(), forKey: k)
        let o = await Instagram.shared.oldNotes()
        HomeStore.shared.bringOver(o); StoryStore.shared.bringOver(o)
        Instagram.shared.log("from 1.x: " + o.map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", "))
    }
    /// The feed's first posts, then everything else.
    static func begin() async {
        await comeFromOldVersion()
        async let row: Void = StoryStore.shared.refresh()
        HomeStore.shared.loadMore()
        // Alongside the row, not after it.
        lookForEveryone()
        await row
        guard Instagram.shared.signIn == .yes else { return }
        // Again, now that the row is in: the first time you sign in, or if it turns out people are missing.
        Task { await StoryStore.shared.findEveryone() }
        // Give the feed the line to itself until its first posts are in.
        for _ in 0..<40 where !HomeStore.shared.feed.ready && !HomeStore.shared.feed.failed { try? await Task.sleep(nanoseconds: 250_000_000) }
        await Instagram.shared.warmUp()
        Nav.shared.makeSpare()
        await StoryStore.shared.fillReels()
        await StoryStore.shared.resume()
        Actions.shared.send()
        // Messages opens at once later, and its page has the unread count.
        if !Signal.shared.gentle, !Signal.shared.offline { _ = Nav.shared.web(.messages) }
    }
}

struct RootView: View {
    @ObservedObject private var nav = Nav.shared
    @ObservedObject private var signal = Signal.shared
    @ObservedObject private var ig = Instagram.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var guide = Guide.shared
    @ObservedObject private var pic = ProfilePic.shared
    @ObservedObject private var actions = Actions.shared
    @StateObject private var reminder = RefreshReminder()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            HiddenBrowser().frame(width: 1, height: 1).opacity(0.01).allowsHitTesting(false).accessibilityHidden(true)
            VStack(spacing: 0) {
                if reminder.show { RefreshBanner(reminder: reminder); Color(.systemBackground).frame(height: 8) }
                TabView(selection: Binding(get: { nav.tab }, set: { nav.tapped($0) })) {
                    ForEach(Tab.allCases) { t in
                        TabContent(tab: t).tag(t).tabItem { icon(t) }.badge(t == .messages ? nav.badge : 0)
                    }
                }
                .tint(.primary)
            }
            .accessibilityHidden(!nav.over.isEmpty || ig.signIn == .no)
            if nav.viewer == nil { Overs().zIndex(2) }
            if ig.signIn == .no { SignInView().zIndex(3) }
        }
        .overlay(alignment: .bottom) {
            if let n = actions.note, !nav.storyOnTop { Toast(text: n).padding(.bottom, 90).transition(.opacity) }
        }
        .animation(.easeInOut(duration: 0.2), value: actions.note)
        .fullScreenCover(item: $nav.viewer, onDismiss: { nav.viewerGone() }) { _ in ViewerHost().followsLook() }
        .background {
            // One screen can have one cover each: these two hang on views of their own.
            Color.clear.fullScreenCover(isPresented: $guide.show) { RefreshGuideView(reminder: reminder) }
            Color.clear.fullScreenCover(isPresented: $nav.showSettings, onDismiss: {
                guard settings.changed else { return }
                settings.markSeen()
                nav.settingsChanged()
            }) { SettingsView() }
        }
        .onChange(of: guide.show) { _, on in if on { reminder.guideWasOpened() } }
        .onChange(of: guide.feedbackRequest) { _, _ in nav.web(.messages).open(Guide.feedbackURL); nav.tab = .messages }
        .onChange(of: signal.offline) { _, off in
            StoryStore.shared.signalChanged()
            guard !off else { return }
            Actions.shared.send()
            HomeStore.shared.signalReturned()
            for t in nav.tabs.values { t.signalReturned() }
            for case .page(let p) in nav.over { p.signalReturned() }
        }
        .onChange(of: phase) { _, p in
            if p == .active { StoryStore.shared.library.dropExpired(); Actions.shared.send(); Task { await StoryStore.shared.resume() }; nav.makeSpare() }
            if p == .background { StoryStore.shared.letGo(); HomeStore.shared.save(); Actions.shared.leavingApp() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in nav.dropSpare() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in StoryStore.shared.quitting() }
        .task {
            Actions.shared.box.finished = { a, sent in
                if sent {
                    if case .storyReply = a { Actions.shared.say("Reply sent") }
                    StoryStore.shared.finished(a); return
                }
                if case let .storyLike(pk, on) = a { StoryStore.shared.likeRefused(pk, on) }
                else if case .storyReply = a { Actions.shared.say("Reply not sent: Instagram didn't accept it") }
                else if case .storySeen = a { StoryStore.shared.finished(a) }
                else { HomeStore.shared.refused(a) }
            }
            #if DEBUG
            DebugHooks.start()
            #endif
            await Launch.begin()
        }
        .followsLook()
    }

    @ViewBuilder private func icon(_ t: Tab) -> some View {
        if t == .profile, let p = pic.image { Image(uiImage: p).renderingMode(.original).accessibilityLabel("Profile") }
        else if t == .messages { Image(uiImage: PlaneIcon.image).renderingMode(.template).accessibilityLabel("Messages") }
        else { Image(systemName: t.symbol).accessibilityLabel(t.rawValue.capitalized) }
    }
}

private struct TabContent: View {
    let tab: Tab
    @ObservedObject private var nav = Nav.shared
    var body: some View {
        if tab == .home { HomeView() }
        else if nav.tab == tab || nav.tabs[tab] != nil { WebTab(page: nav.web(tab)) }
        else { Color(.systemBackground) }
    }
}

/// The hidden browser has to be on screen somewhere, or iOS puts it to sleep.
private struct HiddenBrowser: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { Instagram.shared.web }
    func updateUIView(_ v: UIView, context: Context) {}
}

struct Toast: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 10).background(.black.opacity(0.8), in: Capsule())
    }
}

enum PlaneIcon {
    static let image = draw(26)
    /// The paper plane, on the tab bar and on posts.
    static func draw(_ side: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            let s = (side - 2) / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 1 + x * s, y: 1 + y * s) }
            let b = UIBezierPath()
            b.move(to: p(21.5, 2.5)); b.addLine(to: p(2.5, 9.8)); b.addLine(to: p(9.8, 13)); b.addLine(to: p(13, 20.5)); b.close()
            b.move(to: p(9.8, 13)); b.addLine(to: p(21.5, 2.5))
            b.lineWidth = 2; b.lineJoinStyle = .round; b.lineCapStyle = .round
            UIColor.black.setStroke(); b.stroke()
        }.withRenderingMode(.alwaysTemplate)
    }
}
