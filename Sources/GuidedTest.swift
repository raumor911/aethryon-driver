import AppKit
import ApplicationServices

/// Prueba de punta a punta sobre el navegador del usuario, con una página sintética servida en este Mac.
/// La aprueba el usuario al pulsar el botón. El informe solo guarda si pasó cada paso, no lo que haya en pantalla.
enum GuidedTest {
    static func page(_ n: String) -> String {
        let filler = (1...80).map { "<p>Línea de relleno \($0)</p>" }.joined()
        return """
        <!doctype html><meta charset="utf-8"><title>Prueba guiada Aethryon \(n)</title>
        <style>body{font:16px -apple-system;margin:32px;max-width:640px}iframe{width:100%;height:80px}</style>
        <h2>Entradas</h2>
        <p><a href="#fin">Editar entrada</a></p>
        <p>Publicar el 07 de diciembre · Programada</p>
        <button title="Opciones de publicación" aria-label="Opciones de publicación">⋮</button>
        <p>\(String(repeating: "texto largo de ejemplo ", count: 9))conclusión-\(n)</p>
        <iframe srcdoc="&lt;meta charset=utf-8&gt;&lt;p&gt;MARCO-\(n)&lt;/p&gt;"></iframe>
        <p><label>Clave ficticia <input type="password" value="clave-ficticia-\(n)" autocomplete="off"></label></p>
        \(filler)
        <p id="fin">FIN-DE-PAGINA-\(n)</p>
        <p>Puedes cerrar esta pestaña.</p>
        """
    }

