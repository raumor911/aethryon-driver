import SwiftUI
import AppKit
import ApplicationServices
import ServiceManagement

struct GrantItem: Identifiable { let id: String; let agent: String; let level: String; let what: String }
struct LogItem: Identifiable { let id: URL; let name: String; let when: String }
struct SiteRow: Identifiable { var id: String { host }; let host: String; let tabs: Int; let allowed: Bool }

/// Un permiso permanente ("agente|NIVEL|destino") dicho en palabras.
func describeGrant(_ key: String, profile: (String) -> String = { Labels.custom($0) ?? $0 }) -> GrantItem {
    let p = key.split(separator: "|", maxSplits: 3).map(String.init)
    guard p.count >= 3 else { return GrantItem(id: key, agent: "?", level: "?", what: key) }
    let unbound = p.count == 3 ? " · anterior, sin ligar a una app: ya no vale" : ""
    let t = p[2].split(separator: ":", maxSplits: 1).map(String.init), rest = t.count == 2 ? t[1] : ""
    func browser(_ k: String) -> String { browserApps.values.first { $0.key == k }?.name ?? k }
    var what = p[2]
    switch t.first ?? "" {
    case "sitio":
        let r = rest.split(separator: ":", maxSplits: 1).map(String.init)
        if r.count == 2 {
            let s = r[1].split(separator: "#", maxSplits: 1).map(String.init)
            let who = s.count == 2 ? " · perfil " + s[1].components(separatedBy: "+").map(profile).joined(separator: " o ") : ""
            what = "\(s[0] == Computer.internalHost ? "barra y botones" : s[0]) en \(browser(r[0]))\(who)"
        }
    case "buscar": let r = rest.split(separator: ":", maxSplits: 1).map(String.init); if r.count == 2 { what = "buscar la pestaña de \(r[1]) en \(browser(r[0]))" }
    case "web": what = "\(rest) en el navegador del driver"
    case "chrome": what = "\(rest) en tu Chrome"
    case "app": what = "la app \(NSWorkspace.shared.urlForApplication(withBundleIdentifier: rest).map { $0.deletingPathExtension().lastPathComponent } ?? rest)"
    case "files": what = "archivos de \(["descargas": "Descargas", "icloud": "iCloud", "obsidian": "Obsidian"][rest] ?? rest)"
    case "office": what = "Office en \((rest as NSString).abbreviatingWithTildeInPath)"
    default: break
    }
    return GrantItem(id: key, agent: friendlyAgent(p[0]) + unbound, level: p[1] == Access.act.rawValue ? "Controlar" : "Ver", what: what)
}

