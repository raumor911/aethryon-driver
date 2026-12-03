import AppKit
import SwiftUI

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

enum BadgeMode: String { case always = "siempre", inUse = "uso" }
enum Corner: String, CaseIterable {
    case topLeft = "tl", topRight = "tr", bottomLeft = "bl", bottomRight = "br"
    var isTop: Bool { self == .topLeft || self == .topRight }
    var label: String { switch self { case .topLeft: return "Arriba izq."; case .topRight: return "Arriba der."; case .bottomLeft: return "Abajo izq."; case .bottomRight: return "Abajo der." } }
    var alignment: Alignment { switch self { case .topLeft: return .topLeading; case .topRight: return .topTrailing; case .bottomLeft: return .bottomLeading; case .bottomRight: return .bottomTrailing } }
    /// Dónde va el distintivo dentro de la ventana (origen abajo a la izquierda). Arriba se deja libre la barra del navegador.
    func origin(window: NSSize, chip: NSSize) -> NSPoint {
        let x = self == .topLeft || self == .bottomLeft ? 12 : window.width - chip.width - 12
        let y = isTop ? window.height - 96 - chip.height : 12
        return NSPoint(x: max(0, x), y: max(0, y))
    }
}

/// Distintivo sobre cada ventana de navegador identificada, y borde dorado en la que un agente está usando.
/// No recibe clics y no sale en las capturas del driver (se captura la ventana sola).
final class Overlay {
    static let shared = Overlay()
    static let recent: TimeInterval = 30
    private var defaults: UserDefaults { .standard }
    private func changed(_ what: String, _ value: String) { audit("menu", "ajuste", what, value); DispatchQueue.main.async { self.draw() } }
    var enabled: Bool {
        get { defaults.object(forKey: "distintivos") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "distintivos"); changed("distintivos", newValue ? "activado" : "desactivado") }
    }
    var mode: BadgeMode {
        get { BadgeMode(rawValue: defaults.string(forKey: "distintivosModo") ?? "") ?? .always }
        set { defaults.set(newValue.rawValue, forKey: "distintivosModo"); changed("distintivos-cuando", newValue.rawValue) }
    }
    var corner: Corner {
        get { Corner(rawValue: defaults.string(forKey: "distintivosEsquina") ?? "") ?? .bottomLeft }
        set { defaults.set(newValue.rawValue, forKey: "distintivosEsquina"); changed("distintivos-esquina", newValue.rawValue) }
    }
    var compact: Bool {
        get { defaults.bool(forKey: "distintivosCompactos") }
        set { defaults.set(newValue, forKey: "distintivosCompactos"); changed("distintivos-compactos", newValue ? "si" : "no") }
    }
    static func visible(_ mode: BadgeMode, busy: Bool) -> Bool { mode == .always || busy }
    private var tagged: [CGWindowID: (pid: pid_t, text: String, color: NSColor)] = [:]
    private var used: [CGWindowID: (client: String, session: String, at: Date)] = [:]
    private var panels: [CGWindowID: NSPanel] = [:]
    private var shown: Set<CGWindowID> = []
    private var timers: [Timer] = []
    private var scanning = false, suspended = false
    private let lock = NSLock()

    func start() {
        for (t, f) in [(0.5, { [weak self] in self?.draw() }), (6.0, { [weak self] in self?.refresh() })] as [(TimeInterval, () -> Void)] {
            let timer = Timer(timeInterval: t, repeats: true) { _ in f() }; RunLoop.main.add(timer, forMode: .common); timers.append(timer)
        }
        refresh()
    }
    /// Etiqueta de la última ventana que usó una conexión.
    func place(session: String) -> String? {
        lock.lock(); let w = used.filter { $0.value.session == session }.max { $0.value.at < $1.value.at }?.key; lock.unlock()
        return w.flatMap { tagged[$0]?.text }
    }
    func mark(_ window: CGWindowID, client: String, session: String) { lock.lock(); used[window] = (client, session, Date()); lock.unlock() }
    /// Antes de comprobar qué hay bajo un punto se retiran de inmediato, sin transición.
    func suspend(_ v: Bool) { onMain { suspended = v; if v { removeAll() } } }
    private func removeAll() { shown.removeAll(); panels.values.forEach { $0.orderOut(nil) } }
    /// Identificar ventanas puede tardar: se hace fuera del hilo principal.
    func refresh() {
        DispatchQueue.main.async { [self] in
            guard enabled, !scanning, !Awake.displayOff, AXIsProcessTrusted() else { return }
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
        guard enabled, !suspended else { removeAll(); return }
        if tagged.isEmpty && panels.isEmpty { return }
        var bounds: [CGWindowID: CGRect] = [:]
        for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [JSON] ?? [] {
            if let id = w[kCGWindowNumber as String] as? CGWindowID, tagged[id] != nil, let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d) { bounds[id] = r }
        }
        for (id, p) in panels where bounds[id] == nil { shown.remove(id); p.orderOut(nil); if tagged[id] == nil { panels[id] = nil } }
        let primary = NSScreen.screens.first?.frame.height ?? 0, tasks = Activity.shared.snapshot().tasks
        let mode = self.mode, corner = self.corner, compact = self.compact, still = Brand.reduceMotion
        for (id, r) in bounds {
            guard let t = tagged[id] else { continue }
            lock.lock(); let u = used[id]; lock.unlock()
            let busy = u.map { u in Date().timeIntervalSince(u.at) < Overlay.recent || tasks.contains { $0.session == u.session } } ?? false
            guard Overlay.visible(mode, busy: busy) else { hide(id, still: still); continue }
            let panel = panels[id] ?? Overlay.panel(); panels[id] = panel
            let frame = NSRect(x: r.minX, y: primary - r.maxY, width: r.width, height: r.height)
            if panel.frame != frame { panel.setFrame(frame, display: false) }
            (panel.contentView as? BadgeView)?.update(text: t.text + (busy ? " · \(friendlyAgent(u!.client))" : ""), color: t.color, busy: busy, corner: corner, compact: compact, animated: !still && shown.contains(id))
            if !shown.contains(id) {
                shown.insert(id); panel.alphaValue = still ? 1 : 0
                panel.order(.above, relativeTo: Int(id))
                if !still { NSAnimationContext.runAnimationGroup { $0.duration = 0.45; panel.animator().alphaValue = 1 } }
            } else { panel.order(.above, relativeTo: Int(id)) }
        }
    }
    private func hide(_ id: CGWindowID, still: Bool) {
        guard shown.remove(id) != nil, let p = panels[id] else { return }
        if still { p.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; p.animator().alphaValue = 0 }, completionHandler: { [weak self] in if self?.shown.contains(id) == false { p.orderOut(nil) } })
    }
    private static func panel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true; p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        p.isReleasedWhenClosed = false; p.contentView = BadgeView()
        return p
    }
}

