import AppKit

/// Apps que ningún agente puede ver ni controlar con este driver.
let blockedBundles: Set<String> = [
    "mx.rauvia.aethryon-driver",
    "com.anthropic.claudefordesktop", "com.openai.chat", "com.openai.codex",
    "com.apple.systempreferences", "com.apple.keychainaccess", "com.apple.Passwords",
    "com.apple.SecurityAgent", "com.apple.loginwindow", "com.apple.LocalAuthentication.UIAgent",
    "com.apple.UserNotificationCenter", "com.apple.coreservices.uiagent",
    "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
    "com.apple.Terminal", "com.apple.ScriptEditor2", "com.apple.Automator", "com.apple.shortcuts", "com.todesktop.230313mzl4w4u92", "com.google.antigravity", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
    "com.trycua.driver", "com.google.GeminiMacOS", "com.nousresearch.hermes"
]
/// Navegadores del usuario (con sus sesiones): se autorizan sitio por sitio y, en los basados en Chromium, por perfil.
let browserApps: [String: (key: String, name: String, data: String?)] = [
    "com.google.Chrome": ("chrome", "Google Chrome", "Google/Chrome"),
    "com.google.Chrome.canary": ("canary", "Google Chrome Canary", "Google/Chrome Canary"),
    "com.microsoft.edgemac": ("edge", "Microsoft Edge", "Microsoft Edge"),
    "com.brave.Browser": ("brave", "Brave Browser", "BraveSoftware/Brave-Browser"),
    "com.vivaldi.Vivaldi": ("vivaldi", "Vivaldi", "Vivaldi"),
    "org.chromium.Chromium": ("chromium", "Chromium", "Chromium"),
    "company.thebrowser.Browser": ("arc", "Arc", nil),
    "com.operasoftware.Opera": ("opera", "Opera", nil),
    "com.apple.Safari": ("safari", "Safari", nil),
    "com.apple.SafariTechnologyPreview": ("safari-preview", "Safari Technology Preview", nil),
    "org.mozilla.firefox": ("firefox", "Firefox", nil),
    "org.mozilla.firefoxdeveloperedition": ("firefox-dev", "Firefox Developer Edition", nil)
]
let realChrome = "com.google.Chrome"
let vsCode = "com.microsoft.VSCode"
/// Solo se puede abrir y ver.
let viewOnlyBundles: Set<String> = [vsCode]
let blockedHosts = ["claude.ai", "chatgpt.com"]

enum Access: String { case read = "VER", act = "CONTROLAR" }