enum SystemPanes {
    static func accessibility() {
        if !AXIsProcessTrusted() { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    static func screen() {
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
}

final class SettingsModel: ObservableObject {
    static let tabs: [(name: String, icon: String)] = [("General", "gearshape"), ("Navegadores", "globe"), ("Aplicaciones", "square.grid.2x2"), ("Distintivos", "tag"), ("Agentes", "arrow.triangle.branch"), ("Permisos", "checkmark.shield"), ("Registros", "doc.text"), ("Diagnóstico", "stethoscope")]
    let live: Bool
    @Published var tab = "General"
    @Published var paused = false
    @Published var loginOn = false
    @Published var guided = ""
    @Published var guiding = false
    @Published var loginText = ""
    @Published var loginNeedsApproval = false
    @Published var noticesOn = true
    @Published var awakeOn = true
    @Published var awakeBattery = false
    @Published var awakeStatus = ""
    @Published var noticesState = ""
    @Published var badgesOn = true
    @Published var badgeMode = BadgeMode.always
    @Published var badgeCorner = Corner.bottomLeft
    @Published var badgeCompact = false
    @Published var routes: Set<String> = []
    @Published var clients: [ClientState] = []
    @Published var clientMessage = ""
    private var detecting = false
    @Published var grants: [GrantItem] = []
    @Published var logs: [LogItem] = []
    @Published var history: [LogEntry] = []
    @Published var problemsOnly = false
    @Published var who = ""
    private var reading = false
    @Published var accessibilityOK = true
    @Published var screenOK = true
    @Published var driverEnabled = true
    @Published var driverOpen = false
    @Published var browsers: [BrowserRow] = []
    @Published var scanned = false
    @Published var apps: [AppRow] = []
    @Published var lockedApps: [String] = []
    @Published var appsScanned = false
    @Published var openApps: Set<String> = []
    private var scanningApps = false
    @Published var sites: [String: [SiteRow]] = [:]
    @Published var siteNotes: [String: String] = [:]
    @Published var blockedElsewhere: [String] = []
    @Published var sitesLoading = false
    @Published var usage: [String] = []
    @Published var counters = ""
    @Published var report = ""
    var onChange: () -> Void = {}
    var onTab: () -> Void = {}
    private var scanning = false, measuring = false

    init(live: Bool = true) { self.live = live }

    func show(_ t: String) { tab = t; reload(); if t == "Navegadores" { loadSites() }; if t == "Diagnóstico" { diagnose() }; onTab() }

    /// Lo inmediato se lee aquí; ventanas, pestañas y consumo van fuera del hilo principal.
    func reload() {
        guard live else { return }
        let p = Policy.shared, o = Overlay.shared
        paused = p.paused
        loginOn = Login.status == .enabled; loginText = Login.text; loginNeedsApproval = Login.status == .requiresApproval
        noticesOn = Notices.shared.enabled; noticesState = Notices.shared.state
        awakeOn = Awake.shared.enabled; awakeBattery = Awake.shared.onBattery; awakeStatus = Awake.shared.status
        badgesOn = o.enabled; badgeMode = o.mode; badgeCorner = o.corner; badgeCompact = o.compact
        var r: Set<String> = []
        for f in Agents.family { for t in Agents.family where f.id != t.id && p.route(f.id, t.id) { r.insert("\(f.id)>\(t.id)") } }
        routes = r
        grants = p.alwaysList().map { describeGrant($0) }
        accessibilityOK = AXIsProcessTrusted(); screenOK = CGPreflightScreenCaptureAccess()
        driverEnabled = p.browserEnabled; driverOpen = Browser.shared.running
        let when = DateFormatter(); when.dateFormat = "dd/MM HH:mm"
        logs = ((try? FileManager.default.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "log" }.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
            .prefix(20).map { LogItem(id: $0, name: $0.deletingPathExtension().lastPathComponent, when: $0.modified.map(when.string(from:)) ?? "") }
        if tab == "Navegadores" { scan() }
        if tab == "Aplicaciones" { scanApps() }
        if tab == "Registros" { readHistory() }
        if tab == "Agentes" { detectClients() }
        if tab == "Diagnóstico" { measure() }
    }
    private func detectClients() {
        if detecting { return }; detecting = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let c = Clients.detect()
            DispatchQueue.main.async { guard let me = self else { return }; me.clients = c; me.detecting = false }
        }
    }
    func copy(_ text: String, _ message: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); clientMessage = message }
    /// Modificar la configuración de otra app siempre pasa por tu confirmación.
    func change(_ c: ClientApp, connect: Bool) {
        guard live, let u = Clients.url(c) else { return }
        let a = NSAlert(); a.messageText = connect ? "Conectar \(c.name) con Aethryon" : "Quitar Aethryon de \(c.name)"
        a.informativeText = "Se modificará \((u.path as NSString).abbreviatingWithTildeInPath) y se guardará un respaldo. \(c.note)\n\(connect ? "Conectarlo no le concede nada: cada app, sitio o carpeta seguirá pidiendo tu permiso." : "")"
        a.addButton(withTitle: "Cancelar"); a.addButton(withTitle: connect ? "Conectar" : "Quitar").keyEquivalent = ""
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        do { clientMessage = try Clients.apply(c, connect: connect) } catch { clientMessage = (error as? ToolError)?.message ?? error.localizedDescription }
        detectClients()
    }
    private func readHistory() {
        if reading { return }; reading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let h = History.recent()
            DispatchQueue.main.async { guard let me = self else { return }; me.history = h; me.reading = false }
        }
    }
    private func scan() {
        if scanning { return }; scanning = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let rows = BrowserScan.read()
            DispatchQueue.main.async { guard let me = self else { return }; me.browsers = rows; me.scanned = true; me.scanning = false }
        }
    }
    private func scanApps() {
        if scanningApps { return }; scanningApps = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = AppScan.read()
            DispatchQueue.main.async { guard let me = self else { return }; me.apps = r.rows; me.lockedApps = r.locked; me.appsScanned = true; me.scanningApps = false }
        }
    }
    func set(app r: AppRow, mode: AppMode) { apply { Policy.shared.setAppMode(r.id, mode); self.patchApps() } }
    /// Conceder «siempre» desde aquí pide la misma confirmación que el diálogo.
    func set(app r: AppRow, agent g: AppAgent, rule: AppRule) {
        guard live, rule != g.rule else { return }
        if rule == .view || rule == .control {
            let a = NSAlert(); a.messageText = "Permitir siempre que \(g.label) \(rule == .control ? "controle" : "vea") \(r.name)"
            a.informativeText = rule == .control ? "Podrá hacer clic y escribir en esa app sin volver a preguntarte, hasta que lo quites." : "Podrá leer sus ventanas sin volver a preguntarte, hasta que lo quites."
            a.addButton(withTitle: "Cancelar"); a.addButton(withTitle: "Permitir").keyEquivalent = ""
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertSecondButtonReturn else { return }
        }
        apply { Policy.shared.setAppRule(g.client, r.id, identity: g.identity, rule); self.patchApps() }
    }
    private func patchApps() { let c = SessionApps.agents(); apps = apps.map { AppScan.row($0.id, name: $0.name, windows: $0.windows, running: $0.running, connected: c) } }
    /// Dominios abiertos. macOS puede pedir permiso de Automatización la primera vez.
    func loadSites() {
        guard live, !sitesLoading else { return }; sitesLoading = true
        let driverPID = Browser.shared.running ? Browser.shared.processID : 0
        let open = UserBrowsers.running(excluding: driverPID)
        DispatchQueue.global().async { [weak self] in
            var found: [String: [(host: String, tabs: Int)]] = [:], notes: [String: String] = [:]
            if toolQueue.try() {            // si hay una herramienta en curso no se espera
                if Browser.shared.running, let t = try? Browser.shared.tabs() { found["driver"] = UserBrowsers.group(t.map(\.url)) }
                toolQueue.unlock()
            }
            for b in open {
                do { found[b.bundle] = try UserBrowsers.sites(b.bundle) }
                catch { notes[b.bundle] = String(((error as? ToolError)?.message ?? "No pude leer sus pestañas").prefix(160)) }
            }
            DispatchQueue.main.async {
                guard let me = self else { return }
                me.sites = found.mapValues { $0.map { SiteRow(host: $0.host, tabs: $0.tabs, allowed: Policy.shared.allowed(site: $0.host)) } }
                me.siteNotes = notes
                let shown = Set(found.values.flatMap { $0.map(\.host) })
                me.blockedElsewhere = Policy.shared.blockedSites.filter { !shown.contains($0) }
                me.sitesLoading = false
            }
        }
    }
    private func measure() {
        let s = Activity.shared.snapshot()
        counters = "\(s.running.count) en curso · \(s.waiting) en espera · \(s.sessions) conexiones · \(s.done) atendidas (\(s.failed) con error)"
        if measuring { return }; measuring = true
        let me = getpid()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let r = Usage.report(Usage.processes(), app: me)
            DispatchQueue.main.async { self?.usage = r; self?.measuring = false }
        }
    }
    func diagnose() {
        guard live else { return }
        DispatchQueue.global().async { [weak self] in let t = Diagnostics.report(); DispatchQueue.main.async { self?.report = t } }
    }
    /// Tu clic es la autorización: abre una página sintética en tu navegador y comprueba el recorrido completo.
    func guidedTest() {
        guard live, !guiding else { return }
        guiding = true; guided = "Probando… no cambies la pestaña de prueba."
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let t = GuidedTest.run()
            DispatchQueue.main.async { self?.guided = t; self?.guiding = false }
        }
    }
    func saveReport() {
        let u = supportDir.appendingPathComponent("diagnostico.txt")
        try? Data(report.utf8).write(to: u, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
        open(u)
    }
    func open(_ u: URL) { NSWorkspace.shared.open([u], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration()) }

    // Cambios: se aplican, se vuelve a leer y el ícono se actualiza.
    private func apply(_ f: () -> Void) { guard live else { return }; f(); reload(); onChange() }
    func togglePause() { apply { Policy.shared.paused.toggle(); if Policy.shared.paused { Policy.shared.revokeAll(); Activity.shared.clearTasks() }; audit("menu", "ajuste", "pausa", Policy.shared.paused ? "activada" : "desactivada") } }
    func toggleLogin() { apply { Login.set(Login.status != .enabled) } }
    func toggleNotices() { apply { Notices.shared.enabled.toggle() } }
    func toggleAwake() { apply { Awake.shared.enabled.toggle() } }
    func toggleAwakeBattery() { apply { Awake.shared.onBattery.toggle() } }
    func toggleBadges() { apply { Overlay.shared.enabled.toggle(); Overlay.shared.refresh() } }
    func set(mode: BadgeMode) { badgeMode = mode; apply { Overlay.shared.mode = mode } }
    func set(corner: Corner) { badgeCorner = corner; apply { Overlay.shared.corner = corner } }
    func set(compact: Bool) { badgeCompact = compact; apply { Overlay.shared.compact = compact } }
    func toggleRoute(_ from: String, _ to: String) { apply { Policy.shared.setRoute(from, to, !Policy.shared.route(from, to)) } }
    func allRoutes(_ on: Bool) { apply { Policy.shared.setAllRoutes(on) } }
    func remove(_ g: GrantItem) { apply { Policy.shared.remove(always: g.id) } }
    func removeAll() { apply { Policy.shared.removeAllAlways() } }
    func forgetSession() { apply { Policy.shared.revokeAll(); audit("menu", "permiso", "sesion", "olvidados") } }
    func toggle(browser b: BrowserRow) { apply { Policy.shared.setBrowser(b.id, allow: !b.allowed); Overlay.shared.refresh(); self.patch() } }
    func toggle(profile p: ProfileRow) { apply { Policy.shared.setProfile(p.id, allow: !p.allowed); Overlay.shared.refresh(); self.patch() } }
    func rename(_ id: String, _ name: String) { if Labels.clean(name) != (Labels.custom(id) ?? "") { apply { Labels.setName(id, name); self.patch() } } }
    func color(_ id: String, _ key: String) { apply { Labels.setColor(id, key); self.patch() } }
    func resetLabel(_ id: String) { apply { Labels.reset(id); self.patch() } }
    func toggle(site s: SiteRow) {
        apply { Policy.shared.setSite(s.host, allow: !s.allowed) }
        sites = sites.mapValues { $0.map { SiteRow(host: $0.host, tabs: $0.tabs, allowed: Policy.shared.allowed(site: $0.host)) } }
        blockedElsewhere = blockedElsewhere.filter { !Policy.shared.allowed(site: $0) }
    }
    func unblock(_ host: String) { toggle(site: SiteRow(host: host, tabs: 0, allowed: false)) }
    private func patch() { browsers = browsers.map(BrowserScan.reread) }
    func toggleDriverBrowser() {
        apply {
            Policy.shared.browserEnabled.toggle(); audit("menu", "ajuste", "navegador", Policy.shared.browserEnabled ? "activado" : "desactivado")
            if !Policy.shared.browserEnabled { self.driver { Browser.shared.close() } }
        }
    }
    func showDriverBrowser() { driver { try? Browser.shared.show() } }
    func closeDriverBrowser() { driver { Browser.shared.close() } }
    // Fuera del hilo principal: una herramienta en curso puede estar esperando un diálogo en ese hilo.
    private func driver(_ f: @escaping () -> Void) { DispatchQueue.global().async { [weak self] in toolQueue.lock(); f(); toolQueue.unlock(); DispatchQueue.main.async { self?.reload() } } }
}

