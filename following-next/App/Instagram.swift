import Foundation
import WebKit

enum IGError: Error { case noSignal, busy, signedOut, refused(String) }

/// The one connection to Instagram. A hidden browser holds an empty page at an instagram.com
/// address, which has your sign-in; every request the app makes goes through it, so no Instagram page has to load.
@MainActor
final class Instagram: NSObject, ObservableObject {
    static let shared = Instagram()
    enum SignIn { case unknown, yes, no }
    @Published private(set) var signIn: SignIn = .unknown
    /// Your account's id, kept so that it's known before the first answer.
    private(set) var me = UserDefaults.standard.string(forKey: "next.me") ?? "" { didSet { if me != oldValue { UserDefaults.standard.set(me, forKey: "next.me") } } }
    let web: WKWebView
    private static let home = URL(string: "https://www.instagram.com/robots.txt")!

    private struct Session: Codable { var dtsg: String; var lsd: String; var actor: String; var at: Date }
    private var session: Session? { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(session), forKey: "next.session") } }
    private var refreshing: Task<Session, Error>?
    private var screenVersion: String?
    private(set) var book: QueryBook { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(book), forKey: "next.book") } }
    private var teacher: Teacher?
    private var taughtAt = Date.distantPast

    private var ready = false
    private var opening: Task<Bool, Never>?
    private var attempt = 0
    private var opened: CheckedContinuation<Bool, Never>?

    private override init() {
        let d = UserDefaults.standard
        session = d.data(forKey: "next.session").flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
        book = d.data(forKey: "next.book").flatMap { try? JSONDecoder().decode(QueryBook.self, from: $0) } ?? QueryBook()
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: cfg)
        web.isUserInteractionEnabled = false
        web.accessibilityElementsHidden = true
        super.init()
        web.navigationDelegate = self
    }

    // MARK: The browser

    /// Called at the very start, so the browser is up by the time it's needed.
    func prepare() { Task { _ = await open() } }
    private func open() async -> Bool {
        if ready { return true }
        if let t = opening { return await t.value }
        let t = Task { @MainActor () -> Bool in
            let began = Date()
            let ok = await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
                opened = k
                // An empty page at an instagram.com address, handed over rather than downloaded: about
                // 1.5 s sooner (measured December 2026), and it needs no signal.
                web.loadSimulatedRequest(URLRequest(url: Self.home), responseHTML: "<!doctype html><title>.</title>")
                attempt += 1
                let mine = attempt
                Task { try? await Task.sleep(nanoseconds: 16_000_000_000); if mine == self.attempt { self.settle(false) } }
            }
            log(String(format: "browser %@ %.0f ms", ok ? "open" : "failed", Date().timeIntervalSince(began) * 1000))
            ready = ok
            opening = nil
            return ok
        }
        opening = t
        return await t.value
    }
    private func settle(_ ok: Bool) { opened?.resume(returning: ok); opened = nil }

    private static let js = """
    const c = new AbortController(), t = setTimeout(() => c.abort(), ms);
    const ck = n => { const m = new RegExp('(?:^|; )' + n + '=([^;]*)').exec(document.cookie); return m ? decodeURIComponent(m[1]) : ''; };
    try {
      const h = Object.assign({}, headers);
      if (method === 'POST') { h['content-type'] = 'application/x-www-form-urlencoded'; h['x-csrftoken'] = ck('csrftoken'); }
      const r = await fetch(path, { method: method, headers: h, body: method === 'POST' ? body : undefined, credentials: 'include', signal: c.signal });
      return { status: r.status, text: await r.text(), url: r.url, me: ck('ds_user_id') };
    } catch (e) { return { status: 0, text: String(e), url: '', me: ck('ds_user_id') }; }
    finally { clearTimeout(t); }
    """

    /// One request. Throws unless Instagram answered 200.
    private func fetch(_ path: String, post body: String? = nil, headers: [String: String] = [:], seconds: Double = 25) async throws -> String {
        guard !Signal.shared.offline else { throw IGError.noSignal }
        let start = Date()
        #if DEBUG
        let slow = UserDefaults.standard.double(forKey: "debug.slow")
        if slow > 0 { try? await Task.sleep(nanoseconds: UInt64(slow * 1e9)) }
        #endif
        guard await open() else { await Signal.shared.gotNothing(); throw IGError.noSignal }
        let raw = try? await web.callAsyncJavaScript(Self.js, arguments: ["path": path, "method": body == nil ? "GET" : "POST", "body": body ?? "",
            "headers": headers, "ms": seconds * 1000], contentWorld: .page)
        guard let o = raw as? Obj, let status = o.int("status") else { ready = false; throw IGError.noSignal }
        log(String(format: "%.0f ms %d %d KB %@ %@", Date().timeIntervalSince(start) * 1000, status, (o.str("text")?.utf8.count ?? 0) / 1024, path, headers["x-fb-friendly-name"] ?? ""))
        let who = o.str("me") ?? ""
        if who.isEmpty { me = ""; signIn = .no; session = nil; throw IGError.signedOut }
        if status == 0 { await Signal.shared.gotNothing(); throw IGError.noSignal }
        Signal.shared.answered(after: Date().timeIntervalSince(start))
        if me != who {
            if !me.isEmpty { session = nil }
            me = who
        }
        let text = o.str("text") ?? ""
        if o.str("url")?.contains("/accounts/login") == true || (status == 401 && text.contains("login")) { signIn = .no; session = nil; throw IGError.signedOut }
        if signIn != .yes { signIn = .yes }
        if status == 429 || status >= 500 { throw IGError.busy }
        guard status == 200 else { throw IGError.refused("\(status) " + text.prefix(160)) }
        return text
    }

    /// What the first version of the app kept in this same browser, by key.
    func oldNotes() async -> [String: Obj] {
        guard await open(), let t = try? await web.callAsyncJavaScript("""
            const o = {};
            for (const k of ['seen', 'viewedIds', 'hiddenBios', 'shownBios']) { try { o[k] = JSON.parse(localStorage.getItem('following.' + k) || '{}') || {}; } catch (e) {} }
            return JSON.stringify(o);
            """, contentWorld: .page) as? String, let o = JSONText.first(t) else { return [:] }
        return o.compactMapValues { $0 as? Obj }
    }

    // MARK: Requests

    private static let appHeaders = ["x-ig-app-id": "936619743392459", "x-requested-with": "XMLHttpRequest"]

    /// One of Instagram's plain addresses (/api/v1/...).
    func get(_ path: String, seconds: Double = 25) async throws -> Obj {
        let text = try await fetch(path, headers: Self.appHeaders, seconds: seconds)
        guard let o = await Self.parse(text) else { throw IGError.refused(String(text.prefix(160))) }
        return o
    }
    func page(_ path: String) async throws -> String { try await fetch(path) }

    /// The same, for something that changes your account (save, mute, unfollow).
    func post(_ path: String, _ fields: [String: String] = [:]) async throws {
        #if DEBUG
        if DryRun.on { DryRun.log("POST \(path) \(fields)"); return }
        #endif
        var h = Self.appHeaders
        h["x-instagram-ajax"] = "1"
        let text = try await fetch(path, post: Self.form(fields), headers: h)
        guard JSONText.first(text)?.str("status") == "ok" else { throw IGError.refused(String(text.prefix(160))) }
    }

    /// One of Instagram's own named requests. If it's turned down: once more with a fresh session, then
    /// once more after looking up how Instagram's site asks now.
    func ask(_ name: QueryName, _ vars: Obj, seconds: Double = 25) async throws -> Obj {
        #if DEBUG
        if DryRun.on, name.changesSomething, UserDefaults.standard.bool(forKey: "debug.refuse") { throw IGError.refused("test") }
        if DryRun.on, name.changesSomething { DryRun.log("\(name.rawValue) \(JSONText.string(vars))"); return ["data": Obj()] }
        #endif
        let hadSession = session.map { Date().timeIntervalSince($0.at) > 120 } ?? false
        do { return try await askOnce(name, vars, seconds) } catch IGError.refused(let why) {
            log("\(name.rawValue) refused: \(why)")
            if hadSession {
                session = nil
                do { return try await askOnce(name, vars, seconds) } catch IGError.refused { }
            }
            // A like is undone on screen right away; the new way to ask is ready for the next tap.
            if [.like, .unlike, .storyLike, .storyUnlike].contains(name) { Task { _ = await learnAgain() }; throw IGError.refused(why) }
            guard await learnAgain() else { throw IGError.refused(why) }
            return try await askOnce(name, vars, seconds)
        }
    }

    private func askOnce(_ name: QueryName, _ vars: Obj, _ seconds: Double) async throws -> Obj {
        let s = try await currentSession()
        let q = book[name]
        var all = q.variables
        for (k, v) in vars { all[k] = v }
        if [.like, .unlike, .save, .unsave].contains(name), var i = all.obj("input") { i["actor_id"] = s.actor; all["input"] = i }
        let sum = s.dtsg.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        let body = Self.form(["av": s.actor, "__d": "www", "__user": "0", "__a": "1", "__comet_req": "7", "fb_dtsg": s.dtsg, "jazoest": "2\(sum)", "lsd": s.lsd,
                              "fb_api_caller_class": "RelayModern", "fb_api_req_friendly_name": name.rawValue, "variables": JSONText.string(all),
                              "server_timestamps": "true", "doc_id": q.doc])
        let text = try await fetch(q.url, post: body, headers: ["x-fb-friendly-name": name.rawValue, "x-ig-app-id": "1217981644879628",
                                                                "x-asbd-id": "359341", "x-fb-lsd": s.lsd], seconds: seconds)
        guard let o = await Self.parse(text), o["data"] is Obj, o["errors"] == nil || !(o.obj("data")?.isEmpty ?? true) && !name.changesSomething, name.accepted(o) else {
            throw IGError.refused(String(text.prefix(200)))
        }
        return o
    }

    /// "About this account". Only reads. The screen's version comes from one of Instagram's pages and
    /// goes out of date when Instagram updates, so a refusal gets one more try with a fresh one.
    func about(_ id: String) async throws -> AboutAccount {
        guard !id.isEmpty, id.allSatisfy(\.isNumber) else { throw IGError.refused("no account id") }
        if let v = screenVersion, let a = try await aboutOnce(id, v) { return a }
        for path in ["/", "/accounts/edit/"] {
            guard let v = Self.match(#""WebBloksVersioningID",\[\],\{"versioningID":"([0-9a-f]+)""#, try await fetch(path)) else { continue }
            screenVersion = v
            if let a = try await aboutOnce(id, v) { return a }
            break
        }
        throw IGError.refused("no about screen")
    }
    private func aboutOnce(_ id: String, _ version: String) async throws -> AboutAccount? {
        let s = try await currentSession()
        let sum = s.dtsg.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        let body = Self.form(["__d": "www", "__user": "0", "__a": "1", "__comet_req": "7", "fb_dtsg": s.dtsg, "jazoest": "2\(sum)", "lsd": s.lsd,
                              "params": JSONText.string(["referer_type": "ProfileMore", "target_user_id": id])])
        do {
            let text = try await fetch("/async/wbloks/fetch/?appid=com.bloks.www.ig.about_this_account&type=app&__bkv=" + version, post: body, headers: ["x-fb-lsd": s.lsd])
            return await Self.parse(text).flatMap(AboutAccount.init)
        } catch IGError.refused(let why) { log("about refused: \(why)"); return nil }
    }

    nonisolated private static func parse(_ text: String) async -> Obj? { JSONText.first(text) }
    nonisolated private static func form(_ f: [String: String]) -> String {
        var ok = CharacterSet.alphanumerics; ok.insert(charactersIn: "-._~")
        return f.map { ($0.key.addingPercentEncoding(withAllowedCharacters: ok) ?? "") + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: ok) ?? "") }.joined(separator: "&")
    }

    // MARK: Session

    private func currentSession() async throws -> Session {
        if let s = session, Date().timeIntervalSince(s.at) < 20 * 3600 { return s }
        if let t = refreshing { return try await t.value }
        let t = Task { @MainActor () throws -> Session in
            defer { refreshing = nil }
            let html = try await fetch("/")
            guard let dtsg = Self.match(#""DTSGInitialData",\[\],\{"token":"([^"]+)""#, html) ?? Self.match(#""dtsg":\{"token":"([^"]+)""#, html) else {
                throw IGError.refused("no session on the page")
            }
            let s = Session(dtsg: dtsg, lsd: Self.match(#""LSD",\[\],\{"token":"([^"]+)""#, html) ?? "",
                            actor: Self.match(#"(17841\d{12})"#, html) ?? session?.actor ?? "", at: Date())
            session = s
            Me.shared.read(html)
            return s
        }
        refreshing = t
        return try await t.value
    }
    /// Your username and picture come with the session; ask for it if they aren't known yet.
    func warmUp() async { if Me.shared.username.isEmpty || session == nil { session = nil; _ = try? await currentSession() } }

    static func match(_ pattern: String, _ s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    // MARK: Keeping up with Instagram

    /// A request one of Instagram's own pages made or knows about (Resources/learn.js).
    func learn(_ o: Obj) {
        guard let n = o.str("name"), let d = o.str("doc") else { return }
        let vars = o.str("vars").flatMap { JSONText.first($0) }
        #if DEBUG
        heard[n] = d
        #endif
        var b = book
        if b.learn(n, doc: d, url: o.str("url"), variables: vars, takes: o["takes"] as? [String] ?? []) { log("learned \(n) \(d)"); book = b }
    }
    /// Loads Instagram's real home page out of sight to see how it asks now. At most every 10 minutes.
    private func learnAgain() async -> Bool {
        guard teacher == nil, Date().timeIntervalSince(taughtAt) > 600 else { return false }
        taughtAt = Date()
        let before = book
        let t = Teacher()
        teacher = t
        await t.run()
        teacher = nil
        return book != before
    }
    #if DEBUG
    var actorNow: String { session?.actor ?? "none" }
    private var heard: [String: String] = [:]
    func testLearning() async -> String { heard = [:]; return await relearn() + "\n" + QueryName.allCases.map { "\($0.rawValue): default \($0.fallback.doc), page says \(heard[$0.rawValue] ?? "nothing")" }.joined(separator: "\n") }
    private func relearn() async -> String { let b = book; taughtAt = .distantPast; book = QueryBook(); let r = await learnAgain(); let s = JSONText.string(["news": r]); if !r { book = b }; return s }
    #endif

    func signedOut() { signIn = .unknown; ready = false; session = nil }
    func log(_ s: String) {
        #if DEBUG
        NSLog("[following] %@", s)
        #endif
    }
}

extension Instagram: WKNavigationDelegate {
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { settle(true) }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { settle(false) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { settle(false) }
    /// iOS closed the hidden browser to save memory: opened again by the next request.
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { ready = false; settle(false) }
}

extension QueryName {
    var changesSomething: Bool {
        switch self { case .like, .unlike, .save, .unsave, .storySeen, .storyLike, .storyUnlike, .storyReply: return true; default: return false }
    }
}

/// Instagram's own home page, loaded out of sight for a few seconds, only when a request stops working.
@MainActor
private final class Teacher: NSObject {
    private let web: WKWebView
    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.userContentController.addUserScript(WKUserScript(source: PageScripts.learn, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: cfg)
        super.init()
        cfg.userContentController.add(Relay { Instagram.shared.learn($0) }, name: "following")
    }
    func run() async {
        // Home for the feed's requests; your own story's address for the story ones (it opens nobody
        // else's, and works with no story up).
        await look("/?variant=following", 9)
        if !Me.shared.username.isEmpty { await look("/stories/\(Me.shared.username)/", 6) }
        web.stopLoading()
    }
    private func look(_ path: String, _ seconds: Int) async {
        web.load(URLRequest(url: URL(string: "https://www.instagram.com" + path)!))
        for _ in 0..<seconds {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            // Scrolling makes the page ask for its next feed page; its code knows the other requests.
            _ = try? await web.evaluateJavaScript("window.scrollTo(0, document.documentElement.scrollHeight); window.__flTeach && window.__flTeach(); 1")
        }
    }
}

/// Passes a page's messages on without keeping anything alive.
final class Relay: NSObject, WKScriptMessageHandler {
    let got: (Obj) -> Void
    init(_ got: @escaping (Obj) -> Void) { self.got = got }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { if let o = m.body as? Obj { got(o) } }
}

/// You: username and picture (kept on the phone).
@MainActor
final class Me: ObservableObject {
    static let shared = Me()
    @Published private(set) var username = UserDefaults.standard.string(forKey: "following.username") ?? ""
    func set(_ u: String) {
        guard u != username, u.range(of: "^[A-Za-z0-9._]{1,30}$", options: .regularExpression) != nil else { return }
        username = u
        UserDefaults.standard.set(u, forKey: "following.username")
    }
    func read(_ html: String) {
        guard let r = html.range(of: "\"PolarisViewer\"") else { return }
        let part = String(html[r.lowerBound...].prefix(6000))
        if let u = Instagram.match(#""username":"([^"]+)""#, part) { set(u) }
        if let p = Instagram.match(#""profile_pic_url":"([^"]+)""#, part), let d = "[\"\(p)\"]".data(using: .utf8),
           let url = (try? JSONSerialization.jsonObject(with: d) as? [String])?.first { ProfilePic.shared.update(from: url) }
    }
}

#if DEBUG
/// Debug builds only write down what they would have told Instagram, unless `debug.sendForReal` is set.
enum DryRun {
    /// True only inside the one request that asked for it.
    @TaskLocal static var off = false
    static var on: Bool { !off && !UserDefaults.standard.bool(forKey: "debug.sendForReal") }
    static func log(_ s: String) {
        NSLog("[following] NOT SENT %@", s)
        let f = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("not-sent.log")
        let old = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
        try? (old + s + "\n").write(to: f, atomically: true, encoding: .utf8)
    }
}
#endif
