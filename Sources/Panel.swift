import SwiftUI
import AppKit
import ApplicationServices

struct AgentRow: Identifiable { let id: String; let name: String; let detail: String; let working: Bool; let stopped: Bool; let external: Bool; var from = Origin(agent: "", app: nil); var stopApp: String? = nil; var project = "" }
struct ProfileRow: Identifiable { let id: String; let name: String; let email: String; let color: Color; let allowed: Bool; let windows: Int; var base = "", custom = "", colorKey = "" }
struct BrowserRow: Identifiable { let id: String; let name: String; let allowed: Bool; var profiles: [ProfileRow] }

/// Navegadores abiertos con todos sus perfiles y cuántas ventanas tiene cada uno.
enum BrowserScan {
    static func row(_ id: String, base: String, email: String, windows: Int) -> ProfileRow {
        ProfileRow(id: id, name: Labels.custom(id) ?? base, email: email, color: Color(nsColor: Labels.color(id)), allowed: Policy.shared.allowed(profile: id), windows: windows, base: base, custom: Labels.custom(id) ?? "", colorKey: Labels.colorKey(id))
    }
    /// Aplica los cambios hechos por el usuario sin volver a leer las ventanas.
    static func reread(_ b: BrowserRow) -> BrowserRow {
        BrowserRow(id: b.id, name: b.name, allowed: Policy.shared.allowed(browser: b.id), profiles: b.profiles.map { row($0.id, base: $0.base, email: $0.email, windows: $0.windows) })
    }
    static func read() -> [BrowserRow] {
        let driver = Browser.shared.running ? Browser.shared.processID : 0
        return UserBrowsers.running(excluding: driver).compactMap { b in
            guard let app = UserBrowsers.instance(b.bundle) else { return nil }
            let list = UserBrowsers.profiles(b.bundle)
            var count: [String: Int] = [:]
            if !list.isEmpty { for w in Computer.shared.profileWindows(app, b.name, list) { if let m = UserBrowsers.match(title: w.title, appName: b.name, list) { count[m.id, default: 0] += 1 } } }
            let rows = list.map { row($0.id, base: $0.name, email: $0.email, windows: count[$0.id] ?? 0) }
            return BrowserRow(id: b.bundle, name: b.name, allowed: Policy.shared.allowed(browser: b.bundle), profiles: rows.sorted { $0.windows > $1.windows })
        }
    }
}

/// Un agente conectado que ahora no está pidiendo nada.
struct ConnectedAgent: Identifiable {
    let id: String; let apps: [String]
    var from: Origin { apps.first.map(origin) ?? Origin(agent: id, app: nil) }
    var title: String { let o = from; return o.app.map { $0 == o.agent ? o.agent : "\(o.agent) · \($0)" } ?? id }
}

/// Un navegador en una línea, cuando la lista está compacta.
func browserSummary(_ b: BrowserRow) -> String {
    if !b.allowed { return "cerrado a los agentes" }
    if b.profiles.isEmpty { return "permitido" }
    let on = b.profiles.filter(\.allowed).count, off = b.profiles.count - on
    let first = on == 0 ? "ningún perfil permitido" : on == 1 ? "1 perfil permitido" : "\(on) perfiles permitidos"
    return off == 0 ? first : "\(first) · \(off == 1 ? "1 bloqueado" : "\(off) bloqueados")"
}

/// Coloca cada pieza a su ancho natural y salta de renglón cuando no cabe.
struct Flow: Layout {
    var spacing: CGFloat = 8
    private func place(_ width: CGFloat, _ views: Subviews) -> (points: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, points: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + s.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y)); x += s.width + spacing; line = max(line, s.height)
        }
        return (points, CGSize(width: width, height: y + line))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? 340, subviews).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(b.width, subviews).points) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: ProposedViewSize(width: b.width, height: nil)) }
    }
}

