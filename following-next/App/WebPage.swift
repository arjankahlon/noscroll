import SafariServices
import SwiftUI
import WebKit

enum PageScripts {
    private static func text(_ n: String, _ e: String) -> String { Bundle.main.url(forResource: n, withExtension: e).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }
    static let learn = text("learn", "js"), pages = text("pages", "js"), engine = text("noscroll", "js"), rules = text("instagram", "json")
}

/// Links that leave Instagram: in a Safari sheet.
@MainActor
enum Outside {
    /// Instagram's "you're leaving" address (l.instagram.com/?u=...): where it really goes.
    static func target(_ u: URL) -> URL? {
        guard let h = u.host?.lowercased(), h == "l.instagram.com" || h == "l.facebook.com",
              let t = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "u" })?.value.flatMap(URL.init(string:)),
              ["http", "https"].contains(t.scheme?.lowercased() ?? "") else { return nil }
        return t
    }
    static func name(_ s: String) -> String { URL(string: s).map { target($0) ?? $0 }?.host?.replacingOccurrences(of: "www.", with: "") ?? "Link" }
    static func inApp(_ u: URL) -> Bool {
        guard let h = u.host?.lowercased() else { return true }
        return ["instagram.com", "cdninstagram.com", "facebook.com", "fbcdn.net"].contains { h == $0 || h.hasSuffix("." + $0) }
    }
    private static var watcher: Watcher?
    static func open(_ s: String, closed: @escaping () -> Void = {}) { if let u = URL(string: s) { open(u, closed: closed) } else { closed() } }
    static func open(_ url: URL, closed: @escaping () -> Void = {}) {
        let u = target(url) ?? url
        guard ["http", "https"].contains(u.scheme?.lowercased() ?? ""), var top = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.rootViewController else { closed(); return }
        while let p = top.presentedViewController { top = p }
        let v = SFSafariViewController(url: u)
        v.dismissButtonStyle = .close
        watcher = Watcher(closed); v.delegate = watcher
        top.present(v, animated: true)
    }
    private final class Watcher: NSObject, SFSafariViewControllerDelegate {
        let done: () -> Void
        init(_ d: @escaping () -> Void) { done = d }
        func safariViewControllerDidFinish(_ c: SFSafariViewController) { done() }
    }
}

/// One of Instagram's own pages. It always knows whether there's something to see: loading, ready, or
/// failed (with Try again), so it can't sit there white.
@MainActor
final class WebPage: NSObject, ObservableObject {
    enum Kind: Equatable { case tab(Tab), over, signIn }
    enum State { case loading, ready, failed }
    @Published private(set) var state: State = .loading
    /// A chat, or a story: Instagram's own bar sits at the bottom, so the tab bar goes.
    @Published private(set) var fullHeight = false
    @Published private(set) var path = ""
    /// Someone's profile: no bar at the top, just the app's Back button, higher up (pages.js, profileTopStep).
    @Published private(set) var profileTop = false
    let kind: Kind
    let web: WKWebView
    let made = Date()
    private let content = WKUserContentController()
    private var wanted: URL?
    private var since = Date()
    private var emptySince: Date?
    private var watch: Task<Void, Never>?
    private var addressWatch: NSKeyValueObservation?

