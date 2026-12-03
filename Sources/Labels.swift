import AppKit

/// Nombre y color que el usuario pone a cada perfil de navegador. Los agentes ven el nombre.
enum Labels {
    static let palette: [(key: String, name: String, color: NSColor)] = [
        ("dorado", "Dorado", NSColor(srgbRed: 0.97, green: 0.78, blue: 0.24, alpha: 1)), ("azul", "Azul", .systemBlue),
        ("verde", "Verde", .systemGreen), ("rojo", "Rojo", .systemRed), ("morado", "Morado", .systemPurple), ("gris", "Gris", .systemGray)]
    private static func all() -> [String: [String: String]] { UserDefaults.standard.dictionary(forKey: "etiquetas") as? [String: [String: String]] ?? [:] }
    static func clean(_ s: String) -> String { String(s.filter { !$0.isNewline && $0 != "\t" }.prefix(30)).trimmingCharacters(in: .whitespaces) }
    static func custom(_ id: String) -> String? { all()[id]?["n"] }
    static func name(_ p: UserBrowsers.Profile) -> String { custom(p.id) ?? p.name }
    static func colorKey(_ id: String) -> String {
        all()[id]?["c"] ?? palette[id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count].key
    }
    static func color(_ id: String) -> NSColor { palette.first { $0.key == colorKey(id) }?.color ?? .systemGray }
    private static func store(_ id: String, _ k: String, _ v: String?) {
        var m = all(), e = m[id] ?? [:]; e[k] = v; m[id] = e.isEmpty ? nil : e
        UserDefaults.standard.set(m, forKey: "etiquetas"); audit("menu", "etiqueta", id, "cambiada"); Overlay.shared.refresh()
    }
    static func setName(_ id: String, _ n: String) { let c = clean(n); store(id, "n", c.isEmpty ? nil : c) }
    static func setColor(_ id: String, _ c: String) { store(id, "c", c) }
    static func reset(_ id: String) { store(id, "n", nil); store(id, "c", nil) }
    /// Acepta el identificador (chrome/Profile 3) o el nombre puesto por el usuario; sin distinguir mayúsculas.
    static func matches(_ p: UserBrowsers.Profile, _ wanted: String) -> Bool {
        let w = wanted.lowercased(); return p.id.lowercased() == w || name(p).lowercased() == w
    }
}

/// Distintivo sobre cada ventana de navegador identificada, y borde dorado en la que un agente está usando.
/// No recibe clics y no sale en las capturas del driver (se captura la ventana sola).
final class Overlay {
    static let shared = Overlay()
    static let recent: TimeInterval = 30
    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "distintivos") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "distintivos"); audit("menu", "ajuste", "distintivos", newValue ? "activado" : "desactivado") }
    }
    private var tagged: [CGWindowID: (pid: pid_t, text: String, color: NSColor)] = [:]
    private var used: [CGWindowID: (client: String, session: String, at: Date)] = [:]
    private var panels: [CGWindowID: NSPanel] = [:]
    private var timers: [Timer] = []
    private var scanning = false, suspended = false
    private let lock = NSLock()

    func start() {
        for (t, f) in [(0.5, { [weak self] in self?.draw() }), (4.0, { [weak self] in self?.refresh() })] as [(TimeInterval, () -> Void)] {
            let timer = Timer(timeInterval: t, repeats: true) { _ in f() }; RunLoop.main.add(timer, forMode: .common); timers.append(timer)
        }
        refresh()
    }
    func mark(_ window: CGWindowID, client: String, session: String) { lock.lock(); used[window] = (client, session, Date()); lock.unlock() }
    /// Antes de comprobar qué hay bajo un punto se retiran, para no estorbar.
    func suspend(_ v: Bool) { onMain { suspended = v; if v { panels.values.forEach { $0.orderOut(nil) } } } }
    /// Identificar ventanas puede tardar: se hace fuera del hilo principal.
    func refresh() {
        DispatchQueue.main.async { [self] in
            guard enabled, !scanning, AXIsProcessTrusted() else { return }
            scanning = true
            DispatchQueue.global(qos: .utility).async { [self] in
                var found: [CGWindowID: (pid: pid_t, text: String, color: NSColor)] = [:]
                for b in browserApps.keys {
                    guard let app = UserBrowsers.instance(b) else { continue }
                    let info = browserApps[b]!, list = UserBrowsers.profiles(b)
                    if list.isEmpty { continue }
                    for w in Computer.shared.profileWindows(app, info.name, list) {
                        guard let p = UserBrowsers.match(title: w.title, appName: info.name, list) else { continue }
                        found[w.id] = (app.processIdentifier, Labels.name(p) + (Policy.shared.allowed(profile: p.id) ? "" : " · bloqueado"), Labels.color(p.id))
                    }
                }
                DispatchQueue.main.async { self.tagged = found; self.scanning = false }
            }
        }
    }
    private func draw() {
        guard enabled, !suspended else { panels.values.forEach { $0.orderOut(nil) }; return }
        if tagged.isEmpty && panels.isEmpty { return }
        var bounds: [CGWindowID: CGRect] = [:]
        for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [JSON] ?? [] {
            if let id = w[kCGWindowNumber as String] as? CGWindowID, tagged[id] != nil, let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d) { bounds[id] = r }
        }
        for (id, p) in panels where bounds[id] == nil { p.orderOut(nil); if tagged[id] == nil { panels[id] = nil } }
        let primary = NSScreen.screens.first?.frame.height ?? 0, tasks = Activity.shared.snapshot().tasks
        for (id, r) in bounds {
            guard let t = tagged[id] else { continue }
            let panel = panels[id] ?? Overlay.panel(); panels[id] = panel
            lock.lock(); let u = used[id]; lock.unlock()
            let busy = u.map { u in Date().timeIntervalSince(u.at) < Overlay.recent || tasks.contains { $0.session == u.session } } ?? false
            panel.setFrame(NSRect(x: r.minX, y: primary - r.maxY, width: r.width, height: r.height), display: false)
            if let v = panel.contentView as? BadgeView { v.text = t.text + (busy ? " · \(u!.client)" : ""); v.color = t.color; v.busy = busy; v.needsDisplay = true }
            panel.order(.above, relativeTo: Int(id))
        }
    }
    private static func panel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true; p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        p.isReleasedWhenClosed = false; p.contentView = BadgeView()
        return p
    }
}

final class BadgeView: NSView {
    var text = "", color = NSColor.systemGray, busy = false
    override func draw(_ dirty: NSRect) {
        let gold = NSColor(srgbRed: 0.97, green: 0.78, blue: 0.24, alpha: 0.95)
        if busy { gold.setStroke(); let b = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10); b.lineWidth = 3; b.stroke() }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 12), .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attrs)
        let box = NSRect(x: 12, y: 12, width: min(size.width + 34, bounds.width - 24), height: 24)
        NSColor(white: 0.08, alpha: 0.88).setFill(); NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
        color.setFill(); NSBezierPath(ovalIn: NSRect(x: box.minX + 9, y: box.minY + 7, width: 10, height: 10)).fill()
        (text as NSString).draw(in: NSRect(x: box.minX + 25, y: box.minY + 4, width: box.width - 30, height: 16), withAttributes: attrs)
    }
}