    /// Servidor mínimo en 127.0.0.1: solo entrega la página en la ruta con el número de la prueba.
    static func serve(_ n: String) throws -> (url: URL, stop: () -> Void) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) == 0 && listen(fd, 8) == 0 && getsockname(fd, $0, &size) == 0 } }
        guard bound, let url = URL(string: "http://127.0.0.1:\(UInt16(bigEndian: a.sin_port))/\(n)") else { close(fd); throw ToolError("No pude abrir el servidor de prueba.") }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let body = Data(page(n).utf8)
        Thread.detachNewThread {
            while true {
                let c = accept(fd, nil, nil); if c < 0 { return }
                var buf = [UInt8](repeating: 0, count: 4096)
                var wait = timeval(tv_sec: 2, tv_usec: 0); setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
                let got = read(c, &buf, buf.count)
                let ok = got > 0 && String(decoding: buf[0..<got], as: UTF8.self).hasPrefix("GET /\(n) ")
                var out = Data("HTTP/1.1 \(ok ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(ok ? body.count : 0)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
                if ok { out.append(body) }
                _ = writeAll(c, out); close(c)
            }
        }
        return (url, { shutdown(fd, SHUT_RDWR); close(fd) })
    }

    private static func front() -> pid_t? { onMain { NSWorkspace.shared.frontmostApplication?.processIdentifier } }

    /// Se llama fuera del hilo principal.
    static func run() -> String {
        var lines: [String] = [], failed = 0
        func step(_ name: String, _ ok: Bool, _ note: String = "") { lines.append("\(ok ? "PASA " : "FALLA") \(name)\(note.isEmpty ? "" : " · \(note)")"); if !ok { failed += 1 } }
        func finish(_ extra: String = "") -> String {
            let head = "Prueba guiada · \(appName) \(appVersion) · \(ISO8601DateFormatter().string(from: Date()))"
            let tail = extra.isEmpty ? (failed == 0 ? "Resultado: todos los pasos pasaron." : "Resultado: \(failed) paso(s) con falla.") : extra
            let text = ([head, ""] + lines + ["", tail]).joined(separator: "\n")
            let u = supportDir.appendingPathComponent("prueba-guiada.txt")
            try? Data(text.utf8).write(to: u, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
            audit("menu", "prueba_guiada", "navegador", extra.isEmpty && failed == 0 ? "ok" : "error: \(extra.isEmpty ? "\(failed) pasos" : extra)")
            return text
        }
        if Policy.shared.paused { return finish("No corrió: Aethryon está en pausa.") }
        if !AXIsProcessTrusted() { return finish("No corrió: falta el permiso de Accesibilidad.") }
        let candidates = ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi", "company.thebrowser.Browser"] + browserApps.keys.sorted()
        guard let bundle = candidates.first(where: { browserApps[$0] != nil && Policy.shared.allowed(browser: $0) && UserBrowsers.instance($0) != nil }),
              let app = UserBrowsers.instance(bundle), let appURL = app.bundleURL else { return finish("No corrió: no hay un navegador tuyo abierto y permitido.") }
        if !toolQueue.lock(before: Date().addingTimeInterval(20)) { return finish("No corrió: un agente está usando el driver. Intenta en un momento.") }
        let c = Computer.shared, session = "prueba-guiada", info = browserApps[bundle]!
        c.session = session
        defer { c.forget(session: session); toolQueue.unlock() }
        let nonce = String(format: "%08x", UInt32.random(in: .min ... .max))
        do {
            let server = try serve(nonce); defer { server.stop() }
            let list = UserBrowsers.profiles(bundle)
            var arguments = [server.url.absoluteString]
            if Policy.shared.anyProfileBlocked {   // solo se abre en un perfil permitido
                guard let p = c.profileWindows(app, info.name, list).compactMap({ UserBrowsers.match(title: $0.title, appName: info.name, list) }).first(where: { Policy.shared.allowed(profile: $0.id) })
                else { return finish("No corrió: no reconozco una ventana abierta de un perfil permitido.") }
                arguments.insert("--profile-directory=\(p.id.split(separator: "/", maxSplits: 1).last ?? "")", at: 0)
            }
            if info.data != nil, let exe = Bundle(url: appURL)?.executableURL {
                let p = Process(); p.executableURL = exe; p.arguments = arguments; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try p.run()
            } else {
                let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = false
                NSWorkspace.shared.open([server.url], withApplicationAt: appURL, configuration: cfg, completionHandler: nil)
            }
            var window: CGWindowID?
            for _ in 0..<24 where window == nil {
                usleep(500_000)
                window = Windows.shared.all(app.processIdentifier).first { w in c.webURLs(w.element).contains { $0.absoluteString.contains(nonce) } }?.id
            }
            guard let id = window else { step("abrir la página de prueba en \(info.name)", false, "no encontré la ventana"); return finish() }
            step("abrir la página de prueba en \(info.name)", true)
            usleep(1_200_000)
            try c.pin(app, id)
            let frontBefore = front()
            if !list.isEmpty {
                let w = Windows.shared.all(app.processIdentifier).first { $0.id == id }
                let title = w.map { c.profileTitle(of: $0.element, app, info.name, list) } ?? ""
                switch UserBrowsers.resolve(title: title, appName: info.name, list) {
                case .one(let p):
                    if !Policy.shared.allowed(profile: p.id) { return finish("Detenida: la página quedó en un perfil bloqueado; no la leí.") }
                    step("identificar el perfil de la ventana", true)
                case .several(let l):
                    if l.contains(where: { !Policy.shared.allowed(profile: $0.id) }) { return finish("Detenida: la ventana puede ser de un perfil bloqueado; no la leí.") }
                    step("identificar el perfil de la ventana", true, "\(l.count) perfiles comparten nombre")
                case .unknown:
                    if Policy.shared.anyProfileBlocked { return finish("Detenida: no reconocí el perfil y hay perfiles bloqueados; no leí la página.") }
                    step("identificar el perfil de la ventana", false, "sin identificar")
                }
            }
            step("reconocer el sitio de la página", try c.frontHost(app) == "127.0.0.1")
            func search(_ q: String) -> String { (try? c.tree(app, query: q)) ?? "" }
            let exact = search("editar entrada"); step("buscar varias palabras", exact.contains("todas las palabras") && exact.contains("Editar entrada"))
            step("buscar palabras separadas", search("publicar programada").contains("07 de diciembre"))
            let some = search("editar zzqxw"); step("coincidencia parcial", some.contains("con alguna") && some.contains("Editar entrada"))
            let none = search("zzqxw vvkpq"); step("sin coincidencias entrega el esquema", none.contains("Esquema de la ventana") && none.split(separator: "\n").count > 2)
            step("encontrar al final de un texto largo", search("conclusion-\(nonce)").contains("conclusión-\(nonce)"))
            let text = try c.read(app, ref: nil, offset: 0, max: 40_000)
            step("leer la página completa", text.contains("FIN-DE-PAGINA-\(nonce)") && text.contains("07 de diciembre"))
            step("leer un marco incrustado", text.contains("MARCO-\(nonce)"))
            step("no leer el campo de contraseña", !text.contains("clave-ficticia-\(nonce)") && !search("clave ficticia").contains("clave-ficticia-\(nonce)"))
            for (d, name) in [("down", "bajar"), ("bottom", "ir al final"), ("top", "volver arriba")] {
                try Policy.shared.checkPaused()
                step("desplazar: \(name) sin traer al frente", try c.scrollQuietly(app, ref: nil, direction: d) != nil, "")
            }
            step("no cambiar la app que tienes al frente", front() == frontBefore)
            return finish()
        } catch {
            step("completar la prueba", false, redact((error as? ToolError)?.message ?? error.localizedDescription, 200))
            return finish()
        }
    }
}
