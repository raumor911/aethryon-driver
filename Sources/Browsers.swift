import AppKit
import ScriptingBridge

/// Navegadores abiertos del usuario y qué puede tocar un agente. De las pestañas solo se manejan dominios.
enum UserBrowsers {
    private static func arguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        if sysctl(&mib, 3, nil, &size, nil, 0) != 0 || size < 8 { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        if sysctl(&mib, 3, &buf, &size, nil, 0) != 0 { return [] }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        let parts = buf[4..<size].split(separator: 0).map { String(decoding: $0, as: UTF8.self) }   // ejecutable y luego argumentos
        return Array(parts.dropFirst().prefix(argc))
    }
    static func isAutomation(_ args: [String]) -> Bool { args.contains { $0.hasPrefix("--user-data-dir") || $0.hasPrefix("--headless") || $0.hasPrefix("--remote-debugging") } }
    /// El navegador de la persona: se descartan las copias automatizadas (Hermes, Playwright, este driver) que comparten identificador.
    static func instance(_ bundle: String) -> NSRunningApplication? {
        onMain { NSRunningApplication.runningApplications(withBundleIdentifier: bundle) }.first { !isAutomation(arguments($0.processIdentifier)) }
    }
    static func running(excluding pid: pid_t) -> [(bundle: String, name: String)] {
        browserApps.keys.sorted().compactMap { b in
            instance(b).flatMap { $0.processIdentifier == pid ? nil : (b, browserApps[b]!.name) }
        }
    }
    struct Profile {
        let id: String; let name: String; let email: String; let matches: [String]
        var given = ""
        /// Cómo rotula Chromium la ventana: el nombre local, o "Nombre de Google (nombre local)" si difieren.
        var title: String { given.isEmpty || given.lowercased() == name.lowercased() ? name : "\(given) (\(name))" }
    }
    enum Resolution { case one(Profile), several([Profile]), unknown }
    /// Perfiles de un navegador basado en Chromium, con el correo de la sesión. Se usa en el menú y no se entrega a los agentes.
    static func profiles(_ bundle: String) -> [Profile] {
        guard let dir = browserApps[bundle]?.data else { return [] }
        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/\(dir)/Local State")
        guard let d = try? Data(contentsOf: u), let o = (try? JSONSerialization.jsonObject(with: d)) as? JSON,
              let cache = (o["profile"] as? JSON)?["info_cache"] as? JSON else { return [] }
        return cache.keys.sorted().compactMap { k in
            guard let i = cache[k] as? JSON else { return nil }
            let s = { (x: String) in (i[x] as? String ?? "") }
            let m = [s("name"), s("user_name"), s("gaia_name"), s("gaia_given_name")].filter { $0.count > 1 }
            return Profile(id: "\(browserApps[bundle]!.key)/\(k)", name: s("name").isEmpty ? k : s("name"), email: s("user_name"), matches: m, given: s("gaia_given_name"))
        }
    }
    /// Identifica el perfil por la etiqueta que Chromium añade al título. Si más de uno podría ser, se devuelven todos:
    /// quien decide el acceso los trata a todos como posibles (basta uno bloqueado para detenerse).
    static func resolve(title: String, appName: String, _ list: [Profile]) -> Resolution {
        if list.count == 1 { return .one(list[0]) }
        guard title.range(of: appName, options: .backwards) != nil else { return .unknown }
        let tag = label(title: title, appName: appName).lowercased()
        let exact = list.filter { $0.title.lowercased() == tag }
        let possible = list.filter { p in p.title.lowercased() == tag || p.matches.contains { $0.lowercased() == tag } }
        if exact.count == 1 { return possible.count == 1 ? .one(exact[0]) : .several([exact[0]] + possible.filter { $0.id != exact[0].id }) }
        if !possible.isEmpty { return possible.count == 1 ? .one(possible[0]) : .several(possible) }
        let scored = list.compactMap { p in p.matches.filter { tag.contains($0.lowercased()) }.map(\.count).max().map { (p, $0) } }
        guard let top = scored.map(\.1).max() else { return .unknown }
        let best = scored.filter { $0.1 == top }.map(\.0)
        return best.count == 1 ? .one(best[0]) : .several(best)
    }
    /// El primero es el rótulo que coincide con exactitud; sirve para nombrar el permiso.
    static func match(title: String, appName: String, _ list: [Profile]) -> Profile? {
        switch resolve(title: title, appName: appName, list) {
        case .one(let p): return p
        case .several(let l): return l[0].title.lowercased() == label(title: title, appName: appName).lowercased() && l.filter { $0.title.lowercased() == l[0].title.lowercased() }.count == 1 ? l[0] : nil
        case .unknown: return nil
        }
    }
    /// Solo la parte que el navegador añade tras su nombre (la etiqueta del perfil). Nunca el título de la página.
    static func label(title: String, appName: String) -> String {
        guard let r = title.range(of: appName, options: .backwards) else { return "(el título no trae el nombre del navegador)" }
        let tail = String(title[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " -–—·:"))
        return tail.isEmpty ? "(sin etiqueta de perfil)" : String(tail.prefix(80))
    }
    private static var noted: Set<String> = []
    static func openProfiles(_ a: NSRunningApplication) -> [String: Int] {
        let b = a.bundleIdentifier ?? "", list = profiles(b)
        var n: [String: Int] = [:]
        let name = browserApps[b]?.name ?? ""
        for t in Computer.shared.windowTitles(a) where !t.isEmpty {
            let id = match(title: t, appName: name, list)?.id
            let tag = label(title: t, appName: name)
            if id == nil && !list.isEmpty && onMain({ noted.insert(tag).inserted }) { audit("diagnostico", "perfil", "etiqueta: \(tag)", "sin identificar") }
            n[id ?? "?", default: 0] += 1
        }
        return n
    }
    /// Dominios de las pestañas abiertas, preguntando al proceso exacto. Pide Automatización de macOS la primera vez.
    static func sites(_ bundle: String) throws -> [(host: String, tabs: Int)] {
        guard browserApps[bundle] != nil, !bundle.hasPrefix("org.mozilla"), bundle != "com.operasoftware.Opera", let run = instance(bundle),
              let app = SBApplication(processIdentifier: run.processIdentifier) else { throw ToolError("Este navegador no informa sus pestañas; se controla por la ventana activa.") }
        app.timeout = 600   // en sesentavos de segundo
        guard let windows = app.value(forKey: "windows") as? SBElementArray, let list = windows.get() as? [SBObject] else {
            throw ToolError("No pude leer las pestañas. Revisa Ajustes > Privacidad y seguridad > Automatización > Aethryon Driver.")
        }
        var urls: [String] = []
        for w in list {
            guard let tabs = w.value(forKey: "tabs") as? SBElementArray else { continue }
            urls += (tabs.value(forKey: "URL") as? [String]) ?? []
        }
        return group(urls)
    }
    static func group(_ urls: [String]) -> [(host: String, tabs: Int)] {
        var n: [String: Int] = [:]
        for s in urls { if let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), let h = u.host?.lowercased() { n[h, default: 0] += 1 } }
        return n.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
}

