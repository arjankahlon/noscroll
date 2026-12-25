import Foundation
import Network
import SwiftUI

/// The connection, as it really is (Core/Connectivity has the rules).
@MainActor
final class Signal: ObservableObject {
    static let shared = Signal()
    @Published private(set) var offline = false
    @Published private(set) var gentle = false
    /// Goes up each time the connection comes back.
    @Published private(set) var returns = 0
    private var c = Connectivity() { didSet { publish() } }
    private let monitor = NWPathMonitor()
    private var checking = false
    #if DEBUG
    var forced = UserDefaults.standard.bool(forKey: "debug.forceOffline") {
        didSet { UserDefaults.standard.set(forced, forKey: "debug.forceOffline"); publish() }
    }
    #endif

    private init() {
        monitor.pathUpdateHandler = { path in
            let up = path.status == .satisfied, saver = path.isConstrained
            Task { @MainActor in Signal.shared.c.constrained = saver; Signal.shared.c.path(up) }
        }
        monitor.start(queue: DispatchQueue(label: "following.signal"))
        #if DEBUG
        offline = forced
        #endif
    }

    private func publish() {
        var off = c.offline
        #if DEBUG
        if forced { off = true }
        #endif
        if gentle != c.gentle { gentle = c.gentle }
        guard off != offline else { return }
        offline = off
        if !off { returns += 1 }
    }

    func answered(after s: Double) { c.answered(after: s) }

    /// A request got nothing back: check quickly, and if the signal's gone keep checking until it's back.
    func gotNothing() async {
        guard c.gotNothing(), !checking else { return }
        checking = true
        defer { checking = false }
        c.checked(await Self.reach())
        guard c.lost else { return }
        Task {
            while c.lost {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if c.lost, await Self.reach() { c.checked(true) }
            }
        }
    }
    /// Any answer at all from Instagram counts.
    private static func reach() async -> Bool {
        var r = URLRequest(url: URL(string: "https://www.instagram.com/robots.txt")!)
        r.httpMethod = "HEAD"; r.timeoutInterval = 4; r.cachePolicy = .reloadIgnoringLocalCacheData
        return (try? await URLSession.shared.data(for: r)) != nil
    }
}
