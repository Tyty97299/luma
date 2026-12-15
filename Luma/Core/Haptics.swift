import UIKit

/// Every control gives a short, consistent tap. No haptics on a slider drag frame.
@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let notify = UINotificationFeedbackGenerator()
    private static let selection = UISelectionFeedbackGenerator()

    /// A normal button press.
    static func tap() {
        light.impactOccurred()
        light.prepare()
    }

    /// The shutter. Heavier than a tap, and distinct on purpose.
    static func shutter() {
        rigid.impactOccurred(intensity: 0.9)
        rigid.prepare()
    }

    static func select() {
        selection.selectionChanged()
        selection.prepare()
    }

    /// The horizon just came level. A soft tick, not a button press.
    static func level() {
        rigid.impactOccurred(intensity: 0.55)
        rigid.prepare()
    }

    static func success() {
        notify.notificationOccurred(.success)
    }

    static func warning() {
        notify.notificationOccurred(.warning)
    }

    static func error() {
        notify.notificationOccurred(.error)
    }

    /// Call when a capture starts, so the first tick of a timer is felt.
    static func prepare() {
        light.prepare()
        medium.prepare()
        rigid.prepare()
    }
}
