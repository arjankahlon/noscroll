import AVFoundation
import SwiftUI

/// One full-screen viewer; what's in it changes as you move from people to a stack and back.
struct ViewerHost: View {
    @ObservedObject private var nav = Nav.shared
    @ObservedObject private var actions = Actions.shared
    @State private var last: Nav.Viewer?
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch nav.viewer ?? last {
            case .story(let s, let from): StoryViewer(start: s).id(from)
            case .stack(let g): StackViewer(group: g).id(g.id)
            case nil: EmptyView()
            }
            if nav.viewer != nil { Overs().zIndex(2) }
        }
        .overlay(alignment: .bottom) { if let n = actions.note, !nav.storyOnTop { Toast(text: n).padding(.bottom, 90) } }
        .onAppear { last = nav.viewer }
    }
}

/// The pages, and the stories opened from them, on top of the tabs or of the viewer.
struct Overs: View {
    @ObservedObject private var nav = Nav.shared
    var body: some View {
        ZStack {
            ForEach(nav.over) { o in
                switch o {
                case .page(let p): OverPage(page: p).transition(.move(edge: .trailing))
                case .story(let g): GuestScreen(guest: g).transition(.move(edge: .bottom))
                }
            }
        }
    }
}

/// Someone's story opened from a page, looked up first.
@MainActor
final class GuestStory: ObservableObject {
    let name: String
    private let pk: String?
    @Published private(set) var session: StorySession?
    @Published private(set) var problem: String?
    init(_ name: String, _ pk: String?) { self.name = name; self.pk = pk; load() }
    func load() {
        problem = nil
        Task {
            do { session = try await StoryStore.shared.guest(name, pk: pk) }
            catch StoryStore.GuestError.gone { problem = "This story isn't available any more" }
            catch { problem = Signal.shared.offline ? "No connection" : "Couldn't load this story" }
        }
    }
}

private struct GuestScreen: View {
    @ObservedObject var guest: GuestStory
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let s = guest.session { StoryViewer(start: s, guest: guest) }
            else {
                VStack(spacing: 12) {
                    if let p = guest.problem { Text(p); Button("Try again") { guest.load() }.buttonStyle(.bordered) } else { ProgressView().tint(.white).controlSize(.large) }
                }.foregroundStyle(.white)
                Button { Nav.shared.closeStory(guest) } label: { Image(systemName: "xmark").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 40, height: 40).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Close").padding(.trailing, 10).padding(.top, 20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
    }
}

/// How far the story on screen has got. Apart from the viewer, so only the bar redraws with it.
@MainActor
final class StoryClock: ObservableObject {
    @Published private(set) var part = 0.0
    private var spent = 0.0
    private var turn = -1
    private var timer: Timer?
    var running = false
    /// Seconds a photo stays: Instagram's 5, and 20% more. A video stays for as long as it is.
    static let photo = 6.0
    var length: Double? = photo
    var video: StoryVideo?
    /// Called once per story, with the story it was for.
    var done: (Int) -> Void = { _ in }
    private var told = false

    func begin(_ t: Int, length: Double?, video: StoryVideo?) {
        turn = t; self.length = length; self.video = video; spent = 0; told = false; running = false
        part = 0
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }
    func stop() { timer?.invalidate(); timer = nil }
    private func tick() {
        guard running, !told else { return }
        if let v = video {
            part = v.fraction
            if v.ended { told = true; part = 1; done(turn) }
        } else if let l = length {
            spent += 1 / 30
            part = min(1, spent / l)
            if spent >= l { told = true; done(turn) }
        }
    }
}

struct StoryViewer: View {
    @ObservedObject private var store = StoryStore.shared
    @ObservedObject private var signal = Signal.shared
    @ObservedObject private var nav = Nav.shared
    @ObservedObject private var settings = AppSettings.shared
    @State private var s: StorySession
    @StateObject private var clock = StoryClock()
    @StateObject private var video = StoryVideo()
    @State private var pressed: Date?
    @State private var bare = false        // a finger is resting on it: only the story shows
    @State private var drag: CGFloat = 0
    @State private var text = ""
    @State private var note: String?
    @State private var noteEnds: Task<Void, Never>?
    @State private var shown = -1          // the turn whose picture is up
    @State private var menu = false
    @State private var frozen = false      // held: stays put until you move on or press play
    @State private var asking = false
    @FocusState private var typing: Bool
    @Environment(\.scenePhase) private var phase
    /// Saved stories (no signal, or tapped while saved).
    private let saved: Bool
    private let unseenOnly: Bool