// MARK: - Piezas

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }.padding(.horizontal, 16).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.primary.opacity(0.055)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
}
private struct Line<Trailing: View>: View {
    let title: String; var sub = ""; @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                if !sub.isEmpty { Text(sub).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8); trailing
        }.padding(.vertical, 9)
    }
}
/// Selector segmentado del sistema.
private struct Chips<T: Hashable>: View {
    let options: [(T, String)]; let selected: T; let pick: (T) -> Void
    var body: some View {
        Picker("Opción", selection: Binding(get: { selected }, set: { pick($0) })) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}
private struct Caption: View { let text: String; var body: some View { Text(text.uppercased()).font(.system(size: 10.5, weight: .semibold)).kerning(1.4).foregroundStyle(.secondary).padding(.top, 6) } }

private struct ProfileEditor: View {
    let row: ProfileRow; @ObservedObject var model: SettingsModel
    @State private var text = ""
    @FocusState private var editing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Circle().fill(row.color).frame(width: 11, height: 11)
                TextField(row.base, text: $text).textFieldStyle(.roundedBorder).frame(maxWidth: 220).focused($editing)
                    .onSubmit { model.rename(row.id, text) }.accessibilityLabel("Nombre del perfil \(row.base)")
                Spacer()
                Switch(on: row.allowed, label: "Acceso al perfil \(row.name)") { model.toggle(profile: row) }
            }
            HStack(spacing: 8) {
                ForEach(Labels.palette, id: \.key) { c in
                    Button { model.color(row.id, c.key) } label: {
                        Circle().fill(Color(nsColor: c.color)).frame(width: 15, height: 15).padding(3)
                            .overlay(Circle().strokeBorder(row.colorKey == c.key ? Color.primary : .clear, lineWidth: 1.5))
                    }.buttonStyle(.plain).help(c.name).accessibilityLabel("Color \(c.name)")
                }
                Text("\(row.windows == 0 ? "sin ventanas" : row.windows == 1 ? "1 ventana" : "\(row.windows) ventanas")\(row.email.isEmpty ? "" : " · " + row.email)")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Restablecer") { text = ""; model.resetLabel(row.id) }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
            }.padding(.leading, 21)
        }
        .padding(.vertical, 10)
        .onAppear { text = row.custom }
        .onChange(of: row.custom) { text = row.custom }
        .onChange(of: editing) { if !editing { model.rename(row.id, text) } }
        .onDisappear { model.rename(row.id, text) }
    }
}

