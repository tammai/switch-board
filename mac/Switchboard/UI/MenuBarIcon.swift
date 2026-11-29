import AppKit
import SwiftUI
import SwitchboardShared

/// The menu bar item: a template image the system tints, except that red marks ≥ 85 % and the "needs you" badge
/// (DESIGN.md §5).
struct MenuBarLabel: View {
    let state: MenuBarIconState

    var body: some View {
        Image(nsImage: MenuBarIcon.image(for: state))
            .accessibilityLabel(MenuBarIcon.spoken(state))
    }
}

enum MenuBarIcon {
    // The menu bar's own geometry: a glyph image is drawn in points, not with text styles.
    private static let size = NSSize(width: 24, height: 18)
    private static let ringWidth: CGFloat = 1.6

    static func spoken(_ state: MenuBarIconState) -> String {
        var parts = ["Switchboard", "account \(state.initials)"]
        if let fraction = state.ringFraction {
            parts.append("\(Int((fraction * 100).rounded())) percent of 5-hour limit")
        }
        if state.needsYouCount == 1 { parts.append("1 session needs you") }
        if state.needsYouCount > 1 { parts.append("\(state.needsYouCount) sessions need you") }
        return parts.joined(separator: ", ")
    }

    static func image(for state: MenuBarIconState) -> NSImage {
        let usesColour = state.isCritical || state.needsYouCount > 0
        let image = NSImage(size: size, flipped: false) { _ in
            // A coloured image isn't tinted by the system, so its neutral parts follow the menu bar's text colour.
            let ink: NSColor = usesColour ? .labelColor : .black
            let ringRect = NSRect(x: 2, y: 1, width: 16, height: 16).insetBy(dx: ringWidth / 2, dy: ringWidth / 2)
            let track = NSBezierPath(ovalIn: ringRect)
            track.lineWidth = ringWidth
            ink.withAlphaComponent(0.3).setStroke()
            track.stroke()
            if let fraction = state.ringFraction, fraction > 0 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: ringRect.midX, y: ringRect.midY), radius: ringRect.width / 2,
                              startAngle: 90, endAngle: 90 - 360 * min(fraction, 1), clockwise: true)
                arc.lineWidth = ringWidth
                (state.isCritical ? NSColor.systemRed : ink).setStroke()
                arc.stroke()
            }
            let text = NSAttributedString(string: state.initials, attributes: [
                .font: NSFont.systemFont(ofSize: 7, weight: .semibold),
                .foregroundColor: ink
            ])
            let textSize = text.size()
            text.draw(at: NSPoint(x: ringRect.midX - textSize.width / 2, y: ringRect.midY - textSize.height / 2))
            if state.needsYouCount > 0 {
                let badge = NSRect(x: 15, y: 9, width: 9, height: 9)
                NSColor.systemRed.setFill()
                NSBezierPath(ovalIn: badge).fill()
                let count = NSAttributedString(string: state.needsYouCount > 9 ? "9+" : "\(state.needsYouCount)",
                                               attributes: [.font: NSFont.systemFont(ofSize: 6, weight: .bold),
                                                            .foregroundColor: NSColor.white])
                let countSize = count.size()
                count.draw(at: NSPoint(x: badge.midX - countSize.width / 2, y: badge.midY - countSize.height / 2))
            }
            return true
        }
        image.isTemplate = !usesColour
        return image
    }
}