final class PanelModel: ObservableObject {
    @Published var paused = false
    @Published var agents: [AgentRow] = []
    @Published var browsers: [BrowserRow] = []
    @Published var warnings: [(text: String, screen: Bool)] = []
    @Published var waiting = false
    @Published var awake = false
    @Published var connected: [ConnectedAgent] = []
    /// Compacta por omisión: una vez elegidos los perfiles, basta ver quién usa el driver.
    @Published var expanded = UserDefaults.standard.bool(forKey: "panelNavegadoresAbierto")
    func toggleExpanded() { expanded.toggle(); UserDefaults.standard.set(expanded, forKey: "panelNavegadoresAbierto") }
    func stop(_ c: ConnectedAgent) { c.apps.forEach { Policy.shared.stop(agent: $0, true) }; refresh() }
    @Published var scanned = false
    private var scanning = false
    @Published var apps: [AppRow] = []
    @Published var appsExpanded = UserDefaults.standard.bool(forKey: "panelAppsAbierto")
    private var scanningApps = false
    func toggleApps() { appsExpanded.toggle(); UserDefaults.standard.set(appsExpanded, forKey: "panelAppsAbierto") }
    func toggle(app r: AppRow) {
        Policy.shared.toggleAppClosed(r.id)
        let c = SessionApps.agents(); apps = apps.map { AppScan.row($0.id, name: $0.name, windows: $0.windows, running: $0.running, connected: c) }
    }
    private func scanApps() {
        if scanningApps { return }; scanningApps = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = AppScan.read()
            DispatchQueue.main.async { guard let me = self else { return }; me.apps = r.rows; me.scanningApps = false }
        }
    }
    var onChange: () -> Void = {}

    func refresh() {
        let p = Policy.shared, s = Activity.shared.snapshot()
        paused = p.paused; waiting = Notices.shared.pending; awake = Awake.shared.holding
        var w: [(String, Bool)] = []
        if !AXIsProcessTrusted() { w.append(("Falta el permiso de Accesibilidad", false)) }
        if !CGPreflightScreenCaptureAccess() { w.append(("Falta el permiso de Grabación de pantalla", true)) }
        warnings = w
        var rows: [String: AgentRow] = [:]
        func ago(_ d: Date) -> String { let n = max(0, Int(Date().timeIntervalSince(d))); return n < 90 ? "\(n) s" : "\(n / 60) min" }
        for r in Activity.shared.recentCalls(within: Overlay.recent) {
            let app = SessionApps.name(r.session); if app == "sin identificar" || app == "menu del driver" { continue }
            let place = Overlay.shared.place(session: r.session).map { " en \($0)" } ?? ""
            rows[app] = AgentRow(id: app, name: origin(app).agent + place, detail: "última solicitud hace \(ago(r.at))", working: true, stopped: false, external: false, from: origin(app))
        }
        for t in s.tasks {
            let external = t.session.hasPrefix("claude:"), app = external ? t.client : SessionApps.name(t.session)
            let place = Overlay.shared.place(session: t.session).map { " en \($0)" } ?? ""
            rows[external ? t.session : app] = AgentRow(id: external ? t.session : app, name: origin(app).agent + place,
                detail: "\(t.until.map { "tarea larga hasta las \(clock($0)) · " } ?? "")\(ago(t.since))\(t.label.isEmpty || external ? "" : " · " + t.label)\(external ? "" : " · última solicitud hace " + ago(t.seen))", working: true, stopped: false, external: external, from: origin(app), project: external ? t.label : "")
        }
        for app in p.stoppedAgents { rows[app] = AgentRow(id: app, name: origin(app).agent, detail: "detenido por ti", working: false, stopped: true, external: false, from: origin(app)) }
        // Si una conversación de Claude Code además está usando el driver, se muestra una sola fila y desde ella se le detiene.
        func who(_ r: AgentRow) -> String { "\(r.from.agent)|\(r.from.app ?? "")" }
        let direct = Dictionary(rows.values.filter { !$0.external }.map { (who($0), $0.id) }, uniquingKeysWith: { a, _ in a })
        let hooked = Set(rows.values.filter(\.external).map(who))
        agents = rows.values.filter { $0.external || !hooked.contains(who($0)) }.map { r in var x = r; if r.external { x.stopApp = direct[who(r)] }; return x }.sorted { $0.id < $1.id }
        let listed = Set(agents.map(who))
        let idle = Set(SessionApps.connected().map(\.name)).filter { $0 != "sin identificar" && !listed.contains("\(origin($0).agent)|\(origin($0).app ?? "")") }
        connected = Dictionary(grouping: idle) { friendlyAgent($0) }.map { ConnectedAgent(id: $0.key, apps: $0.value) }.sorted { $0.id < $1.id }
        scan(); scanApps()
    }
    /// Identificar ventanas puede tardar: fuera del hilo principal. El panel muestra lo abierto y lo bloqueado.
    private func scan() {
        if scanning { return }; scanning = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = BrowserScan.read().map { BrowserRow(id: $0.id, name: $0.name, allowed: $0.allowed, profiles: $0.profiles.filter { $0.windows > 0 || !$0.allowed }) }
            DispatchQueue.main.async { guard let me = self else { return }; me.browsers = out; me.scanned = true; me.scanning = false }
        }
    }
    func togglePause() { Policy.shared.paused.toggle(); if Policy.shared.paused { Policy.shared.revokeAll(); Activity.shared.clearTasks() }; audit("menu", "ajuste", "pausa", Policy.shared.paused ? "activada" : "desactivada"); Awake.shared.update(); onChange(); refresh() }
    func stop(_ a: AgentRow) {
        if a.external { Activity.shared.end(session: a.id); if let app = a.stopApp { Policy.shared.stop(agent: app, true) } }
        else { Policy.shared.stop(agent: a.id, true) }
        refresh()
    }
    func resume(_ a: AgentRow) { Policy.shared.stop(agent: a.id, false); refresh() }
    func toggle(browser b: BrowserRow) { Policy.shared.setBrowser(b.id, allow: !b.allowed); Overlay.shared.refresh(); refresh(); patch() }
    func toggle(profile p: ProfileRow) { Policy.shared.setProfile(p.id, allow: !p.allowed); Overlay.shared.refresh(); patch() }
    /// El interruptor responde al instante, sin esperar la siguiente lectura de ventanas.
    private func patch() { browsers = browsers.map(BrowserScan.reread) }
    func color(_ id: String, _ key: String) { Labels.setColor(id, key); patch() }
}