/// Maqueta de una ventana para ver el distintivo antes de aplicarlo.
private struct BadgeSample: View {
    let corner: Corner; let compact: Bool; let on: Bool
    var body: some View {
        ZStack(alignment: corner.alignment) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) { ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.black.opacity(0.15)).frame(width: 8, height: 8) }; Spacer() }.padding(.bottom, 6)
                ForEach([0.45, 0.92, 0.8, 0.86, 0.6], id: \.self) { w in Capsule().fill(Color.black.opacity(0.08)).frame(width: 360 * w, height: 8) }
                Spacer()
            }.padding(14)
            if on {
                HStack(spacing: 7) {
                    Circle().fill(Brand.gold).frame(width: 10, height: 10)
                    if !compact { Text("Blog · Hermes").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white) }
                }.padding(.horizontal, compact ? 8 : 12).padding(.vertical, 7)
                    .background(Capsule().fill(Brand.deep.opacity(0.85))).glass(Capsule()).padding(12).padding(.top, corner.isTop ? 14 : 0)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 170)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.973, green: 0.973, blue: 0.965)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Brand.gold : .clear, lineWidth: 3))
        .animation(Brand.motion(.spring(response: 0.45, dampingFraction: 0.82)), value: corner)
        .animation(Brand.motion(.easeInOut(duration: 0.35)), value: compact)
        .accessibilityLabel("Vista previa del distintivo")
    }
}