    init(_ kind: Kind) {
        self.kind = kind
        let c = WKWebViewConfiguration()
        c.userContentController = content
        c.websiteDataStore = .default()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        c.allowsPictureInPictureMediaPlayback = true
        web = WKWebView(frame: UIScreen.main.bounds, configuration: c)
        web.allowsBackForwardNavigationGestures = true
        super.init()
        install()
        content.add(Relay { [weak self] m in self?.got(m) }, name: "following")
        web.navigationDelegate = self
        web.uiDelegate = self
        if kind != .signIn {
            let r = UIRefreshControl()
            r.addTarget(self, action: #selector(pulled(_:)), for: .valueChanged)
            web.scrollView.refreshControl = r
        }
        addressWatch = web.observe(\.url, options: [.new]) { [weak self] w, _ in
            let p = w.url?.path ?? ""
            Task { @MainActor in
                guard let self else { return }
                self.path = p
                self.fullHeight = p.hasPrefix("/direct/t/") || p.hasPrefix("/direct/new") || p.hasPrefix("/stories/")
                self.web.allowsBackForwardNavigationGestures = !p.hasPrefix("/stories/")
            }
        }
        #if DEBUG
        web.isInspectable = true
        #endif
    }
    deinit { watch?.cancel() }

    private func install() {
        content.removeAllUserScripts()
        func add(_ s: String, _ t: WKUserScriptInjectionTime, all: Bool = false) { content.addUserScript(WKUserScript(source: s, injectionTime: t, forMainFrameOnly: !all)) }
        add(PageScripts.learn, .atDocumentStart)
        guard kind != .signIn else { return }
        var name = "over"
        if case .tab(let t) = kind { name = t.rawValue }
        add(AppSettings.shared.pageScript + "\nwindow.__FL_TAB = '\(name)'; window.__FL_ME = '\(Me.shared.username.lowercased())'; window.__FL_TOP = \(Int(ProfileBack.room));", .atDocumentStart)
        add("window.__NOSCROLL_CONFIG = { \"bundle\": \(PageScripts.rules), \"settings\": \(AppSettings.shared.engineSettingsJSON), \"telemetry\": false };\n" + PageScripts.engine, .atDocumentStart, all: true)
        add(PageScripts.pages, .atDocumentEnd)
    }

    // MARK: Loading

    func open(_ u: URL) {
        wanted = u
        begin()
        web.load(URLRequest(url: u, timeoutInterval: 30))
    }
    /// A light page, so that Instagram's own code is loaded and waiting (Nav.spare).
    func warm() { open(URL(string: "https://www.instagram.com/accounts/edit/")!) }
    /// Where the page's video should go on from, and whether at 2×. Used once, when the page is there.
    var resume: (at: Double, fast: Bool)?
    private func goOn() {
        guard let r = resume else { return }
        resume = nil
        web.evaluateJavaScript("window.__flResume && window.__flResume(\(r.at), \(r.fast)); 0")
    }
    private var switching = false
    /// From a warm page: Instagram's code draws the new one in place, in about a sixth of the time a page
    /// takes to load. If nothing new is there soon, it's loaded the usual way.
    func turn(to u: URL) {
        wanted = u
        guard state == .ready, !Signal.shared.offline else { open(u); return }
        switching = true
        begin()
        Task {
            let r = try? await web.callAsyncJavaScript("""
            const old = document.querySelector('main *');
            history.replaceState(null, '', to);
            dispatchEvent(new PopStateEvent('popstate', { state: null }));
            const end = Date.now() + 4000;
            while (Date.now() < end) {
              await new Promise(r => setTimeout(r, 40));
              if (old && old.isConnected) continue;
              const m = document.querySelector('main');
              if (m && (m.innerText.trim().length > 12 || m.querySelectorAll('img').length > 1)) return 'there';
            }
            return 'not';
            """, arguments: ["to": u.path + (u.query.map { "?" + $0 } ?? "")], contentWorld: .page) as? String
            switching = false
            guard state == .loading, wanted == u else { return }
            if r == "there" { await check() } else { Instagram.shared.log("PAGE turned the slow way"); open(u) }
        }
    }
    func retry() { if let u = web.url ?? wanted { wanted = u; begin(); web.load(URLRequest(url: u, timeoutInterval: 30)) } }
    private func begin() { state = .loading; since = Date(); emptySince = nil; look() }

    /// Looks at the page a few times a second while loading, and now and then after: is anything there?
    private func look() {
        guard watch == nil else { return }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                guard let state = self?.state else { return }
                try? await Task.sleep(nanoseconds: state == .loading ? 120_000_000 : 1_500_000_000)
                guard let self else { return }
                await self.check()
            }
        }
    }
    private static let drawn = """
    (function () {
      if (location.href === 'about:blank' || !document.body) return false;
      if (document.querySelector('[role="dialog"], input, textarea, video')) return true;
      var m = document.querySelector('main') || document.body;
      return m.innerText.trim().length > 12 || m.querySelectorAll('img').length > 1;
    })()
    """
    private func check() async {
        guard state != .failed, !switching else { return }
        let has = (try? await web.evaluateJavaScript(Self.drawn)) as? Bool ?? false
        guard !switching else { return }
        if has { emptySince = nil; if state == .loading { state = .ready; Instagram.shared.log("PAGE READY \(Int(Date().timeIntervalSince(since) * 1000)) ms \(web.url?.path ?? "")"); goOn() }; return }
        if state == .ready {
            // It went blank after it was there.
            if let e = emptySince { if Date().timeIntervalSince(e) > 5 { begin() } } else { emptySince = Date() }
        } else if Date().timeIntervalSince(since) > (Signal.shared.gentle ? 45 : 25) || (Signal.shared.offline && Date().timeIntervalSince(since) > 2) { state = .failed }
    }

    @objc private func pulled(_ r: UIRefreshControl) {
        web.reload()
        Task { try? await Task.sleep(nanoseconds: 1_200_000_000); r.endRefreshing() }
    }
    func signalReturned() { if state == .failed { retry() } }
    func settingsChanged() { install(); if let u = web.url { open(kind == .tab(.search) ? Tab.search.start : u) } }

    func goBack() -> Bool { if web.canGoBack { web.goBack(); return true }; return false }

    /// Profile tapped again: to the top, and loaded again only if your posts or picture changed.
    func backToOwnProfile() {
        guard !Me.shared.username.isEmpty, path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == Me.shared.username, state == .ready else { open(Tab.profile.start); return }
        web.scrollView.setContentOffset(CGPoint(x: 0, y: -web.scrollView.adjustedContentInset.top), animated: true)
        Task {
            let r = try? await web.callAsyncJavaScript("return window.__flProfileChanged ? await window.__flProfileChanged() : 'unknown'", contentWorld: .page) as? String
            if r == "changed" { open(Tab.profile.start) }
        }
    }

    private func got(_ m: Obj) {
        switch m.str("type") {
        case "query": Instagram.shared.learn(m)
        case "like": Haptic.like()
        case "tap": Haptic.tap()
        case "badge": Nav.shared.badge = m.int("count") ?? 0
        case "showSettings": Nav.shared.showSettings = true
        case "showGuide": Guide.shared.show = true
        case "profileTop": profileTop = m.bool("on") ?? false
        case "follows":
            guard let n = m.str("username"), !n.isEmpty, n != Me.shared.username.lowercased() else { return }
            Task {
                let f = await HomeStore.shared.followsYou(Account(id: "", username: n))
                let o: Obj = f.map { ["username": n, "yes": $0.yes, "youFollow": $0.youFollow] } ?? ["username": n]
                _ = try? await web.evaluateJavaScript("window.__flFollows && window.__flFollows(\(JSONText.string(o))); 0")
            }
        case "captions":
            guard let code = m.str("code"), !code.isEmpty else { return }
            Task {
                guard let list = await HomeStore.shared.captions(code), !list.isEmpty else { return }
                _ = try? await web.evaluateJavaScript("window.__flCaptions && window.__flCaptions(\(JSONText.string(["code": code, "list": list]))); 0")
            }
        // The mute row in the menus on Instagram's pages: how it is now, and the tap.
        case "muteState", "mute":
            guard let n = m.str("username"), !n.isEmpty else { return }
            let on = m.str("type") == "mute" ? m.bool("on") ?? true : nil
            Task {
                let home = HomeStore.shared, now = await home.muted(n)
                var ok = now != nil
                if let now, let on { ok = on ? await home.mute(Account(id: now.id, username: n), posts: true, story: true) : await home.unmute(now) }
                _ = try? await web.evaluateJavaScript("window.__flMute && window.__flMute(\(JSONText.string(["username": n, "ok": ok, "muted": on.map { ok ? $0 : !$0 } ?? (now?.what != nil)]))); 0")
            }
        case "story":
            // A ring or a story link. Your own opens in Instagram's viewer, which has the list of viewers.
            guard let n = m.str("username"), !n.isEmpty else { return }
            if n == Me.shared.username { if let u = URL(string: "https://www.instagram.com/stories/\(n)/") { open(u) } }
            else { Nav.shared.openStory(n, pk: m.str("pk").flatMap { $0.isEmpty ? nil : $0 }) }
        case "back": if !goBack() { if kind == .over { Nav.shared.closePage() } else if case .tab(let t) = kind { open(t.start) } }
        case "close": if kind == .over { Nav.shared.closePage() }
        case "ownProfile": if !Me.shared.username.isEmpty { open(Tab.profile.start) }
        case "profileReady": keepProfilePicture()
        case "rings": showRings()
        case "log": Instagram.shared.log(m.str("text") ?? "")
        default: break
        }
    }

    /// Rings on the page follow what was watched here (and what was left unseen).
    func showRings() {
        guard state == .ready else { return }
        Task {
            guard let names = try? await web.evaluateJavaScript("window.__flRingNames ? window.__flRingNames() : []") as? [String] else { return }
            var how: Obj = [:]
            for n in names { if let r = StoryStore.shared.ring(n) { how[n] = r && StoryStore.shared.ringIsClose(n) ? "close" : r } }
            if !how.isEmpty { _ = try? await web.evaluateJavaScript("window.__flRings(\(JSONText.string(how))); 0") }
        }
    }

    // MARK: A picture of your profile, shown while the real one loads

    static var profilePicture: UIImage? { (try? Data(contentsOf: Places.file("profile-page.png"))).flatMap { UIImage(data: $0, scale: UIScreen.main.scale) } }
    func keepProfilePicture() {
        guard kind == .tab(.profile) else { return }
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard state == .ready, web.window != nil, Nav.shared.tab == .profile, path.contains(Me.shared.username), web.scrollView.contentOffset.y < 40,
                  let d = try? await web.takeSnapshot(configuration: nil).pngData() else { return }
            try? d.write(to: Places.file("profile-page.png"), options: .atomic)
        }
    }
}