struct PanelView: View {
    @ObservedObject var model: PanelModel
    var rename: (String) -> Void = { _ in }
    var footer: (String) -> Void = { _ in }
    var openSettings: (Bool) -> Void = { _ in }
    var openApp: (String) -> Void = { _ in }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                if let i = Brand.icon { Image(nsImage: i).resizable().frame(width: 30, height: 30) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.paused ? "Aethryon en pausa" : "Aethryon activo").font(Brand.title(17))
                    HStack(spacing: 5) { Circle().fill(model.paused ? Color.secondary : Color.green).frame(width: 7, height: 7); Text(model.paused ? "ningún agente puede actuar" : model.awake ? "el Mac no se suspenderá mientras trabajan" : "versión \(appVersion)").font(.system(size: 11)).foregroundStyle(.secondary) }
                }
                Spacer()
                Button(model.paused ? "Reanudar" : "Pausar") { model.togglePause() }.buttonStyle(Pill())
            }
            ForEach(model.warnings, id: \.text) { w in
                HStack { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Brand.gold); Text(w.text).font(.system(size: 12)); Spacer(); Button("Abrir") { openSettings(w.screen) }.buttonStyle(Pill()) }
            }
            if model.waiting { Text("Hay un permiso esperando tu respuesta.").font(.system(size: 12, weight: .semibold)) }
            caption("Quién usa Aethryon")
            if model.agents.isEmpty { Text(model.connected.isEmpty ? "Ningún agente está conectado." : "Nadie está trabajando ahora.").font(.system(size: 12)).foregroundStyle(.secondary) }
            ForEach(model.agents) { a in
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(a.working ? Brand.gold : Color.white.opacity(0.35)).frame(width: 3, height: 44)
                    if let i = AppIcons.icon(a.from.bundles) { Image(nsImage: i).resizable().frame(width: 30, height: 30).help(a.from.app ?? "") }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        Text((a.from.app.map { "desde \($0)" } ?? "aplicación no identificada") + (a.project.isEmpty ? "" : " · " + a.project)).font(.system(size: 11.5, weight: .medium)).opacity(0.92).lineLimit(1).truncationMode(.middle)
                        Text(a.detail).font(.system(size: 11)).opacity(0.72).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(a.stopped ? "Reactivar" : a.external && a.stopApp == nil ? "Quitar" : "Detener") { a.stopped ? model.resume(a) : model.stop(a) }.buttonStyle(Pill(onDark: true))
                }
                .foregroundStyle(.white).padding(12)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Brand.deep.opacity(a.stopped ? 0.75 : 0.6)))
                .glass(RoundedRectangle(cornerRadius: 18, style: .continuous), tint: Brand.navy.opacity(0.8))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if !model.connected.isEmpty {
                Flow(spacing: 8) {
                    ForEach(model.connected) { c in
                        HStack(spacing: 7) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            if let i = AppIcons.icon(c.from.bundles) { Image(nsImage: i).resizable().frame(width: 16, height: 16) }
                            Text(c.title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            Button { model.stop(c) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).frame(width: 16, height: 16) }
                                .buttonStyle(.plain).help("Detener su acceso").accessibilityLabel("Detener el acceso de \(c.id)")
                        }
                        .padding(.leading, 11).padding(.trailing, 7).padding(.vertical, 6).glass(Capsule()).help(c.from.app.map { "Conectado desde \($0)" } ?? "Conectado")
                    }
                }
            }
            HStack {
                caption("Navegadores")
                Spacer()
                if !model.browsers.isEmpty {
                    Button { withAnimation(Brand.motion(.spring(response: 0.4, dampingFraction: 0.85))) { model.toggleExpanded() } } label: {
                        HStack(spacing: 4) { Text(model.expanded ? "Compactar" : "Cambiar acceso"); Image(systemName: model.expanded ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold)) }
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    }.buttonStyle(.plain).padding(.top, 4)
                }
            }
            if model.browsers.isEmpty { Text(model.scanned ? "No hay navegadores abiertos." : "Leyendo ventanas…").font(.system(size: 12)).foregroundStyle(.secondary) }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(model.browsers) { b in
                        if model.expanded {
                            row(dot: nil, title: b.name, sub: b.allowed ? (b.profiles.isEmpty ? "abierto" : "acceso general") : "cerrado a los agentes", on: b.allowed, label: "Acceso a \(b.name)") { model.toggle(browser: b) }
                            ForEach(b.profiles) { p in
                                row(dot: p, title: p.name, sub: "\(p.windows == 0 ? "sin ventanas" : p.windows == 1 ? "1 ventana" : "\(p.windows) ventanas")\(p.email.isEmpty ? "" : " · " + p.email)", on: p.allowed && b.allowed, label: "Acceso al perfil \(p.name)") { model.toggle(profile: p) }.padding(.leading, 14)
                            }
                        } else { compact(b) }
                    }
                }
            }.frame(height: listHeight)
            applications
            GlassGroup(spacing: 0) { HStack(spacing: 8) {
                ForEach([("Permisos", "checkmark.shield"), ("Agentes", "arrow.triangle.branch"), ("Registros", "doc.text"), ("Ajustes", "gearshape")], id: \.0) { f in
                    Button { footer(f.0) } label: { VStack(spacing: 3) { Image(systemName: f.1).font(.system(size: 13)); Text(f.0).font(.system(size: 11)) }.frame(maxWidth: .infinity) }.buttonStyle(Pill(radius: 18))
                }
            } }.padding(.top, 4)
        }
        .padding(16).frame(width: 372)
        .animation(Brand.motion(.spring(response: 0.45, dampingFraction: 0.85)), value: model.agents.map(\.id) + model.connected.map(\.id))
    }
    @ViewBuilder private var applications: some View {
        HStack {
            caption("Aplicaciones")
            Spacer()
            if !model.apps.isEmpty {
                Button { withAnimation(Brand.motion(.spring(response: 0.4, dampingFraction: 0.85))) { model.toggleApps() } } label: {
                    HStack(spacing: 4) { Text(model.appsExpanded ? "Compactar" : "Cambiar acceso"); Image(systemName: model.appsExpanded ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold)) }
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                }.buttonStyle(.plain).padding(.top, 4)
            }
        }
        if model.apps.isEmpty { Text("Leyendo aplicaciones…").font(.system(size: 12)).foregroundStyle(.secondary) }
        else if !model.appsExpanded {
            HStack(spacing: 8) {
                HStack(spacing: 4) { ForEach(model.apps.filter { $0.running && $0.mode != .closed }.prefix(7)) { r in AppIcon(bundle: r.id, size: 18).help(r.name) } }
                Spacer(minLength: 8)
                Text(appsSummary(model.apps)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }.frame(height: 26)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(model.apps) { r in
                        HStack(spacing: 10) {
                            AppIcon(bundle: r.id, size: 20)
                            Button { openApp(r.id) } label: {
                                HStack(spacing: 6) {
                                    VStack(alignment: .leading, spacing: 1) { Text(r.name).font(.system(size: 13, weight: .semibold)).lineLimit(1); Text(appSummary(r)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail) }
                                    Spacer(minLength: 4); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Ver ventanas y permisos por agente")
                            Switch(on: r.mode != .closed, label: "Acceso a \(r.name)", states: ("abierta", "cerrada")) { model.toggle(app: r) }
                        }.frame(height: 42)
                    }
                }
            }.frame(height: min(210, CGFloat(model.apps.count) * 42))
        }
    }
    private var listHeight: CGFloat { min(model.appsExpanded ? 190 : 300, max(0, CGFloat(model.browsers.reduce(0) { $0 + 1 + (model.expanded ? $1.profiles.count : 0) }) * (model.expanded ? 45 : 38))) }
    private func compact(_ b: BrowserRow) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "globe").frame(width: 16).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) { Text(b.name).font(.system(size: 13, weight: .semibold)).lineLimit(1); Text(browserSummary(b)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
            Spacer()
            if b.allowed { HStack(spacing: 4) { ForEach(b.profiles.filter(\.allowed)) { p in Circle().fill(p.color).frame(width: 10, height: 10).help(p.name) } } }
        }
        .frame(height: 38).accessibilityElement(children: .combine)
    }
    private func caption(_ s: String) -> some View { Text(s.uppercased()).font(.system(size: 10.5, weight: .semibold)).kerning(1.4).foregroundStyle(.secondary).padding(.top, 4) }
    private func row(dot: ProfileRow?, title: String, sub: String, on: Bool, label: String, toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            if let p = dot {
                Menu {
                    Button("Cambiar nombre…") { rename(p.id) }
                    Divider()
                    ForEach(Labels.palette, id: \.key) { c in Button(c.name) { model.color(p.id, c.key) } }
                } label: { Image(nsImage: Delegate.dot(NSColor(p.color))) }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 16).help("Nombre y color")
            } else { Image(systemName: "globe").frame(width: 16).foregroundStyle(.secondary) }
            VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 13, weight: dot == nil ? .semibold : .regular)).lineLimit(1); Text(sub).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            Spacer()
            Switch(on: on, label: label, action: toggle)
        }.frame(height: 45)
    }
}

