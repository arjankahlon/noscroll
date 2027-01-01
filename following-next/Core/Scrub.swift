import Foundation

/// Which slide a scrolled distance shows.
func slideAt(offset: Double, width: Double, count: Int) -> Int {
    guard width > 0, count > 0, offset.isFinite else { return 0 }
    return min(count - 1, max(0, Int((offset / width).rounded())))
}

/// A finger held on the dots, moving sideways: a slide for every few points it moves.
struct Scrub {
    let count: Int
    private(set) var slide: Int
    private var from: Double        // where the finger counts as being on `slide`
    /// Posts with many slides take less movement for each, so that one sweep gets through them.
    var step: Double { min(22, max(10, 220 / Double(max(1, count)))) }

    init(count: Int, slide: Int, x: Double) {
        self.count = count; self.slide = min(max(0, count - 1), max(0, slide)); from = x
    }
    /// True if that's another slide. Past either end nothing builds up: turning round works at once.
    mutating func move(to x: Double) -> Bool {
        let n = Int(((x - from) / step).rounded(.towardZero)), to = min(max(0, count - 1), max(0, slide + n))
        let changed = to != slide
        from += Double(to - slide) * step
        slide = to
        if slide == 0, x < from { from = x }
        if slide == count - 1, x > from { from = x }
        return changed
    }
}
