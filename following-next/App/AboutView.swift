import SwiftUI

/// "About this account" in a story's menu: the lines Instagram gives, nothing added.
struct AboutView: View {
    let person: Account; let back: () -> Void
    private enum Found { case looking, got(AboutAccount), failed }
    @State private var found = Found.looking
    var body: some View {
        VStack(spacing: 0) {
            Text("About this account").font(.system(size: 16, weight: .semibold)).padding(.top, 18)
            Text("@" + person.username).font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 3).padding(.bottom, 12)
            switch found {
            case .looking: ProgressView().padding(.top, 40)
            case .failed:
                Text("Couldn't load this.").foregroundStyle(.secondary).padding(.top, 30)
                Button("Try again") { Task { await look() } }.padding(.top, 10)
            case .got(let a):
                if a.lines.isEmpty { Text("Instagram doesn't share anything about this account.").foregroundStyle(.secondary).multilineTextAlignment(.center).padding(30) }
                ScrollView {
                    ForEach(Array(a.lines.enumerated()), id: \.offset) { _, l in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l.title).font(.system(size: 16))
                            if !l.value.isEmpty { Text(l.value).font(.system(size: 14)).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 10)
                    }
                }.scrollBounceBehavior(.basedOnSize)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topLeading) {
            Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Back").padding(.leading, 8).padding(.top, 10)
        }
        .task { await look() }
    }
    private func look() async {
        found = .looking
        if let a = try? await Instagram.shared.about(person.id) { found = .got(a) } else { found = .failed }
    }
}
