import SwiftUI
import UIKit

extension View {
    /// While a finger rests on a story there's only the story, as in Instagram. From the moment a touch
    /// counts as a hold, so a tap never makes the buttons blink.
    func onHold(_ pressed: Date?, _ held: @escaping (Bool) -> Void) -> some View {
        task(id: pressed) {
            guard pressed != nil else { held(false); return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            if !Task.isCancelled { held(true) }
        }
    }
}

/// Every touch on a story, one by one. (SwiftUI's own gestures merge quick taps that arrive while the
/// app is busy, so a tap could go missing, and never say when iOS takes a touch away.)
struct TouchArea: UIViewRepresentable {
    struct Touch { let start: CGPoint, moved: CGSize, seconds: Double }
    let down: () -> Void
    var move: (CGSize) -> Void = { _ in }
    let up: (Touch) -> Void
    let cancel: () -> Void

    func makeUIView(context: Context) -> Pad { let v = Pad(); v.area = self; return v }
    func updateUIView(_ v: Pad, context: Context) { v.area = self }

    final class Pad: UIView {
        var area: TouchArea?
        private var first: UITouch?
        private var start = CGPoint.zero, at = 0.0
        private func moved(_ t: UITouch) -> CGSize { let p = t.location(in: self); return CGSize(width: p.x - start.x, height: p.y - start.y) }
        override func touchesBegan(_ ts: Set<UITouch>, with e: UIEvent?) {
            guard first == nil, let t = ts.first else { return }
            first = t; start = t.location(in: self); at = t.timestamp
            area?.down()
        }
        override func touchesMoved(_ ts: Set<UITouch>, with e: UIEvent?) { if let t = first, ts.contains(t) { area?.move(moved(t)) } }
        override func touchesEnded(_ ts: Set<UITouch>, with e: UIEvent?) {
            guard let t = first, ts.contains(t) else { return }
            first = nil
            // The finger's own time, not how long the app took to get to it.
            area?.up(Touch(start: start, moved: moved(t), seconds: t.timestamp - at))
        }
        override func touchesCancelled(_ ts: Set<UITouch>, with e: UIEvent?) { if let t = first, ts.contains(t) { first = nil; area?.cancel() } }
    }
}
