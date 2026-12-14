import SwiftUI
import UIKit
import WebKit

/// The story strip above the Following feed.
///
/// Instagram's web Following page has no stories. So a second, small browser loads Instagram's
/// For You page, where extras.js hides everything except Instagram's own story row (section 6).
/// This keeps Instagram's own order and its own story viewer, which moves on from one person to
/// the next.
///
/// Collapsed, the strip lives inside the Following feed's own scroll view, over a gap that
/// extras.js leaves at the top of the page, so it scrolls with the feed natively (no per-frame
/// updates). While a story or a profile opened from it is showing, it moves to a full-screen
/// layer above the tabs (StoriesLayer).
@MainActor
final class StoriesModel: ObservableObject {
    /// The one in use (the combined repost viewer opens profiles through it).
    static weak var current: StoriesModel?
    /// A story (or a profile opened from one) is showing: the strip fills the screen.
    @Published private(set) var expanded = false
    /// The full-screen layer is showing a story (Instagram's viewer has its own close button).
    /// Otherwise it is a profile or post opened from a story, and the app shows a back button.
    @Published private(set) var onStoryPage = false
    /// A post or profile tapped in the feed is loading: the layer shows at once, with a spinner,
    /// instead of nothing happening for a couple of seconds.
    @Published private(set) var opening = false
    /// Back on the story row: Instagram's whole page shows for a moment before extras.js trims
    /// it to the row, so the row stays hidden until the page says it's ready ("stripReady").
    private var awaitingRow = false
    /// The orange banner is showing: no (i) next to the version above the stories (the banner
    /// has its own).
    var bannerShown = false { didSet { if bannerShown != oldValue { pushBanner() } } }
    private var awaitingTimer: Timer?
    /// "Stories: 12/80 seen", passed on to the Home feed for under "You're all caught up".
    private var storyCount = ""

    /// Height of Instagram's story row, measured by the page. 0 until it has loaded.
    private var height: CGFloat = 0
    private var homeOnFeed = true
    private var observers: [NSKeyValueObservation] = []
    private weak var home: InstaWebController?
    private weak var strip: InstaWebController?
    /// The full-screen layer's view, while it exists.
    weak var layerView: UIView? { didSet { place() } }