// MARK: - Ventana

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    var quit: () -> Void = {}
    var body: some View {
        NavigationSplitView {
            List(selection: Binding<String?>(get: { model.tab }, set: { t in if let t = t, t != model.tab { DispatchQueue.main.async { withAnimation(Brand.motion(.timingCurve(0.2, 0.7, 0.2, 1, duration: 0.4))) { model.show(t) } } } })) {
                ForEach(SettingsModel.tabs, id: \.name) { t in Label(t.name, systemImage: t.icon).font(.system(size: 13)).padding(.vertical, 3).tag(t.name) }
            }
            .safeAreaInset(edge: .top) {
                HStack(spacing: 8) { if let i = Brand.icon { Image(nsImage: i).resizable().frame(width: 26, height: 26) }; Text("Aethryon").font(Brand.title(17)).lineLimit(1).fixedSize(); Spacer(minLength: 0) }.padding(.horizontal, 14).padding(.vertical, 8)
            }
            .safeAreaInset(edge: .bottom) { HStack { Text("versión \(appVersion)").font(.system(size: 11)).foregroundStyle(.secondary); Spacer() }.padding(14) }
            .navigationSplitViewColumnWidth(min: 214, ideal: 218, max: 250)
            .frame(minWidth: 214)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { pane }
                    .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
                    .id(model.tab).transition(.opacity.combined(with: .offset(x: 14)))
            }
            .background(WindowBackdrop().ignoresSafeArea())
        }
        .frame(minWidth: 780, minHeight: 540)
    }

    private func title(_ t: String, _ s: String) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(t).font(Brand.title(26)); Text(s).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.padding(.bottom, 4)
    }

    @ViewBuilder private var pane: some View {
        switch model.tab {
        case "Navegadores": browsers
        case "Aplicaciones": applications
        case "Distintivos": badges
        case "Agentes": agents
        case "Permisos": permissions
        case "Registros": records
        case "Diagnóstico": diagnostics
        default: general
        }
    }

    @ViewBuilder private var general: some View {
        title("General", "Cómo se comporta el driver en tu Mac.")
        Card {
            Line(title: model.paused ? "Aethryon en pausa" : "Aethryon activo", sub: "En pausa, ningún agente puede actuar y se olvidan los permisos de sesión.") { Button(model.paused ? "Reanudar" : "Pausar") { model.togglePause() }.buttonStyle(Pill()) }
            Divider()
            Line(title: "Abrir al iniciar sesión", sub: model.loginText) {
                if model.loginNeedsApproval { Button("Aprobar…") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(Pill()) }
                Switch(on: model.loginOn, label: "Abrir al iniciar sesión", states: ("activado", "desactivado")) { model.toggleLogin() }
            }
            Divider()
            Line(title: "Avisarme de permisos pendientes", sub: "Aviso arriba a la derecha, que se queda mientras la solicitud espera. Además queda en el Centro de notificaciones (\(model.noticesState)).") {
                Switch(on: model.noticesOn, label: "Avisarme de permisos pendientes", states: ("activado", "desactivado")) { model.toggleNotices() }
            }
        }
        Caption(text: "Tareas largas")
        Card {
            Line(title: "Mantener el Mac despierto mientras haya una tarea", sub: "La pantalla puede apagarse y bloquearse. Ahora: \(model.awakeStatus). Cerrar la tapa sin monitor externo sí lo suspende.") {
                Switch(on: model.awakeOn, label: "Mantener el Mac despierto", states: ("activado", "desactivado")) { model.toggleAwake() }
            }
            Divider()
            Line(title: "También con batería", sub: "Se deja de pedir al llegar a \(Awake.batteryFloor) %.") {
                Switch(on: model.awakeBattery, label: "También con batería", states: ("activado", "desactivado")) { model.toggleAwakeBattery() }
            }
        }
        Card { Line(title: "Salir de Aethryon Driver", sub: "Los agentes pierden el acceso hasta que vuelvas a abrirlo.") { Button("Salir") { quit() }.buttonStyle(Pill()) } }
    }

    @ViewBuilder private var browsers: some View {
        title("Navegadores", "Encendido significa que los agentes pueden pedirte acceso; cada sitio sigue pidiendo tu permiso. Los nombres que pongas los ven los agentes.")
        if model.browsers.isEmpty { Text(model.scanned ? "No hay navegadores abiertos." : "Leyendo ventanas…").foregroundStyle(.secondary) }
        ForEach(model.browsers) { b in
            Card {
                Line(title: b.name, sub: b.allowed ? "acceso general" : "cerrado a los agentes") { Switch(on: b.allowed, label: "Acceso a \(b.name)") { model.toggle(browser: b) } }
                ForEach(b.profiles) { p in Divider(); ProfileEditor(row: p, model: model) }
                siteList(b.id)
            }
        }
        Card {
            Line(title: "Navegador del driver", sub: "Aparte, sin tus sesiones.") { Switch(on: model.driverEnabled, label: "Permitir el navegador del driver") { model.toggleDriverBrowser() } }
            HStack { Button(model.driverOpen ? "Traer al frente" : "Abrir") { model.showDriverBrowser() }.buttonStyle(Pill()).disabled(!model.driverEnabled); if model.driverOpen { Button("Cerrar") { model.closeDriverBrowser() }.buttonStyle(Pill()) } }.padding(.bottom, 8)
            siteList("driver")
        }
        if !model.blockedElsewhere.isEmpty {
            Caption(text: "Sitios bloqueados sin pestaña abierta")
            Card { ForEach(model.blockedElsewhere, id: \.self) { h in Line(title: h) { Button("Desbloquear") { model.unblock(h) }.buttonStyle(Pill()) } } }
        }
        HStack { Button(model.sitesLoading ? "Leyendo pestañas…" : "Actualizar sitios") { model.loadSites() }.buttonStyle(Pill()); Spacer() }
    }

    @ViewBuilder private func siteList(_ id: String) -> some View {
        if let note = model.siteNotes[id] { Text(note).font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 6) }
        if let list = model.sites[id], !list.isEmpty {
            Divider()
            DisclosureGroup("Sitios abiertos (\(list.count))") {
                VStack(spacing: 0) {
                    ForEach(list.prefix(40)) { s in Line(title: s.host, sub: s.tabs == 1 ? "1 pestaña" : "\(s.tabs) pestañas") { Switch(on: s.allowed, label: "Acceso a \(s.host)") { model.toggle(site: s) } } }
                    if list.count > 40 { Text("…y \(list.count - 40) sitios más").font(.system(size: 11)).foregroundStyle(.secondary) }
                }
            }.font(.system(size: 12)).padding(.vertical, 8)
        }
    }

    @ViewBuilder private var applications: some View {
        title("Aplicaciones", "Las apps abiertas, además de los navegadores. «Pregunta antes» sigue pidiendo tu permiso; «Solo ver» y «Cerrada» valen para todos y pesan más que cualquier permiso anterior.")
        if model.apps.isEmpty { Text(model.appsScanned ? "No hay otras aplicaciones abiertas." : "Leyendo aplicaciones…").foregroundStyle(.secondary) }
        ForEach(model.apps) { r in
            Card {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 12) {
                        AppIcon(bundle: r.id, size: 28)
                        VStack(alignment: .leading, spacing: 2) { Text(r.name).font(.system(size: 13, weight: .semibold)).lineLimit(1); Text(appSummary(r)).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        Spacer(minLength: 0)
                    }
                    Chips(options: r.viewOnly ? [(AppMode.ask, "Pregunta antes"), (.closed, "Cerrada")] : [(AppMode.ask, "Pregunta antes"), (.view, "Solo ver"), (.closed, "Cerrada")], selected: r.mode) { model.set(app: r, mode: $0) }.padding(.leading, 40)
                }.padding(.vertical, 10)
                Divider()
                DisclosureGroup(isExpanded: Binding(get: { model.openApps.contains(r.id) }, set: { open in if open { model.openApps.insert(r.id) } else { model.openApps.remove(r.id) } })) { appDetail(r) } label: { Text("Desglose: ventanas y permisos por agente") }
                    .font(.system(size: 12)).padding(.vertical, 8)
            }
        }
        if !model.lockedApps.isEmpty {
            Caption(text: "Bloqueadas por política (\(model.lockedApps.count))")
            Card { Text(model.lockedApps.joined(separator: ", ")).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).padding(.vertical, 9); Text("Agentes, ajustes, contraseñas y terminales. Ningún agente puede verlas ni controlarlas.").font(.system(size: 11)).foregroundStyle(.secondary).padding(.bottom, 9) }
        }
    }

    @ViewBuilder private func appDetail(_ r: AppRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption(text: "Ventanas")
            if r.windows.isEmpty { Text(r.running ? "No muestra ventanas con título." : "La app no está abierta.").font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 4) }
            ForEach(Array(r.windows.prefix(12).enumerated()), id: \.offset) { _, w in Text(w).font(.system(size: 12)).lineLimit(1).truncationMode(.middle).padding(.vertical, 3) }
            if r.windows.count > 12 { Text("…y \(r.windows.count - 12) más").font(.system(size: 11)).foregroundStyle(.secondary) }
            Caption(text: "Por agente").padding(.top, 4)
            if r.mode == .closed { Text("La app está cerrada para todos; estas reglas vuelven a valer al abrirla.").font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 4) }
            if r.agents.isEmpty { Text("Ningún agente conectado ahora. Aparecen aquí al conectarse.").font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 6) }
            ForEach(r.agents) { g in
                Line(title: g.label, sub: agentNote(g)) {
                    Picker("Permiso de \(g.label) en \(r.name)", selection: Binding(get: { g.rule }, set: { model.set(app: r, agent: g, rule: $0) })) {
                        Text("Según la app").tag(AppRule.ask)
                        if g.identity != nil || g.rule == .view { Text("Ver siempre").tag(AppRule.view) }
                        if (g.identity != nil && !r.viewOnly && r.mode != .view) || g.rule == .control { Text("Controlar siempre").tag(AppRule.control) }
                        Text("Bloqueado").tag(AppRule.blocked)
                    }.labelsHidden().fixedSize()
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func agentNote(_ g: AppAgent) -> String {
        if !g.connected { return "sin conexión ahora" }
        return g.identity == nil ? "conectado · para recordarle permisos, reinicia ese agente" : "conectado · identificado por macOS"
    }

    @ViewBuilder private var badges: some View {
        title("Distintivos", "Una marca sobre cada ventana identificada. Borde dorado solo mientras un agente la usa.")
        BadgeSample(corner: model.badgeCorner, compact: model.badgeCompact, on: model.badgesOn)
        Card {
            Line(title: "Mostrar distintivos") { Switch(on: model.badgesOn, label: "Mostrar distintivos", states: ("activado", "desactivado")) { model.toggleBadges() } }
            Divider()
            Line(title: "Cuándo") { Chips(options: [(BadgeMode.always, "Siempre"), (.inUse, "Solo en uso")], selected: model.badgeMode) { model.set(mode: $0) } }
            Divider()
            Line(title: "Esquina") { Chips(options: Corner.allCases.map { ($0, $0.label) }, selected: model.badgeCorner) { model.set(corner: $0) } }
            Divider()
            Line(title: "Tamaño", sub: "Compacto deja solo el punto de color.") { Chips(options: [(false, "Con nombre"), (true, "Compacto")], selected: model.badgeCompact) { model.set(compact: $0) } }
        }
        Text("El desenfoque y las transiciones se reducen solos si activas «Reducir transparencia» o «Reducir movimiento» en macOS.").font(.system(size: 11)).foregroundStyle(.secondary)
    }

    @ViewBuilder private var agents: some View {
        title("Agentes", "Los modelos y agentes instalados en este Mac, y quién puede escribirle a quién.")
        Caption(text: "En este Mac")
        if !model.clientMessage.isEmpty { Text(model.clientMessage).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
        Card {
            if model.clients.isEmpty { Line(title: "Buscando…") { EmptyView() } }
            ForEach(model.clients) { c in
                Line(title: c.app.name, sub: clientStatus(c)) {
                    Circle().fill(c.connected ? Color.green : c.configured ? Brand.gold : Color.secondary.opacity(0.4)).frame(width: 8, height: 8).accessibilityHidden(true)
                    switch c.app.setup {
                    case .unsupported: EmptyView()
                    case .manual: Button("Copiar") { model.copy(Clients.snippet(c.app), "Copiada la configuración de \(c.app.name). Pégala en \(c.app.config.map { "~/" + $0 } ?? "sus ajustes de MCP").") }.buttonStyle(Pill())
                    default:
                        Button("Copiar") { model.copy(Clients.snippet(c.app), "Copiada la configuración de \(c.app.name).") }.buttonStyle(Pill())
                        Button(c.configured ? "Quitar" : "Conectar") { model.change(c.app, connect: !c.configured) }.buttonStyle(Pill(primary: false, selected: !c.configured))
                    }
                }
                Divider()
            }
            Line(title: "Otro agente compatible con MCP", sub: "Cualquier cliente que admita servidores locales puede usar el driver.") {
                Button("Copiar configuración") { model.copy(Clients.generic, "Configuración copiada. Pégala en los ajustes de MCP del cliente.") }.buttonStyle(Pill())
                Button("Copiar instrucciones") { model.copy(Clients.instructions, "Instrucciones copiadas. Pégalas en una conversación del agente.") }.buttonStyle(Pill())
            }
        }
        Caption(text: "Mensajes entre agentes")
        Text("Aun con la ruta encendida, apruebas cada mensaje. Solo estos cinco pueden recibirlos.").font(.system(size: 11)).foregroundStyle(.secondary)
        Card {
            ForEach(Array(Agents.family.enumerated()), id: \.element.id) { i, from in
                if i > 0 { Divider() }
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(from.name) puede escribir a").font(.system(size: 12, weight: .semibold))
                    HStack(spacing: 6) {
                        ForEach(Agents.family.filter { $0.id != from.id }, id: \.id) { to in
                            let on = model.routes.contains("\(from.id)>\(to.id)")
                            Button { model.toggleRoute(from.id, to.id) } label: { Label(to.name, systemImage: on ? "checkmark.circle.fill" : "circle") }
                                .buttonStyle(Pill(selected: on)).accessibilityValue(on ? "activada" : "apagada")
                        }
                    }
                }.padding(.vertical, 10)
            }
        }
        HStack { Button("Activar todas") { model.allRoutes(true) }.buttonStyle(Pill()); Button("Desactivar todas") { model.allRoutes(false) }.buttonStyle(Pill()); Spacer(); Text("\(model.routes.count) activas").font(.system(size: 12)).foregroundStyle(.secondary) }
    }

    private func clientStatus(_ c: ClientState) -> String {
        if case .unsupported(let why) = c.app.setup { return why }
        let state = c.connected ? "conectado ahora" : c.configured ? "configurado, sin conexión ahora" : "sin configurar"
        return c.app.note.isEmpty ? state : "\(state) · \(c.app.note)"
    }

    @ViewBuilder private var permissions: some View {
        title("Permisos", "Lo que macOS le concede al driver y lo que tú concediste a cada agente.")
        Card {
            Line(title: "Accesibilidad", sub: model.accessibilityOK ? "Concedido" : "Falta") { Button("Abrir ajustes") { SystemPanes.accessibility() }.buttonStyle(Pill()) }
            Divider()
            Line(title: "Grabación de pantalla", sub: model.screenOK ? "Concedido" : "Falta") { Button("Abrir ajustes") { SystemPanes.screen() }.buttonStyle(Pill()) }
        }
        Caption(text: "Permitidos siempre (\(model.grants.count))")
        if model.grants.isEmpty { Text("Sin permisos permanentes.").font(.system(size: 12)).foregroundStyle(.secondary) }
        else {
            Card {
                ForEach(model.grants) { g in
                    Line(title: "\(g.level) \(g.what)", sub: g.agent) {
                        Button { model.remove(g) } label: { Image(systemName: "trash") }.buttonStyle(Pill()).help("Quitar este permiso").accessibilityLabel("Quitar permiso: \(g.agent), \(g.level) \(g.what)")
                    }
                    if g.id != model.grants.last?.id { Divider() }
                }
            }
        }
        HStack { Button("Olvidar permisos de esta sesión") { model.forgetSession() }.buttonStyle(Pill()); if !model.grants.isEmpty { Button("Quitar todos los permanentes") { model.removeAll() }.buttonStyle(Pill()) }; Spacer() }
    }

    @ViewBuilder private var records: some View {
        title("Registros", "Lo que hicieron los agentes y tú. Lo más reciente arriba. No guarda lo escrito ni el contenido de páginas.")
        Chips(options: [(false, "Todo"), (true, "Solo problemas")], selected: model.problemsOnly) { model.problemsOnly = $0 }
        let names = Array(Set(model.history.map(\.app))).sorted()
        if names.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) { Chips(options: [("", "Todos")] + names.map { ($0, $0) }, selected: model.who) { model.who = $0 }.padding(.vertical, 1) }
        }
        Card { HistoryView(entries: model.history, problemsOnly: model.problemsOnly, who: model.who) }
        Caption(text: "Archivos por aplicación")
        Card {
            if model.logs.isEmpty { Line(title: "Sin registros todavía") { EmptyView() } }
            ForEach(model.logs) { l in Line(title: l.name, sub: l.when) { Button("Abrir") { model.open(l.id) }.buttonStyle(Pill()) } }
        }
        HStack { Button("Mostrar registro general en Finder") { NSWorkspace.shared.activateFileViewerSelecting([auditURL]) }.buttonStyle(Pill()); Spacer() }
    }

    @ViewBuilder private var diagnostics: some View {
        title("Diagnóstico", "Estado y consumo. La actividad está en Registros.")
        Caption(text: "Actividad y consumo")
        Card { VStack(alignment: .leading, spacing: 4) { Text(model.counters); ForEach(model.usage, id: \.self) { Text($0) } }.font(.system(size: 11.5).monospacedDigit()).padding(.vertical, 10) }
        Caption(text: "Prueba guiada en tu navegador")
        Card { VStack(alignment: .leading, spacing: 8) {
            Line(title: "Probar el recorrido completo", sub: "Abre una página de prueba local en tu navegador y comprueba perfil, búsqueda, lectura y desplazamiento.") { Button(model.guiding ? "Probando…" : "Probar en mi Chrome") { model.guidedTest() }.buttonStyle(Pill()).disabled(model.guiding) }
            if !model.guided.isEmpty { Text(model.guided).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8) }
        } }
        Caption(text: "Informe")
        Card { Text(model.report.isEmpty ? "Revisando…" : model.report).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).padding(.vertical, 10).fixedSize(horizontal: false, vertical: true) }
        HStack { Button("Actualizar") { model.diagnose() }.buttonStyle(Pill()); Button("Guardar y abrir") { model.saveReport() }.buttonStyle(Pill()); Spacer() }
    }
}

