import SwiftUI

struct StoryRowView: View {
    @ObservedObject private var s = StoryStore.shared
    @ObservedObject private var pic = ProfilePic.shared
    @ObservedObject private var signal = Signal.shared

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 0) {
                if s.row.items.isEmpty && !s.loaded && !signal.offline {
                    ForEach(0..<5, id: \.self) { _ in VStack(spacing: 8) { Circle().fill(Color(.secondarySystemFill)).frame(width: 84, height: 84); Capsule().fill(Color(.secondarySystemFill)).frame(width: 56, height: 8) }.frame(width: 102) }
                }
                if s.row.mine != nil {
                    Button { Nav.shared.open("/stories/\(Me.shared.username)/") } label: {
                        bubble(name: "Your story", unseen: false, dimmed: signal.offline) { if let i = pic.large { Image(uiImage: i).resizable().scaledToFill() } else { Color(.secondarySystemFill) } }
                    }.buttonStyle(.plain).disabled(signal.offline)
                }
                ForEach(s.row.items) { r in
                    Button { Nav.shared.open(r) } label: { item(r) }.buttonStyle(.plain).disabled(!r.opens)
                }
            }
            .padding(.leading, 6)
        }
        .frame(height: 124)
    }

    @ViewBuilder private func item(_ r: RowItem) -> some View {
        switch r.kind {
        case .person(let p):
            bubble(name: p.user.username, unseen: r.unseen, close: r.close, mark: r.mark, red: r.red, dimmed: r.dimmed) {
                Pic(s.library.picture(p.user.username) ?? URL(string: p.user.picURL), size: 84)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Story by \(p.user.username), \(r.close ? "Close Friends, " : "")\(r.unseen ? "not seen" : "seen")")
        case .stack(let g):
            let m = StoryStore.cover(g)
            bubble(name: "\(g.members.count) reposted", unseen: r.unseen, mark: .repost, dimmed: r.dimmed) { Pic(m.item.imageURL, size: 150) }
                .accessibilityElement(children: .ignore).accessibilityLabel("Reposted by \(g.members.count), \(r.unseen ? "not seen" : "seen")")
        }
    }

    private func bubble<V: View>(name: String, unseen: Bool, close: Bool = false, mark: StoryMark = .none, red: Bool = false, dimmed: Bool, @ViewBuilder _ picture: () -> V) -> some View {
        VStack(spacing: 6) {
            ZStack {
                if unseen { Circle().strokeBorder(close ? Self.closeRing : Self.ring, lineWidth: 3) } else { Circle().strokeBorder(Color(.systemGray3), lineWidth: 1.5) }
                picture().frame(width: 77, height: 77).clipShape(Circle())
            }
            .frame(width: 89, height: 89)
            HStack(spacing: 3) {
                if mark == .repost { RepostIcon().fill(red ? Color.red : .primary).frame(width: 11, height: 11) }
                if mark == .video { Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(red ? Color.red : .primary) }
                Text(name).font(.system(size: 13)).lineLimit(1)
            }
            .frame(maxWidth: 94)
        }
        .padding(.top, 5).frame(width: 102).opacity(dimmed ? 0.4 : 1).contentShape(Rectangle())
    }
    /// Close Friends: Instagram's green.
    static let closeRing = LinearGradient(colors: [Color(red: 0.65, green: 0.88, blue: 0.23), Color(red: 0.11, green: 0.72, blue: 0.33)], startPoint: .bottomLeading, endPoint: .topTrailing)
    static let ring = LinearGradient(stops: [.init(color: Color(red: 1, green: 0.84, blue: 0), location: 0), .init(color: Color(red: 1, green: 0.48, blue: 0), location: 0.28),
        .init(color: Color(red: 1, green: 0, blue: 0.41), location: 0.58), .init(color: Color(red: 0.83, green: 0, blue: 0.77), location: 1)], startPoint: .bottomLeading, endPoint: .topTrailing)
}

/// The white star on green Instagram shows on a story for Close Friends.
struct CloseBadge: View {
    let size: CGFloat
    var body: some View {
        Image(systemName: "star.fill").font(.system(size: size * 0.52, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(StoryRowView.closeRing, in: Circle())
            .accessibilityElement().accessibilityLabel("Close Friends")
    }
}

/// Whose copy of a reposted post has nothing added (for the bubble), once worked out.
@MainActor @Observable
final class PlainCopies {
    static let shared = PlainCopies()
    private var names = UserDefaults.standard.dictionary(forKey: "next.plainCopies") as? [String: String] ?? [:]
    func name(_ code: String) -> String? { names[code] }
    func set(_ code: String, _ n: String) { guard names[code] != n else { return }; names[code] = n; UserDefaults.standard.set(names, forKey: "next.plainCopies") }
}

/// Two arrows going round: Instagram's Repost mark.
struct RepostIcon: Shape {
    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * s, y: r.minY + y * s) }
        var a = Path()
        a.move(to: p(4, 13)); a.addLine(to: p(4, 9.3)); a.addQuadCurve(to: p(8.3, 5), control: p(4, 5)); a.addLine(to: p(16, 5))
        a.move(to: p(12.5, 1.5)); a.addLine(to: p(16.4, 5)); a.addLine(to: p(12.5, 8.5))
        a.move(to: p(20, 11)); a.addLine(to: p(20, 14.7)); a.addQuadCurve(to: p(15.7, 19), control: p(20, 19)); a.addLine(to: p(8, 19))
        a.move(to: p(11.5, 15.5)); a.addLine(to: p(7.6, 19)); a.addLine(to: p(11.5, 22.5))
        return a.strokedPath(StrokeStyle(lineWidth: 2.4 * s, lineCap: .round, lineJoin: .round))
    }
}