    /// Opened from a page rather than the row: just this person.
    private let guest: GuestStory?

    init(start: StorySession, guest: GuestStory? = nil) {
        self.guest = guest
        _s = State(initialValue: start)
        let first = start.people.first?.user.username ?? ""
        let row = StoryStore.shared.row.items.first { if case .person(let p) = $0.kind { return p.user.username == first }; return false }
        saved = Signal.shared.offline || (row?.saved ?? false)
        unseenOnly = !(row?.saved ?? false) && (row?.unseen ?? false)
    }

    private var covered: Bool { guest.map { nav.over.last?.id != ObjectIdentifier($0) } ?? !nav.over.isEmpty }
    private var held: Bool { pressed != nil || frozen || typing || menu || asking || covered || phase != .active }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()
                // The keyboard covers the picture's bottom rather than shrinking it.
                GeometryReader { g in picture(g.size).frame(width: g.size.width, height: g.size.height, alignment: .top) }.ignoresSafeArea(.keyboard)
                touch(geo.size)
                VStack(spacing: 0) {
                    header.padding(.horizontal, 10).padding(.top, 6)
                    if let i = s.item, i.isShare, i.isVideo { SpeedPill(fast: $video.fast).frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 14).padding(.top, 44) }   // clear of the time a shared reel shows in its corner
                    if let note { Toast(text: note).frame(maxWidth: .infinity, alignment: .trailing).padding(10).transition(.opacity) }
                    Spacer()
                    if s.item != nil { chips; bottom }
                }
                .opacity(bare ? 0 : 1)
            }
            .offset(y: max(0, drag))
        }
        .onHold(pressed) { on in
            let hide = on && drag == 0 && !typing
            if hide { noteEnds?.cancel() }
            withAnimation(.easeOut(duration: 0.15)) { bare = hide; if hide { note = nil } }
        }
        .statusBarHidden(!covered)
        .onAppear { clock.done = { t in if t == s.turn { forward() } }; arrived() }
        .onDisappear { clock.stop(); video.show(nil) }
        .onChange(of: s.turn) { _, _ in arrived() }
        .onChange(of: held) { _, _ in play() }
        .onChange(of: signal.returns) { _, _ in fetch() }
        .onReceive(Actions.shared.$note) { n in if let n, !covered { say(n) } }
        .sheet(isPresented: $menu) { if let p = s.person { StoryMenu(person: p.user, pk: s.item?.pk, say: say) } }
    }

    // MARK: What's on screen

    private func file(_ i: StoryItem) -> URL? { store.library.file(i.pk) ?? URL(string: i.videoURL ?? i.imageURL) }

    @ViewBuilder private func picture(_ size: CGSize) -> some View {
        if let i = s.item {
            let turn = s.turn
            ZStack {
                if i.isVideo {
                    if store.library.file(i.pk) == nil { Pic(URL(string: i.imageURL), size: size.height, fill: false).opacity(video.started ? 0 : 1) }
                    StoryVideoView(player: video.player)
                    if !video.started { ProgressView().tint(.white) }
                } else {
                    Pic(file(i), size: size.height, fill: false, spinner: true) { shown = turn; play() }.id(i.pk)
                }
            }
            .aspectRatio(max(0.5, Double(i.width) / Double(max(1, i.height))), contentMode: .fit).frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        } else if let p = s.person {
            // Never just black: loading, or why not.
            VStack(spacing: 12) {
                if p.items?.isEmpty ?? false { Text("This story isn't available any more") }
                else if p.failed { Text(signal.offline ? "No connection" : "Couldn't load this story"); Button("Try again") { fetch() }.buttonStyle(.bordered) }
                else { ProgressView().tint(.white).controlSize(.large) }
            }
            .foregroundStyle(.white).frame(maxHeight: .infinity).zIndex(5)
        }
    }

    /// One touch area, as in Instagram: touch pauses, a tap moves one story, a sideways swipe one
    /// person, down closes.
    private func touch(_ size: CGSize) -> some View {
        TouchArea(down: { pressed = Date() },
                  move: { d in if d.height > 10, d.height > abs(d.width) { drag = d.height } },
                  up: { t in
                    pressed = nil
                    let dx = t.moved.width, dy = t.moved.height, at = CGPoint(x: t.start.x, y: t.start.y + 100)
                    if dy > 120, dy > abs(dx) { close(); return }
                    if drag != 0 { withAnimation(.spring()) { drag = 0 } }
                    if typing { typing = false; return }
                    if abs(dx) > 50, abs(dx) > abs(dy) { sideways(dx < 0 ? 1 : -1); return }
                    guard t.seconds < 0.3, abs(dx) < 10, abs(dy) < 10 else { frozen = s.item != nil; return }
                    if let l = link(at: at, size) { open(l); return }
                    if let t = spot(at: at, size) { open(t); return }
                    if s.person?.failed == true, abs(at.y - size.height / 2) < 60 { fetch(); return }
                    if at.x < size.width / 3 { backward() } else { forward() }
                  },
                  cancel: { pressed = nil; withAnimation(.spring()) { drag = 0 } })
            .padding(.top, 100).padding(.bottom, 96)
            .accessibilityElement()
            .accessibilityLabel(s.person.map { "Story by \($0.user.username)" } ?? "Story")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 3) {
                let n = max(1, s.person?.items?.count ?? 1)
                ForEach(0..<n, id: \.self) { i in
                    if i == s.index { Bar(clock: clock) } else { Capsule().fill(.white.opacity(i < s.index ? 1 : 0.35)).frame(height: 2.5) }
                }
            }
            HStack(spacing: 8) {
                if let p = s.person {
                    Button { Nav.shared.open("/\(p.user.username)/") } label: {
                        HStack(spacing: 8) {
                            Face(store.library.picture(p.user.username) ?? URL(string: p.user.picURL), 32)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(p.user.username).font(.system(size: 14, weight: .semibold))
                                    if let i = s.item { Text(Format.shortAgo(i.takenAt)).font(.system(size: 14)).opacity(0.75) }
                                }
                                if let m = s.item?.music { Label(m, systemImage: "music.note").font(.system(size: 12)).opacity(0.9) }
                            }.lineLimit(1)
                        }
                    }.allowsHitTesting(!signal.offline)
                }
                Spacer()
                if let i = s.item, let p = s.person {
                    if i.closeFriends == true { CloseBadge(size: 24).padding(.trailing, 2) }
                    if frozen { Button { frozen = false } label: { Image(systemName: "play.fill").font(.system(size: 18)).frame(width: 36, height: 44).contentShape(Rectangle()) }.accessibilityLabel("Play") }
                    let view = store.view(i)
                    // Grey: they'll see you viewed it. White: they won't. Gone once Instagram knows.
                    if view != .told {
                        Button {
                            switch store.toggleQuiet(i, p) {
                            case .told: break
                            case .willTell: say("@\(p.user.username) will see that you viewed this")
                            case .wontTell: say(hiddenNote(p))
                            }
                        } label: {
                            Image(systemName: "eye.slash").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white.opacity(view == .wontTell ? 1 : 0.5)).frame(width: 36, height: 40).contentShape(Rectangle())
                        }.accessibilityLabel("Leave unseen").accessibilityValue(view == .wontTell ? "On" : "Off")
                    }
                    if signal.offline, store.library.file(i.pk) != nil { Image(systemName: "icloud.slash").font(.system(size: 15)).opacity(0.8) }
                    if !signal.offline { Button { menu = true } label: { SettingsIcon().frame(width: 40, height: 44).contentShape(Rectangle()) }.accessibilityLabel("More") }
                }
                Button { close() } label: { Image(systemName: "xmark").font(.system(size: 20, weight: .semibold)).frame(width: 40, height: 44).contentShape(Rectangle()) }.accessibilityLabel("Close")
            }
            .buttonStyle(.plain).foregroundStyle(.white).shadow(color: .black.opacity(0.4), radius: 3)
        }
    }
    private struct Bar: View {
        @ObservedObject var clock: StoryClock
        var body: some View {
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.35)); Capsule().fill(.white).frame(width: g.size.width * clock.part) } }.frame(height: 2.5)
        }
    }

    /// Under the story: links, something to answer, and the tags you can't tap on the story itself
    /// ("Show tags at bottom of all stories"; never the poster's own).
    @ViewBuilder private var chips: some View {
        let tags = settings.isOn("tagsBelow") ? s.item?.tagsBelow(poster: s.person?.user.username ?? "") ?? [] : []
        if let i = s.item, !signal.offline, !typing, !tags.isEmpty || !i.links.isEmpty || i.interactive {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(i.links, id: \.url) { l in chip(Outside.name(l.url), "link") { open(l) } }
                    if i.interactive, let p = s.person { chip("Answer in Instagram's viewer", "hand.tap") { Nav.shared.open("/stories/\(p.user.username)/\(i.pk)/") } }
                    ForEach(tags, id: \.self) { n in chip("@" + n, nil) { Nav.shared.open("/\(n)/") } }
                }.padding(.horizontal, 12)
            }.padding(.bottom, 8)
        }
    }
    private func chip(_ t: String, _ icon: String?, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 5) { if let icon { Image(systemName: icon) }; Text(t).lineLimit(1) }.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.55), in: Capsule())
        }.buttonStyle(.plain)
    }

    private var bottom: some View {
        HStack(spacing: 14) {
            if s.item?.canReply ?? true {
                HStack {
                    TextField("", text: $text, prompt: Text(s.person.map { "Reply to \($0.user.username)…" } ?? "Reply…").foregroundStyle(.white.opacity(0.75)))
                        .focused($typing).submitLabel(.send).onSubmit(send).foregroundStyle(.white)
                    if typing, !text.trimmingCharacters(in: .whitespaces).isEmpty { Button("Send", action: send).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white) }
                }
                .padding(.horizontal, 16).frame(height: 44).background(.black.opacity(typing ? 0.6 : 0), in: Capsule()).overlay(Capsule().stroke(.white.opacity(0.6), lineWidth: 1))
            } else { Spacer() }
            if let i = s.item {
                let on = store.isLiked(i)
                Button { store.setLike(i, !on) } label: { Image(systemName: on ? "heart.fill" : "heart").font(.system(size: 26)).foregroundStyle(on ? Color(red: 1, green: 0.19, blue: 0.25) : .white) }
                    .accessibilityLabel(on ? "Unlike" : "Like")
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    // MARK: Moving

    private func forward() { if s.next() == .pastEnd { leave(1) } }
    private func backward() { if s.back() == .beforeStart { leave(-1) } }
    private func sideways(_ d: Int) {
        if d > 0 { if s.nextPerson() == .pastEnd { leave(1) } } else if s.previousPerson() == .beforeStart { leave(-1) }
    }
    private func leave(_ d: Int) {
        if guest != nil { if d > 0 { close() } else { arrived() }; return }
        let id = (d > 0 ? s.people.last : s.people.first)?.id ?? ""
        if !Nav.shared.step(from: id, d, unseenOnly: unseenOnly && d > 0), d < 0 { arrived() }
    }
    private func close() { if let guest { nav.closeStory(guest) } else { nav.viewer = nil } }

    /// A story just came on screen.
    private func arrived() {
        store.letGo(except: s.item?.pk)   // the one before
        frozen = false
        noteEnds?.cancel(); note = nil
        fetch()
        guard let i = s.item, let p = s.person else { video.show(nil); return }
        if i.isVideo { video.restart(); video.show(file(i)) } else { video.show(nil) }
        clock.begin(s.turn, length: i.isVideo ? nil : StoryClock.photo, video: i.isVideo ? video : nil)
        clock.done = { t in if t == s.turn { forward() } }
        s.didWatch(i.pk)
        Instagram.shared.log("story \(p.user.username) \(s.index + 1)/\(p.items?.count ?? 0)\(i.isVideo ? " video" : "")\(saved ? " saved" : "")")
        store.didWatch(i, p)
        // Hidden earlier and watched again: say that it still is.
        if store.view(i) == .wontTell { say(hiddenNote(p)) }
        if let u = file(i), !i.isVideo, Pictures.shared.cached(u, UIScreen.main.bounds.height) != nil { shown = s.turn }
        play()
        if !signal.offline { Pictures.shared.prefetch(s.upcoming.filter { !$0.isVideo }.compactMap(file), UIScreen.main.bounds.height) }
    }
    /// Runs or holds the video and the bar. A photo's time starts when it's really up.
    private func play() {
        let go = !held && s.item != nil
        let video = s.item?.isVideo ?? false
        clock.running = go && (video || shown == s.turn)
        if video { go ? self.video.player.play() : self.video.player.pause() }
    }
    private func fetch() {
        for id in s.wanted {
            s.fail(id, false)
            Task {
                if let r = await store.reel(id) { s.fill(id, r.items, seen: r.seen) } else { s.fail(id) }
            }
        }
    }

    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let i = s.item, let p = s.person else { return }
        text = ""; typing = false
        // "Reply sent" once Instagram says so.
        say(signal.offline ? "Reply will send when you're back online" : "Sending reply…")
        Actions.shared.add(.storyReply(mediaId: i.pk, reelId: p.id, ownerId: p.user.id, text: t, key: Actions.messageKey()))
    }
    private func hiddenNote(_ p: StorySession.Person) -> String { "@\(p.user.username) won't see that you viewed this" }
    private func say(_ t: String) {
        withAnimation { note = t }
        // Its own time, also while the story is held.
        noteEnds?.cancel()
        noteEnds = Task { try? await Task.sleep(nanoseconds: 2_200_000_000); if !Task.isCancelled { withAnimation { note = nil } } }
    }

    /// A tag or the shared post under your finger.
    private func spot(at p: CGPoint, _ size: CGSize) -> StorySpot? {
        guard let i = s.item, !signal.offline else { return nil }
        let k = min(size.width / Double(i.width), size.height / Double(i.height)), w = Double(i.width) * k, h = Double(i.height) * k
        return i.spot(p.x - (size.width - w) / 2, p.y, width: w, height: h)
    }
    private func open(_ t: StorySpot) {
        switch t.target {
        case .person(let n): nav.open("/\(n)/")
        // A video goes on from where it is here.
        case .post(let c):
            let on = s.item?.isVideo ?? false
            nav.open("/p/\(c)/", at: on ? video.seconds : nil, fast: on && video.fast)
        }
    }
    /// A link sticker under your finger.
    private func link(at p: CGPoint, _ size: CGSize) -> StoryLink? {
        guard let i = s.item, !signal.offline else { return nil }
        let k = min(size.width / Double(i.width), size.height / Double(i.height)), w = Double(i.width) * k, h = Double(i.height) * k
        let x = (p.x - (size.width - w) / 2) / w, y = p.y / h
        return i.links.first { abs(x - $0.x) < $0.w / 2 && abs(y - $0.y) < max($0.h / 2, 0.02) }
    }
    private func open(_ l: StoryLink) { asking = true; Outside.open(l.url) { asking = false } }
}