/// Cristal teñido de azul con el color del perfil.
final class BadgeView: NSView {
    private var busy = false
    private var drawn = ""
    private let face = ChipFace(frame: NSRect(x: 0, y: 0, width: 27, height: 27))
    private let glass: NSView
    override init(frame: NSRect) {
        glass = GlassBack.view(face, radius: 13.5, tint: NSColor(srgbRed: 3/255, green: 33/255, blue: 57/255, alpha: 0.78))
        glass.appearance = NSAppearance(named: .darkAqua)
        super.init(frame: frame)
        addSubview(glass)
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(text: String, color: NSColor, busy: Bool, corner: Corner, compact: Bool, animated: Bool) {
        let key = "\(text)|\(color)|\(busy)|\(corner.rawValue)|\(compact)|\(bounds.size)"
        if key == drawn { return }; drawn = key
        self.busy = busy; face.text = compact ? "" : text; face.color = color
        let width = compact ? 27 : min(ceil((text as NSString).size(withAttributes: ChipFace.attributes).width) + 38, max(27, bounds.width - 24))
        let size = NSSize(width: width, height: 27), target = NSRect(origin: corner.origin(window: bounds.size, chip: size), size: size)
        if animated && glass.frame.size.width > 0 && glass.frame != target { NSAnimationContext.runAnimationGroup { $0.duration = 0.45; $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.2, 1); glass.animator().frame = target } }
        else { glass.frame = target }
        face.frame = NSRect(origin: .zero, size: size); face.needsDisplay = true; needsDisplay = true
    }
    override func draw(_ dirty: NSRect) {
        guard busy else { return }
        NSColor(srgbRed: 0.96, green: 0.76, blue: 0.35, alpha: 0.96).setStroke()
        let b = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 14, yRadius: 14); b.lineWidth = 3; b.stroke()
    }
}

final class ChipFace: NSView {
    static let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white]
    var text = "", color = NSColor.systemGray
    override func draw(_ dirty: NSRect) {
        NSColor(srgbRed: 3/255, green: 33/255, blue: 57/255, alpha: 0.6).setFill(); NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 12.5, yRadius: 12.5).fill()
        color.setFill(); NSBezierPath(ovalIn: NSRect(x: text.isEmpty ? (bounds.width - 11) / 2 : 11, y: (bounds.height - 11) / 2, width: 11, height: 11)).fill()
        if !text.isEmpty { (text as NSString).draw(with: NSRect(x: 28, y: 8, width: bounds.width - 36, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: ChipFace.attributes) }
    }
}
