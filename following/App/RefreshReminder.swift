import SwiftUI
import UIKit

/// The orange "refresh in SideStore" banner.
///
/// It also shows when a newer build is waiting: the app reads the SideStore source on GitHub
/// (following/source.json, about 1 KB compressed, which each GitHub build updates) each time the
/// app is opened or pulled to refresh (at most once a minute), never in the first 20 seconds
/// after launch, and compares the newest build number there
/// with its own. The newest build it has seen is remembered, so the banner is back at once on the
/// next launch. Updating in SideStore installs the new build and re-signs it,
/// which clears both reasons for the banner.
///
/// SideStore (or AltStore) re-signs the app with your Apple ID; apps signed that way stop opening
/// after 7 days. Each re-sign puts a new provisioning profile inside the app
/// (embedded.mobileprovision) with the date it was made and the date it expires. The app reads it
/// at launch and whenever it comes back to the screen: from 5 days after the last re-sign, the
/// banner shows until SideStore re-signs the app again (a new profile resets the clock).
@MainActor
final class RefreshReminder: ObservableObject {
    @Published private(set) var show = false
    @Published private(set) var expires: Date?
    /// The newer version waiting in SideStore ("1.0.10"), if there is one.
    @Published private(set) var updateVersion: String?
    private var signingDue = false
    /// The banner (or its instructions) was opened since it last appeared: "Tap once completed"
    /// shows on the right. Kept across launches (SideStore may close the app meanwhile).
    @Published private(set) var guideOpened = UserDefaults.standard.bool(forKey: RefreshReminder.guideOpenedKey)
    private static let guideOpenedKey = "following.refreshGuideOpened"
    /// When you last tapped "Tap once completed" for a refresh. A SideStore refresh only installs a
    /// new profile on the phone, not inside the app, so the app can't see it: this is its clock.
    private static let refreshedKey = "following.refreshedAt"
    /// The newest build at that tap: its update banner stays away (a newer one brings it back).
    private static let dismissedBuildKey = "following.dismissedBuild"
    private let launched = Date()
    private static let lastCheckKey = "following.updateCheckedAt"
    private static let latestKey = "following.latestBuild"
    private static let latestVersionKey = "following.latestVersion"
    /// Just enough to skip duplicates (opening the app can ask twice in a row).
    static let checkEvery: TimeInterval = 60
    /// Posted on pull to refresh: check GitHub for a newer build now.
    static let checkNow = Notification.Name("following.checkForUpdate")

    static let sourceURL = URL(string: "https://raw.githubusercontent.com/arjankahlon/noscroll/main/following/source.json")!

    static let remindAfterDays: Double = 5
    private var timer: Timer?

