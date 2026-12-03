import AppKit
import ApplicationServices

/// Fila de un permiso permanente: texto y bote de basura. Al ser una vista propia, quitarla no cierra el menú.
final class GrantRow: NSView {
    let key: String
    private let onRemove: (GrantRow) -> Void
    init(key: String, onRemove: @escaping (GrantRow) -> Void) {
        self.key = key; self.onRemove = onRemove
        super.init(frame: NSRect(x: 0, y: 0, width: 540, height: 26))
        let label = NSTextField(labelWithString: GrantRow.describe(key))
        label.font = .menuFont(ofSize: 0); label.lineBreakMode = .byTruncatingMiddle; label.toolTip = key
        label.frame = NSRect(x: 16, y: 4, width: 478, height: 18)
        let icon = NSImage(systemSymbolName: "trash", accessibilityDescription: "Quitar permiso") ?? NSImage()
        let b = NSButton(image: icon, target: self, action: #selector(remove))
        b.isBordered = false; b.toolTip = "Quitar este permiso"; b.frame = NSRect(x: 504, y: 2, width: 24, height: 22)
        addSubview(label); addSubview(b)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func remove() { onRemove(self) }
    static func describe(_ key: String) -> String {
        let p = key.split(separator: "|", maxSplits: 2).map(String.init)
        guard p.count == 3 else { return key }
        let level = p[1] == Access.act.rawValue ? "Controlar" : "Ver"
        let t = p[2].split(separator: ":", maxSplits: 1).map(String.init)
        if p[2].hasPrefix("sitio:") {
            let r = p[2].dropFirst(6).split(separator: ":", maxSplits: 1).map(String.init)
            if r.count == 2 { return "\(p[0]) · \(level) · \(r[0]): \(r[1].replacingOccurrences(of: "#", with: " · perfil "))" }
        }
        let kinds = ["buscar": "buscar pestañas", "app": "app", "web": "navegador del driver", "chrome": "tu Chrome", "office": "Office en", "files": "archivos"]
        let what = t.count == 2 ? "\(kinds[t[0]] ?? t[0]) \((t[1] as NSString).abbreviatingWithTildeInPath)" : p[2]
        return "\(p[0]) · \(level) · \(what)"
    }
}

/// Botones dentro del menú, sin cerrarlo.
final class ButtonRow: NSView {
    private let values: [Bool]; private let onPress: (Bool) -> Void
    init(_ buttons: [(String, Bool)], onPress: @escaping (Bool) -> Void) {
        values = buttons.map(\.1); self.onPress = onPress
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 34))
        for (i, b) in buttons.enumerated() {
            let btn = NSButton(title: b.0, target: self, action: #selector(press(_:))); btn.tag = i; btn.bezelStyle = .rounded; btn.controlSize = .small
            btn.frame = NSRect(x: 14 + i * 138, y: 4, width: 134, height: 26); addSubview(btn)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func press(_ b: NSButton) { onPress(values[b.tag]) }
}

final class Delegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var item: NSStatusItem!
    private var glow: Glow?
    func applicationDidFinishLaunching(_ n: Notification) {
        do { try startSocketServer() } catch { NSApp.terminate(nil) }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu(); menu.delegate = self; menu.autoenablesItems = false; item.menu = menu
        refresh()
        glow = Glow(base: menuIcon(), button: { [weak self] in self?.item.button }, restore: { [weak self] in self?.refresh() })
        Activity.shared.onChange = { [weak self] in self?.glow?.update(busy: Activity.shared.snapshot().busy) }
        Notices.shared.onChange = { [weak self] in self?.refresh() }
        Notices.shared.start(); Login.firstRun(); Overlay.shared.start()
    }
    private func menuIcon() -> NSImage? {
        let i = Bundle.main.url(forResource: "menubar@2x", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
        i?.size = NSSize(width: 18, height: 18); return i
    }
    func refresh() {
        guard let b = item.button else { return }
        let icon = Bundle.main.url(forResource: "menubar@2x", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
        icon?.size = NSSize(width: 18, height: 18)
        icon?.isTemplate = true            // se pinta como los demás íconos de la barra
        b.image = icon; b.imagePosition = .imageLeading
        b.title = icon == nil ? (Policy.shared.paused ? "Æ ⏸" : "Æ") : (Policy.shared.paused ? " ⏸" : "")
        if Notices.shared.pending { b.title += " ❗️" }
        b.toolTip = appName
    }

    @discardableResult
    private func add(_ m: NSMenu, _ title: String, _ action: Selector?, symbol: String? = nil, on: Bool? = nil, enabled: Bool = true) -> NSMenuItem {
        let i = m.addItem(withTitle: title, action: action, keyEquivalent: "")
        i.target = self; i.isEnabled = enabled && action != nil
        if let s = symbol { i.image = NSImage(systemSymbolName: s, accessibilityDescription: nil) }
        if let v = on { i.state = v ? .on : .off }
        return i
    }

    private weak var browserMenu: NSMenu?

    private func row(_ m: NSMenu, _ title: String, on: Bool, indent: CGFloat = 0, _ f: @escaping (Bool) -> Void) {
        let i = NSMenuItem(); i.view = CheckRow(title, on: on, indent: indent, onToggle: f); m.addItem(i)
    }
    /// Contenido del submenú de navegadores; las pestañas se leen al abrirlo, en segundo plano.
    private func fillBrowsers(_ m: NSMenu, driverTabs: [(host: String, tabs: Int)]?, mine: [(bundle: String, name: String, sites: [(host: String, tabs: Int)]?, note: String?)]) {
        m.removeAllItems()
        let p = Policy.shared, open = Browser.shared.running
        func sites(_ list: [(host: String, tabs: Int)]) {
            for s in list.prefix(30) { row(m, "\(s.host)  (\(s.tabs))", on: p.allowed(site: s.host), indent: 20) { p.setSite(s.host, allow: $0) } }
            if list.count > 30 { add(m, "     …y \(list.count - 30) sitios más", nil) }
        }
        add(m, "Marcado = los agentes pueden pedirte acceso", nil)
        m.addItem(.separator())
        add(m, "Navegador del driver (aparte, sin tus sesiones)", nil)
        row(m, "Permitir que los agentes lo usen", on: p.browserEnabled) { [weak self] v in if p.browserEnabled != v { self?.toggleBrowser() } }
        if let t = driverTabs { if t.isEmpty { add(m, "     Sin sitios abiertos", nil) } else { sites(t) } }
        add(m, open ? "Traer al frente" : "Abrir", #selector(showBrowser), symbol: "macwindow", enabled: p.browserEnabled)
        add(m, "Cerrar", #selector(closeBrowser), symbol: "xmark.circle", enabled: open)
        m.addItem(.separator())
        add(m, "Tus navegadores abiertos", nil)
        if mine.isEmpty { add(m, "     Ninguno", nil) }
        for b in mine {
            row(m, b.name, on: p.allowed(browser: b.bundle)) { p.setBrowser(b.bundle, allow: $0) }
            let profiles = UserBrowsers.profiles(b.bundle)
            if !profiles.isEmpty {
                let open = UserBrowsers.instance(b.bundle).map { UserBrowsers.openProfiles($0) } ?? [:]
                add(m, "     Sesiones (perfiles)", nil)
                for pr in profiles.sorted(by: { (open[$0.id] ?? 0) > (open[$1.id] ?? 0) }) {
                    let state = open[pr.id].map { " — \($0) ventana\($0 == 1 ? "" : "s") abierta\($0 == 1 ? "" : "s")" } ?? ""
                    row(m, "\(pr.email.isEmpty ? "sin correo" : pr.email)  ·  \(pr.name)\(state)", on: p.allowed(profile: pr.id), indent: 20) { p.setProfile(pr.id, allow: $0) }
                }
                if let n = open["?"] { add(m, "     \(n) ventana(s) sin perfil identificado", nil) }
                add(m, "     Sitios abiertos", nil)
            }
            if let n = b.note { add(m, "     " + n, nil) }
            if let s = b.sites { sites(s) }
        }
        let shown = Set((driverTabs ?? []).map(\.host) + mine.flatMap { $0.sites?.map(\.host) ?? [] })
        let others = p.blockedSites.filter { !shown.contains($0) }
        if !others.isEmpty { m.addItem(.separator()); add(m, "Bloqueados sin pestaña abierta", nil); for h in others { row(m, h, on: false, indent: 20) { p.setSite(h, allow: $0) } } }
    }
    private func loadBrowsers(_ m: NSMenu) {
        let driverPID = Browser.shared.running ? Browser.shared.processID : 0
        let open = UserBrowsers.running(excluding: driverPID)
        fillBrowsers(m, driverTabs: nil, mine: open.map { ($0.bundle, $0.name, nil, "Leyendo pestañas…") })
        DispatchQueue.global().async { [weak self, weak m] in
            var tabs: [(host: String, tabs: Int)]? = nil
            if toolQueue.try() {            // si hay una herramienta en curso no se espera
                if Browser.shared.running { tabs = (try? Browser.shared.tabs()).map { UserBrowsers.group($0.map(\.url)) } }
                toolQueue.unlock()
            }
            let mine: [(bundle: String, name: String, sites: [(host: String, tabs: Int)]?, note: String?)] = open.map { b in
                do { return (b.bundle, b.name, try UserBrowsers.sites(b.bundle), nil) }
                catch { return (b.bundle, b.name, nil, String(((error as? ToolError)?.message ?? "No pude leer sus pestañas").prefix(90))) }
            }
            RunLoop.main.perform(inModes: [.common]) { if let m = m { self?.fillBrowsers(m, driverTabs: tabs, mine: mine) } }
        }
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        if m === browserMenu { loadBrowsers(m); return }
        guard m === item.menu else { return }
        m.removeAllItems()
        let p = Policy.shared
        add(m, "\(appName) \(appVersion)", nil)
        add(m, p.paused ? "Pausado · Reanudar" : "Activo · Pausar todo", #selector(pause), symbol: p.paused ? "play.circle" : "pause.circle")
        m.addItem(.separator())
        let activity = NSMenuItem(); activity.view = ActivityView(); m.addItem(activity)
        if !Activity.shared.snapshot().tasks.isEmpty { add(m, "Dar por terminadas las tareas en curso", #selector(endTasks), symbol: "stop.circle") }
        m.addItem(.separator())
        let ax = AXIsProcessTrusted(), screen = CGPreflightScreenCaptureAccess()
        add(m, "Accesibilidad: \(ax ? "concedido" : "FALTA")…", #selector(openAX), symbol: ax ? "checkmark.circle" : "exclamationmark.triangle")
        add(m, "Grabación de pantalla: \(screen ? "concedido" : "FALTA")…", #selector(openScreen), symbol: screen ? "checkmark.circle" : "exclamationmark.triangle")
        m.addItem(.separator())
        let routes = NSMenu(); routes.autoenablesItems = false
        let total = add(m, "Envío entre agentes (\(p.routeCount) activas)", #selector(noop), symbol: "paperplane"); total.submenu = routes
        var switches: [(String, String, SwitchRow)] = []
        add(routes, "Quién puede escribirle a quién", nil)
        for from in Agents.family {
            let sm = NSMenu(); sm.autoenablesItems = false
            let parent = add(routes, from.name, #selector(noop), symbol: "arrow.turn.down.right"); parent.submenu = sm
            add(sm, "\(from.name) puede escribir a:", nil)
            for to in Agents.family where to.id != from.id {
                let r = SwitchRow(to.name, on: p.route(from.id, to.id)) { v in p.setRoute(from.id, to.id, v); total.title = "Envío entre agentes (\(p.routeCount) activas)" }
                let i = NSMenuItem(); i.view = r; sm.addItem(i); switches.append((from.id, to.id, r))
            }
        }
        routes.addItem(.separator())
        let all = NSMenuItem(); all.view = ButtonRow([("Activar todas", true), ("Desactivar todas", false)]) { v in
            p.setAllRoutes(v); switches.forEach { $0.2.toggle.state = v ? .on : .off }; total.title = "Envío entre agentes (\(p.routeCount) activas)"
        }
        routes.addItem(all)

        let open = Browser.shared.running
        let bm = NSMenu(); bm.autoenablesItems = false; bm.delegate = self; browserMenu = bm
        add(bm, "Leyendo navegadores…", nil)
        addLabels(m)
        add(m, "Navegadores\(!p.browserEnabled ? " (el del driver, desactivado)" : open ? " (el del driver, abierto)" : "")", #selector(noop), symbol: "globe").submenu = bm
        m.addItem(.separator())

        let list = p.alwaysList()
        let parent = add(m, "Permitidos siempre (\(list.count))", #selector(noop), symbol: "key")
        let sub = NSMenu(); sub.autoenablesItems = false
        for key in list {
            let i = NSMenuItem()
            i.view = GrantRow(key: key) { [weak self, weak sub, weak parent] row in
                Policy.shared.remove(always: row.key)
                guard let sub = sub, let it = row.enclosingMenuItem else { return }
                sub.removeItem(it)                      // el menú sigue abierto para quitar más
                let left = Policy.shared.alwaysList().count
                parent?.title = "Permitidos siempre (\(left))"
                if left == 0 { sub.removeAllItems(); self?.add(sub, "Sin permisos permanentes", nil) }
            }
            sub.addItem(i)
        }
        if list.isEmpty { add(sub, "Sin permisos permanentes", nil) }
        else { sub.addItem(.separator()); add(sub, "Quitar todos", #selector(removeAll), symbol: "trash") }
        parent.submenu = sub
        add(m, "Olvidar permisos de esta sesión", #selector(revoke), symbol: "arrow.counterclockwise")
        let logs = NSMenu(); logs.autoenablesItems = false
        let files = ((try? FileManager.default.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "log" }
            .sorted { (($0.modified) ?? .distantPast) > (($1.modified) ?? .distantPast) }
        add(logs, "Por aplicación conectada", nil)
        let when = DateFormatter(); when.dateFormat = "dd/MM HH:mm"
        for f in files.prefix(20) {
            let i = add(logs, "\(f.deletingPathExtension().lastPathComponent)  ·  \(f.modified.map(when.string(from:)) ?? "")", #selector(openLog(_:)), symbol: "doc.text")
            i.representedObject = f
        }
        if files.isEmpty { add(logs, "Sin registros todavía", nil) }
        logs.addItem(.separator())
        add(logs, "Registro general", #selector(log), symbol: "tray.full")
        add(m, "Registros", #selector(noop), symbol: "doc.text").submenu = logs
        add(m, "Diagnóstico…", #selector(diagnose), symbol: "stethoscope")
        add(m, "Abrir al iniciar sesión\(Login.status == .requiresApproval ? " (apruébalo en Ajustes)" : "")", #selector(toggleLogin), symbol: "power.circle", on: Login.status == .enabled)
        m.addItem(.separator())
        add(m, "Salir", #selector(quit), symbol: "power")
    }

    private func addLabels(_ m: NSMenu) {
        let top = NSMenu(); top.autoenablesItems = false
        add(m, "Etiquetas de navegadores", #selector(noop), symbol: "tag").submenu = top
        add(top, "Mostrar distintivos sobre las ventanas", #selector(toggleBadges), on: Overlay.shared.enabled)
        for b in browserApps.keys.sorted() where UserBrowsers.instance(b) != nil {
            let list = UserBrowsers.profiles(b); if list.isEmpty { continue }
            top.addItem(.separator()); add(top, browserApps[b]!.name, nil)
            for p in list {
                let sm = NSMenu(); sm.autoenablesItems = false
                let item = add(top, "\(Labels.name(p))\(p.email.isEmpty ? "" : "  ·  " + p.email)", #selector(noop))
                item.image = Delegate.dot(Labels.color(p.id)); item.submenu = sm
                add(sm, "Cambiar nombre…", #selector(rename(_:)), symbol: "pencil").representedObject = p.id
                sm.addItem(.separator())
                for c in Labels.palette {
                    let i = add(sm, c.name, #selector(recolor(_:)), on: Labels.colorKey(p.id) == c.key); i.representedObject = [p.id, c.key]; i.image = Delegate.dot(c.color)
                }
                sm.addItem(.separator())
                add(sm, "Restablecer", #selector(resetLabel(_:)), symbol: "arrow.uturn.backward").representedObject = p.id
            }
        }
    }
    static func dot(_ c: NSColor) -> NSImage { NSImage(size: NSSize(width: 10, height: 10), flipped: false) { r in c.setFill(); NSBezierPath(ovalIn: r).fill(); return true } }
    @objc func toggleBadges() { Overlay.shared.enabled.toggle(); Overlay.shared.refresh() }
    @objc func rename(_ i: NSMenuItem) {
        guard let id = i.representedObject as? String else { return }
        let a = NSAlert(); a.messageText = "Nombre para \(id)"; a.informativeText = "Los agentes verán este nombre: no pongas datos sensibles. Máximo 30 caracteres."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); field.stringValue = Labels.custom(id) ?? ""; a.accessoryView = field
        a.addButton(withTitle: "Guardar"); a.addButton(withTitle: "Cancelar")
        NSApp.activate(ignoringOtherApps: true); a.window.initialFirstResponder = field
        if a.runModal() == .alertFirstButtonReturn { Labels.setName(id, field.stringValue) }
    }
    @objc func recolor(_ i: NSMenuItem) { if let v = i.representedObject as? [String] { Labels.setColor(v[0], v[1]) } }
    @objc func resetLabel(_ i: NSMenuItem) { if let id = i.representedObject as? String { Labels.reset(id) } }
    @objc func toggleLogin() { Login.set(Login.status != .enabled) }
    @objc func diagnose() {
        DispatchQueue.global().async {
            let text = Diagnostics.report(), u = supportDir.appendingPathComponent("diagnostico.txt")
            try? Data(text.utf8).write(to: u, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
            DispatchQueue.main.async { NSWorkspace.shared.open([u], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration()) }
        }
    }
    @objc func noop() {}
    @objc func endTasks() { Activity.shared.clearTasks(); audit("menu", "tarea", "todas", "cerradas") }
    @objc func pause() { Policy.shared.paused.toggle(); if Policy.shared.paused { Policy.shared.revokeAll(); Activity.shared.clearTasks() }; refresh() }
    @objc func openAX() {
        if !AXIsProcessTrusted() { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func openScreen() {
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
    @objc func toggleBrowser() {
        Policy.shared.browserEnabled.toggle()
        audit("menu", "ajuste", "navegador", Policy.shared.browserEnabled ? "activado" : "desactivado")
        if !Policy.shared.browserEnabled { closeBrowser() }
    }
    // Fuera del hilo principal: una herramienta en curso puede estar esperando un diálogo en ese hilo.
    private func onBrowser(_ f: @escaping () -> Void) { DispatchQueue.global().async { toolQueue.lock(); defer { toolQueue.unlock() }; f() } }
    @objc func showBrowser() { onBrowser { try? Browser.shared.show() } }
    @objc func closeBrowser() { onBrowser { Browser.shared.close() } }
    @objc func revoke() { Policy.shared.revokeAll() }
    @objc func removeAll() { Policy.shared.removeAllAlways() }
    @objc func openLog(_ i: NSMenuItem) {
        guard let u = i.representedObject as? URL else { return }
        NSWorkspace.shared.open([u], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
    }
    @objc func log() { NSWorkspace.shared.activateFileViewerSelecting([auditURL]) }
    @objc func quit() { Browser.shared.close(); NSApp.terminate(nil) }
    func applicationWillTerminate(_ n: Notification) { Browser.shared.close(); unlink(socketPath) }
}

extension URL { var modified: Date? { (try? resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate } }
