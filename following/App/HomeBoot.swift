import SwiftUI
import WebKit

/// A fresh start: Instagram's pages take a few seconds to load, so Home shows the app's own
/// screen at once (Load offline stories, Friends / Following, the heart, a loading wheel) until
/// the story row and the feed are in. Taps on it count: the feed choice and the heart are passed
/// on once the page is ready; Load offline stories starts as soon as the story row's page is up,
/// and the feed holds its posts until that download is done (stories first, on poor signal).
@MainActor
final class HomeBoot: ObservableObject {
    static let shared = HomeBoot()
    /// Showing (only on a fresh start, until both parts are in).
    @Published private(set) var active = true
    @Published private(set) var rowIsReady = false
    @Published private(set) var feedIsReady = false
    /// The feed shown on the screen: what's picked here, else the app's default.
    @Published var mode: String = AppSettings.shared.defaultFeed
    private var pickedMode = false
    private var heartTapped = false
    private var offlineTapped = false
    /// The feed waits while stories download (Load offline stories tapped here).
    private(set) var holdFeed = false
    weak var home: WKWebView?

    private init() {
        // Never in the way for long once there's a connection.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, !OfflineStories.shared.offline, !self.holdFeed else { return }
            self.finish()
        }
    }

    func pick(_ m: String) { mode = m; pickedMode = true }
    func tapHeart() { heartTapped = true }

    func tapOffline() {
        let store = OfflineStories.shared
        // Offline, or already saved, or a download running: as the real button does.
        if store.offline || store.savedCount > 0 || { if case .loading = store.phase { return true }; return false }() {
            store.buttonTapped()
            return
        }
        offlineTapped = true
        holdFeed = true
        pushHold()
        if rowIsReady { startOffline() }
    }

    /// The story row's page is ready.
    func rowReady() {
        rowIsReady = true
        if offlineTapped { startOffline() }
        check()
    }

    /// The Home page drew its feed (posts, or "You're all caught up").
    func feedReady() {
        feedIsReady = true
        check()
    }

    /// The Home page loaded again (it may have missed the hold).
    func homeCommitted() { if holdFeed { pushHold() } }

    private func startOffline() {
        guard offlineTapped else { return }
        offlineTapped = false
        OfflineStories.shared.buttonTapped()
        watchDownload()
    }

    /// Release the feed once the download is done (or failed, or never started).
    private func watchDownload() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.holdFeed else { return }
            if case .loading = OfflineStories.shared.phase { self.watchDownload(); return }
            self.holdFeed = false
            self.pushHold()
        }
    }

    private func pushHold() {
        let js = "window.__flHoldFeed = \(holdFeed); if (!\(holdFeed) && window.__flKick) window.__flKick();"
        home?.evaluateJavaScript(js, completionHandler: nil)
        // Keep telling it while holding (the page can be slow to start listening).
        if holdFeed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.holdFeed else { return }
                self.pushHold()
            }
        }
    }

    private func check() {
        guard active, rowIsReady, feedIsReady else { return }
        finish()
    }

    private func finish() {
        guard active else { return }
        if pickedMode { home?.evaluateJavaScript("window.__flSetFeedMode && window.__flSetFeedMode('\(mode)')", completionHandler: nil) }
        if heartTapped {
            home?.evaluateJavaScript("var a = document.querySelector('a[href=\"/notifications/\"]'); if (a) a.click();", completionHandler: nil)
        }
        withAnimation(.easeOut(duration: 0.2)) { active = false }
    }
}

/// The app's own Home screen while the real one loads.
struct HomeBootView: View {
    @ObservedObject var boot = HomeBoot.shared
    @ObservedObject var offline = OfflineStories.shared

    var body: some View {
        VStack(spacing: 0) {
            top
                // The real story row is in: show it (this part steps aside).
                .background(boot.rowIsReady ? Color.clear : Color(.systemBackground))
                .opacity(boot.rowIsReady ? 0 : 1)
                .allowsHitTesting(!boot.rowIsReady)
            bottom.background(Color(.systemBackground))
        }
    }

    private var top: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { boot.tapOffline() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: offlineIcon).font(.system(size: 17, weight: .semibold))
                        Text(offlineText).font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(offlineColor)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .frame(height: 24)
            // The story row's place.
            ZStack { ProgressView() }
                .frame(height: 128)
        }
    }

    private var bottom: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                ForEach([("friends", "Friends"), ("following", "Following")], id: \.0) { m in
                    Button { boot.pick(m.0) } label: {
                        Text(m.1).font(.system(size: 26, weight: .bold))
                            .foregroundStyle(boot.mode == m.0 ? Color.primary : Color.secondary.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button { boot.tapHeart() } label: {
                    Image(systemName: "heart").font(.system(size: 24, weight: .regular)).foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            Spacer()
            if offline.offline {
                Text("No connection").font(.system(size: 15)).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.large)
            }
            Spacer()
        }
    }

    private var offlineText: String {
        if offline.offline { return offline.savedCount > 0 ? "Offline · watch saved stories" : "Offline" }
        if case let .loading(done, total) = offline.phase { return total > 0 ? "Loading \(done) of \(total)" : "Finding stories…" }
        return offline.savedCount > 0 ? "Stories available offline" : "Load offline stories"
    }
    private var offlineIcon: String {
        if offline.offline { return "wifi.slash" }
        return offline.savedCount > 0 ? "arrow.down.circle" : "icloud.and.arrow.down"
    }
    private var offlineColor: Color {
        if offline.offline { return Color(red: 0.88, green: 0.48, blue: 0) }
        return offline.savedCount > 0 ? Color(red: 0.12, green: 0.62, blue: 0.33) : .primary
    }
}