final class SettingsController: NSObject, NSWindowDelegate {
    let model = SettingsModel()
    private var window: NSWindow?
    private var timer: Timer?
    var quit: () -> Void = {}
    /// Ventana con barra lateral de cristal del sistema.
    static func window(_ view: SettingsView) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 580), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Ajustes de Aethryon"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true; w.isReleasedWhenClosed = false
        w.isOpaque = false; w.backgroundColor = .clear
        let bar = NSToolbar(identifier: "ajustes"); w.toolbar = bar; w.toolbarStyle = .unified
        let host = NSHostingController(rootView: view); host.sizingOptions = []
        w.contentViewController = host
        w.setContentSize(NSSize(width: 800, height: 580)); w.contentMinSize = NSSize(width: 780, height: 540)
        return w
    }
    func open(_ tab: String) {
        if window == nil {
            let w = SettingsController.window(SettingsView(model: model, quit: { [weak self] in self?.quit() })); w.delegate = self; w.center(); window = w
        }
        // Ningún campo toma el cursor solo: escribir sin querer cambiaría el nombre de un perfil.
        model.onTab = { [weak self] in DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.window?.makeFirstResponder(nil) } }
        NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
        model.show(tab)
        timer?.invalidate()
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.model.reload() }; RunLoop.main.add(t, forMode: .common); timer = t
    }
    func windowWillClose(_ n: Notification) { window?.makeFirstResponder(nil); timer?.invalidate(); timer = nil }
}
