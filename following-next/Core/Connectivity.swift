import Foundation

/// Is there really a connection? iOS can show bars while nothing gets through (the subway), so real
/// requests have the last word.
struct Connectivity: Equatable {
    private(set) var path = true
    private(set) var lost = false
    /// Slow or metered: smaller pictures, nothing fetched just in case.
    private(set) var weak = false
    private var slowRun = 0
    var constrained = false

    var offline: Bool { !path || lost }
    var gentle: Bool { weak || constrained }

    mutating func path(_ up: Bool) { path = up; lost = false; if !up { slowRun = 0 } }
    mutating func answered(after seconds: Double) {
        lost = false
        if seconds > 5 { slowRun = min(3, slowRun + 1) } else if seconds < 2 { slowRun = max(0, slowRun - 1) }
        weak = slowRun >= 2
    }
    /// A request got nothing. True if a quick check should decide whether the signal is gone.
    mutating func gotNothing() -> Bool { !offline }
    mutating func checked(_ reached: Bool) { lost = path && !reached; if !reached { weak = true; slowRun = 2 } }
}
