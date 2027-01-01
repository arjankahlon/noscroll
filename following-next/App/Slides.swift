import SwiftUI
import UIKit

/// Which slide of a post is on screen, and the way to another. Read from the scroll view iOS itself
/// moves: SwiftUI's own report of the position, and positions it measures, can stay behind on an iPhone.
@MainActor
final class Slides: ObservableObject {
    @Published private(set) var at = 0
    fileprivate(set) var count = 1
    private weak var scroll: UIScrollView?
    private var watch: NSKeyValueObservation?
    private var due = false

    fileprivate func follow(_ s: UIScrollView?) {
        guard s !== scroll else { look(); return }
        scroll = s
        watch = s?.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.look() } }
        look()
    }
    private var now: Int? {
        guard let s = scroll, s.bounds.width > 0 else { return nil }
        return slideAt(offset: s.contentOffset.x + s.adjustedContentInset.left, width: s.bounds.width, count: count)
    }
    /// A moment later, as iOS may be in the middle of laying out, where SwiftUI can miss a change.
    private func look() {
        guard !due, let n = now, n != at else { return }
        due = true
        DispatchQueue.main.async { [self] in
            due = false
            if let n = now, n != at { at = n }
        }
    }
    /// At once, without sliding there.
    func go(to n: Int) {
        guard let s = scroll, n >= 0, n < count else { return }
        s.setContentOffset(CGPoint(x: Double(n) * s.bounds.width - s.adjustedContentInset.left, y: s.contentOffset.y), animated: false)
        if at != n { at = n }
    }
}

/// Goes inside the slides' ScrollView: finds the scroll view it's in.
struct SlidesFinder: UIViewRepresentable {
    let slides: Slides; let count: Int
    func makeUIView(context: Context) -> Finder { let v = Finder(); v.isUserInteractionEnabled = false; updateUIView(v, context: context); return v }
    func updateUIView(_ v: Finder, context: Context) { slides.count = count; v.slides = slides; v.find() }

    final class Finder: UIView {
        weak var slides: Slides?
        override func didMoveToWindow() { super.didMoveToWindow(); find() }
        override func layoutSubviews() { super.layoutSubviews(); find() }
        func find() {
            guard window != nil else { return }
            var v = superview
            while let u = v, !(u is UIScrollView) { v = u.superview }
            slides?.follow(v as? UIScrollView)
        }
    }
}

/// The dots under a post. Hold them and move sideways to go through the slides, as in Instagram.
struct SlideDots: View {
    @ObservedObject var slides: Slides
    let count: Int
    /// Just held: time to get the other slides' pictures.
    let begin: () -> Void
    @State private var held = false
    private static let blue = Color(red: 0, green: 0.58, blue: 0.96)

    var body: some View {
        HStack(spacing: 4) { ForEach(0..<count, id: \.self) { i in Circle().fill(i == slides.at ? Self.blue : Color(.systemGray4)).frame(width: 6, height: 6) } }
            .background { Capsule().fill(Color(.systemGray6)).padding(.horizontal, -9).padding(.vertical, -5).opacity(held ? 1 : 0) }
            .scaleEffect(held ? 1.2 : 1)
            .animation(.easeOut(duration: 0.15), value: held)
            .frame(maxWidth: .infinity).padding(.top, 8)
            // Easy to hit: 44 points high, mostly below the dots so it takes little from the photo.
            .overlay { HoldArea(slides: slides, count: count, held: $held, begin: begin).frame(width: Double(count) * 10 + 60, height: 44).offset(y: 7) }
            .accessibilityElement()
            .accessibilityLabel("Slide \(slides.at + 1) of \(count)")
            .accessibilityAdjustableAction { d in slides.go(to: slides.at + (d == .increment ? 1 : -1)) }
    }
}

/// The finger on the dots. iOS's own long press: moving before it counts as a hold scrolls the feed as
/// usual, and once it does the feed stays still.
private struct HoldArea: UIViewRepresentable {
    let slides: Slides; let count: Int; @Binding var held: Bool; let begin: () -> Void

    func makeCoordinator() -> C { C(self) }
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        let g = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(C.moved))
        g.minimumPressDuration = 0.2
        v.addGestureRecognizer(g)
        return v
    }
    func updateUIView(_ v: UIView, context: Context) { context.coordinator.area = self }

    @MainActor final class C: NSObject {
        var area: HoldArea
        private var scrub: Scrub?
        private let tick = UISelectionFeedbackGenerator()
        init(_ a: HoldArea) { area = a }

        @objc func moved(_ g: UILongPressGestureRecognizer) {
            // In the window: the area itself doesn't move, but its view can be laid out again.
            let x = g.location(in: nil).x
            switch g.state {
            case .began:
                scrub = Scrub(count: area.count, slide: area.slides.at, x: x)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                tick.prepare()
                area.held = true
                area.begin()
            case .changed:
                guard scrub?.move(to: x) == true, let n = scrub?.slide else { return }
                area.slides.go(to: n)
                tick.selectionChanged()
                tick.prepare()
            case .ended, .cancelled, .failed: scrub = nil; area.held = false
            default: break
            }
        }
    }
}