    init() {
        update()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
        NotificationCenter.default.addObserver(forName: Self.checkNow, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
    }

    func update() {
        // The newest build seen on GitHub before (no network needed).
        let d = UserDefaults.standard
        let latest = d.integer(forKey: Self.latestKey)
        if let mine = Self.localBuild, latest > mine, latest > d.integer(forKey: Self.dismissedBuildKey) {
            updateVersion = d.string(forKey: Self.latestVersionKey) ?? "1.0.\(d.integer(forKey: Self.latestKey))"
        } else {
            updateVersion = nil
        }
        if let profile = Self.signingDates() {
            // The later of the app's own profile and your last "Tap once completed".
            var refreshed = profile.created
            if let tapped = d.object(forKey: Self.refreshedKey) as? Date, tapped > refreshed { refreshed = tapped }
            expires = refreshed.addingTimeInterval(profile.expires.timeIntervalSince(profile.created))
            signingDue = Date().timeIntervalSince(refreshed) >= Self.remindAfterDays * 86400
        } else {
            expires = nil
            signingDue = false
        }
        show = signingDue || updateVersion != nil
        checkForUpdate()
    }

    /// This copy's build number (the GitHub build it came from). Debug builds from the Mac are
    /// "1": they never ask (`defaults write com.arjankahlon.following debug.localBuild -int 5`
    /// pretends to be build 5, for testing).
    static var localBuild: Int? {
        #if DEBUG
        let fake = UserDefaults.standard.integer(forKey: "debug.localBuild")
        if fake > 0 { return fake }
        #endif
        guard let s = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let n = Int(s), n > 1 else { return nil }
        return n
    }

    private func checkForUpdate() {
        guard let mine = Self.localBuild else { return }
        let d = UserDefaults.standard
        let last = d.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > Self.checkEvery else { return }
        // Not while the app is starting up: try again once the feed has had time to load.
        let wait = 20 - Date().timeIntervalSince(launched)
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait + 0.5) { [weak self] in self?.checkForUpdate() }
            return
        }
        d.set(Date(), forKey: Self.lastCheckKey)
        var request = URLRequest(url: Self.sourceURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let app = (json["apps"] as? [[String: Any]])?.first,
                  let latest = (app["versions"] as? [[String: Any]])?.first,
                  let build = Int(latest["buildVersion"] as? String ?? "") else { return }
            let version = latest["version"] as? String ?? "1.0.\(build)"
            Task { @MainActor in
                guard let self else { return }
                UserDefaults.standard.set(build, forKey: Self.latestKey)
                UserDefaults.standard.set(version, forKey: Self.latestVersionKey)
                let dismissed = UserDefaults.standard.integer(forKey: Self.dismissedBuildKey)
                self.updateVersion = build > mine && build > dismissed ? version : nil
                self.show = self.signingDue || self.updateVersion != nil
            }
        }.resume()
    }

    /// The banner's line: a new build, or the 7-day signing clock.
    var bannerTitle: String {
        showsUpdate ? "Update ready in SideStore" : "Refresh due \(dueText)"
    }

    /// The banner is about a new version (not just the 7-day clock).
    var showsUpdate: Bool { updateVersion != nil }

    /// "in 2 days", "in 1 day", "today", "now" (past the date).
    var dueText: String {
        guard let expires else { return "soon" }
        let hours = expires.timeIntervalSinceNow / 3600
        if hours <= 0 { return "now" }
        if hours < 12 { return "today" }
        let days = max(1, Int((hours / 24).rounded()))
        return days == 1 ? "in 1 day" : "in \(days) days"
    }

    /// For the instructions page: "2 days left", "expires today", "expired".
    var expiryText: String {
        guard let expires else { return "" }
        let hours = expires.timeIntervalSinceNow / 3600
        if hours <= 0 { return "expired" }
        if hours < 12 { return "expires today" }
        let days = max(1, Int((hours / 24).rounded()))
        return days == 1 ? "1 day left" : "\(days) days left"
    }

    /// The banner or its instructions were opened while it was up.
    func guideWasOpened() {
        guard show, !guideOpened else { return }
        guideOpened = true
        UserDefaults.standard.set(true, forKey: Self.guideOpenedKey)
    }

    /// "Tap once completed": the refresh (or update) is done; the banner goes until it's due again.
    func markCompleted() {
        let d = UserDefaults.standard
        if signingDue { d.set(Date(), forKey: Self.refreshedKey) }
        if updateVersion != nil { d.set(d.integer(forKey: Self.latestKey), forKey: Self.dismissedBuildKey) }
        guideOpened = false
        d.set(false, forKey: Self.guideOpenedKey)
        update()
    }

    /// The creation and expiry dates of the profile SideStore signed this copy with. None in the
    /// Simulator or in a copy installed from Xcode without a profile.
    static func signingDates() -> (created: Date, expires: Date)? {
        #if DEBUG
        // Debugging: `defaults write com.arjankahlon.following debug.signedDaysAgo -float 6`
        let fake = UserDefaults.standard.double(forKey: "debug.signedDaysAgo")
        if fake > 0 {
            let created = Date().addingTimeInterval(-fake * 86400)
            return (created, created.addingTimeInterval(7 * 86400))
        }
        #endif
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>"),
              let plist = try? PropertyListSerialization.propertyList(
                  from: Data(text[start.lowerBound..<end.upperBound].utf8), format: nil) as? [String: Any],
              let created = plist["CreationDate"] as? Date,
              let expires = plist["ExpirationDate"] as? Date
        else { return nil }
        return (created, expires)
    }
}

/// A slim purple strip under the status bar: "Refresh due in 2 days (i)" on the left; once
/// the banner or its instructions were opened, "Tap once completed" on the right.
struct RefreshBanner: View {
    @ObservedObject var reminder: RefreshReminder

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 14, weight: .bold))
            Text(reminder.bannerTitle)
                .font(.system(size: 15, weight: .semibold))
            // (i): how to refresh, full screen (so does a tap anywhere on the banner).
            Image(systemName: "info.circle")
                .font(.system(size: 16, weight: .semibold))
            Spacer(minLength: 8)
            if reminder.guideOpened {
                Button { reminder.markCompleted() } label: {
                    Text("Tap once completed")
                        .font(.system(size: 15, weight: .semibold))
                        .underline()
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RefreshGuideView.instagramPurple.ignoresSafeArea(edges: .top)) // Instagram purple, #833AB4
        .contentShape(Rectangle())
        .onTapGesture { Guide.shared.show = true }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(reminder.bannerTitle). How to refresh")
    }
}
