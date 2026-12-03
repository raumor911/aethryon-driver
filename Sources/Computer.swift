import AppKit
import ApplicationServices
import ScreenCaptureKit

private struct ElementKey: Hashable {
    let element: AXUIElement
    static func == (a: ElementKey, b: ElementKey) -> Bool { CFEqual(a.element, b.element) }
    func hash(into h: inout Hasher) { h.combine(CFHash(element)) }
}

final class Computer {
    static let shared = Computer()
    private var refs: [String: AXUIElement] = [:]
    private var refOwner: [String: pid_t] = [:]
    // Arranca en un número al azar: una referencia de antes de reiniciar el driver no debe apuntar a otro elemento.
    /// La ventana revisada no muestra ninguna página web.
    private(set) var innerOnly = false
    private var counter = Int.random(in: 1_000...800_000)
    private var known: [ElementKey: String] = [:]
    /// Conexión que se está atendiendo (las herramientas van en serie) y la ventana que cada una eligió.
    var session = ""
    private var pins: [String: CGWindowID] = [:]
    private var tags: [String: String] = [:]   // "pid:ventana" -> título con perfil; una ventana no cambia de perfil
    private var shotScale: [pid_t: Double] = [:]   // píxeles de la captura por punto de ventana

    func app(_ name: String) throws -> NSRunningApplication {
        let apps = onMain { NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited } }
        guard let a = apps.first(where: { $0.bundleIdentifier == name }) ?? apps.first(where: { $0.localizedName?.lowercased() == name.lowercased() })
        else { throw ToolError(need: "app_cerrada", "La app '\(name)' no está abierta. Usa list_apps u open_app.", next: "open_app") }
        try ensureAllowed(a.bundleIdentifier, name)
        if let id = a.bundleIdentifier, browserApps[id] != nil {
            guard let mine = UserBrowsers.instance(id) else { throw ToolError("Solo hay copias automatizadas de ese navegador abiertas; el tuyo está cerrado.") }
            return mine
        }
        if a.processIdentifier == getpid() { throw ToolError("No se puede controlar el propio driver.") }
        return a
    }
    func ensureAllowed(_ bundle: String?, _ name: String) throws {
        guard let b = bundle else { throw ToolError(denied: "'\(name)' no tiene identificador; bloqueada.") }
        if browserApps[b] == nil && Policy.shared.appMode(b) == .closed { throw ToolError(denied: "El usuario cerró '\(name)' a los agentes desde Aethryon. No reintentes ni busques otra vía.") }
        if isBlocked(b) { throw ToolError(denied: "'\(name)' está bloqueada por política (agentes, ajustes, contraseñas o terminales)." + (Agents.targets.values.contains { $0.bundle == b } ? " Para enviarle un mensaje usa agent_send." : "")) }
    }
    func listApps(_ client: String = "") -> String {
        onMain { NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular } }
            .map { a in
                let b = a.bundleIdentifier ?? ""
                var note = ""
                if isBlocked(b) { note = "  (bloqueada)" }
                else if Policy.shared.appMode(b) == .closed || Policy.shared.appBlocked(client, b) { note = "  (cerrada por el usuario)" }
                else if Policy.shared.appMode(b) == .view || viewOnlyBundles.contains(b) { note = "  (solo ver)" }
                return "\(a.localizedName ?? "?")  [\(a.bundleIdentifier ?? "?")]\(note)"
            }
            .joined(separator: "\n")
    }
    private func locate(_ name: String) throws -> (URL, String) {
        var url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name)
        if url == nil {
            for dir in ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"] {
                let p = "\(dir)/\(name).app"
                if !name.contains("/"), FileManager.default.fileExists(atPath: p) { url = URL(fileURLWithPath: p); break }
            }
        }
        guard let u = url, let b = Bundle(url: u)?.bundleIdentifier else { throw ToolError("No encontré la app '\(name)'.") }
        try ensureAllowed(b, name)
        return (u, b)
    }
    func resolveBundle(_ name: String) throws -> String { try locate(name).1 }
    func openApp(_ name: String) throws -> String {
        let (u, b) = try locate(name)
        let sem = DispatchSemaphore(value: 0); var failure: Error?
        NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration()) { _, e in failure = e; sem.signal() }
        if sem.wait(timeout: .now() + 20) == .timedOut { throw ToolError("La apertura no respondió; estado desconocido.") }
        if let f = failure { throw ToolError(f.localizedDescription) }
        return "Abierta: \(name) [\(b)]"
    }

    func needAX() throws { if !AXIsProcessTrusted() { throw ToolError(need: "permiso_macos", "Falta el permiso de Accesibilidad. El usuario debe activarlo para Aethryon Driver en Ajustes del Sistema.", next: "avisa al usuario") } }

    private func attr(_ e: AXUIElement, _ k: String) -> AnyObject? {
        var v: AnyObject?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
    }
    private func isSecure(_ e: AXUIElement) -> Bool { (attr(e, kAXSubroleAttribute) as? String) == "AXSecureTextField" }

    private func pinKey(_ a: NSRunningApplication) -> String { "\(session):\(a.processIdentifier)" }
    func pin(_ a: NSRunningApplication, _ id: CGWindowID) throws {
        if id == 0 { pins[pinKey(a)] = nil; return }
        guard Windows.shared.all(a.processIdentifier).contains(where: { $0.id == id }) else { throw ToolError(need: "ventana", "No encontré la ventana \(id). Consulta user_browsers.", next: "user_browsers") }
        pins[pinKey(a)] = id
    }
    func forget(session s: String) { pins = pins.filter { !$0.key.hasPrefix("\(s):") } }
    func pinned(_ a: NSRunningApplication) -> CGWindowID? { pins[pinKey(a)] }
    /// La ventana sobre la que se trabaja: la elegida por esta conexión; si no, la que la app tenga activa.
    private func focusedWindow(_ a: NSRunningApplication) -> AXUIElement? {
        if let id = pins[pinKey(a)] {   // si se cerró no se cambia a otra en silencio
            return Windows.shared.all(a.processIdentifier).first { $0.id == id }?.element
        }
        if let w = activeWindow(a) { return w }
        guard browserApps[a.bundleIdentifier ?? ""] != nil else { return nil }
        let list = Windows.shared.all(a.processIdentifier)
        return list.count == 1 ? list[0].element : nil
    }
    private func activeWindow(_ a: NSRunningApplication) -> AXUIElement? {
        let root = AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 3)
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if let w = attr(root, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() { return (w as! AXUIElement) }
        if let w = attr(root, kAXMainWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() { return (w as! AXUIElement) }
        return (attr(root, kAXWindowsAttribute) as? [AXUIElement])?.first
    }
    /// Direcciones de las vistas web principales de una ventana.
    private(set) var unreadableWeb = false
    func webURLs(_ w: AXUIElement) -> [URL] {
        var queue: [AXUIElement] = [w], head = 0, urls: [URL] = []
        unreadableWeb = false
        while head < queue.count && head < 4000 {
            let e = queue[head]; head += 1
            if (attr(e, kAXRoleAttribute) as? String) == "AXWebArea" { if let u = attr(e, "AXURL") as? URL { urls.append(u) } else { unreadableWeb = true }; continue }
            queue += (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        }
        return urls
    }
    /// Accesibilidad solo ve el escritorio actual; la lista de ventanas del sistema incluye los demás (usa Grabación de pantalla).
    func windowTitles(_ a: NSRunningApplication) -> [String] {
        let ax = ((attr(AXUIElementCreateApplication(a.processIdentifier), kAXWindowsAttribute) as? [AXUIElement]) ?? []).compactMap { attr($0, kAXTitleAttribute) as? String }.filter { !$0.isEmpty }
        let all = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [JSON] ?? []).compactMap { w -> String? in
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == a.processIdentifier, (w[kCGWindowLayer as String] as? Int) == 0,
                  let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d), r.height > 200,
                  let n = w[kCGWindowName as String] as? String, !n.isEmpty else { return nil }
            return n
        }
        return ax.isEmpty ? all : ax          // solo los títulos de accesibilidad llevan el nombre del perfil
    }
    /// Título que sirve para identificar el perfil. Chromium deja algunas ventanas sin título (p. ej. pantalla completa);
    /// ahí se lee el botón de perfil de la barra de herramientas.
    /// Lecturas sucesivas del título. nil = Chrome no contestó a tiempo (distinto de no tener título).
    static func settle(_ readings: [() -> String?]) -> (title: String, timedOut: Bool) {
        for read in readings { if let t = read() { return (t, false) } }
        return ("", true)
    }
    private func readTitle(_ w: AXUIElement, wait: useconds_t) -> String? {
        if wait > 0 { usleep(wait) }
        var v: AnyObject?
        let r = AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &v)
        return r == .cannotComplete ? nil : v as? String ?? ""
    }
    private var unanswered = false
    /// La última identificación de perfil no obtuvo respuesta del navegador.
    var profileTimedOut: Bool { unanswered }
    private func profileTitle(_ w: AXUIElement, _ appName: String, _ list: [UserBrowsers.Profile]) -> String {
        let read = Computer.settle([{ self.readTitle(w, wait: 0) }, { self.readTitle(w, wait: 400_000) }])
        if read.timedOut { onMain { unanswered = true }; return "" }
        let t = read.title
        if t.contains(appName) || list.isEmpty { return t }
        guard let tag = UserBrowsers.avatar(toolbarLabels(w), list) else { return t }
        return "ventana - \(appName) - \(tag)"
    }
    /// Nombres de los botones junto al de recargar. Nunca entra en páginas ni en la barra de marcadores.
    private func toolbarLabels(_ w: AXUIElement) -> [String] {
        func name(_ e: AXUIElement) -> String { let d = attr(e, kAXDescriptionAttribute) as? String ?? ""; return d.isEmpty ? attr(e, kAXTitleAttribute) as? String ?? "" : d }
        var queue = [w], head = 0
        while head < queue.count && head < 1500 {
            let e = queue[head]; head += 1
            let role = attr(e, kAXRoleAttribute) as? String ?? ""
            if role == "AXWebArea" || role == "AXTabGroup" { continue }
            if role == "AXButton", UserBrowsers.reloadNames.contains(name(e).lowercased()), let p = attr(e, kAXParentAttribute), CFGetTypeID(p) == AXUIElementGetTypeID() {
                var inner = [p as! AXUIElement], i = 0, found: [String] = []
                while i < inner.count && i < 300 {
                    let x = inner[i]; i += 1
                    let r = attr(x, kAXRoleAttribute) as? String ?? ""
                    if r == "AXButton" || r == "AXPopUpButton" || r == "AXMenuButton" { found.append(name(x)) }
                    if r != "AXWebArea" { inner += (attr(x, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
                }
                return found
            }
            queue += (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        }
        return []
    }
    private func remembered(_ w: AXUIElement, _ a: NSRunningApplication, _ appName: String, _ list: [UserBrowsers.Profile]) -> String {
        let id = Windows.id(w), key = "\(a.processIdentifier):\(id)"
        let t = profileTitle(w, appName, list)
        if case .unknown = UserBrowsers.resolve(title: t, appName: appName, list) { return onMain { tags[key] } ?? t }
        if id != 0 { onMain { tags[key] = t } }
        return t
    }
    func focusedProfileTitle(_ a: NSRunningApplication, _ appName: String, _ list: [UserBrowsers.Profile]) -> String {
        onMain { unanswered = false }
        return focusedWindow(a).map { remembered($0, a, appName, list) } ?? ""
    }
    func profileTitle(of w: AXUIElement, _ a: NSRunningApplication, _ appName: String, _ list: [UserBrowsers.Profile]) -> String { remembered(w, a, appName, list) }
    func profileWindows(_ a: NSRunningApplication, _ appName: String, _ list: [UserBrowsers.Profile]) -> [(id: CGWindowID, title: String)] {
        Windows.shared.all(a.processIdentifier).map { w in (w.id, onMain { tags["\(a.processIdentifier):\(w.id)"] } ?? remembered(w.element, a, appName, list)) }
    }
    func raise(_ a: NSRunningApplication) throws { try bringFront(a); usleep(500_000) }
    /// Sitio de la ventana activa, leído de la página. Todas las vistas web principales (página y paneles laterales)
    /// deben ser sitios permitidos: un panel de extensión o un sitio bloqueado detienen la acción. Si no se puede leer, no se actúa.
    func frontHost(_ a: NSRunningApplication) throws -> String {
        try needAX()
        for attempt in 0..<3 {
            if attempt > 0 { usleep(600_000) }
            guard let w = focusedWindow(a) else { continue }
            let urls = webURLs(w)
            if unreadableWeb { if attempt < 2 { continue }; throw ToolError(need: "chrome_no_respondio", "El navegador no entregó la dirección de la página; no la leo a ciegas.", next: "espera unos segundos y repite una vez") }
            if urls.isEmpty && attempt < 2 { continue }
            innerOnly = false
            if let h = try Computer.site(of: urls) { return h }
            // Página interna, pestaña nueva o similar: se trabaja solo con la barra y los botones del navegador.
            if attempt == 2 || !urls.isEmpty { innerOnly = true; return Computer.internalHost }
        }
        throw ToolError(need: "ventana", pins[pinKey(a)] != nil && focusedWindow(a) == nil ? "La ventana elegida ya no existe. Consulta user_browsers o usa user_browser_find." : "No pude identificar un sitio web permitido en la ventana de trabajo del navegador; no hago nada. Usa user_browser_find para elegir la ventana, o user_browser_open para ir a una dirección.", next: "user_browser_find")
    }

    private func isBrowser(_ a: NSRunningApplication) -> Bool { browserApps[a.bundleIdentifier ?? ""] != nil }
    /// Una vista web incrustada de un sitio no permitido no se recorre.
    private func hiddenWeb(_ e: AXUIElement) -> Bool {
        guard (attr(e, kAXRoleAttribute) as? String) == "AXWebArea", let u = attr(e, "AXURL") as? URL else { return false }
        return !Computer.embeddable(u)
    }

    static let internalHost = "paginas-internas"
    /// Sitio de la página entre las vistas web de una ventana. Lo interno del navegador y los paneles de extensión no cuentan
    /// (su contenido tampoco se lee); un sitio bloqueado sigue deteniendo todo. nil si no hay ninguna página web.
    static func site(of urls: [URL]) throws -> String? {
        var first: String?
        for u in urls {
            var s = u.absoluteString
            if u.scheme?.lowercased() == "blob" { s = String(s.dropFirst(5)) }
            guard let inner = URL(string: s), ["http", "https"].contains(inner.scheme?.lowercased() ?? "") else { continue }
            let h = try Browser.checkURL(s).host!.lowercased()
            if first == nil { first = h }
        }
        return first
    }
    private func isAddressBar(_ e: AXUIElement) -> Bool {
        guard (attr(e, kAXRoleAttribute) as? String) == "AXTextField" else { return false }
        var x = e
        for _ in 0..<40 {
            guard let p = attr(x, kAXParentAttribute), CFGetTypeID(p) == AXUIElementGetTypeID() else { return true }
            x = p as! AXUIElement
            if (attr(x, kAXRoleAttribute) as? String) == "AXWebArea" { return false }
        }
        return false
    }
    private func requireAddressBar(_ a: NSRunningApplication) throws {
        let ax = AXUIElementCreateApplication(a.processIdentifier)
        guard let f = attr(ax, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID(), isAddressBar(f as! AXUIElement) else {
            throw ToolError(need: "pagina_interna", "En esta página interna solo se escribe en la barra de direcciones: usa antes app_key cmd+l, o user_browser_open con la URL.", next: "user_browser_open")
        }
    }
    /// Ventana de un perfil, por el nombre que le puso el usuario o su id.
    func pickProfile(_ a: NSRunningApplication, _ wanted: String) throws {
        let info = browserApps[a.bundleIdentifier!]!, list = UserBrowsers.profiles(a.bundleIdentifier!)
        let hits = profileWindows(a, info.name, list).filter { w in UserBrowsers.match(title: w.title, appName: info.name, list).map { Labels.matches($0, wanted) } ?? false }
        if hits.isEmpty { throw ToolError(need: "ventana", "No hay ventana abierta del perfil '\(wanted)'. Consulta user_browsers.", next: "user_browsers") }
        if let p = pinned(a), hits.contains(where: { $0.id == p }) { return }
        if hits.count > 1 { throw ToolError(need: "elige_ventana", "Hay varias ventanas de '\(wanted)': \(hits.map { "window=\($0.id)" }.joined(separator: ", ")). Indica una.", next: "repite con window=<número>") }
        try pin(a, hits[0].id)
    }
    func workingWindow(_ a: NSRunningApplication) -> CGWindowID? { focusedWindow(a).map(Windows.id) }
    /// Marcos incrustados que sí se leen. Los editores (p. ej. el de bloques de WordPress) dibujan el texto en un marco blob: o about:.
    static func embeddable(_ u: URL) -> Bool {
        let s = u.absoluteString
        if u.scheme == "about" { return true }
        return (try? Browser.checkURL(u.scheme == "blob" ? String(s.dropFirst(5)) : s)) != nil
    }
    func tree(_ a: NSRunningApplication, query: String = "") throws -> String {
        try needAX()
        let root = AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 3)
        if refs.count > 30_000 { refs.removeAll(); refOwner.removeAll(); known.removeAll() }
        let web = isBrowser(a), cap = web ? 2000 : 600, deepest = web ? 80 : 30
        let searching = !Search.terms(query).isEmpty; var visited = 0, partial = false   // al buscar se recorre mucho más
        var found: [(element: AXUIElement, depth: Int, role: String, title: String, value: String, secure: Bool)] = []
        func walk(_ e: AXUIElement, _ depth: Int) {
            visited += 1
            if (!searching && found.count >= cap) || visited > (searching ? 20_000 : 6_000) { partial = true; return }
            if depth > deepest || (web && hiddenWeb(e)) { return }
            let role = attr(e, kAXRoleAttribute) as? String ?? "?"
            var title = attr(e, kAXTitleAttribute) as? String ?? ""
            if title.isEmpty { title = attr(e, kAXDescriptionAttribute) as? String ?? "" }
            var value = ""; let secure = isSecure(e)
            if secure { value = "(campo seguro, oculto)" }
            else if let v = attr(e, kAXValueAttribute) as? String { value = String(v.prefix(8000)).replacingOccurrences(of: "\n", with: " ") }
            else if let v = attr(e, kAXValueAttribute) as? NSNumber { value = v.stringValue }
            if !title.isEmpty || !value.isEmpty || ["AXButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXPopUpButton", "AXMenuItem", "AXWindow"].contains(role) {
                found.append((e, depth, role, title.replacingOccurrences(of: "\n", with: " "), value, secure))
            }
            for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, depth + 1) }
        }
        // En un navegador solo se recorre la ventana que pasó la revisión de sitio y perfil, no las demás.
        var windows = web ? [focusedWindow(a)].compactMap { $0 } : (attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        if windows.isEmpty && !web { windows = Windows.shared.all(a.processIdentifier).map(\.element) }   // en otro escritorio o pantalla completa
        for w in windows { walk(w, 0) }
        if found.isEmpty { throw ToolError(need: "sin_ventanas", "La app no muestra ventanas accesibles.", next: "open_app y vuelve a pedir app_tree") }
        var shown = Array(found.indices), lead: [String] = []
        if searching {
            let outlineRoles: Set<String> = ["AXHeading", "AXTextField", "AXTextArea", "AXButton", "AXLink", "AXWindow"]
            let r = Search.pick(found.map { "\($0.role) \($0.title) \($0.secure ? "" : $0.value)" }, outline: found.map { outlineRoles.contains($0.role) && !($0.title.isEmpty && $0.value.isEmpty) }, query: query)
            shown = r.indices; lead = [Search.header(r.mode, query, r.indices.count)]
            if r.mode == .outline { CallNote.emptySearch = true }
        }
        let lines = shown.prefix(cap).map { i -> String in
            let x = found[i]
            let ref: String
            if let old = known[ElementKey(element: x.element)] { ref = old } else { counter += 1; ref = "e\(counter)"; known[ElementKey(element: x.element)] = ref }
            refs[ref] = x.element; refOwner[ref] = a.processIdentifier
            let value = x.secure ? x.value : searching ? Search.snippet(x.value, query: query) : clip(x.value)
            return "\(String(repeating: " ", count: min(x.depth, 12)))\(ref) \(x.role) \"\(x.title)\"\(value.isEmpty ? "" : " = \(value)")"
        }
        var tail = ""
        if shown.count > cap { tail += "\n(se muestran \(cap) de \(shown.count) elementos)" }
        if partial { tail += searching ? "\n(búsqueda parcial: la ventana es muy grande)" : "\n(árbol truncado; usa 'query' o app_read)" }
        return (lead + lines).joined(separator: "\n") + tail
    }
    private func clip(_ v: String) -> String {
        v.count <= 120 ? v : String(v.prefix(120)) + "…(+\(v.count - 120) car.; usa app_read)"
    }
    /// Texto íntegro de un elemento; si no tiene valor propio, el de sus descendientes.
    func read(_ a: NSRunningApplication, ref: String?, offset: Int, max limit: Int) throws -> String {
        try needAX()
        // Sin referencia: la página entera de la ventana de trabajo, incluido lo que no está a la vista.
        guard let e = try ref.map({ try element($0, a) }) ?? mainContent(a) else { throw ToolError(need: "ventana", "No encontré contenido que leer. Usa app_tree.", next: "app_tree") }
        if isSecure(e) { throw ToolError("Es un campo seguro; no se lee.") }
        var text = (attr(e, kAXValueAttribute) as? String) ?? ""
        var partial = false
        if text.isEmpty {
            var parts: [String] = [], seen = 0
            func walk(_ x: AXUIElement, _ depth: Int) {
                if seen >= 25_000 || depth > 80 { partial = true; return }
                if isSecure(x) || hiddenWeb(x) { return }
                seen += 1
                let role = attr(x, kAXRoleAttribute) as? String ?? ""
                if let v = attr(x, kAXValueAttribute) as? String, !v.isEmpty { parts.append(v); if role == "AXTextArea" || role == "AXTextField" { return } }
                else if role == "AXLink" || role == "AXButton", let t = attr(x, kAXTitleAttribute) as? String, !t.isEmpty { parts.append(t) }
                for c in (attr(x, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, depth + 1) }
            }
            walk(e, 0); text = parts.joined(separator: "\n")
        }
        return Computer.page(text, offset: offset, max: limit) + (partial ? "\n(el elemento es muy grande: lectura incompleta; lee un elemento más interno)" : "")
    }
    private func area(_ r: CGRect?) -> CGFloat { r.map { $0.width * $0.height } ?? 0 }
    private func rect(_ e: AXUIElement) -> CGRect? {
        guard let p = attr(e, kAXPositionAttribute), let z = attr(e, kAXSizeAttribute) else { return nil }
        var o = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &o); AXValueGetValue(z as! AXValue, .cgSize, &s)
        return CGRect(origin: o, size: s)
    }
    private func workWindow(_ a: NSRunningApplication) -> AXUIElement? { focusedWindow(a) ?? Windows.shared.all(a.processIdentifier).first?.element }
    /// En un navegador, la página principal permitida; en otras apps, la ventana.
    private func mainContent(_ a: NSRunningApplication) -> AXUIElement? {
        guard let w = workWindow(a) else { return nil }
        if !isBrowser(a) { return w }
        var queue = [w], head = 0, best: AXUIElement?
        while head < queue.count && head < 4000 {
            let e = queue[head]; head += 1
            if (attr(e, kAXRoleAttribute) as? String) == "AXWebArea" { if !hiddenWeb(e) && area(rect(e)) > area(best.flatMap(rect)) { best = e }; continue }
            queue += (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        }
        return best
    }
    /// Qué elemento llevar a la vista para avanzar cerca de una pantalla. Coordenadas con origen arriba.
    static func scrollTarget(_ frames: [CGRect], view: CGRect, direction: String) -> Int? {
        let step = view.height * 0.6
        func pick(_ ok: (CGRect) -> Bool, by: (CGRect, CGRect) -> Bool) -> Int? { frames.indices.filter { ok(frames[$0]) }.min { by(frames[$0], frames[$1]) } }
        switch direction {
        case "down": return pick({ $0.minY >= view.maxY + step }, by: { $0.minY < $1.minY }) ?? pick({ $0.minY > view.maxY }, by: { $0.minY > $1.minY })
        case "up": return pick({ $0.maxY <= view.minY - step }, by: { $0.maxY > $1.maxY }) ?? pick({ $0.maxY < view.minY }, by: { $0.maxY < $1.maxY })
        case "top": return pick({ _ in true }, by: { $0.minY < $1.minY })
        case "bottom": return pick({ _ in true }, by: { $0.minY > $1.minY })
        default: return nil
        }
    }
    private func leaves(_ root: AXUIElement) -> [(element: AXUIElement, frame: CGRect)] {
        var queue = [root], head = 0, out: [(AXUIElement, CGRect)] = []
        while head < queue.count && head < 8000 {
            let e = queue[head]; head += 1
            if head > 1 && hiddenWeb(e) { continue }
            let role = attr(e, kAXRoleAttribute) as? String ?? ""
            if ["AXStaticText", "AXHeading", "AXLink", "AXButton", "AXImage", "AXTextField", "AXTextArea"].contains(role), let r = rect(e), r.width > 1, r.height > 1 { out.append((e, r)) }
            queue += (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        }
        return out
    }
    /// Desplaza sin traer la app al frente. nil = no se pudo confirmar movimiento.
    func scrollQuietly(_ a: NSRunningApplication, ref: String?, direction: String) throws -> String? {
        try needAX()
        if let r = ref {
            let e = try element(r, a)
            if AXUIElementPerformAction(e, "AXScrollToVisible" as CFString) != .success { return nil }
            return "\(r) quedó a la vista."
        }
        guard ["down", "up", "top", "bottom"].contains(direction) else { throw ToolError("'direction' debe ser down, up, top o bottom, o indica 'ref'.") }
        guard let root = mainContent(a), let w = workWindow(a), let window = rect(w) else { return nil }
        let top = max(window.minY, rect(root)?.minY ?? window.minY), view = CGRect(x: window.minX, y: top, width: window.width, height: max(100, window.maxY - top))
        let items = leaves(root)
        let probe = items.first { view.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        func moved(_ x: (element: AXUIElement, frame: CGRect)?) -> Bool { guard let x = x, let now = rect(x.element) else { return false }; return abs(now.minY - x.frame.minY) > 8 }
        if let i = Computer.scrollTarget(items.map(\.frame), view: view, direction: direction), AXUIElementPerformAction(items[i].element, "AXScrollToVisible" as CFString) == .success {
            usleep(600_000)
            if moved(probe) || moved(items[i]) { return "Desplazado hacia \(direction), confirmado." }
        }
        wheel(a, view: view, direction: direction, toProcess: true); usleep(600_000)
        return moved(probe) ? "Desplazado hacia \(direction), confirmado." : nil
    }
    private func wheel(_ a: NSRunningApplication, view: CGRect, direction: String, toProcess: Bool) {
        let amount = direction == "top" || direction == "bottom" ? 100_000 : Int(view.height * 0.8)
        let delta = Int32(direction == "down" || direction == "bottom" ? -amount : amount)
        guard let ev = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0) else { return }
        ev.location = CGPoint(x: view.midX, y: view.midY)
        if toProcess { ev.postToPid(a.processIdentifier) } else { ev.post(tap: .cghidEventTap) }
    }
    /// Con la app al frente: rueda en el centro de la página. Mueve el puntero un instante y lo devuelve.
    func scrollInFront(_ a: NSRunningApplication, direction: String) throws -> String {
        try needAX(); try bringFront(a)
        guard let root = mainContent(a), let w = workWindow(a), let window = rect(w) else { throw ToolError(need: "ventana", "No pude ubicar la página.", next: "app_tree") }
        let top = max(window.minY, rect(root)?.minY ?? window.minY), view = CGRect(x: window.minX, y: top, width: window.width, height: max(100, window.maxY - top))
        let center = CGPoint(x: view.midX, y: view.midY)
        Overlay.shared.suspend(true); defer { Overlay.shared.suspend(false) }
        guard let hit = topElement(at: center), hit.pid == a.processIdentifier else { throw ToolError(need: "ventana_cubierta", "Otra ventana cubre la página; no la desplacé.", next: "app_scroll con ref") }
        if isBrowser(a) && !inFocusedWindow(hit.element, a) { throw ToolError(need: "ventana_cubierta", "Otra ventana del navegador cubre la página; no la desplacé.", next: "app_scroll con ref") }
        try Policy.shared.checkPaused()
        let before = CGEvent(source: nil)?.location
        CGWarpMouseCursorPosition(center); usleep(80_000)
        wheel(a, view: view, direction: direction, toProcess: false); usleep(500_000)
        if let p = before { CGWarpMouseCursorPosition(p) }
        return "Desplazamiento hacia \(direction) enviado con la app al frente. Compruébalo en lo que sigue."
    }
    static func page(_ text: String, offset: Int, max limit: Int) -> String {
        if text.isEmpty { return "(sin texto)" }
        let from = Swift.max(0, Swift.min(offset, text.count)), size = Swift.max(200, Swift.min(40_000, limit))
        let piece = String(text.dropFirst(from).prefix(size)), end = from + piece.count
        return "Caracteres \(from)-\(end) de \(text.count)\(end < text.count ? " (sigue con offset=\(end))" : "")\n\(piece)"
    }
    private func window(of e: AXUIElement) -> AXUIElement? {
        if (attr(e, kAXRoleAttribute) as? String) == "AXWindow" { return e }
        guard let w = attr(e, kAXWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        return (w as! AXUIElement)
    }
    private func inFocusedWindow(_ e: AXUIElement, _ a: NSRunningApplication) -> Bool {
        guard let mine = window(of: e), let front = focusedWindow(a) else { return false }
        return CFEqual(mine, front)
    }
    private func element(_ ref: String, _ a: NSRunningApplication) throws -> AXUIElement {
        guard let e = refs[ref], refOwner[ref] == a.processIdentifier else { throw ToolError(need: "referencia", "No conozco la referencia '\(ref)' en esta app (el driver pudo reiniciarse). Vuelve a pedir app_tree.", next: "app_tree") }
        if attr(e, kAXRoleAttribute) == nil { throw ToolError(need: "referencia", "El elemento '\(ref)' ya no existe: la página cambió. Vuelve a pedir app_tree.", next: "app_tree") }
        if isBrowser(a) && !inFocusedWindow(e, a) { throw ToolError(need: "referencia", "La ventana activa cambió desde que se leyó '\(ref)'. Vuelve a pedir app_tree.", next: "app_tree") }
        return e
    }

    /// En un navegador es exactamente la ventana activa (la revisada). En otras apps, la de adelante;
    /// para ver (no para hacer clic) sirve también una que esté en otro escritorio.
    private func mainWindow(_ a: NSRunningApplication, offScreen: Bool = false) throws -> (id: CGWindowID, bounds: CGRect) {
        func list(_ option: CGWindowListOption) -> [(id: CGWindowID, bounds: CGRect)] {
            (CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [JSON] ?? []).compactMap { w in
                guard (w[kCGWindowOwnerPID as String] as? pid_t) == a.processIdentifier, (w[kCGWindowLayer as String] as? Int) == 0,
                      let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d), r.width > 60, r.height > 60 else { return nil }
                return (w[kCGWindowNumber as String] as! CGWindowID, r)
            }
        }
        var found = list(.optionOnScreenOnly)
        if found.isEmpty && offScreen { found = list(.optionAll).sorted { $0.bounds.width * $0.bounds.height > $1.bounds.width * $1.bounds.height } }
        if isBrowser(a) {
            guard let w = focusedWindow(a) else { throw ToolError(need: "ventana", "No pude ubicar la ventana de trabajo del navegador. Usa user_browser_find.", next: "user_browser_find") }
            let id = Windows.id(w)
            if let m = found.first(where: { $0.id == id }) { return m }
            if offScreen, let m = list(.optionAll).first(where: { $0.id == id }) { return m }
            throw ToolError(need: "ventana_no_visible", "Para hacer clic por coordenadas la ventana debe estar a la vista. Usa referencias de app_tree o open_app.", next: "app_click con ref u open_app")
        }
        if let m = found.first { return m }
        throw ToolError(need: "ventana_no_visible", "La app no tiene una ventana visible en este escritorio (minimizada o cerrada). Usa open_app y vuelve a intentar.", next: "open_app")
    }

    /// Imagen de la ventana principal, escalada a puntos: sus coordenadas son las que usa click.
    func screenshot(_ a: NSRunningApplication) throws -> (String, String) {
        if !CGPreflightScreenCaptureAccess() { throw ToolError(need: "permiso_macos", "Falta el permiso de Grabación de pantalla para Aethryon Driver.", next: "avisa al usuario") }
        let target = try mainWindow(a, offScreen: true)
        // Hermes reduce toda imagen a 1568 px de lado; se entrega ya a esa medida para que las coordenadas coincidan.
        let scale = min(1.0, 1568.0 / Double(max(target.bounds.width, target.bounds.height)))
        let sem = DispatchSemaphore(value: 0)
        var image: CGImage?; var failure: Error?
        Task.detached {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
                guard let w = content.windows.first(where: { $0.windowID == target.id }) else { throw ToolError("Ventana no disponible para captura.") }
                let cfg = SCStreamConfiguration()
                cfg.width = Int(target.bounds.width * scale); cfg.height = Int(target.bounds.height * scale); cfg.showsCursor = false
                cfg.ignoreShadowsSingleWindow = true
                image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg)
            } catch { failure = error }
            sem.signal()
        }
        if sem.wait(timeout: .now() + 20) == .timedOut { throw ToolError("La captura no respondió.") }
        if let f = failure { throw ToolError((f as? ToolError)?.message ?? f.localizedDescription) }
        guard let img = image, let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { throw ToolError("Captura vacía.") }
        shotScale[a.processIdentifier] = scale
        return (png.base64EncodedString(), "Captura \(img.width)×\(img.height) px; usa estas coordenadas en app_click (origen arriba a la izquierda).")
    }

    private func bringFront(_ a: NSRunningApplication) throws {
        if pins[pinKey(a)] != nil, let w = focusedWindow(a) {   // clic y teclado van a la ventana activa: debe ser la elegida
            AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
        }
        try activate(a)
        if pins[pinKey(a)] != nil {
            guard let want = focusedWindow(a) else { throw ToolError(need: "ventana", "La ventana elegida ya no existe; no envié nada.", next: "user_browsers") }
            AXUIElementPerformAction(want, kAXRaiseAction as CFString); usleep(250_000)
            guard let now = activeWindow(a), CFEqual(now, want) else { throw ToolError(need: "app_no_frente", "No pude poner al frente la ventana elegida; no envié nada.", next: "avisa al usuario") }
        }
    }
    private func activate(_ a: NSRunningApplication) throws {
        _ = onMain { a.activate(options: []) }
        let ax = AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetAttributeValue(ax, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        for attempt in 0..<30 {
            if frontPID() == a.processIdentifier { return }
            // macOS puede ignorar la activación pedida por una app de la barra de menús: se pide por Launch Services.
            if attempt == 8, let u = a.bundleURL, browserApps[a.bundleIdentifier ?? ""] == nil {
                let c = NSWorkspace.OpenConfiguration(); c.activates = true
                NSWorkspace.shared.openApplication(at: u, configuration: c, completionHandler: nil)
            }
            if attempt == 8, let w = focusedWindow(a) { AXUIElementPerformAction(w, kAXRaiseAction as CFString) }
            usleep(100_000)
        }
        throw ToolError(need: "app_no_frente", "No pude traer la app al frente; no envié nada.", next: "avisa al usuario o usa referencias")
    }
    private func frontPID() -> pid_t? { onMain { RunLoop.current.run(until: Date().addingTimeInterval(0.02)); return NSWorkspace.shared.frontmostApplication?.processIdentifier } }

    /// El clic solo sale si el elemento que realmente está bajo ese punto es de la app autorizada.
    /// Se pregunta a Accesibilidad y no a la lista de ventanas: el Dock mantiene una ventana transparente a pantalla completa.
    private func topElement(at p: CGPoint) -> (element: AXUIElement, pid: pid_t)? {
        var e: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &e) == .success, let el = e else { return nil }
        var pid: pid_t = 0
        return AXUIElementGetPid(el, &pid) == .success ? (el, pid) : nil
    }

    func click(_ a: NSRunningApplication, ref: String?, x: Double?, y: Double?) throws -> String {
        try needAX()
        if let r = ref {
            let e = try element(r, a)
            let res = AXUIElementPerformAction(e, kAXPressAction as CFString)
            let role = attr(e, kAXRoleAttribute) as? String ?? ""
            // En campos de texto lo útil del clic es dejar el cursor ahí.
            if ["AXTextArea", "AXTextField"].contains(role), AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success {
                return "Cursor puesto en \(r). Verifica con app_tree antes de escribir."
            }
            if res != .success { throw ToolError(need: "clic", "El elemento no aceptó la acción (AXError \(res.rawValue)). Usa x,y.", next: "app_click con x,y de app_screenshot") }
            return "Presionado \(r). Verifica el resultado con app_tree o app_screenshot."
        }
        guard let px = x, let py = y else { throw ToolError("Indica 'ref' o 'x' e 'y'.") }
        if isBrowser(a) && innerOnly { throw ToolError(need: "pagina_interna", "En una página interna del navegador no hago clic por coordenadas; usa referencias de la barra o user_browser_open.", next: "user_browser_open") }
        try bringFront(a)
        let w = try mainWindow(a)
        let k = shotScale[a.processIdentifier] ?? 1
        let p = CGPoint(x: w.bounds.minX + px / k, y: w.bounds.minY + py / k)
        if !w.bounds.contains(p) { throw ToolError("El punto cae fuera de la ventana.") }
        Overlay.shared.suspend(true); defer { Overlay.shared.suspend(false) }
        guard let hit = topElement(at: p), hit.pid == a.processIdentifier else { throw ToolError(need: "ventana_cubierta", "Otra ventana cubre ese punto; no hice clic.", next: "app_click con ref") }
        if isBrowser(a) && !inFocusedWindow(hit.element, a) { throw ToolError(need: "ventana_cubierta", "Otra ventana del navegador cubre ese punto; no hice clic.", next: "app_click con ref") }
        try Policy.shared.checkPaused()
        let src = CGEventSource(stateID: .hidSystemState)
        for t in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(40_000) }
        return "Clic en (\(Int(px)), \(Int(py))). Resultado sin verificar."
    }

    static func dangerousAddress(_ s: String) -> Bool { let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(); return t.hasPrefix("javascript:") || t.hasPrefix("data:") }
    private func focusedElement(_ a: NSRunningApplication) -> AXUIElement? {
        guard let f = attr(AXUIElementCreateApplication(a.processIdentifier), kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        return (f as! AXUIElement)
    }
    private func guardKeyboard(_ a: NSRunningApplication) throws {
        try needAX(); try bringFront(a)
        let ax = AXUIElementCreateApplication(a.processIdentifier)
        if let f = attr(ax, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID(), isSecure(f as! AXUIElement) {
            throw ToolError("El foco está en un campo de contraseña. Lo debe escribir el usuario.")
        }
    }
    func type(_ a: NSRunningApplication, _ text: String) throws -> String {
        if isBrowser(a) && Computer.dangerousAddress(text) { throw ToolError(denied: "No escribo direcciones javascript: o data: en tus navegadores.") }
        try guardKeyboard(a)
        if isBrowser(a), let f = focusedElement(a), isAddressBar(f), Computer.dangerousAddress((attr(f, kAXValueAttribute) as? String ?? "") + text) { throw ToolError(denied: "Con lo ya escrito formaría una dirección javascript: o data:. No la escribo.") }
        if isBrowser(a) && innerOnly { try requireAddressBar(a) }
        var moved = false
        for ch in text {
            try Policy.shared.checkPaused()
            if moved, let f = focusedElement(a), isSecure(f) { throw ToolError(denied: "El foco pasó a un campo de contraseña; detuve la escritura. Lo debe escribir el usuario.") }
            moved = ch == "\t" || ch.isNewline
            if frontPID() != a.processIdentifier { throw ToolError("La app dejó de estar al frente; detuve la escritura a medias.") }
            if ch.isNewline {   // mayús+retorno: salto de línea sin disparar el envío del formulario o del chat
                for down in [true, false] { let ev = CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down); ev?.flags = .maskShift; ev?.postToPid(a.processIdentifier) }
                usleep(20_000); continue
            }
            let u = Array(String(ch).utf16)
            for down in [true, false] {
                let ev = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                ev?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u)
                ev?.postToPid(a.processIdentifier)
            }
            usleep(8_000)
        }
        return "Escritos \(text.count) caracteres. Resultado sin verificar."
    }
    /// fn+flecha se entiende como en el teclado del Mac.
    static func canonicalKey(_ combo: String) -> (mods: Set<String>, key: String) {
        var mods = Set<String>(), key = ""
        for p in combo.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch p { case "cmd", "command", "meta": mods.insert("cmd"); case "shift": mods.insert("shift"); case "alt", "option", "opt": mods.insert("alt"); case "ctrl", "control": mods.insert("ctrl"); case "fn": mods.insert("fn"); default: key = p }
        }
        if mods.remove("fn") != nil { key = ["down": "pagedown", "up": "pageup", "left": "home", "right": "end", "delete": "delete"][key] ?? key }
        return (mods, key)
    }
    /// Se compara el conjunto de teclas, no el texto: el orden no sirve para saltarse el bloqueo.
    static func blockedInBrowser(_ combo: String) -> Bool {
        let c = canonicalKey(combo)
        let list = ["cmd+alt+i", "cmd+alt+j", "cmd+alt+c", "cmd+alt+k", "cmd+alt+e", "cmd+alt+u", "cmd+shift+c", "cmd+shift+j", "cmd+q", "cmd+shift+q", "cmd+alt+shift+i"]
        return list.contains { let b = canonicalKey($0); return b.key == c.key && b.mods == c.mods }
    }
    func key(_ a: NSRunningApplication, _ combo: String) throws -> String {
        if browserApps[a.bundleIdentifier ?? ""] != nil, Computer.blockedInBrowser(combo) { throw ToolError(denied: "Ese atajo está bloqueado en tus navegadores.") }
        let parsed = Computer.canonicalKey(combo)
        let codes: [String: CGKeyCode] = ["a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,"q":12,"w":13,"e":14,"r":15,"y":16,"t":17,"o":31,"u":32,"i":34,"p":35,"l":37,"j":38,"k":40,"n":45,"m":46,
            "1":18,"2":19,"3":20,"4":21,"5":23,"6":22,"7":26,"8":28,"9":25,"0":29,"return":36,"tab":48,"space":49,"delete":51,"escape":53,"left":123,"right":124,"down":125,"up":126,"pageup":116,"pagedown":121,"home":115,"end":119]
        var flags: CGEventFlags = []
        for m in parsed.mods { flags.insert(m == "cmd" ? .maskCommand : m == "shift" ? .maskShift : m == "alt" ? .maskAlternate : .maskControl) }
        guard let c = codes[parsed.key] else { throw ToolError("Tecla desconocida: '\(parsed.key)'. Válidas: \(codes.keys.sorted().joined(separator: " ")), con cmd, shift, alt, ctrl o fn+flecha. Para desplazarte usa app_scroll.") }
        if flags.contains(.maskCommand) && (c == 48 || c == 49) { throw ToolError(denied: "Atajos que cambian de app o abren Spotlight están bloqueados.") }
        try guardKeyboard(a)
        if isBrowser(a) && innerOnly && !["cmd+l", "cmd+t", "cmd+r", "cmd+w", "cmd+[", "cmd+]"].contains(combo.lowercased()) { try requireAddressBar(a) }
        for down in [true, false] { let ev = CGEvent(keyboardEventSource: nil, virtualKey: c, keyDown: down); ev?.flags = flags; ev?.postToPid(a.processIdentifier); usleep(30_000) }
        return "Enviado \(combo). Resultado sin verificar."
    }
}