/// El panel que baja desde la barra de menú.
final class PanelController: NSObject, NSPopoverDelegate {
    let model = PanelModel()
    private let popover = NSPopover()
    private var timer: Timer?
    init(rename: @escaping (String) -> Void, footer: @escaping (String) -> Void, openSettings: @escaping (Bool) -> Void, openApp: @escaping (String) -> Void) {
        super.init()
        let host = NSHostingController(rootView: PanelView(model: model))
        host.rootView = PanelView(model: model, rename: { [weak self] id in self?.popover.performClose(nil); rename(id) },
                                  footer: { [weak self] name in self?.popover.performClose(nil); footer(name) },
                                  openSettings: { [weak self] screen in self?.popover.performClose(nil); openSettings(screen) },
                                  openApp: { [weak self] id in self?.popover.performClose(nil); openApp(id) })
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host; popover.behavior = .transient; popover.delegate = self
    }
    func close() { popover.performClose(nil) }
    func toggle(_ button: NSStatusBarButton) {
        if popover.isShown { popover.performClose(nil); return }
        model.refresh()
        popover.animates = !Brand.reduceMotion
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        timer?.invalidate()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.model.refresh() }; RunLoop.main.add(t, forMode: .common); timer = t
    }
    func popoverDidClose(_ n: Notification) { timer?.invalidate(); timer = nil }
}
