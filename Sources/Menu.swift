import AppKit

/// El ícono de la barra: clic abre el panel; clic derecho, un menú corto. Todo lo demás vive en Ajustes.
final class Delegate: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!
    private var glow: Glow?
    private var panel: PanelController?
    private let settings = SettingsController()

    func applicationDidFinishLaunching(_ n: Notification) {
        do { try startSocketServer() } catch { NSApp.terminate(nil) }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self; item.button?.action = #selector(clicked); item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        panel = PanelController(rename: { [weak self] _ in self?.settings.open("Navegadores") },
                                footer: { [weak self] name in self?.settings.open(name == "Ajustes" ? "General" : name) },
                                openSettings: { screen in screen ? SystemPanes.screen() : SystemPanes.accessibility() },
                                openApp: { [weak self] id in self?.settings.model.openApps = [id]; self?.settings.open("Aplicaciones") })
        panel?.model.onChange = { [weak self] in self?.refresh() }
        settings.model.onChange = { [weak self] in self?.refresh() }
        settings.quit = { [weak self] in self?.quit() }
        NSApp.mainMenu = Delegate.editMenu()
        refresh()
        glow = Glow(base: menuIcon(), button: { [weak self] in self?.item.button }, restore: { [weak self] in self?.refresh() })
        Activity.shared.onChange = { [weak self] in self?.glow?.update(busy: Activity.shared.snapshot().busy); Awake.shared.update() }
        Notices.shared.onChange = { [weak self] in self?.refresh() }
        Notices.shared.start(); Login.firstRun(); Overlay.shared.start(); Awake.shared.start()
    }
    /// Sin esto, en una app de la barra no funcionan copiar, pegar ni cerrar con el teclado.
    static func editMenu() -> NSMenu {
        let main = NSMenu(), edit = NSMenu(title: "Edición")
        main.addItem(withTitle: appName, action: nil, keyEquivalent: "").submenu = NSMenu()
        main.addItem(withTitle: "Edición", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "Deshacer", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Cerrar ventana", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return main
    }
    @objc func clicked() {
        guard let b = item.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            panel?.close()
            let m = NSMenu()
            func add(_ title: String, _ action: Selector?, _ symbol: String? = nil) {
                let i = m.addItem(withTitle: title, action: action, keyEquivalent: ""); i.target = self
                if let s = symbol { i.image = NSImage(systemSymbolName: s, accessibilityDescription: nil) }
            }
            add("\(appName) \(appVersion)", nil); m.addItem(.separator())
            add(Policy.shared.paused ? "Reanudar" : "Pausar todo", #selector(pause), Policy.shared.paused ? "play.circle" : "pause.circle")
            add("Ajustes…", #selector(openSettings), "gearshape")
            add("Registros…", #selector(openRecords), "doc.text")
            add("Diagnóstico…", #selector(diagnose), "stethoscope")
            m.addItem(.separator()); add("Salir", #selector(quit), "power")
            m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 6), in: b)
        } else { panel?.toggle(b) }
    }
    @objc func openSettings() { settings.open("General") }
    @objc func openRecords() { settings.open("Registros") }
    @objc func diagnose() { settings.open("Diagnóstico") }
    @objc func pause() { settings.model.togglePause(); Awake.shared.update(); panel?.model.refresh() }
    @objc func quit() { Browser.shared.close(); NSApp.terminate(nil) }
    func applicationWillTerminate(_ n: Notification) { Browser.shared.close(); unlink(socketPath) }
    static func dot(_ c: NSColor) -> NSImage { NSImage(size: NSSize(width: 10, height: 10), flipped: false) { r in c.setFill(); NSBezierPath(ovalIn: r).fill(); return true } }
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

}

extension URL { var modified: Date? { (try? resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate } }
