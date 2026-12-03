import SwiftUI
import AppKit

/// Cristal líquido del sistema en macOS 26; en versiones anteriores, materiales translúcidos.
/// macOS lo adapta solo a claro, oscuro, «Reducir transparencia» y «Aumentar contraste».
extension View {
    @ViewBuilder func glass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) { self.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape) }
        else { self.background(shape.fill(tint ?? Color.primary.opacity(0.08))) }
    }
}

/// Varias piezas de cristal que se funden entre sí.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content
    var body: some View {
        if #available(macOS 26.0, *) { GlassEffectContainer(spacing: spacing) { content } } else { content }
    }
}

enum GlassBack {
    /// Fondo de cristal para ventanas propias (diálogos, avisos, distintivos).
    static func view(_ content: NSView, radius: CGFloat, tint: NSColor? = nil) -> NSView {
        content.autoresizingMask = [.width, .height]
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView(frame: content.frame); g.cornerRadius = radius; g.tintColor = tint; g.contentView = content; return g
        }
        let v = NSVisualEffectView(frame: content.frame); v.material = tint == nil ? .popover : .hudWindow; v.blendingMode = .behindWindow; v.state = .active
        let side = radius * 2 + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in NSColor.black.setFill(); NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill(); return true }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius); mask.resizingMode = .stretch; v.maskImage = mask
        v.addSubview(content); return v
    }
}

/// Translucidez del fondo de una ventana normal.
struct WindowBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = .popover; v.blendingMode = .behindWindow; v.state = .followsWindowActiveState; return v }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// Ventana sin marco que aun así recibe el teclado (Enter y Esc niegan).
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
