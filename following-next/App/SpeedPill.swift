import SwiftUI

/// The 1×/2× button on a video ("1×/2× speed button" in Settings).
struct SpeedPill: View {
    @Binding var fast: Bool
    @ObservedObject private var settings = AppSettings.shared
    var body: some View {
        if settings.isOn("speedButton") {
            Button { fast.toggle() } label: {
                Text(fast ? "2×" : "1×").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(minWidth: 44, minHeight: 32)
                    .background(fast ? Color(red: 0.88, green: 0.19, blue: 0.42).opacity(0.9) : .black.opacity(0.6), in: Capsule())
                    .contentShape(Capsule())
            }.buttonStyle(.plain).accessibilityLabel(fast ? "Double speed" : "Normal speed")
        }
    }
}