final class Policy {
    static let shared = Policy()
    var paused = false
    private let lock = NSRecursiveLock()
    /// Interruptores del menú. El envío entre agentes empieza desactivado.
    /// Envío entre agentes: cada ruta origen→destino se habilita a mano. Todas empiezan apagadas.
    func route(_ from: String, _ to: String) -> Bool { stored("rutas").contains("\(from)>\(to)") }
    func setRoute(_ from: String, _ to: String, _ on: Bool) {
        var s = stored("rutas"); if on { s.insert("\(from)>\(to)") } else { s.remove("\(from)>\(to)") }
        UserDefaults.standard.set(s.sorted(), forKey: "rutas"); audit("menu", "ruta", "\(from)>\(to)", on ? "activada" : "desactivada")
    }
    func setAllRoutes(_ on: Bool) { for f in Agents.family { for t in Agents.family where f.id != t.id { setRoute(f.id, t.id, on) } } }
    var routeCount: Int { stored("rutas").count }
    var browserEnabled: Bool { get { UserDefaults.standard.object(forKey: "navegador") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "navegador") } }
    /// Acceso elegido en el menú: navegadores y sitios que ningún agente puede tocar.
    private func stored(_ k: String) -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: k) ?? []) }
    func allowed(browser b: String) -> Bool { !stored("navegadoresCerrados").contains(b) }
    func allowed(site h: String) -> Bool { !stored("sitiosBloqueados").contains(h.lowercased()) }
    var blockedSites: [String] { stored("sitiosBloqueados").sorted() }
    private func toggle(_ k: String, _ v: String, allow: Bool) {
        var s = stored(k); if allow { s.remove(v) } else { s.insert(v) }
        UserDefaults.standard.set(s.sorted(), forKey: k); audit("menu", "acceso", v, allow ? "permitido" : "bloqueado")
    }
    func setBrowser(_ b: String, allow: Bool) { toggle("navegadoresCerrados", b, allow: allow) }
    func setSite(_ h: String, allow: Bool) { toggle("sitiosBloqueados", h.lowercased(), allow: allow) }
    func allowed(profile id: String) -> Bool { !stored("perfilesBloqueados").contains(id) }
    var anyProfileBlocked: Bool { !stored("perfilesBloqueados").isEmpty }
    func setProfile(_ id: String, allow: Bool) { toggle("perfilesBloqueados", id, allow: allow) }
    func alwaysList() -> [String] { lock.lock(); defer { lock.unlock() }; return always.sorted() }
    // Hermes mantiene una sola conexión MCP durante días (gateway, cron): por eso los permisos caducan.
    static let idleLimit: TimeInterval = 15 * 60, maxAge: TimeInterval = 60 * 60
    private struct Grant { let created: Date; var used: Date }
    private var grants: [String: [String: Grant]] = [:]   // sesión -> permisos; solo en memoria

    private func granted(_ s: String, _ key: String) -> Bool {
        guard var g = grants[s]?[key] else { return false }
        let now = Date()
        if now.timeIntervalSince(g.used) > Policy.idleLimit || now.timeIntervalSince(g.created) > Policy.maxAge { grants[s]?[key] = nil; return false }
        g.used = now; grants[s]?[key] = g; return true
    }

    // "Permitir siempre": se guarda en disco, por agente, nivel y app o sitio. Solo se crea desde el diálogo.
    private let alwaysURL = supportDir.appendingPathComponent("siempre.json")
    private(set) lazy var always: Set<String> = Set((try? JSONDecoder().decode([String].self, from: Data(contentsOf: alwaysURL))) ?? [])
    private func saveAlways() {
        guard let d = try? JSONEncoder().encode(always.sorted()) else { return }
        try? d.write(to: alwaysURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: alwaysURL.path)
    }
    static func alwaysKey(_ client: String, _ access: Access, _ target: String) -> String { "\(client)|\(access.rawValue)|\(target)" }
    func isAlways(_ client: String, _ access: Access, _ target: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return always.contains(Policy.alwaysKey(client, access, target)) || (access == .read && always.contains(Policy.alwaysKey(client, .act, target)))
    }
    func remove(always key: String) { lock.lock(); always.remove(key); saveAlways(); lock.unlock(); audit("menu", "permiso", key, "revocado") }
    func removeAllAlways() { lock.lock(); always.removeAll(); saveAlways(); lock.unlock(); audit("menu", "permiso", "todos", "revocado") }

    func revokeAll() { grants.removeAll() }
    func endSession(_ s: String) { grants[s] = nil }

    func checkPaused() throws { if paused { throw ToolError("El usuario pausó Aethryon Driver. No reintentes.") } }

    func require(_ session: String, client: String, _ access: Access, target: String, label: String) throws {
        try checkPaused()
        let key = "\(access.rawValue)|\(target)"
        if isAlways(client, access, target) { return }
        if granted(session, key) { return }
        // Conceder control incluye ver.
        if access == .read, granted(session, "\(Access.act.rawValue)|\(target)") { return }
        let answer: NSApplication.ModalResponse = onMain {
            let a = NSAlert()
            a.alertStyle = .warning
            if let i = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap({ NSImage(contentsOf: $0) }) { a.icon = i }
            a.messageText = "\(client) quiere \(access.rawValue): \(label)"
            a.informativeText = "Sesión: caduca tras 15 minutos sin uso o 60 en total. Siempre: este agente no volverá a preguntar, tampoco cuando no estés frente al Mac; se revoca en el menú Æ. Si no respondes en 90 segundos, se niega."
            a.addButton(withTitle: "Negar")                  // botón por defecto
            a.addButton(withTitle: "Permitir esta sesión").keyEquivalent = ""
            a.addButton(withTitle: "Permitir una vez").keyEquivalent = ""
            a.addButton(withTitle: "Permitir siempre").keyEquivalent = ""
            NSApp.activate(ignoringOtherApps: true)
            Notices.shared.waiting(client); defer { Notices.shared.answered() }
            NSSound(named: "Glass")?.play(); NSApp.requestUserAttention(.criticalRequest)
            let timer = Timer(timeInterval: 90, repeats: false) { _ in NSApp.abortModal() }
            RunLoop.main.add(timer, forMode: .modalPanel)
            let r = a.runModal()
            timer.invalidate()
            a.window.orderOut(nil)
            return r
        }
        try checkPaused()
        switch answer {
        case .alertSecondButtonReturn: grants[session, default: [:]][key] = Grant(created: Date(), used: Date())
        case .alertThirdButtonReturn: break
        case NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1):
            lock.lock(); always.insert(Policy.alwaysKey(client, access, target)); saveAlways(); lock.unlock()
        case .abort:
            audit(session, "permiso", target, "sin respuesta")
            throw ToolError("Nadie respondió el diálogo de permiso (90 s) para \(access.rawValue) \(label); puede que el usuario no lo viera. Avísale y reintenta una sola vez cuando confirme que está frente al Mac.")
        default:
            audit(session, "permiso", target, "negado")
            throw ToolError("El usuario negó el permiso para \(access.rawValue) \(label). No reintentes ni busques otra vía.")
        }
        audit(session, "permiso", target, "concedido:\(access.rawValue)")
    }
}
