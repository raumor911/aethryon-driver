import AppKit
import ApplicationServices
import ScreenCaptureKit

final class Computer {
    static let shared = Computer()
    private var refs: [String: AXUIElement] = [:]
    private var refOwner: [String: pid_t] = [:]
    private var counter = 0
    private var shotScale: [pid_t: Double] = [:]   // píxeles de la captura por punto de ventana

    func app(_ name: String) throws -> NSRunningApplication {
        let apps = onMain { NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited } }
        guard let a = apps.first(where: { $0.bundleIdentifier == name }) ?? apps.first(where: { $0.localizedName?.lowercased() == name.lowercased() })
        else { throw ToolError("La app '\(name)' no está abierta. Usa list_apps u open_app.") }
        try ensureAllowed(a.bundleIdentifier, name)
        if let id = a.bundleIdentifier, browserApps[id] != nil {
            guard let mine = UserBrowsers.instance(id) else { throw ToolError("Solo hay copias automatizadas de ese navegador abiertas; el tuyo está cerrado.") }
            return mine
        }
        if a.processIdentifier == getpid() { throw ToolError("No se puede controlar el propio driver.") }
        return a
    }
    func ensureAllowed(_ bundle: String?, _ name: String) throws {
        guard let b = bundle else { throw ToolError("'\(name)' no tiene identificador; bloqueada.") }
        if blockedBundles.contains(b) { throw ToolError("'\(name)' está bloqueada por política (agentes, ajustes, contraseñas o terminales)." + (Agents.targets.values.contains { $0.bundle == b } ? " Para enviarle un mensaje usa agent_send." : "")) }
    }
    func listApps() -> String {
        onMain { NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular } }
            .map { a in "\(a.localizedName ?? "?")  [\(a.bundleIdentifier ?? "?")]\(blockedBundles.contains(a.bundleIdentifier ?? "") ? "  (bloqueada)" : "")" }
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

    func needAX() throws { if !AXIsProcessTrusted() { throw ToolError("Falta el permiso de Accesibilidad. El usuario debe activarlo para Aethryon Driver en Ajustes del Sistema.") } }

    private func attr(_ e: AXUIElement, _ k: String) -> AnyObject? {
        var v: AnyObject?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
    }
    private func isSecure(_ e: AXUIElement) -> Bool { (attr(e, kAXSubroleAttribute) as? String) == "AXSecureTextField" }

    private func focusedWindow(_ a: NSRunningApplication) -> AXUIElement? {
        let root = AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 3)
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if let w = attr(root, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() { return (w as! AXUIElement) }
        return (attr(root, kAXWindowsAttribute) as? [AXUIElement])?.first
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
    func focusedTitle(_ a: NSRunningApplication) -> String { focusedWindow(a).flatMap { attr($0, kAXTitleAttribute) as? String } ?? "" }
    /// Sitio de la ventana activa, leído de la página. Todas las vistas web principales (página y paneles laterales)
    /// deben ser sitios permitidos: un panel de extensión o un sitio bloqueado detienen la acción. Si no se puede leer, no se actúa.
    func frontHost(_ a: NSRunningApplication) throws -> String {
        try needAX()
        for attempt in 0..<3 {
            if attempt > 0 { usleep(600_000) }
            guard let w = focusedWindow(a) else { continue }
            var queue: [AXUIElement] = [w], head = 0, urls: [URL] = []
            while head < queue.count && head < 4000 {
                let e = queue[head]; head += 1
                if (attr(e, kAXRoleAttribute) as? String) == "AXWebArea" { if let u = attr(e, "AXURL") as? URL { urls.append(u) }; continue }
                queue += (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []
            }
            if urls.isEmpty { continue }
            let hosts = try urls.map { u -> String in
                if u.scheme == "about" { return "" }
                return try Browser.checkURL(u.absoluteString).host!.lowercased()
            }.filter { !$0.isEmpty }
            if let h = hosts.first { return h }
        }
        throw ToolError("No pude identificar un sitio web permitido en la ventana activa del navegador; no hago nada. Para ir a una dirección usa user_browser_open.")
    }

    private func isBrowser(_ a: NSRunningApplication) -> Bool { browserApps[a.bundleIdentifier ?? ""] != nil }
    /// Una vista web incrustada de un sitio no permitido no se recorre.
    private func hiddenWeb(_ e: AXUIElement) -> Bool {
        guard (attr(e, kAXRoleAttribute) as? String) == "AXWebArea", let u = attr(e, "AXURL") as? URL, u.scheme != "about" else { return false }
        return (try? Browser.checkURL(u.absoluteString)) == nil
    }

    func tree(_ a: NSRunningApplication) throws -> String {
        try needAX()
        let root = AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 3)
        var out: [String] = []
        refs.removeAll(); refOwner.removeAll()
        let web = isBrowser(a), cap = web ? 2000 : 600, deepest = web ? 60 : 30
        func walk(_ e: AXUIElement, _ depth: Int) {
            if out.count >= cap || depth > deepest || (web && hiddenWeb(e)) { return }
            let role = attr(e, kAXRoleAttribute) as? String ?? "?"
            let title = (attr(e, kAXTitleAttribute) as? String) ?? (attr(e, kAXDescriptionAttribute) as? String) ?? ""
            var value = ""
            if isSecure(e) { value = "(campo seguro, oculto)" }
            else if let v = attr(e, kAXValueAttribute) as? String { value = clip(v) }
            else if let v = attr(e, kAXValueAttribute) as? NSNumber { value = v.stringValue }
            let keep = !title.isEmpty || !value.isEmpty || ["AXButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXPopUpButton", "AXMenuItem", "AXWindow"].contains(role)
            if keep {
                counter += 1; let r = "e\(counter)"; refs[r] = e; refOwner[r] = a.processIdentifier
                out.append("\(String(repeating: " ", count: min(depth, 12)))\(r) \(role) \"\(title)\"\(value.isEmpty ? "" : " = \(value)")")
            }
            for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, depth + 1) }
        }
        // En un navegador solo se recorre la ventana que pasó la revisión de sitio y perfil, no las demás.
        let windows = web ? [focusedWindow(a)].compactMap { $0 } : (attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        for w in windows { walk(w, 0) }
        if out.isEmpty { return "Sin ventanas accesibles." }
        return out.joined(separator: "\n") + (out.count >= cap ? "\n(árbol truncado a \(cap) elementos)" : "")
    }
    private func clip(_ v: String) -> String {
        v.count <= 120 ? v : String(v.prefix(120)) + "…(+\(v.count - 120) car.; usa app_read)"
    }
    /// Texto íntegro de un elemento; si no tiene valor propio, el de sus descendientes.
    func read(_ a: NSRunningApplication, ref: String, offset: Int, max limit: Int) throws -> String {
        try needAX()
        let e = try element(ref, a)
        if isSecure(e) { throw ToolError("Es un campo seguro; no se lee.") }
        var text = (attr(e, kAXValueAttribute) as? String) ?? ""
        var partial = false
        if text.isEmpty {
            var parts: [String] = [], seen = 0
            func walk(_ x: AXUIElement, _ depth: Int) {
                if seen >= 6000 || depth > 60 { partial = true; return }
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
        guard let e = refs[ref], refOwner[ref] == a.processIdentifier else { throw ToolError("Referencia '\(ref)' vencida o de otra app. Vuelve a pedir app_tree.") }
        if isBrowser(a) && !inFocusedWindow(e, a) { throw ToolError("La ventana activa cambió desde que se leyó '\(ref)'. Vuelve a pedir app_tree.") }
        return e
    }

    private func frame(_ w: AXUIElement) -> CGRect? {
        guard let p = attr(w, kAXPositionAttribute), let z = attr(w, kAXSizeAttribute) else { return nil }
        var o = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &o); AXValueGetValue(z as! AXValue, .cgSize, &s)
        return CGRect(origin: o, size: s)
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
            guard let w = focusedWindow(a), let f = frame(w) else { throw ToolError("No pude ubicar la ventana activa del navegador.") }
            let same = { (r: CGRect) in abs(r.minX - f.minX) < 3 && abs(r.minY - f.minY) < 3 && abs(r.width - f.width) < 3 && abs(r.height - f.height) < 3 }
            if let m = found.first(where: { same($0.bounds) }) { return m }
            if offScreen, let m = list(.optionAll).first(where: { same($0.bounds) }) { return m }
            throw ToolError("La ventana activa del navegador no está a la vista. Usa open_app y vuelve a intentar.")
        }
        if let m = found.first { return m }
        throw ToolError("La app no tiene una ventana visible en este escritorio (minimizada o cerrada). Usa open_app y vuelve a intentar.")
    }

    /// Imagen de la ventana principal, escalada a puntos: sus coordenadas son las que usa click.
    func screenshot(_ a: NSRunningApplication) throws -> (String, String) {
        if !CGPreflightScreenCaptureAccess() { throw ToolError("Falta el permiso de Grabación de pantalla para Aethryon Driver.") }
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
        throw ToolError("No pude traer la app al frente; no envié nada.")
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
            if res != .success { throw ToolError("El elemento no aceptó la acción (AXError \(res.rawValue)). Usa x,y.") }
            return "Presionado \(r). Verifica el resultado con app_tree o app_screenshot."
        }
        guard let px = x, let py = y else { throw ToolError("Indica 'ref' o 'x' e 'y'.") }
        try bringFront(a)
        let w = try mainWindow(a)
        let k = shotScale[a.processIdentifier] ?? 1
        let p = CGPoint(x: w.bounds.minX + px / k, y: w.bounds.minY + py / k)
        if !w.bounds.contains(p) { throw ToolError("El punto cae fuera de la ventana.") }
        guard let hit = topElement(at: p), hit.pid == a.processIdentifier else { throw ToolError("Otra ventana cubre ese punto; no hice clic.") }
        if isBrowser(a) && !inFocusedWindow(hit.element, a) { throw ToolError("Otra ventana del navegador cubre ese punto; no hice clic.") }
        try Policy.shared.checkPaused()
        let src = CGEventSource(stateID: .hidSystemState)
        for t in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(40_000) }
        return "Clic en (\(Int(px)), \(Int(py))). Resultado sin verificar."
    }

    private func guardKeyboard(_ a: NSRunningApplication) throws {
        try needAX(); try bringFront(a)
        let ax = AXUIElementCreateApplication(a.processIdentifier)
        if let f = attr(ax, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID(), isSecure(f as! AXUIElement) {
            throw ToolError("El foco está en un campo de contraseña. Lo debe escribir el usuario.")
        }
    }
    func type(_ a: NSRunningApplication, _ text: String) throws -> String {
        try guardKeyboard(a)
        for ch in text {
            try Policy.shared.checkPaused()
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
    func key(_ a: NSRunningApplication, _ combo: String) throws -> String {
        if browserApps[a.bundleIdentifier ?? ""] != nil, ["cmd+alt+i", "cmd+alt+j", "cmd+alt+c", "cmd+alt+k", "cmd+alt+e", "cmd+shift+c", "cmd+shift+j", "cmd+q"].contains(combo.lowercased().replacingOccurrences(of: "option", with: "alt")) {
            throw ToolError("Ese atajo está bloqueado en tus navegadores.")
        }
        let codes: [String: CGKeyCode] = ["a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,"q":12,"w":13,"e":14,"r":15,"y":16,"t":17,"o":31,"u":32,"i":34,"p":35,"l":37,"j":38,"k":40,"n":45,"m":46,
            "1":18,"2":19,"3":20,"4":21,"5":23,"6":22,"7":26,"8":28,"9":25,"0":29,"return":36,"tab":48,"space":49,"delete":51,"escape":53,"left":123,"right":124,"down":125,"up":126,"pageup":116,"pagedown":121,"home":115,"end":119]
        var flags: CGEventFlags = []; var code: CGKeyCode?
        for part in combo.lowercased().split(separator: "+").map(String.init) {
            switch part {
            case "cmd": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "option": flags.insert(.maskAlternate)
            case "ctrl": flags.insert(.maskControl)
            default: guard let c = codes[part] else { throw ToolError("Tecla desconocida: \(part)") }; code = c
            }
        }
        guard let c = code else { throw ToolError("Falta la tecla principal.") }
        if flags.contains(.maskCommand) && (c == 48 || c == 49) { throw ToolError("Atajos que cambian de app o abren Spotlight están bloqueados.") }
        try guardKeyboard(a)
        for down in [true, false] { let ev = CGEvent(keyboardEventSource: nil, virtualKey: c, keyDown: down); ev?.flags = flags; ev?.postToPid(a.processIdentifier); usleep(30_000) }
        return "Enviado \(combo). Resultado sin verificar."
    }
}
