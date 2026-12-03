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

/// Quién es el agente y desde qué aplicación corre, a partir de "Aplicación - cliente".
struct Origin { let agent: String; let app: String?; var bundles: [String] = [] }

private let hostApps: [String: (name: String, bundles: [String])] = [
    "VS Code": ("VS Code", ["com.microsoft.VSCode"]), "Hermes": ("Hermes", ["com.nousresearch.hermes"]),
    "ChatGPT": ("ChatGPT", ["com.openai.codex"]), "ChatGPT Classic": ("ChatGPT Classic", ["com.openai.chat"]),
    "Claude escritorio": ("Claude", ["com.anthropic.claudefordesktop"]), "Cursor": ("Cursor", ["com.todesktop.230313mzl4w4u92"]),
    "LM Studio": ("LM Studio", ["ai.elementlabs.lmstudio"]), "Antigravity": ("Antigravity", ["com.google.antigravity"]),
    "Gemini": ("Gemini", ["com.google.GeminiMacOS"]), "Terminal": ("Terminal", ["com.apple.Terminal"]),
    "iTerm": ("iTerm", ["com.googlecode.iterm2"]), "Warp": ("Warp", ["dev.warp.Warp-Stable"]), "Ghostty": ("Ghostty", ["com.mitchellh.ghostty"])]

func origin(_ raw: String) -> Origin {
    let parts = raw.components(separatedBy: " - "), client = (parts.last ?? raw).lowercased(), host = parts.count > 1 ? parts[0] : ""
    let name: String
    if client.contains("hermes") { name = "Hermes" }
    else if client.contains("codex") { name = "Codex (GPT)" }
    else if client.contains("prueba") { name = "Claude Code (prueba)" }
    else if client.contains("claude-ai") { name = "Claude" }
    else if client.contains("cursor") { name = "Cursor" }
    else if client.contains("windsurf") { name = "Windsurf" }
    else if client.contains("antigravity") { name = "Antigravity" }
    else if client.contains("lm studio") || client.contains("lmstudio") { name = "LM Studio" }
    else if client.contains("opencode") { name = "OpenCode" }
    else if client.contains("claude") { name = "Claude Code" }
    else if client.contains("gemini") { name = "Gemini" }
    else { name = parts.last ?? raw }
    guard let h = hostApps[host] else { return Origin(agent: name, app: nil) }
    return Origin(agent: name, app: h.name, bundles: h.bundles)
}

/// Nombre completo en una línea, para diálogos, registros y distintivos.
func friendlyAgent(_ raw: String) -> String {
    let o = origin(raw)
    guard let app = o.app, app != o.agent else { return o.agent }
    return "\(o.agent) en \(app)"
}

/// Ícono de la aplicación desde la que corre un agente.
enum AppIcons {
    private static var cache: [String: NSImage] = [:]
    static func icon(_ bundles: [String]) -> NSImage? {
        for b in bundles {
            if let i = cache[b] { return i }
            if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) { let i = NSWorkspace.shared.icon(forFile: u.path); cache[b] = i; return i }
        }
        return nil
    }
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
