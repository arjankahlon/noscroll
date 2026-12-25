import UIKit

@MainActor
enum Haptic {
    static func tap() { if AppSettings.shared.isOn("hapticTabs") { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    static func like() { if AppSettings.shared.isOn("hapticLikes") { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    static func done() { if AppSettings.shared.isOn("hapticCheck") { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
}
