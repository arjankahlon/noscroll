import SwiftUI

/// The settings icon from your profile (pages.js), as an outline: a square with round corners and three lines.
struct SettingsIcon: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 5.5).strokeBorder(lineWidth: 1.8)
            .overlay {
                VStack(alignment: .leading, spacing: 1.7) {
                    ForEach(Array([10.5, 10.5, 6.7].enumerated()), id: \.offset) { _, w in Capsule().frame(width: w, height: 1.5) }
                }
            }
            .frame(width: 21.25, height: 21.25)
    }
}

/// The icons under a post, as the app has always drawn them (Instagram's shapes, on a 24 x 24 grid).
struct PostIcon: View {
    enum Kind { case heart, comment, plane, lines, bookmark }
    let kind: Kind
    var filled = false
    init(_ k: Kind, filled: Bool = false) { kind = k; self.filled = filled }
    var body: some View {
        let s = Drawing(kind: kind)
        ZStack {
            if filled { s.fill() }
            s.stroke(style: StrokeStyle(lineWidth: 2, lineCap: kind == .lines ? .round : .butt, lineJoin: .round))
        }
        .frame(width: 24, height: 24).contentShape(Rectangle())
    }

    private struct Drawing: Shape {
        let kind: Kind
        func path(in r: CGRect) -> Path {
            var p = Path()
            func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
            switch kind {
            case .heart:
                p.move(to: at(16.8, 3.5))
                p.addCurve(to: at(12, 6.3), control1: at(14.8, 3.5), control2: at(13.2, 4.6))
                p.addCurve(to: at(7.2, 3.5), control1: at(10.8, 4.6), control2: at(9.2, 3.5))
                p.addCurve(to: at(2, 8.9), control1: at(4.3, 3.5), control2: at(2, 5.9))
                p.addCurve(to: at(12, 20.5), control1: at(2, 14.5), control2: at(10.6, 19.9))
                p.addCurve(to: at(22, 8.9), control1: at(13.4, 19.9), control2: at(22, 14.5))
                p.addCurve(to: at(16.8, 3.5), control1: at(22, 5.9), control2: at(19.7, 3.5))
                p.closeSubpath()
            case .comment:
                p.addRelativeArc(center: at(12.39, 11.79), radius: 9.5, startAngle: .degrees(29), delta: .degrees(-328))
                p.addLine(to: at(21.5, 21.5)); p.closeSubpath()
            case .plane:
                p.move(to: at(21.5, 2.5)); p.addLine(to: at(2.5, 9.8)); p.addLine(to: at(9.8, 13)); p.addLine(to: at(13, 20.5)); p.closeSubpath()
                p.move(to: at(9.8, 13)); p.addLine(to: at(21.5, 2.5))
            case .lines:
                for (y, x) in [(7.0, 19.5), (12, 19.5), (17, 14)] { p.move(to: at(4.5, y)); p.addLine(to: at(x, y)) }
            case .bookmark:
                p.move(to: at(19, 21)); p.addLine(to: at(12, 16)); p.addLine(to: at(5, 21)); p.addLine(to: at(5, 3.5)); p.addLine(to: at(19, 3.5)); p.closeSubpath()
            }
            return p
        }
    }
}
