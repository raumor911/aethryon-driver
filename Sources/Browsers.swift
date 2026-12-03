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
    struct Profile { let id: String; let name: String; let email: String; let matches: [String] }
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
            return Profile(id: "\(browserApps[bundle]!.key)/\(k)", name: s("name").isEmpty ? k : s("name"), email: s("user_name"), matches: m)
        }
    }
    /// Chromium añade el nombre del perfil al final del título de la ventana. Gana la coincidencia más larga; un empate es desconocido.
    static func match(title: String, appName: String, _ list: [Profile]) -> Profile? {
        if list.count == 1 { return list[0] }
        guard let r = title.range(of: appName, options: .backwards) else { return nil }
        let tail = String(title[r.upperBound...]).lowercased()
        let scored = list.compactMap { p in p.matches.filter { tail.contains($0.lowercased()) }.map(\.count).max().map { (p, $0) } }.sorted { $0.1 > $1.1 }
        guard let first = scored.first, scored.count == 1 || scored[1].1 < first.1 else { return nil }
        return first.0
    }
    static func openProfiles(_ a: NSRunningApplication) -> [String: Int] {
        let b = a.bundleIdentifier ?? "", list = profiles(b)
        var n: [String: Int] = [:]
        for t in Computer.shared.windowTitles(a) where !t.isEmpty { n[match(title: t, appName: browserApps[b]?.name ?? "", list)?.id ?? "?", default: 0] += 1 }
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