    func attach(home: InstaWebController, strip: InstaWebController) {
        guard observers.isEmpty else { return }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debug.noStrip") { return }
        #endif
        self.home = home
        self.strip = strip
        OfflineStories.shared.home = home
        OfflineStories.shared.strip = strip

        let sv = strip.webView.scrollView
        sv.isScrollEnabled = false
        sv.bounces = false
        sv.refreshControl = nil
        strip.webView.isHidden = true
        strip.loadIfNeeded()

        strip.onCommit = { [weak self] in
            guard let self, self.opening else { return }
            self.opening = false
            self.place()
        }
        Self.current = self
        strip.onMessage = { [weak self] type, value in
            guard let self else { return }
            if type == "stripReady" { self.rowReady(); self.pushBanner(); OfflineStories.shared.pushState(); Task { await OfflineStories.shared.checkSeenElsewhere() }; return }
            // Load all stories (the button above the row), and offline, a person's saved stories.
            if type == "offlineTap" { OfflineStories.shared.buttonTapped(); return }
            if type == "openOffline", let name = value as? String { OfflineStories.shared.viewerStart = name; return }
            // A post 3 or more people shared: the combined viewer.
            if type == "openGroup", let json = value as? String { SharedPosts.shared.open(json); return }
            #if DEBUG
            if type == "debugOffline", let on = value as? Bool { OfflineStories.shared.forceOffline = on; return }
            #endif
            // Pulled down on the story row (which keeps the drag): refresh Home, spinner included.
            if type == "pullRefresh" { self.pullRefresh(); return }
            if type == "storyCount", let text = value as? String {
                self.storyCount = text
                self.pushStoryCount()
                return
            }
            // Saved or unsaved a post from the feed's bookmark: back to the feed.
            if type == "closeOverlay" { if self.expanded { self.back() }; return }
            guard type == "trayHeight", let h = value as? Double, h > 0 else { return }
            if abs(CGFloat(h) - self.height) > 0.5 {
                self.height = CGFloat(h)
                self.pushHeight()
                self.place()
            }
        }
        // Pull to refresh reloads the story row too. While it reloads, Instagram's whole page
        // would show in the row for a moment: show a still picture of the row until it's ready.
        home.onRefresh = { [weak self, weak strip] in
            self?.freezeRow()
            strip?.webView.reload()
        }
        HomeBoot.shared.home = home.webView
        // The Friends feed opens posts, profiles and comments full screen over the feed.
        home.onMessage = { [weak self] type, value in
            guard type == "openOverlay", let s = value as? String, let url = URL(string: s),
                  url.scheme == "https", url.host?.hasSuffix("instagram.com") == true else { return }
            self?.open(url)
        }

        observers.append(home.webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
            let onFeed = Self.isFollowingFeed(wv.url)
            Task { @MainActor in
                guard let self else { return }
                self.homeOnFeed = onFeed
                if onFeed { self.pushHeight() }
                self.place()
            }
        })
        observers.append(home.webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
            guard !wv.isLoading else { return }
            Task { @MainActor in self?.pushHeight(); self?.pushStoryCount() }
        })
        observers.append(strip.webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
            #if DEBUG
            DebugHooks.log("strip url \(wv.url?.absoluteString ?? "nil")")
            #endif
            // Anything other than the strip's own page (a story, or a profile opened from one)
            // is shown full screen.
            let open = !(wv.url?.path == "/" || wv.url?.path.isEmpty == true)
            let story = wv.url?.path.hasPrefix("/stories/") ?? false
            // Opened someone's stories in Instagram's own viewer: their saved copies can go.
            let storyUser = story ? wv.url?.pathComponents.dropFirst(2).first : nil
            Task { @MainActor in
                guard let self else { return }
                if open && !self.expanded { self.keepRowPicture() }
                if self.onStoryPage != story { self.onStoryPage = story }
                if let u = storyUser, u != "highlights", !OfflineStories.shared.offline { OfflineStories.shared.instagramViewerOpening(username: u) }
                // Still on the row while a tapped post or profile starts loading: stay open.
                if self.opening && !open { return }
                guard self.expanded != open else { return }
                self.expanded = open
                if !open { self.waitForRow() }
                self.place()
            }
        })
        place()
    }

    /// Open a post, profile or comments from the feed full screen.
    func open(_ url: URL) {
        guard let strip else { return }
        keepRowPicture()
        opening = true
        expanded = true
        place()
        strip.webView.load(URLRequest(url: url))
        // Never spin forever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.opening else { return }
            self.opening = false
            self.place()
        }
    }

    /// Hide the row until the page has trimmed itself to it (or 3 seconds pass).
    private func waitForRow() {
        awaitingRow = true
        // Back from a story or profile: the row as it was, in its place, until the fresh one is
        // trimmed (no empty gap, and never Instagram's whole page).
        if rowSnapshot == nil, let snap = savedRow, let home {
            snap.frame = CGRect(x: 0, y: 0, width: home.webView.bounds.width, height: max(height, 120))
            home.webView.scrollView.addSubview(snap)
            rowSnapshot = snap
        }
        savedRow = nil
        awaitingTimer?.invalidate()
        // A slow page: still shown in the end (after long enough that it's trimmed).
        awaitingTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.rowReady() }
        }
    }

    /// A picture of the row, taken as it opens a story or profile, for the way back.
    private var savedRow: UIView?
    private func keepRowPicture() {
        guard let strip, !expanded, savedRow == nil, strip.webView.superview != nil, !strip.webView.isHidden else { return }
        savedRow = strip.webView.snapshotView(afterScreenUpdates: false)
    }

    /// A still picture of the story row, over it while it reloads.
    private var rowSnapshot: UIView?

    private func freezeRow() {
        guard let strip, !expanded, rowSnapshot == nil, let sv = strip.webView.superview,
              let snap = strip.webView.snapshotView(afterScreenUpdates: false) else { return }
        snap.frame = strip.webView.frame
        sv.addSubview(snap)
        rowSnapshot = snap
        waitForRow()
    }

    private func rowReady() {
        HomeBoot.shared.rowReady()
        rowSnapshot?.removeFromSuperview()
        rowSnapshot = nil
        awaitingTimer?.invalidate()
        awaitingTimer = nil
        guard awaitingRow else { return }
        awaitingRow = false
        place()
    }

    /// The back button over a profile or post opened from a story.
    func back() {
        guard let strip else { return }
        // Still loading what was tapped: cancel it and go back to the row.
        if opening {
            opening = false
            strip.webView.stopLoading()
            expanded = false
            waitForRow()
            place()
            strip.loadStart()
            return
        }
        // Back to a story (you opened the profile from it): let Instagram go back.
        // Back to the story row itself, or nothing to go back to: reload the row cleanly.
        if let previous = strip.webView.backForwardList.backItem, previous.url.path != "/", !previous.url.path.isEmpty {
            strip.webView.goBack()
        } else {
            strip.loadStart()
        }
    }

    /// Put the strip where it belongs: in the feed's scroll view, or in the full-screen layer.
    private func place() {
        guard let strip, let home else { return }
        let wv = strip.webView
        if expanded, let layer = layerView {
            if wv.superview !== layer {
                wv.removeFromSuperview()
                layer.addSubview(wv)
            }
            wv.frame = layer.bounds
            wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            wv.scrollView.isScrollEnabled = true
            wv.isHidden = opening
        } else {
            let sv = home.webView.scrollView
            if wv.superview !== sv {
                wv.removeFromSuperview()
                sv.addSubview(wv)
            }
            wv.autoresizingMask = [.flexibleWidth]
            wv.frame = CGRect(x: 0, y: 0, width: home.webView.bounds.width, height: max(height, 120))
            wv.scrollView.isScrollEnabled = false
            wv.scrollView.contentOffset = .zero
            wv.isHidden = !(homeOnFeed && height > 0) || awaitingRow
        }
    }

    private func pullRefresh() {
        guard !expanded, homeOnFeed, let home else { return }
        let feed = home.webView.scrollView
        guard let control = feed.refreshControl, !control.isRefreshing,
              feed.contentOffset.y <= -feed.adjustedContentInset.top + 2 else { return }
        control.beginRefreshing()
        feed.setContentOffset(CGPoint(x: 0, y: -feed.adjustedContentInset.top - control.frame.height), animated: true)
        control.sendActions(for: .valueChanged)
    }

    private func pushBanner() {
        strip?.webView.evaluateJavaScript("window.__flSetBanner && window.__flSetBanner(\(bannerShown))", completionHandler: nil)
    }

    private func pushStoryCount() {
        guard !storyCount.isEmpty, let home else { return }
        let js = "window.__flSetStoryCount && window.__flSetStoryCount(\(Self.jsString(storyCount)))"
        home.webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private static func jsString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        let arr = String(data: data, encoding: .utf8) ?? "[\"\"]"
        return String(arr.dropFirst().dropLast())
    }

    /// Tell the Following feed how tall a gap to leave for the strip.
    private func pushHeight() {
        guard height > 0, let home else { return }
        home.webView.evaluateJavaScript(
            "document.documentElement.style.setProperty('--fl-tray', '\(Int(height))px')",
            completionHandler: nil)
    }

    static func isFollowingFeed(_ url: URL?) -> Bool {
        guard let url, url.path == "/" || url.path.isEmpty else { return false }
        return (url.query ?? "").contains("variant=following")
    }
}

/// The full-screen layer a story (or a profile opened from it) shows in.
struct StoriesLayer: UIViewRepresentable {
    let model: StoriesModel

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .systemBackground
        DispatchQueue.main.async { model.layerView = v }
        return v
    }

    func updateUIView(_ view: UIView, context: Context) {
        if model.layerView !== view { DispatchQueue.main.async { model.layerView = view } }
    }
}