extension WebPage: WKNavigationDelegate, WKUIDelegate {
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url else { decisionHandler(.allow); return }
        // instagram:// and the like would throw you into the real app.
        if let s = u.scheme?.lowercased(), !["http", "https", "about", "data", "blob"].contains(s) { decisionHandler(.cancel); return }
        if a.targetFrame?.isMainFrame ?? true, Outside.target(u) != nil || !Outside.inApp(u) { decisionHandler(.cancel); Outside.open(u); return }
        decisionHandler(.allow)
    }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { failed(e) }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { failed(e) }
    private func failed(_ e: Error) {
        let c = (e as NSError).code
        // Replaced by another page, or handed to the Safari sheet: not a failure.
        guard c != NSURLErrorCancelled, c != 102 else { return }
        state = .failed
    }
    /// iOS closed it to save memory: load it again, visibly.
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { retry() }
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url { if Outside.target(u) == nil, Outside.inApp(u) { w.load(a.request) } else { Outside.open(u) } }
        return nil
    }
    func webView(_ w: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) { decisionHandler(.prompt) }
}

private struct WebBox: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ v: WKWebView, context: Context) {}
}

struct WebScreen: View {
    @ObservedObject var page: WebPage
    @ObservedObject private var signal = Signal.shared
    var body: some View {
        ZStack {
            Color(.systemBackground)
            WebBox(web: page.web).id(ObjectIdentifier(page.web)).opacity(page.state == .ready ? 1 : 0)
            switch page.state {
            case .ready: EmptyView()
            case .loading:
                if page.kind == .tab(.profile), let i = WebPage.profilePicture { Image(uiImage: i).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }
                ProgressView().controlSize(.large)
            case .failed:
                VStack(spacing: 12) {
                    Image(systemName: signal.offline ? "wifi.slash" : "exclamationmark.arrow.triangle.2.circlepath").font(.system(size: 30)).foregroundStyle(.secondary)
                    Text(signal.offline ? "No connection" : "Couldn't load this page").font(.system(size: 17, weight: .semibold))
                    if signal.offline { Text("It loads by itself when the signal is back.").font(.system(size: 14)).foregroundStyle(.secondary) }
                    Button("Try again") { page.retry() }.buttonStyle(.bordered)
                }
            }
        }
    }
}