/// A story's menu, behind the settings icon.
private struct StoryMenu: View {
    let person: Account; let pk: String?; let say: (String) -> Void
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.dismiss) private var dismiss
    @State private var about = false
    @State private var follows: FollowsYou?
    @State private var looking = true
    private var showFollows: Bool { settings.isOn("followsStory") }
    var body: some View {
        Group { if about { AboutView(person: person) { about = false } } else { rows } }
            .presentationDetents([.height(showFollows ? 350 : 335)]).presentationDragIndicator(.visible).presentationBackground(Color(.systemBackground))
            .task {
                guard showFollows else { return }
                // The wheel turns for 2 seconds at most. An answer after that still shows.
                let wheel = Task { try? await Task.sleep(nanoseconds: 2_000_000_000); looking = false }
                follows = await HomeStore.shared.followsYou(person)
                looking = false
                wheel.cancel()
            }
    }
    private var rows: some View {
        VStack(spacing: 0) {
            Text("@" + person.username).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 14).padding(.bottom, showFollows ? 0 : 14)
            // Always the same height, so the rows don't move when it comes in.
            if showFollows { ZStack {
                if let follows { Text(follows.words).font(.system(size: 13, weight: .semibold)).foregroundStyle(follows.yes ? Color(red: 0.16, green: 0.65, blue: 0.3) : .red) }
                else if looking { ProgressView().controlSize(.small) }
            }
            .frame(height: 20).padding(.top, 3).padding(.bottom, 6) }
            row("Open in Instagram's viewer", icon: "arrow.right", bold: true) { Nav.shared.open("/stories/\(person.username)/" + (pk.map { $0 + "/" } ?? "")) }
            if !person.id.isEmpty { row("About this account", icon: "info.circle", stay: true) { about = true } }
            row("Mute this profile's stories", colour: .red) { mute() }
            // The app's own setting: for everyone's stories.
            Toggle("Show tags at bottom of all stories", isOn: settings.binding("tagsBelow")).font(.system(size: 16)).padding(.horizontal, 20).padding(.vertical, 8)
            row("Cancel", colour: .secondary) {}
            Spacer(minLength: 0)
        }
    }
    private func row(_ t: String, icon: String? = nil, bold: Bool = false, colour: Color = .primary, stay: Bool = false, _ go: @escaping () -> Void) -> some View {
        Button { if !stay { dismiss() }; go() } label: {
            HStack(spacing: 7) { Text(t); if let icon { Image(systemName: icon).accessibilityHidden(true) } }
                .font(.system(size: 16, weight: bold ? .bold : .regular)).foregroundStyle(colour).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 14).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
    private func mute() {
        Task { say(await HomeStore.shared.mute(person, posts: false, story: true) ? "Muted @\(person.username)'s stories" : "Couldn't mute. Try again.") }
    }
}