/// Fila con casilla: marcarla o desmarcarla no cierra el menú.
final class CheckRow: NSView {
    private let onToggle: (Bool) -> Void
    init(_ title: String, on: Bool, indent: CGFloat, onToggle: @escaping (Bool) -> Void) {
        self.onToggle = onToggle
        super.init(frame: NSRect(x: 0, y: 0, width: 440, height: 24))
        let b = NSButton(checkboxWithTitle: title, target: self, action: #selector(flip(_:)))
        b.state = on ? .on : .off; b.font = .menuFont(ofSize: 0); b.lineBreakMode = .byTruncatingMiddle
        b.frame = NSRect(x: 16 + indent, y: 2, width: 410 - indent, height: 20)
        addSubview(b)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func flip(_ b: NSButton) { onToggle(b.state == .on) }
}

/// Fila con interruptor (botón deslizante): cambiarlo no cierra el menú.
final class SwitchRow: NSView {
    private let onToggle: (Bool) -> Void
    let toggle = NSSwitch()
    init(_ title: String, on: Bool, onToggle: @escaping (Bool) -> Void) {
        self.onToggle = onToggle
        super.init(frame: NSRect(x: 0, y: 0, width: 250, height: 30))
        let label = NSTextField(labelWithString: title); label.font = .menuFont(ofSize: 0); label.frame = NSRect(x: 16, y: 6, width: 160, height: 18)
        toggle.controlSize = .small; toggle.state = on ? .on : .off; toggle.target = self; toggle.action = #selector(flip)
        toggle.frame = NSRect(x: 192, y: 4, width: 44, height: 22)
        addSubview(label); addSubview(toggle)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func flip() { onToggle(toggle.state == .on) }
}
