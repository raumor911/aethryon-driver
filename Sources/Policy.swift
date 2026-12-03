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
    "com.trycua.driver", "com.google.GeminiMacOS", "com.nousresearch.hermes",
    "ai.elementlabs.lmstudio", "com.electron.ollama", "ai.perplexity.mac", "jan.ai.app", "com.exafunction.windsurf", "dev.zed.Zed", "com.block.goose"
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
    private struct Grant { let created: Date; var used: Date; var long = false }
    private var grants: [String: [String: Grant]] = [:]   // sesión -> permisos; solo en memoria

    /// Durante una tarea larga aprobada los permisos de sesión no caducan; lo usado en ella termina con ella.
    static func alive(idle: TimeInterval, age: TimeInterval, usedInLong: Bool, longActive: Bool) -> Bool {
        if longActive { return true }
        return !usedInLong && idle <= idleLimit && age <= maxAge
    }
    private func granted(_ s: String, _ key: String) -> Bool {
        guard var g = grants[s]?[key] else { return false }
        let now = Date(), long = Activity.shared.longRun(session: s) != nil
        if !Policy.alive(idle: now.timeIntervalSince(g.used), age: now.timeIntervalSince(g.created), usedInLong: g.long, longActive: long) { grants[s]?[key] = nil; return false }
        g.used = now; if long { g.long = true }; grants[s]?[key] = g; return true
    }
    static let maxHours = 8.0
    static func longHours(_ wanted: Double) -> Double { min(maxHours, max(0.5, wanted)) }
    /// Pide tu aprobación para trabajar sin ti. Solo en el hilo de herramientas.
    func askLongRun(_ session: String, client: String, hours: Double, label: String) -> Date? {
        let who = friendlyAgent(SessionApps.name(session) == "sin identificar" ? client : SessionApps.name(session))
        let until = Date().addingTimeInterval(hours * 3600)
        let r: (approved: Bool, timedOut: Bool) = onMain {
            Notices.shared.waiting("\(who) quiere trabajar hasta las \(clock(until))")
            NSSound(named: "Glass")?.play(); NSApp.requestUserAttention(.criticalRequest)
            let r = Ask.longRun(client: who, hours: hours, until: until, label: label)
            Notices.shared.answered(timedOut: r.timedOut)
            return r
        }
        audit(session, "tarea-larga", "\(hours) h", r.approved ? "aprobada hasta \(clock(until))" : r.timedOut ? "sin respuesta" : "negado")
        if !r.approved { return nil }
        // Lo que ya había caducado no revive por la tarea larga.
        let now = Date()
        grants[session] = grants[session]?.filter { Policy.alive(idle: now.timeIntervalSince($0.value.used), age: now.timeIntervalSince($0.value.created), usedInLong: $0.value.long, longActive: false) }
        return Date().addingTimeInterval(hours * 3600)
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

    /// Agentes detenidos desde el panel (por aplicación, para que reconectar no baste). Se olvida al reiniciar el driver.
    private var stopped: Set<String> = []
    var stoppedAgents: [String] { lock.lock(); defer { lock.unlock() }; return stopped.sorted() }
    func isStopped(_ agent: String) -> Bool { lock.lock(); defer { lock.unlock() }; return stopped.contains(agent) }
    func stop(agent: String, _ on: Bool) {
        lock.lock(); if on { stopped.insert(agent) } else { stopped.remove(agent) }; lock.unlock()
        if on { for s in Activity.shared.snapshot().tasks.map(\.session) where SessionApps.name(s) == agent { Activity.shared.end(session: s) } }
        audit("menu", "agente", agent, on ? "detenido" : "reactivado")
    }
    func revokeAll() { grants.removeAll() }
    func endSession(_ s: String) { grants[s] = nil }

    func checkPaused() throws { if paused { throw ToolError("El usuario pausó Aethryon Driver. No reintentes.") } }

    func require(_ session: String, client: String, _ access: Access, target: String, label: String, card: (main: String, detail: String, color: NSColor?)? = nil) throws {
        try checkPaused()
        let key = "\(access.rawValue)|\(target)"
        if isAlways(client, access, target) { return }
        if granted(session, key) { return }
        // Conceder control incluye ver.
        if access == .read, granted(session, "\(Access.act.rawValue)|\(target)") { return }
        let who = friendlyAgent(SessionApps.name(session) == "sin identificar" ? client : SessionApps.name(session))
        let question = card.map { Question(client: who, access: access, main: $0.main, detail: $0.detail, color: $0.color) } ?? Question(client: who, access: access, main: label, detail: "")
        let answer: Answer = onMain {
            Notices.shared.waiting("\(who) quiere \(access == .act ? "controlar" : "ver") \(question.main)")
            NSSound(named: "Glass")?.play(); NSApp.requestUserAttention(.criticalRequest)
            let a = Ask.run(question)
            Notices.shared.answered(timedOut: a == .timeout)
            return a
        }
        try checkPaused()
        switch answer {
        case .session: grants[session, default: [:]][key] = Grant(created: Date(), used: Date(), long: Activity.shared.longRun(session: session) != nil)
        case .once: break
        case .always: lock.lock(); always.insert(Policy.alwaysKey(client, access, target)); saveAlways(); lock.unlock()
        case .timeout:
            audit(session, "permiso", target, "sin respuesta")
            if Activity.shared.longRun(session: session) != nil { throw ToolError("Nadie respondió el permiso para \(access.rawValue) \(label). Estás en una tarea larga: anótalo como pendiente, sigue con lo que ya tengas permitido y no insistas.") }
            throw ToolError("Nadie respondió el diálogo de permiso (90 s) para \(access.rawValue) \(label); puede que el usuario no lo viera. Avísale y reintenta una sola vez cuando confirme que está frente al Mac.")
        case .deny:
            audit(session, "permiso", target, "negado")
            throw ToolError("El usuario negó el permiso para \(access.rawValue) \(label). No reintentes ni busques otra vía.")
        }
        audit(session, "permiso", target, "concedido:\(access.rawValue)")
    }
}

func clock(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "dd/MM HH:mm"; return f.string(from: d) }