/// The video on screen in a viewer: one player, given each video in turn.
@MainActor
final class StoryVideo: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var started = false
    /// Double speed, until the next video.
    @Published var fast = false { didSet { player.defaultRate = fast ? 2 : 1; if player.timeControlStatus != .paused { player.rate = player.defaultRate } } }
    var seconds: Double { let t = player.currentTime().seconds; return t.isFinite ? t : 0 }
    private var file: URL?
    private var watch: NSKeyValueObservation?
    init() {
        watch = player.observe(\.timeControlStatus) { [weak self] p, _ in
            let on = p.timeControlStatus == .playing
            Task { @MainActor in if on { self?.started = true } }
        }
    }
    func show(_ url: URL?) {
        guard url != file else { return }
        file = url; started = false
        player.pause()
        fast = false
        player.replaceCurrentItem(with: url.map { AVPlayerItem(url: $0) })
    }
    /// The same story again: from the start.
    func restart() { file = nil }
    private var length: Double { player.currentItem.flatMap { $0.duration.isNumeric ? $0.duration.seconds : nil } ?? 0 }
    var fraction: Double { length > 0 ? min(1, max(0, player.currentTime().seconds / length)) : 0 }
    var ended: Bool { length > 0 && player.currentTime().seconds >= length - 0.05 }
}

struct StoryVideoView: UIViewRepresentable {
    let player: AVPlayer
    final class Box: UIView { override class var layerClass: AnyClass { AVPlayerLayer.self } }
    func makeUIView(context: Context) -> Box {
        let v = Box(), l = v.layer as! AVPlayerLayer
        l.player = player; l.videoGravity = .resizeAspect
        return v
    }
    func updateUIView(_ v: Box, context: Context) {}
}
