import SwiftUI

/// The one place that picks glass or a material (DESIGN.md §2, §5): views never branch on the OS themselves.
enum GlassStyle {
    /// A content card in the popover: the grouped background, never glass (DESIGN.md §1.2, §5).
    struct Card: ViewModifier {
        @Environment(\.colorSchemeContrast) private var contrast

        func body(content: Content) -> some View {
            content
                .padding(8)
                .background(.background.secondary, in: .rect(cornerRadius: 10))
                .overlay {
                    if contrast == .increased {
                        RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor))
                    }
                }
        }
    }

    /// A custom glass surface (DESIGN.md §5's two custom glass elements): `.regular` glass on macOS 26, a material
    /// before it, an opaque fill with a border under Reduce Transparency.
    struct Surface<S: Shape>: ViewModifier {
        let shape: S
        let tint: Color?
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        func body(content: Content) -> some View {
            if reduceTransparency {
                content
                    .background(Color(nsColor: .windowBackgroundColor), in: shape)
                    .overlay { shape.stroke(Color(nsColor: .separatorColor)) }
            } else if #available(macOS 26, *) {
                content.glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: shape)
            } else {
                content.background(.regularMaterial, in: shape)
            }
        }
    }
}

extension View {
    /// The popover's content card.
    func card() -> some View {
        modifier(GlassStyle.Card())
    }

    /// A custom glass surface; only for the elements DESIGN.md §5 lists.
    func glassSurface(in shape: some Shape, tint: Color? = nil) -> some View {
        modifier(GlassStyle.Surface(shape: shape, tint: tint))
    }
}
