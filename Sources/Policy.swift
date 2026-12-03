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
    "com.openai.atlas", "org.alacritty", "net.kovidgoyal.kitty", "co.zeit.hyper",
    "ai.elementlabs.lmstudio", "com.electron.ollama", "ai.perplexity.mac", "jan.ai.app", "com.exafunction.windsurf", "dev.zed.Zed", "com.block.goose"
]
/// Navegadores del usuario (con sus sesiones): se autorizan sitio por sitio y, en los basados en Chromium, por perfil.
let browserApps: [String: (key: String, name: String, data: String?)] = [
    "com.google.Chrome": ("chrome", "Google Chrome", "Google/Chrome"),
    "com.google.Chrome.canary": ("canary", "Google Chrome Canary", "Google/Chrome Canary"),
    "com.google.Chrome.beta": ("chrome-beta", "Google Chrome Beta", "Google/Chrome Beta"),
    "com.google.Chrome.dev": ("chrome-dev", "Google Chrome Dev", "Google/Chrome Dev"),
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
let viewOnlyBundles: Set<String> = [vsCode, "com.microsoft.VSCodeInsiders", "com.apple.finder"]
func isBlocked(_ bundle: String) -> Bool { blockedBundles.contains(bundle) || bundle.hasPrefix("com.google.Chrome.app.") }
/// Chats de modelos y consolas con llaves: ningún agente los lee ni los controla.
let blockedHosts = ["claude.ai", "claude.com", "chatgpt.com", "chat.openai.com", "gemini.google.com", "bard.google.com", "aistudio.google.com", "notebooklm.google.com",
    "copilot.microsoft.com", "perplexity.ai", "chat.deepseek.com", "grok.com", "meta.ai", "chat.mistral.ai", "chat.qwen.ai", "kimi.com", "kimi.moonshot.cn", "chat.z.ai",
    "doubao.com", "poe.com", "openrouter.ai", "pi.ai", "character.ai", "t3.chat", "lmarena.ai", "arena.ai", "you.com", "manus.im", "platform.openai.com", "console.anthropic.com", "platform.claude.com"]
let blockedPaths = ["x.com/i/grok", "huggingface.co/chat", "github.com/copilot"]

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
    func allowed(site h: String) -> Bool { let host = h.lowercased(); return !stored("sitiosBloqueados").contains { host == $0 || host.hasSuffix("." + $0) } }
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
    // Decisiones por aplicación. Una restricción siempre pesa más que cualquier permiso concedido antes.
    private func modes() -> [String: String] { UserDefaults.standard.dictionary(forKey: "appsModo") as? [String: String] ?? [:] }
    func appMode(_ b: String) -> AppMode { modes()[b].flatMap(AppMode.init(rawValue:)) ?? .ask }
    func setAppMode(_ b: String, _ m: AppMode) {
        var all = modes(); all[b] = m == .ask ? nil : m.rawValue; UserDefaults.standard.set(all, forKey: "appsModo")
        if m != .ask { dropGrants(app: b, client: nil, onlyControl: m == .view) }
        audit("menu", "acceso", "app:\(b)", m.rawValue)
    }
    /// Cerrar y reabrir devuelve lo que había: reabrir nunca deja la app más abierta de lo que estaba.
    func toggleAppClosed(_ b: String) {
        var before = UserDefaults.standard.dictionary(forKey: "appsModoAntes") as? [String: String] ?? [:]
        if appMode(b) == .closed { setAppMode(b, before[b].flatMap(AppMode.init(rawValue:)) ?? .ask) }
        else { before[b] = appMode(b).rawValue; UserDefaults.standard.set(before, forKey: "appsModoAntes"); setAppMode(b, .closed) }
    }
    func appBlocked(_ client: String, _ bundle: String) -> Bool { stored("appsAgenteBloqueado").contains("\(client)|\(bundle)") }
    static func appRefusal(mode: AppMode, agentBlocked: Bool, access: Access) -> String? {
        if mode == .closed { return "El usuario cerró esta app a los agentes desde Aethryon. No reintentes ni busques otra vía." }
        if agentBlocked { return "El usuario bloqueó esta app para ti desde Aethryon. No reintentes ni busques otra vía." }
        if mode == .view && access == .act { return "El usuario dejó esta app en solo lectura: puedes verla, no controlarla. No busques otra vía." }
        return nil
    }
    func checkApp(_ client: String, _ bundle: String, _ access: Access) throws {
        if let why = Policy.appRefusal(mode: appMode(bundle), agentBlocked: appBlocked(client, bundle), access: access) { throw ToolError(denied: why) }
    }
    func appRule(_ client: String, _ bundle: String, identity: String?) -> AppRule {
        if appBlocked(client, bundle) { return .blocked }
        if isAlways(client, .act, "app:\(bundle)", identity: identity) { return .control }
        return isAlways(client, .read, "app:\(bundle)", identity: identity) ? .view : .ask
    }
    /// «Siempre» desde Ajustes: igual que en el diálogo, solo con una aplicación verificada.
    @discardableResult func setAppRule(_ client: String, _ bundle: String, identity: String?, _ rule: AppRule) -> Bool {
        if (rule == .view || rule == .control) && identity == nil { return false }
        if rule == .control && viewOnlyBundles.contains(bundle) { return false }
        let target = "app:\(bundle)"
        lock.lock()
        always = always.filter { k in
            let p = k.split(separator: "|", maxSplits: 3).map(String.init)
            if p.count < 3 || p[0] != client || p[2] != target { return true }
            return (rule == .view || rule == .control) && p.count == 4 && p[3] != identity   // lo de otras instalaciones se conserva
        }
        if let id = identity, rule == .view || rule == .control { always.insert(Policy.alwaysKey(client, rule == .control ? .act : .read, target, id)) }
        saveAlways(); lock.unlock()
        var blocked = stored("appsAgenteBloqueado"); if rule == .blocked { blocked.insert("\(client)|\(bundle)") } else { blocked.remove("\(client)|\(bundle)") }
        UserDefaults.standard.set(blocked.sorted(), forKey: "appsAgenteBloqueado")
        dropGrants(app: bundle, client: client, onlyControl: false)
        audit("menu", "permiso", "\(client)|\(target)", rule.rawValue)
        return true
    }
    func appRuleKeys(_ bundle: String) -> [(client: String, identity: String?)] {
        var out: [(String, String?)] = alwaysList().compactMap { k in let p = k.split(separator: "|", maxSplits: 3).map(String.init); return p.count == 4 && p[2] == "app:\(bundle)" ? (p[0], p[3]) : nil }
        for k in stored("appsAgenteBloqueado") { let p = k.split(separator: "|", maxSplits: 1).map(String.init); if p.count == 2 && p[1] == bundle { out.append((p[0], nil)) } }
        return out
    }
    func appsWithDecision() -> [String] {
        var out = Set(modes().keys)
        for k in stored("appsAgenteBloqueado") { let p = k.split(separator: "|", maxSplits: 1).map(String.init); if p.count == 2 { out.insert(p[1]) } }
        return out.sorted()
    }
    /// Lo concedido para la sesión se olvida cuando cambias la decisión.
    private func dropGrants(app b: String, client: String?, onlyControl: Bool) {
        lock.lock(); defer { lock.unlock() }
        for s in Array(grants.keys) where client == nil || SessionApps.client(s) == client {
            grants[s]?["\(Access.act.rawValue)|app:\(b)"] = nil
            if !onlyControl { grants[s]?["\(Access.read.rawValue)|app:\(b)"] = nil }
        }
    }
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
        lock.lock(); defer { lock.unlock() }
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
        lock.lock(); defer { lock.unlock() }
        grants[session] = grants[session]?.filter { Policy.alive(idle: now.timeIntervalSince($0.value.used), age: now.timeIntervalSince($0.value.created), usedInLong: $0.value.long, longActive: false) }
        return Date().addingTimeInterval(hours * 3600)
    }

    // "Permitir siempre": se guarda en disco, por agente, nivel y app o sitio. Solo se crea desde el diálogo.
    var alwaysURL = supportDir.appendingPathComponent("siempre.json")   // las autopruebas usan otro archivo
    private(set) lazy var always: Set<String> = Set((try? JSONDecoder().decode([String].self, from: Data(contentsOf: alwaysURL))) ?? [])
    private func saveAlways() {
        guard let d = try? JSONEncoder().encode(always.sorted()) else { return }
        try? d.write(to: alwaysURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: alwaysURL.path)
    }
    /// El permiso permanente va ligado a la aplicación verificada por el sistema; sin identidad no existe.
    static func alwaysKey(_ client: String, _ access: Access, _ target: String, _ identity: String) -> String { "\(client)|\(access.rawValue)|\(target)|\(identity)" }
    func isAlways(_ client: String, _ access: Access, _ target: String, identity: String?) -> Bool {
        guard let id = identity else { return false }
        lock.lock(); defer { lock.unlock() }
        return always.contains(Policy.alwaysKey(client, access, target, id)) || (access == .read && always.contains(Policy.alwaysKey(client, .act, target, id)))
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
    func revokeAll() { lock.lock(); grants.removeAll(); lock.unlock() }
    func endSession(_ s: String) { lock.lock(); grants[s] = nil; lock.unlock() }

    func checkPaused() throws { if paused { throw ToolError(denied: "El usuario pausó Aethryon Driver. No reintentes.") } }

    func require(_ session: String, client: String, _ access: Access, target: String, label: String, card: (main: String, detail: String, color: NSColor?)? = nil) throws {
        try checkPaused()
        if target.hasPrefix("app:") { try checkApp(client, String(target.dropFirst(4)), access) }
        let key = "\(access.rawValue)|\(target)"
        let identity = Peers.get(session).permit
        if isAlways(client, access, target, identity: identity) { return }
        if granted(session, key) { return }
        // Conceder control incluye ver.
        if access == .read, granted(session, "\(Access.act.rawValue)|\(target)") { return }
        let who = friendlyAgent(SessionApps.name(session) == "sin identificar" ? client : SessionApps.name(session))
        let question = card.map { Question(client: who, access: access, main: $0.main, detail: $0.detail, color: $0.color) } ?? Question(client: who, access: access, main: label, detail: "")
        var asked = question; asked.canRemember = identity != nil; asked.verified = Peers.get(session).description
        let answer: Answer = onMain {
            Notices.shared.waiting("\(who) quiere \(access == .act ? "controlar" : "ver") \(question.main)")
            NSSound(named: "Glass")?.play(); NSApp.requestUserAttention(.criticalRequest)
            let a = Ask.run(asked)
            Notices.shared.answered(timedOut: a == .timeout)
            return a
        }
        try checkPaused()
        switch answer {
        case .session: lock.lock(); grants[session, default: [:]][key] = Grant(created: Date(), used: Date(), long: Activity.shared.longRun(session: session) != nil); lock.unlock()
        case .once: break
        case .always: if let id = identity { lock.lock(); always.insert(Policy.alwaysKey(client, access, target, id)); saveAlways(); lock.unlock() }
        case .timeout:
            audit(session, "permiso", target, "sin respuesta")
            if Activity.shared.longRun(session: session) != nil { throw ToolError(need: "permiso_sin_respuesta", "Nadie respondió el permiso para \(access.rawValue) \(label). Estás en una tarea larga: anótalo como pendiente y sigue con lo que ya tengas permitido; no insistas.") }
            throw ToolError(need: "permiso_sin_respuesta", "Nadie respondió el diálogo de permiso (90 s) para \(access.rawValue) \(label); puede que el usuario no lo viera. Avísale y reintenta una sola vez cuando confirme que está frente al Mac.")
        case .deny:
            audit(session, "permiso", target, "negado")
            throw ToolError(denied: "El usuario negó el permiso para \(access.rawValue) \(label). No reintentes ni busques otra vía.")
        }
        audit(session, "permiso", target, "concedido:\(access.rawValue)")
    }
}

func clock(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "dd/MM HH:mm"; return f.string(from: d) }