struct WebTab: View {
    @ObservedObject var page: WebPage
    var body: some View {
        WebScreen(page: page).ignoresSafeArea(.container, edges: .bottom).toolbar(page.fullHeight ? .hidden : .visible, for: .tabBar)
            .overlay { if page.profileTop, page.state == .ready, case .tab(let t) = page.kind { ProfileBack { if !page.goBack() { page.open(t.start) } } } }
    }
}

/// Back on someone's profile: 15% smaller than on other pages, and up against the clock.
struct ProfileBack: View {
    let go: () -> Void
    static let size: CGFloat = 37.4
    private static var inset: CGFloat { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first?.safeAreaInsets.top }.max() ?? 59 }
    /// How far it can go up without touching the clock.
    private static var rise: CGFloat { inset >= 59 ? 18 : inset >= 44 ? 9 : 0 }
    /// What the page leaves free above the picture, more where the button can't go up as far.
    static var room: CGFloat { 18 - rise }
    var body: some View {
        GeometryReader { g in
            // Lower down under the refresh banner, clear of it.
            let up = g.frame(in: .global).minY > Self.inset + 1 ? min(Self.rise, 4) : Self.rise
            Button(action: go) { Image(systemName: "chevron.backward").font(.system(size: 15.3, weight: .semibold)).frame(width: Self.size, height: Self.size).background(.regularMaterial, in: Circle()).padding(5).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Back").offset(x: 5, y: -up - 5)
        }
    }
}

