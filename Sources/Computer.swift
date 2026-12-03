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

    func tree(_ a: NSRunningApplication) throws -> String {
        try needAX()
        let root = AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 3)
        var out: [String] = []
        refs.removeAll(); refOwner.removeAll()
        func walk(_ e: AXUIElement, _ depth: Int) {
            if out.count >= 400 || depth > 25 { return }
            let role = attr(e, kAXRoleAttribute) as? String ?? "?"
            let title = (attr(e, kAXTitleAttribute) as? String) ?? (attr(e, kAXDescriptionAttribute) as? String) ?? ""
            var value = ""
            if isSecure(e) { value = "(campo seguro, oculto)" }
            else if let v = attr(e, kAXValueAttribute) as? String { value = String(v.prefix(120)) }
            else if let v = attr(e, kAXValueAttribute) as? NSNumber { value = v.stringValue }
            let keep = !title.isEmpty || !value.isEmpty || ["AXButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXPopUpButton", "AXMenuItem", "AXWindow"].contains(role)
            if keep {
                counter += 1; let r = "e\(counter)"; refs[r] = e; refOwner[r] = a.processIdentifier
                out.append("\(String(repeating: " ", count: min(depth, 12)))\(r) \(role) \"\(title)\"\(value.isEmpty ? "" : " = \(value)")")
            }
            for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, depth + 1) }
        }
        for w in (attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? [] { walk(w, 0) }
        if out.isEmpty { return "Sin ventanas accesibles." }
        return out.joined(separator: "\n") + (out.count >= 400 ? "\n(árbol truncado a 400 elementos)" : "")
    }
    private func element(_ ref: String, _ a: NSRunningApplication) throws -> AXUIElement {
        guard let e = refs[ref], refOwner[ref] == a.processIdentifier else { throw ToolError("Referencia '\(ref)' vencida o de otra app. Vuelve a pedir app_tree.") }
        return e
    }

    private func mainWindow(_ pid: pid_t) throws -> (id: CGWindowID, bounds: CGRect) {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [JSON] ?? []
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            if let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d), r.width > 60, r.height > 60 {
                return (w[kCGWindowNumber as String] as! CGWindowID, r)
            }
        }
        throw ToolError("La app no tiene una ventana visible en este escritorio.")
    }

    /// Imagen de la ventana principal, escalada a puntos: sus coordenadas son las que usa click.
    func screenshot(_ a: NSRunningApplication) throws -> (String, String) {
        if !CGPreflightScreenCaptureAccess() { throw ToolError("Falta el permiso de Grabación de pantalla para Aethryon Driver.") }
        let target = try mainWindow(a.processIdentifier)
        // Hermes reduce toda imagen a 1568 px de lado; se entrega ya a esa medida para que las coordenadas coincidan.
        let scale = min(1.0, 1568.0 / Double(max(target.bounds.width, target.bounds.height)))
        let sem = DispatchSemaphore(value: 0)
        var image: CGImage?; var failure: Error?
        Task.detached {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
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
        for _ in 0..<20 {
            if frontPID() == a.processIdentifier { return }
            usleep(100_000)
        }
        throw ToolError("No pude traer la app al frente; no envié nada.")
    }
    private func frontPID() -> pid_t? { onMain { RunLoop.current.run(until: Date().addingTimeInterval(0.02)); return NSWorkspace.shared.frontmostApplication?.processIdentifier } }

    /// El clic solo sale si el elemento que realmente está bajo ese punto es de la app autorizada.
    /// Se pregunta a Accesibilidad y no a la lista de ventanas: el Dock mantiene una ventana transparente a pantalla completa.
    private func topOwner(at p: CGPoint) -> pid_t? {
        var e: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &e) == .success, let el = e else { return nil }
        var pid: pid_t = 0
        return AXUIElementGetPid(el, &pid) == .success ? pid : nil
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
        let w = try mainWindow(a.processIdentifier)
        let k = shotScale[a.processIdentifier] ?? 1
        let p = CGPoint(x: w.bounds.minX + px / k, y: w.bounds.minY + py / k)
        if !w.bounds.contains(p) { throw ToolError("El punto cae fuera de la ventana.") }
        if topOwner(at: p) != a.processIdentifier { throw ToolError("Otra ventana cubre ese punto; no hice clic.") }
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
