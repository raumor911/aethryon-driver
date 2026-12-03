import SwiftUI
import AppKit

/// Identidad: azules y dorado del manual de marca; el dorado solo como acento.
enum Brand {
    static let navy = Color(red: 3/255, green: 51/255, blue: 79/255)
    static let deep = Color(red: 3/255, green: 33/255, blue: 57/255)
    static let teal = Color(red: 31/255, green: 87/255, blue: 110/255)
    static let mid = Color(red: 46/255, green: 108/255, blue: 129/255)
    static let gold = Color(red: 245/255, green: 193/255, blue: 88/255)
    static func title(_ size: CGFloat) -> Font { .custom("Baskerville-SemiBold", size: size) }
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static func motion(_ a: Animation) -> Animation? { reduceMotion ? nil : a }
    static var icon: NSImage? { Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) } }
}

/// Nombre que se lee, a partir de "Aplicación - cliente".
func friendlyAgent(_ raw: String) -> String {
    let parts = raw.components(separatedBy: " - "), client = (parts.last ?? raw).lowercased(), host = parts.count > 1 ? parts[0] : ""
    let name: String
    if client.contains("hermes") { name = "Hermes" }
    else if client.contains("codex") { name = "Codex" }
    else if client.contains("prueba") { name = "Claude Code (prueba)" }
    else if client.contains("claude") { name = "Claude Code" }
    else if client.contains("gemini") { name = "Gemini" }
    else { name = parts.last ?? raw }
    return host == "VS Code" || host == "ChatGPT" ? "\(name) en \(host)" : name
}

/// Botón de cristal. 'onDark' va plano porque ya está sobre una pieza de cristal teñido.
struct Pill: ButtonStyle {
    var primary = false, onDark = false, selected = false
    var radius: CGFloat = 100
    func makeBody(configuration c: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let label = c.label.font(.system(size: 12, weight: .medium)).padding(.horizontal, 14).padding(.vertical, primary ? 10 : 7)
            .frame(maxWidth: primary ? .infinity : nil)
            .foregroundStyle(primary || onDark || selected ? Color.white : Color.primary)
            .contentShape(shape)
        return Group {
            if onDark { label.background(shape.fill(Color.white.opacity(0.18))) }
            else if primary || selected { label.background(shape.fill(primary ? Brand.navy.opacity(0.88) : Brand.teal.opacity(0.88))).glass(shape, interactive: true) }
            else { label.background(shape.fill(Color.primary.opacity(0.06))).glass(shape, interactive: true) }
        }
        .scaleEffect(c.isPressed ? 0.97 : 1).animation(Brand.motion(.easeOut(duration: 0.2)), value: c.isPressed)
    }
}

/// El interruptor es el del sistema.
struct Switch: View {
    let on: Bool; let label: String; var states: (String, String); let action: () -> Void
    init(on: Bool, label: String, states: (String, String) = ("permitido", "bloqueado"), action: @escaping () -> Void) { self.on = on; self.label = label; self.states = states; self.action = action }
    var body: some View {
        Toggle(label, isOn: Binding(get: { on }, set: { _ in action() }))
            .toggleStyle(.switch).labelsHidden().accessibilityValue(on ? states.0 : states.1)
    }
}