/// A post, profile or comments over the tabs, with the app's own Back button.
struct OverPage: View {
    @ObservedObject var page: WebPage
    var body: some View {
        WebScreen(page: page).background(Color(.systemBackground).ignoresSafeArea()).ignoresSafeArea(.container, edges: .bottom)
            .overlay(alignment: .topLeading) {
                if page.profileTop, page.state == .ready { ProfileBack { back() } }
                else if !page.path.hasPrefix("/stories/") || page.state != .ready {
                    Button { back() } label: { Image(systemName: "chevron.backward").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44).background(.regularMaterial, in: Circle()) }
                        .buttonStyle(.plain).accessibilityLabel("Back").padding(.leading, 10).padding(.top, 6)
                }
            }
            .overlay(alignment: .leading) {
                // Swiping in from the edge closes it when there's no earlier page.
                if !page.web.canGoBack {
                    Color.clear.frame(width: 16).contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 20).onEnded { if $0.translation.width > 70 { Nav.shared.closePage() } })
                }
            }
    }
    private func back() { if page.state != .ready || !page.goBack() { Nav.shared.closePage() } }
}

/// Instagram's own sign-in page. The app never sees what you type; it only notices when you're in.
struct SignInView: View {
    @StateObject private var page = WebPage(.signIn)
    var body: some View {
        WebScreen(page: page).background(Color(.systemBackground).ignoresSafeArea())
            .task {
                page.open(URL(string: "https://www.instagram.com/accounts/login/")!)
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    let c = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
                    if c.contains(where: { $0.name == "ds_user_id" && $0.domain.hasSuffix("instagram.com") && !$0.value.isEmpty }) {
                        Instagram.shared.signedOut()
                        Nav.shared.signedIn()
                        return
                    }
                }
            }
    }
}
