import AppKit
import SwiftUI
import ApplicationServices

signal(SIGPIPE, SIG_IGN)

/// Prueba local del motor de navegador contra una página sintética servida en 127.0.0.1.
func selftest(_ url: String) -> Int32 {
    auditEnabled = false
    Policy.shared.alwaysURL = URL(fileURLWithPath: NSTemporaryDirectory() + "aeth-selftest-siempre-\(getpid()).json")   // nunca tus permisos reales
    let b = Browser.shared; b.headless = true
    b.profileDir = NSTemporaryDirectory() + "aeth-selftest-\(getpid())"
    var failures = 0
    func check(_ n: String, _ ok: Bool) { print("\(ok ? "PASA " : "FALLA") \(n)"); if !ok { failures += 1 } }
    func fails(_ f: () throws -> Void) -> Bool { do { try f(); return false } catch { return true } }
    func ref(_ snap: String, _ needle: String) -> String { String(snap.split(separator: "\n").first { $0.hasPrefix("b") && $0.contains(needle) }?.split(separator: " ").first ?? "b0") }
    do {
        guard URL(string: url)?.host == "127.0.0.1" else { print("selftest solo usa 127.0.0.1"); return 2 }
        _ = try b.open(URL(string: url)!)
        var s = try b.snapshot()
        check("snapshot lee el texto", s.contains("Página de prueba sintética"))
        try b.lengthen()
        let low = try b.scroll("down", ref: nil), bottom = try b.scroll("bottom", ref: nil), high = try b.scroll("top", ref: nil)
        check("desplaza la página y vuelve arriba", !low.hasPrefix("Posición 0 ") && bottom.contains("final de la página") && high.hasPrefix("Posición 0 "))
        check("lee el texto completo", try b.fullText().contains("Página de prueba sintética"))
        check("dirección inválida rechazada", fails { _ = try b.scroll("alert(1)", ref: nil) })
        let frames = (0..<30).map { CGRect(x: 0, y: CGFloat($0) * 100, width: 50, height: 20) }, view = CGRect(x: 0, y: 0, width: 800, height: 600)
        check("elige a dónde avanzar al desplazar", Computer.scrollTarget(frames, view: view, direction: "down") == 10 && Computer.scrollTarget(frames, view: view.offsetBy(dx: 0, dy: 1500), direction: "up") == 11 && Computer.scrollTarget(frames, view: view, direction: "bottom") == 29 && Computer.scrollTarget(frames, view: view, direction: "up") == nil)
        check("contraseña oculta", !s.contains("valor-ficticio"))
        _ = try b.type(ref(s, "Nombre"), "Prueba 123")
        _ = try b.click(ref(s, "Saludar"))
        s = try b.snapshot()
        check("escribir y clic cambian la página", s.contains("Hola Prueba 123"))
        check("rechaza escribir contraseña", fails { _ = try b.type(ref(s, "input:password"), "x") })
        check("rechaza referencia inyectada", fails { _ = try b.click("b1]');alert(1)//") })
        check("query reduce la salida", pageText(s, ["query": "saludar"]).count < pageText(s, [:]).count && pageText(s, ["query": "saludar"]).contains("Saludar"))
        check("recorte conserva referencias", pageText(s + String(repeating: "x", count: 100), ["max_chars": 500]).contains("--- ELEMENTOS ---"))
        check("captura PNG", try b.screenshot().count > 1000)
        check("rechaza file://", fails { _ = try Browser.checkURL("file:///etc/hosts") })
        check("rechaza sitio bloqueado", fails { _ = try Browser.checkURL("https://claude.ai/x") })
        let p = Policy.shared
        check("sin permiso permanente por defecto", !p.isAlways("agente-de-prueba", .read, "app:x", identity: "local:x:1"))
        check("Office rechaza macros", fails { _ = try Office.path("~/Documents/a.docm") })
        check("Office rechaza rutas internas", fails { _ = try Office.path("~/Library/Preferences/a.xlsx") })
        check("Office rechaza salir de la carpeta personal", fails { _ = try Office.path("~/../../etc/a.csv") })
        check("Office rechaza fórmula web", fails { try Office.excelWrite(URL(fileURLWithPath: "/dev/null"), sheet: "", cell: "A1", table: "=WEBSERVICE(\"http://x\")", create: true) })
        let dl = (try? Files.root("descargas"))?.url ?? URL(fileURLWithPath: "/tmp")
        check("archivos: no sale de la raíz", fails { _ = try Files.resolve(dl, "../Documents") })
        check("archivos: rechaza ruta absoluta y ocultos", fails { _ = try Files.resolve(dl, "/etc/hosts") } && fails { _ = try Files.resolve(dl, "a/.env") })
        check("archivos: rechaza nombres de credenciales", fails { _ = try Files.read(dl.appendingPathComponent("passwords.txt")) })
        let m = (try? Agents.compose(from: "x", "/borrar\u{1b} todo")) ?? ""
        check("mensaje entre agentes lleva marca y sin control", m.hasPrefix("[Mensaje de otro agente") && !m.unicodeScalars.contains("\u{1b}"))
        check("mensaje largo rechazado", fails { _ = try Agents.compose(from: "x", String(repeating: "a", count: 2001)) })
        check("apps de agentes siguen bloqueadas para app_*", Agents.targets.values.allSatisfy { blockedBundles.contains($0.bundle) || viewOnlyBundles.contains($0.bundle) })
        check("VS Code solo borrador y limitado a su panel", ["vscode-claude", "vscode-codex"].allSatisfy { Agents.targets[$0]?.autoSend == false && Agents.targets[$0]?.webview != nil })
        check("VS Code solo se puede ver", viewOnlyBundles.contains(vsCode) && !blockedBundles.contains(vsCode))
        let g = UserBrowsers.group(["https://a.ejemplo.com/x", "https://a.ejemplo.com/y", "chrome://settings", "http://b.test"])
        check("agrupa pestañas por dominio", g.map(\.host) == ["a.ejemplo.com", "b.test"] && g[0].tabs == 2)
        Policy.shared.setSite("bloqueado.test", allow: false)
        check("sitio bloqueado en el menú se rechaza", fails { _ = try Browser.checkURL("https://bloqueado.test/") })
        Policy.shared.setSite("bloqueado.test", allow: true)
        check("sitio desbloqueado vuelve", (try? Browser.checkURL("https://bloqueado.test/")) != nil)
        let demo = [UserBrowsers.Profile(id: "chrome/Default", name: "Ana", email: "ana@ejemplo.test", matches: ["Ana", "ana@ejemplo.test"]), UserBrowsers.Profile(id: "chrome/Profile 1", name: "Trabajo", email: "t@ejemplo.test", matches: ["Trabajo", "t@ejemplo.test"])]
        check("perfil por título de ventana", UserBrowsers.match(title: "Ana en la web - Google Chrome - Trabajo", appName: "Google Chrome", demo)?.id == "chrome/Profile 1")
        check("perfil desconocido si no coincide", UserBrowsers.match(title: "Página - Google Chrome", appName: "Google Chrome", demo) == nil)
        func pr(_ id: String, _ n: String, _ g: String) -> UserBrowsers.Profile { .init(id: id, name: n, email: "", matches: [n, g].filter { $0.count > 1 }, given: g) }
        let two = [pr("a", "Ana Luz", "Ana Luz"), pr("b", "empresa.test", "Ana Luz"), pr("c", "empresa.test", "")]
        func ids(_ t: String) -> [String] { switch UserBrowsers.resolve(title: t, appName: "Google Chrome", two) { case .one(let p): return [p.id]; case .several(let l): return l.map(\.id); case .unknown: return [] } }
        check("nombre repetido: posibles ambos, preferido el exacto", ids("x - Google Chrome - Ana Luz") == ["a", "b"] && UserBrowsers.match(title: "x - Google Chrome - Ana Luz", appName: "Google Chrome", two)?.id == "a")
        check("rótulo compuesto identifica uno", ids("x - Google Chrome – Ana Luz (empresa.test)") == ["b"])
        check("sin etiqueta conocida", ids("x - Google Chrome - Otro") == [])
        check("lectura por tramos", Computer.page(String(repeating: "a", count: 500), offset: 0, max: 200).contains("offset=200") && Computer.page("hola", offset: 0, max: 200).hasSuffix("hola"))
        check("el resplandor aguanta la pausa entre solicitudes", !Glow.finished(idle: 20, paused: false) && !Glow.finished(idle: nil, paused: false) && Glow.finished(idle: 31, paused: false) && Glow.finished(idle: nil, paused: true))
        let t1 = Activity.shared.begin(session: "x", client: "a", label: "demo")
        check("tarea declarada mantiene la actividad", Activity.shared.snapshot().busy && Activity.shared.end(session: "otra", id: t1) == 0 && Activity.shared.end(session: "x", id: t1) == 1 && !Activity.shared.snapshot().busy)
        _ = Activity.shared.begin(session: "x", client: "a", label: "")
        check("tarea sin señales caduca", Activity.shared.snapshot(now: Date().addingTimeInterval(Activity.silence - 5)).busy && !Activity.shared.snapshot(now: Date().addingTimeInterval(Activity.silence + 5)).busy)
        check("botón de perfil identifica ventana sin título", UserBrowsers.avatar(["Atrás", "Ana Luz (empresa.test)"], two) == "Ana Luz (empresa.test)" && UserBrowsers.avatar(["Atrás", "Ana Luz", "empresa.test"], two) == nil && UserBrowsers.avatar(["Atrás"], two) == nil)
        check("búsqueda de pestaña por sitio", UserBrowsers.sameSite("https://app.sitio.test/x?p=1", host: "sitio.test", contains: "", title: "") && !UserBrowsers.sameSite("https://otrositio.test/", host: "sitio.test", contains: "", title: "") && UserBrowsers.sameSite("https://sitio.test/a", host: "sitio.test", contains: "calendario", title: "Mi Calendario"))
        check("misma dirección ignora barra final y ancla", UserBrowsers.sameAddress("https://a.test/x/#y", "https://A.test/x") && !UserBrowsers.sameAddress("https://a.test/x", "https://a.test/z"))
        func em(_ s: String) -> Bool { Computer.embeddable(URL(string: s)!) }
        check("marcos de editor legibles", em("blob:https://blog.sitio.test/1234") && em("about:srcdoc") && !em("blob:https://claude.ai/1") && !em("data:text/html,x") && !em("file:///etc/hosts"))
        Hooks.apply(event: "UserPromptSubmit", key: "abc"); Hooks.apply(event: "PreToolUse", key: "abc")
        let one = Activity.shared.snapshot().tasks.filter { $0.session == "claude:abc" }.count
        Hooks.apply(event: "Stop", key: "abc")
        check("ganchos de Claude abren y cierran una tarea", one == 1 && !Activity.shared.snapshot().tasks.contains { $0.session == "claude:abc" })
        check("etiqueta limpia y búsqueda por nombre o id", Labels.clean(" Blog\nX ") == "BlogX" && Labels.matches(two[0], "A") && Labels.matches(two[0], "ana luz"))
        func site(_ l: [String]) -> String? { (try? Computer.site(of: l.map { URL(string: $0)! })) ?? nil }
        check("lo interno no detiene la página", site(["chrome://omnibox-popup.top-chrome/", "https://sub.sitio.test/exportar", "chrome-extension://abc/panel.html"]) == "sub.sitio.test" && site(["chrome://newtab/"]) == nil && site(["blob:https://sub.sitio.test/x"]) == "sub.sitio.test")
        check("sitio bloqueado sigue deteniendo", fails { _ = try Computer.site(of: [URL(string: "https://sitio.test/")!, URL(string: "https://claude.ai/x")!]) })
        check("completa direcciones sin esquema", Browser.complete("sub.dominio.test/exportar?x=1") == "https://sub.dominio.test/exportar?x=1" && Browser.complete("javascript:alert(1)") == "javascript:alert(1)" && Browser.complete("file:///etc") == "file:///etc")
        check("nombres legibles", friendlyAgent("Hermes - hermes-agent") == "Hermes" && friendlyAgent("VS Code - codex-mcp-client") == "Codex (GPT) en VS Code" && friendlyAgent("otra - mi-bot") == "mi-bot")
        Policy.shared.stop(agent: "x - prueba", true); let was = Policy.shared.isStopped("x - prueba"); Policy.shared.stop(agent: "x - prueba", false)
        check("detener y reactivar un agente", was && !Policy.shared.isStopped("x - prueba"))
        let area = NSSize(width: 1000, height: 700), chip = NSSize(width: 120, height: 27)
        check("esquinas del distintivo", Corner.bottomLeft.origin(window: area, chip: chip) == NSPoint(x: 12, y: 12) && Corner.topRight.origin(window: area, chip: chip) == NSPoint(x: 868, y: 577) && Corner.topLeft.origin(window: NSSize(width: 60, height: 50), chip: chip).y == 0)
        check("distintivo solo en uso", Overlay.visible(.always, busy: false) && Overlay.visible(.inUse, busy: true) && !Overlay.visible(.inUse, busy: false))
        // 0.94.0 · búsqueda
        let rows = ["AXHeading Entradas ", "AXLink Editar entrada ", "AXStaticText  Publicar el 07 de diciembre · Programada", "AXButton Opciones de publicación ", "AXStaticText  " + String(repeating: "texto largo ", count: 15) + "conclusión", "AXStaticText  Bloque: Párrafo Ñandú"]
        let marks = [true, true, false, true, false, false]
        func found(_ q: String) -> (String, [Int]) { let r = Search.pick(rows, outline: marks, query: q); return (r.mode.rawValue, r.indices) }
        check("búsqueda: varias palabras sin orden", found("publicar programada") == ("todas", [2]) && found("07 diciembre") == ("todas", [2]))
        check("búsqueda: sin acentos ni mayúsculas", found("PUBLICACION") == ("todas", [3]) && found("nandu") == ("todas", [5]))
        check("búsqueda: parcial y esquema, nunca vacía", found("editar diciembre") == ("cualquiera", [1, 2]) && found("de xyzzy") == ("esquema", [0, 1, 3]) && found("").1.count == rows.count)
        check("búsqueda: muestra lo que está más allá del recorte", Search.snippet(rows[4], query: "conclusion").contains("conclusión"))
        // 0.94.0 · respuestas y registro
        let need = ErrorKind.needs(reason: "referencia", next: "app_tree")
        check("lo que falta no es error hasta repetirse", !Reply.render("x", need, repeats: 1).isError && Reply.render("x", need, repeats: 3).isError && Reply.render("x", .denied, repeats: 1).isError && Reply.render("x", .failure, repeats: 1).isError)
        let clean = redact("escribir a ana@ejemplo.test en https://a.test/x?token=abcdef\nfin", 200)
        check("registro sin correos ni parámetros", !clean.contains("ana@") && !clean.contains("abcdef") && !clean.contains("\n"))
        check("título: distingue sin respuesta de sin título", Computer.settle([{ nil }, { "T" }]) == ("T", false) && Computer.settle([{ nil }, { nil }]) == ("", true) && Computer.settle([{ "" }]) == ("", false))
        // 0.94.0 · teclado
        check("fn+flecha se entiende", Computer.canonicalKey("fn+down").key == "pagedown" && Computer.canonicalKey("fn+up").key == "pageup")
        func perms(_ l: [String]) -> [[String]] { l.count < 2 ? [l] : l.indices.flatMap { i in perms(Array(l[..<i] + l[(i + 1)...])).map { [l[i]] + $0 } } }
        check("atajos bloqueados en cualquier orden", ["cmd+alt+i", "cmd+shift+c", "cmd+alt+shift+i", "cmd+q"].allSatisfy { perms($0.split(separator: "+").map(String.init)).allSatisfy { Computer.blockedInBrowser($0.joined(separator: "+")) } } && Computer.blockedInBrowser("option+command+j") && !Computer.blockedInBrowser("cmd+alt+shift+m") && !Computer.blockedInBrowser("cmd+a"))
        check("direcciones peligrosas", Computer.dangerousAddress("  JavaScript:alert(1)") && Computer.dangerousAddress("data:text/html,x") && !Computer.dangerousAddress("https://a.test/javascript:"))
        // 0.94.0 · sitios
        func blocked(_ u: String) -> Bool { fails { _ = try Browser.checkURL(u) } }
        check("modelos bloqueados con variantes", ["https://claude.ai./x", "https://CLAUDE.AI/x", "https://a.claude.ai/x", "https://gemini.google.com/app", "https://x.com/i/grok", "https://github.com/copilot/c/1", "https://www.huggingface.co/chat"].allSatisfy(blocked))
        check("sin bloquear de más", !["https://noclaude.ai/", "https://x.com/home", "https://github.com/copilotx", "https://google.com/"].contains(where: blocked))
        Policy.shared.setSite("bloqueado.test", allow: false)
        check("bloqueo del usuario cubre subdominios", blocked("https://a.bloqueado.test/") && blocked("https://bloqueado.test./"))
        Policy.shared.setSite("bloqueado.test", allow: true)
        check("pedir una pestaña exige un sitio concreto", Browser.specific("sitio.test") && Browser.specific("blog.sitio.com.mx") && Browser.specific("localhost") && !Browser.specific("com") && !Browser.specific("com.mx") && !Browser.specific("co.uk"))
        check("apps instaladas desde Chrome y otras terminales bloqueadas", isBlocked("com.google.Chrome.app.abcdef") && isBlocked("org.alacritty") && isBlocked("com.openai.atlas") && viewOnlyBundles.contains("com.microsoft.VSCodeInsiders") && !isBlocked("com.apple.TextEdit"))
        // 0.94.0 · identidad
        let signed = CodeInfo(identifier: "com.ejemplo.agente", team: "ABC123", cdhash: "11", valid: true), local = CodeInfo(identifier: "py", team: nil, cdhash: "22", valid: true)
        func key(_ n: String, _ c: CodeInfo?, _ a: [String] = []) -> String? { Identity.key(launcherName: n, launcher: c, args: a, host: nil) }
        check("sin firma válida o con shell no hay «siempre»", key("zsh", signed) == nil && key("agente", nil) == nil && key("agente", CodeInfo(identifier: "x", team: nil, cdhash: "1", valid: false)) == nil)
        check("un intérprete cuenta también lo que ejecuta", key("python3.14", local, ["py", "-c", "a"]) != key("python3.14", local, ["py", "-c", "b"]) && key("python3.14", local, ["py", "-c", "a"]) == key("python3.14", local, ["py", "-c", "a"]) && key("agente", signed, ["x"]) == "ABC123:com.ejemplo.agente" && Identity.key(launcherName: "a", launcher: CodeInfo(identifier: "a|b", team: "T", cdhash: "", valid: true), args: [], host: signed)?.contains("|") == false)
        check("permiso antiguo sin identidad ya no vale", describeGrant("hermes-agent|VER|app:com.ejemplo", profile: { _ in "" }).agent.contains("ya no vale") && !p.isAlways("hermes-agent", .read, "app:com.ejemplo", identity: nil))
        var anon = "x"
        func rpc(_ s: String, _ m: String, _ params: JSON) -> JSON { handleRPC(["id": 1, "method": m, "params": params], session: s, client: &anon) ?? [:] }
        let early = rpc("st1", "tools/call", ["name": "status"])
        let first = rpc("st1", "initialize", ["clientInfo": ["name": "uno"]]), again = rpc("st1", "initialize", ["clientInfo": ["name": "dos"]])
        check("initialize obligatorio y único", early["error"] != nil && first["result"] != nil && again["error"] != nil && SessionApps.name("st1") == "uno")
        SessionApps.forget("st1")
        Hooks.apply(event: "PreToolUse", key: "tope0")
        for i in 1..<30 { Hooks.apply(event: "PreToolUse", key: "tope\(i)") }
        check("tope de marcas de ganchos", Activity.shared.snapshot().tasks.filter { $0.session.hasPrefix("claude:") }.count <= 12)
        for i in 0..<30 { Hooks.apply(event: "Stop", key: "tope\(i)") }
        // 0.94.0 · página de la prueba guiada
        let g94 = try GuidedTest.serve("0a1b2c3d"); _ = try b.open(g94.url)
        let gtext = try b.fullText(); g94.stop()
        check("la página de la prueba guiada se sirve y se lee", gtext.contains("FIN-DE-PAGINA-0a1b2c3d") && gtext.contains("07 de diciembre") && !gtext.contains("clave-ficticia-0a1b2c3d"))
        // 0.95.0 · aplicaciones
        let fake = "com.ejemplo.prueba-apps", target = "app:com.ejemplo.prueba-apps"
        func refused(_ access: Access, _ s: String = "ap1", _ c: String = "cliente-prueba") -> Bool { fails { try p.require(s, client: c, access, target: target, label: "x") } }
        check("restricciones por app", Policy.appRefusal(mode: .closed, agentBlocked: false, access: .read) != nil && Policy.appRefusal(mode: .view, agentBlocked: false, access: .act) != nil && Policy.appRefusal(mode: .view, agentBlocked: false, access: .read) == nil && Policy.appRefusal(mode: .ask, agentBlocked: true, access: .read) != nil && Policy.appRefusal(mode: .ask, agentBlocked: false, access: .act) == nil)
        Peers.set("ap1", Peer(permit: "local:x:1"))
        check("sin identidad no se recuerda desde ajustes", !p.setAppRule("cliente-prueba", fake, identity: nil, .control) && p.appRule("cliente-prueba", fake, identity: nil) == .ask)
        let set = p.setAppRule("cliente-prueba", fake, identity: "local:x:1", .control)
        check("controlar siempre desde ajustes vale solo para esa aplicación", set && !refused(.act) && !refused(.read) && p.appRule("cliente-prueba", fake, identity: "local:x:1") == .control && p.appRule("cliente-prueba", fake, identity: "local:otro:2") == .ask && p.appRule("otro", fake, identity: "local:x:1") == .ask)
        p.setAppMode(fake, .view)
        check("solo ver pesa más que un permiso anterior", refused(.act) && !refused(.read))
        p.toggleAppClosed(fake)
        check("cerrada niega todo", refused(.read) && refused(.act) && fails { try Computer.shared.ensureAllowed(fake, "x") })
        p.toggleAppClosed(fake)
        check("reabrir devuelve lo que había", p.appMode(fake) == .view)
        p.setAppMode(fake, .ask)
        p.setAppRule("cliente-prueba", fake, identity: "local:x:1", .blocked)
        check("bloquear a un agente borra su permiso y no toca a otros", refused(.read) && !p.isAlways("cliente-prueba", .read, target, identity: "local:x:1") && !p.appBlocked("otro", fake) && p.appsWithDecision().contains(fake) && AppScan.agents(fake, connected: []).map(\.rule) == [.blocked])
        p.setAppRule("cliente-prueba", fake, identity: "local:x:1", .ask); Peers.forget("ap1")
        check("quitar la regla deja la app como estaba", !p.appBlocked("cliente-prueba", fake) && !p.appsWithDecision().contains(fake) && AppScan.agents(fake, connected: [("cliente-prueba", nil)]).map(\.rule) == [.ask])
        check("controlar siempre no aplica a apps de solo ver", !p.setAppRule("cliente-prueba", vsCode, identity: "local:x:1", .control))
        var kept = UserDefaults.standard.dictionary(forKey: "appsModoAntes") ?? [:]; kept[fake] = nil; UserDefaults.standard.set(kept, forKey: "appsModoAntes")
        let demoApp = AppRow(id: fake, name: "x", mode: .closed, viewOnly: false, windows: ["a", "b"], running: true, agents: [])
        check("resumen de apps en una línea", appSummary(demoApp) == "2 ventanas · cerrada a los agentes" && appsSummary([demoApp]) == "1 abierta · 1 cerrada")
        let grant = describeGrant("hermes-agent|CONTROLAR|sitio:chrome:blog.sitio.test#chrome/Profile 3|local:x:1", profile: { _ in "Blog" })
        check("permiso permanente en palabras", grant.agent == "Hermes" && grant.level == "Controlar" && grant.what == "blog.sitio.test en Google Chrome · perfil Blog" && describeGrant("x|VER|files:icloud").what == "archivos de iCloud")
        let lines = History.parse("{\"ts\":\"2026-01-02T03:04:05Z\",\"session\":\"A\",\"tool\":\"app_tree\",\"target\":\"x\",\"outcome\":\"error: demo\",\"app\":\"Hermes - hermes-agent\"}\nbasura\n{\"ts\":\"2026-01-02T03:04:06Z\",\"session\":\"menu\",\"tool\":\"ruta\",\"target\":\"a>b\",\"outcome\":\"activada\"}")
        check("registro legible y problemas", lines.count == 2 && lines[0].app == "Hermes" && lines[0].action == "Leer app" && lines[0].problem && lines[1].app == "Tú" && !lines[1].problem)
        check("ningún aviso dura menos de 15 segundos", Toast.lifetime(3) == 15 && Toast.lifetime(40) == 40 && Toast.minimum >= 15)
        let now = Date()
        _ = Activity.shared.begin(session: "y", client: "a", label: "", until: now.addingTimeInterval(3 * 3600))
        check("tarea larga vive hasta su hora aunque calle", Activity.shared.snapshot(now: now.addingTimeInterval(2 * 3600)).busy && Activity.shared.longRun(session: "y") != nil && Activity.shared.longRun(session: "z") == nil && !Activity.shared.snapshot(now: now.addingTimeInterval(3 * 3600 + 5)).busy)
        check("permisos solo se alargan durante la tarea larga", Policy.alive(idle: 7200, age: 7200, usedInLong: false, longActive: true) && !Policy.alive(idle: 10, age: 10, usedInLong: true, longActive: false) && !Policy.alive(idle: 16 * 60, age: 20 * 60, usedInLong: false, longActive: false) && Policy.alive(idle: 60, age: 600, usedInLong: false, longActive: false))
        check("horas de tarea larga acotadas", Policy.longHours(24) == 8 && Policy.longHours(0.01) == 0.5 && Policy.longHours(3) == 3)
        check("mantener despierto solo con trabajo y energía", Awake.shouldHold(enabled: true, working: true, ac: true, battery: nil, allowBattery: false) && !Awake.shouldHold(enabled: true, working: false, ac: true, battery: 90, allowBattery: true) && !Awake.shouldHold(enabled: true, working: true, ac: false, battery: 90, allowBattery: false) && !Awake.shouldHold(enabled: true, working: true, ac: false, battery: 15, allowBattery: true) && !Awake.shouldHold(enabled: false, working: true, ac: true, battery: 90, allowBattery: true))
        func prow(_ on: Bool) -> ProfileRow { ProfileRow(id: UUID().uuidString, name: "p", email: "", color: .gray, allowed: on, windows: 1) }
        check("navegadores compactos en una línea", browserSummary(BrowserRow(id: "c", name: "C", allowed: true, profiles: [prow(true), prow(true), prow(false)])) == "2 perfiles permitidos · 1 bloqueado" && browserSummary(BrowserRow(id: "s", name: "S", allowed: true, profiles: [])) == "permitido" && browserSummary(BrowserRow(id: "c", name: "C", allowed: false, profiles: [prow(true)])) == "cerrado a los agentes")
        let base = Data("{\"preferences\":{\"a\":1},\"mcpServers\":{\"otro\":{\"command\":\"x\"}}}".utf8)
        func obj(_ d: Data) -> JSON { (try? JSONSerialization.jsonObject(with: d)) as? JSON ?? [:] }
        let added = (try? Clients.addJSON(base, root: "mcpServers", typed: false)) ?? Data()
        let servers = obj(added)["mcpServers"] as? JSON ?? [:]
        let removed = obj((try? Clients.removeJSON(added, root: "mcpServers")) ?? Data())
        check("conectar un cliente conserva lo demás", obj(added)["preferences"] != nil && servers.count == 2 && (removed["mcpServers"] as? JSON)?.count == 1 && removed["preferences"] != nil && obj((try? Clients.addJSON(nil, root: "servers", typed: true)) ?? Data())["servers"] != nil)
        check("no pisa archivos raros ni otro servidor", fails { _ = try Clients.addJSON(Data("// comentario\n{}".utf8), root: "mcpServers", typed: false) } && fails { _ = try Clients.addJSON(Data("{\"mcpServers\":{\"aeth\":{\"command\":\"otra-cosa\"}}}".utf8), root: "mcpServers", typed: false) })
        let toml = "model = \"x\"\n\n[mcp_servers.otro]\ncommand = \"y\"\n"
        let with = (try? Clients.addTOML(toml)) ?? ""
        check("configuración TOML se añade y se quita", with.contains("[mcp_servers.aeth]") && (try? Clients.addTOML(with)) == with && !Clients.removeTOML(with).contains("aeth") && Clients.removeTOML(with).contains("[mcp_servers.otro]"))
        check("apps de modelos nuevas no se controlan", fails { try Computer.shared.ensureAllowed("ai.elementlabs.lmstudio", "LM Studio") })
        let stage = NSRect(x: 0, y: 0, width: 900, height: 700)
        check("captura fuera del fondo no revienta", captureArea(NSRect(x: 3000, y: 100, width: 400, height: 400), stage) == nil && captureArea(NSRect(x: 100, y: 100, width: 100, height: 100), stage) == NSRect(x: 76, y: 76, width: 148, height: 148))
        check("se ve desde qué aplicación corre cada agente", friendlyAgent("Claude escritorio - claude-code") == "Claude Code en Claude" && friendlyAgent("VS Code - claude-code") == "Claude Code en VS Code" && friendlyAgent("ChatGPT - codex-mcp-client") == "Codex (GPT) en ChatGPT" && friendlyAgent("Hermes - hermes-agent") == "Hermes" && origin("otra - claude-code").app == nil)
        check("reconoce terminal y editores", hostLabel(["/bin/zsh", "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"]) == "Terminal" && hostLabel(["/Applications/Antigravity.app/Contents/Frameworks/Antigravity Code Helper"]) == "Antigravity" && hostLabel(["/Applications/ChatGPT Classic.app/Contents/MacOS/x"]) == "ChatGPT Classic")
        Hooks.apply(event: "PreToolUse", key: "desde", host: "VS Code", project: "/Users/x/Proyectos/Demo")
        check("distingue conversaciones por su proyecto", Activity.shared.snapshot().tasks.contains { $0.session == "claude:desde" && $0.label == "Demo" } && projectName(nil) == "")
        check("los ganchos dicen desde dónde corre Claude Code", Activity.shared.snapshot().tasks.contains { $0.session == "claude:desde" && friendlyAgent($0.client) == "Claude Code en VS Code" })
        Hooks.apply(event: "Stop", key: "desde")
        check("distingue copias automatizadas", UserBrowsers.isAutomation(["x", "--headless=new"]) && !UserBrowsers.isAutomation(["x", "--restart"]))
        check("reconoce quién envía", Agents.sender("codex-mcp-client") == "gpt" && Agents.sender("hermes-agent") == "hermes" && Agents.sender("otro") == nil)
        check("VS Code es su propia familia en las rutas", Agents.familyOf("vscode-codex") == "vscode" && Agents.familyOf("vscode-claude") == "vscode" && Agents.sender("Visual Studio Code") == "vscode")
        let id = Activity.shared.start("a", "t"); let busy = Activity.shared.snapshot().busy; Activity.shared.finish(id, ok: true)
        check("actividad cuenta inicio y fin", busy && !Activity.shared.snapshot().busy && Activity.shared.snapshot().done >= 1)
        let me = Usage.processes()
        check("mide CPU y RAM del proceso", Usage.classify(me, app: getpid()).app.kb > 1000)
        check("identifica la app que lanza el puente", hostLabel(["/Users/x/.vscode/extensions/a/claude"]) == "VS Code" && hostLabel(["/Users/x/.hermes/tools/python3"]) == "Hermes" && hostLabel(["/bin/zsh"]) == "otra")
        SessionApps.set("s1", host: "VS Code", client: "claude/../code")
        check("nombre de registro sin rutas", !SessionApps.name("s1").contains("/") && !SessionApps.name("s1").contains("."))
        check("claude solo borrador", Agents.targets["claude"]?.autoSend == false)
        check("rechaza app bloqueada", fails { try Computer.shared.ensureAllowed("com.apple.Terminal", "Terminal") })
    } catch { print("FALLA \((error as? ToolError)?.message ?? "\(error)")"); failures += 1 }
    b.close(); try? FileManager.default.removeItem(atPath: b.profileDir)
    print("fallas: \(failures)")
    return failures == 0 ? 0 : 1
}

/// Zona a capturar: la ventana con margen, sin salirse del fondo de ejemplo. nil si quedó fuera.
func captureArea(_ window: NSRect, _ stage: NSRect) -> NSRect? {
    let r = window.insetBy(dx: -24, dy: -24).intersection(stage)
    return r.isNull || r.isEmpty ? nil : r
}

func demoApps() -> [AppRow] {
    func agent(_ c: String, _ id: String?, _ on: Bool, _ rule: AppRule) -> AppAgent { AppAgent(client: c, identity: id, connected: on, rule: rule) }
    return [AppRow(id: "com.apple.TextEdit", name: "TextEdit", mode: .ask, viewOnly: false, windows: ["Notas de ejemplo.rtf", "Borrador.txt"], running: true, agents: [agent("hermes-agent", "local:x", true, .view), agent("codex-mcp-client", nil, true, .ask)]),
            AppRow(id: "com.apple.mail", name: "Mail", mode: .closed, viewOnly: false, windows: ["Bandeja de ejemplo"], running: true, agents: []),
            AppRow(id: "com.apple.Notes", name: "Notas", mode: .view, viewOnly: false, windows: [], running: true, agents: [])]
}

/// Revisa la disposición dibujando las vistas fuera de la pantalla: no captura nada ni necesita permisos. El cristal no se aprecia.
func layout(_ dir: String) -> Int32 {
    auditEnabled = false
    _ = NSApplication.shared; NSApp.setActivationPolicy(.prohibited); NSApp.appearance = NSAppearance(named: .aqua)
    func draw<V: View>(_ view: V, _ size: NSSize, _ name: String) {
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let h = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .top).background(Color.white))
        w.contentView = h; h.frame = NSRect(origin: .zero, size: size); h.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return }
        h.cacheDisplay(in: h.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }
    let s = SettingsModel(live: false); s.tab = "Aplicaciones"; s.apps = demoApps(); s.lockedApps = ["Terminal", "Ajustes del Sistema"]; s.appsScanned = true; s.openApps = ["com.apple.TextEdit"]
    draw(SettingsView(model: s), NSSize(width: 780, height: 760), "aplicaciones.png")
    let m = PanelModel(); m.scanned = true; m.apps = demoApps(); m.appsExpanded = true
    draw(PanelView(model: m), NSSize(width: 372, height: 520), "panel-apps.png")
    print("maqueta en \(dir)"); return 0
}

/// Dibuja el panel y el diálogo con datos de ejemplo a PNG, para revisar el diseño sin permisos ni datos reales.
func preview(_ dir: String) -> Int32 {
    auditEnabled = false
    _ = NSApplication.shared; NSApp.setActivationPolicy(.accessory)
    if ProcessInfo.processInfo.environment["AETH_CLARO"] != nil { NSApp.appearance = NSAppearance(named: .aqua) }
    let screen = NSScreen.screens.first!.frame, stage = NSRect(x: screen.midX - 470, y: screen.midY - 350, width: 940, height: 700)
    let back = NSWindow(contentRect: stage, styleMask: [.borderless], backing: .buffered, defer: false)
    back.isReleasedWhenClosed = false; back.level = .floating; back.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    back.contentView = NSHostingView(rootView: Backdrop()); back.orderFrontRegardless()
    func grab(_ name: String, _ f: NSRect) {
        guard let r = captureArea(f, stage) else { print("\(name): la ventana quedó fuera del fondo de ejemplo; no se capturó"); return }
        let top = screen.height - r.maxY
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-R\(Int(r.minX)),\(Int(top)),\(Int(r.width)),\(Int(r.height))", dir + "/" + name]; try? p.run(); p.waitUntilExit()
    }
    func shot(_ w: NSWindow, _ name: String) {
        w.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1); w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.setFrameOrigin(NSPoint(x: stage.midX - w.frame.width / 2, y: stage.midY - w.frame.height / 2))
        w.makeKeyAndOrderFront(nil); w.orderFrontRegardless(); NSApp.activate(ignoringOtherApps: true)
        RunLoop.main.run(until: Date().addingTimeInterval(1.4)); grab(name, w.frame); w.orderOut(nil)
    }
    let m = PanelModel(); m.scanned = true; m.apps = demoApps(); m.appsExpanded = true
    m.agents = [AgentRow(id: "a", name: "Hermes en Blog", detail: "3 min · revisar entradas · última solicitud hace 12 s", working: true, stopped: false, external: false, from: origin("Hermes - hermes-agent")),
                AgentRow(id: "b", name: "Claude Code", detail: "1 min", working: true, stopped: false, external: true, from: origin("VS Code - claude-code"), project: "proyecto-demo")]
    func p(_ id: String, _ n: String, _ c: Color, _ on: Bool, _ w: Int) -> ProfileRow { ProfileRow(id: id, name: n, email: "correo@ejemplo.test", color: c, allowed: on, windows: w) }
    m.browsers = [BrowserRow(id: "c", name: "Google Chrome", allowed: true, profiles: [p("1", "Blog", Brand.gold, true, 1), p("2", "Oficina", .blue, true, 2), p("3", "Personal", .gray, false, 0)])]
    m.expanded = false; m.connected = [ConnectedAgent(id: "Codex (GPT) en ChatGPT", apps: ["ChatGPT - codex-mcp-client"]), ConnectedAgent(id: "Claude Code en Claude", apps: ["Claude escritorio - claude-code"])]
    let anchor = back.contentView!, pop = NSPopover(), host = NSHostingController(rootView: PanelView(model: m)); host.sizingOptions = [.preferredContentSize]
    pop.contentViewController = host; pop.animates = false
    pop.show(relativeTo: NSRect(x: stage.width / 2, y: stage.height - 30, width: 1, height: 1), of: anchor, preferredEdge: .minY)
    NSApp.activate(ignoringOtherApps: true); RunLoop.main.run(until: Date().addingTimeInterval(1.4))
    if let w = host.view.window { w.makeKey(); w.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1); RunLoop.main.run(until: Date().addingTimeInterval(0.4)); grab("panel.png", w.frame)
        m.expanded = true; RunLoop.main.run(until: Date().addingTimeInterval(0.9)); grab("panel-abierto.png", w.frame) }
    pop.performClose(nil)
    // El diálogo se prueba como en la app: en modo modal, con datos de ejemplo; no concede nada.
    let modalShot = Timer(timeInterval: 2.2, repeats: false) { _ in
        if let w = NSApp.modalWindow {   // el diálogo sale donde está el puntero: se trae al fondo de ejemplo
            w.setFrameOrigin(NSPoint(x: stage.midX - w.frame.width / 2, y: stage.midY - w.frame.height / 2)); usleep(500_000); grab("permiso.png", w.frame) }
        NSApp.abortModal()
    }
    RunLoop.main.add(modalShot, forMode: .modalPanel)
    back.level = .floating
    let answer = Ask.run(Question(client: "Hermes (ejemplo)", access: .act, main: "blog.ejemplo.com", detail: "Google Chrome con tus sesiones · perfil Blog", color: .systemOrange, verified: "com.ejemplo.agente (equipo ABC123)"))
    print("diálogo de ejemplo cerrado con: \(answer)")
    Toast.shared.show(title: "Aethryon espera tu permiso", detail: "Hermes (ejemplo) quiere controlar blog.ejemplo.com", seconds: nil, action: ("Ver solicitud", {}))
    RunLoop.main.run(until: Date().addingTimeInterval(1.2))
    if let t = Toast.shared.window { t.setFrameOrigin(NSPoint(x: stage.midX - t.frame.width / 2, y: stage.midY - t.frame.height / 2)); RunLoop.main.run(until: Date().addingTimeInterval(0.6)); grab("aviso.png", t.frame) }
    Toast.shared.close(animated: false)
    let s = SettingsModel(live: false); s.scanned = true; s.loginOn = true; s.loginText = "activado"; s.noticesState = "permitidas"
    s.apps = demoApps(); s.lockedApps = ["Terminal", "Ajustes del Sistema"]; s.appsScanned = true; s.openApps = ["com.apple.TextEdit"]
    s.browsers = [BrowserRow(id: "c", name: "Google Chrome", allowed: true, profiles: [
        ProfileRow(id: "1", name: "Blog", email: "correo@ejemplo.test", color: Brand.gold, allowed: true, windows: 1, base: "Perfil 1", custom: "Blog", colorKey: "dorado"),
        ProfileRow(id: "2", name: "Perfil 2", email: "otro@ejemplo.test", color: .blue, allowed: false, windows: 0, base: "Perfil 2", custom: "", colorKey: "azul")])]
    s.sites = ["c": [SiteRow(host: "blog.ejemplo.com", tabs: 2, allowed: true)]]
    s.routes = ["hermes>claude", "claude>gpt"]
    func demoClient(_ id: String, _ on: Bool, _ live: Bool) -> ClientState { ClientState(app: Clients.catalog.first { $0.id == id }!, configured: on, connected: live) }
    s.clients = [demoClient("hermes", true, true), demoClient("claude-desktop", false, false), demoClient("codex", true, false), demoClient("antigravity", false, false), demoClient("ollama", false, false)]
    s.grants = [describeGrant("hermes-agent|CONTROLAR|sitio:chrome:blog.ejemplo.com#chrome/x", profile: { _ in "Blog" }), describeGrant("codex-mcp-client|VER|files:icloud|local:x:1")]
    s.guided = "Prueba guiada (datos de ejemplo)\n\nPASA  abrir la página de prueba en Google Chrome\nPASA  buscar varias palabras\n\nResultado: todos los pasos pasaron."
    s.counters = "0 en curso · 0 en espera · 2 conexiones · 14 atendidas (1 con error)"; s.usage = ["Total: CPU 0.4 % · RAM 96 MB (0.6 % del equipo)", "   Driver: CPU 0.4 % · RAM 72 MB"]
    s.report = "Aethryon Driver (datos de ejemplo)\nAccesibilidad: concedido"
    func le(_ i: Int, _ app: String, _ action: String, _ target: String, _ outcome: String) -> LogEntry { LogEntry(id: i, date: Date(timeIntervalSince1970: 1_800_000_000 - Double(i * 40)), app: app, action: action, target: target, outcome: outcome) }
    s.history = [le(0, "Hermes", "Leer app", "com.google.Chrome", "ok"), le(1, "Hermes", "Escribir", "com.google.Chrome", "error: La ventana elegida ya no existe (ejemplo)."), le(2, "Tú", "Ruta de envío", "hermes>claude", "activada")]
    s.logs = [LogItem(id: URL(fileURLWithPath: "/tmp/ejemplo.log"), name: "Hermes - ejemplo", when: "02/12 23:00")]
    for (i, t) in SettingsModel.tabs.enumerated() {
        s.tab = t.name
        shot(SettingsController.window(SettingsView(model: s)), "ajustes-\(i + 1).png")
    }
    shot(Ask.longPanel(client: "Hermes (ejemplo)", hours: 4, until: Date().addingTimeInterval(4 * 3600), label: "Ordenar los archivos del proyecto de ejemplo", battery: false) { _ in }, "tarea-larga.png")
    let msg = Ask.glassPanel(SendView(client: "Hermes", target: "ChatGPT", send: true, text: "[Mensaje de otro agente (Hermes) vía Aethryon Driver.]\nTexto de ejemplo para revisar antes de enviar.", seconds: 60) { _ in })
    shot(msg, "mensaje.png")
    let demo = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 420), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    demo.isReleasedWhenClosed = false; demo.isOpaque = false; demo.backgroundColor = .clear
    let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 420))
    for (i, c) in Corner.allCases.enumerated() {
        let v = BadgeView(frame: NSRect(x: CGFloat(i % 2) * 360 + 8, y: CGFloat(1 - i / 2) * 210 + 8, width: 344, height: 194))
        canvas.addSubview(v); v.update(text: "Blog · Hermes", color: .systemOrange, busy: i % 2 == 1, corner: c, compact: i == 2, animated: false)
    }
    demo.contentView = canvas; shot(demo, "distintivos.png")
    back.orderOut(nil)
    print("vista previa en \(dir)"); return 0
}

/// Fondo de ejemplo para ver el cristal sin mostrar nada tuyo.
struct Backdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.97, green: 0.97, blue: 0.96), Brand.mid, Brand.deep], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Brand.gold).frame(width: 220, height: 220).offset(x: -190, y: 90)
            Circle().fill(Brand.teal).frame(width: 320, height: 320).offset(x: 220, y: -130)
            VStack(spacing: 22) { ForEach(0..<9, id: \.self) { i in Capsule().fill(Color.white.opacity(0.35)).frame(width: i % 2 == 0 ? 720 : 540, height: 12) } }
        }
    }
}

let argv = CommandLine.arguments
switch argv.count > 1 ? argv[1] : "serve" {
case "mcp":
    let exe = URL(fileURLWithPath: argv[0]).resolvingSymlinksInPath()
    runProxy(bundle: exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path)
case "selftest": exit(selftest(argv.count > 2 ? argv[2] : ""))
case "version": print(appVersion)
case "clients":   // agentes y modelos instalados, y si su configuración ya menciona el driver
    for c in Clients.detect() { print("\(c.app.name): \({ if case .unsupported = c.app.setup { return "sin conexión directa" }; return c.configured ? "configurado" : "sin configurar" }() as String)") }
    exit(0)
case "layout": exit(layout(argv.count > 2 ? argv[2] : NSTemporaryDirectory()))
case "preview": exit(preview(argv.count > 2 ? argv[2] : NSTemporaryDirectory()))
case "busy":   // 0 = libre; 1 = hay trabajo de agentes en curso
    let own = ProcessInfo.processInfo.environment["CLAUDE_CODE_SESSION_ID"]
    let r = askApp("aethryon/busy", own.map { ["except": $0] } ?? [:], wait: true)?["result"] as? JSON ?? [:]
    let running = r["running"] as? Int ?? 0, tasks = r["tasks"] as? Int ?? 0, asking = r["permission"] as? Bool ?? false
    let recent = r["recent"] as? Int ?? 0
    for m in r["marks"] as? [String] ?? [] { print("Claude Code trabajando (no frena la instalación): \(m)") }
    if running + tasks + recent == 0 && !asking { exit(0) }
    let who = (r["who"] as? [String] ?? []).joined(separator: "; ")
    print("solicitudes: \(running), tareas: \(tasks)\(who.isEmpty ? "" : " [\(who)]"), agentes con actividad en el último minuto: \(recent)\(asking ? ", diálogo de permiso abierto" : "")"); exit(1)
case "peer":     // diagnóstico: qué identidad vería la app para un puente en marcha
    guard CommandLine.arguments.count > 2, let pid = pid_t(CommandLine.arguments[2]) else { print("uso: aethryon-driver peer PID"); exit(2) }
    print("puente propio: \(Identity.isOwnBinary(pid))")
    let p = Identity.inspect(bridge: pid)
    print("aplicación: \(p.description)\nclave recordable: \(p.permit ?? "ninguna")\nbajo Claude: \(p.fromClaude)")
    exit(0)
case "hook":   // lee el evento de Claude Code por la entrada estándar; solo usa su nombre y el id de la conversación
    if let e = (try? JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile())) as? JSON,
       let event = e["hook_event_name"] as? String, let key = e["session_id"] as? String { _ = askApp("aethryon/hook", ["event": event, "key": key, "host": hostApplication(), "project": projectName(e["cwd"] as? String)], wait: true) }
    exit(0)
case "serve":
    if let s = connectSocket() { close(s); exit(0) }   // ya hay una instancia
    let app = NSApplication.shared
    let d = Delegate(); app.delegate = d
    app.setActivationPolicy(.accessory)
    app.run()
default: print("uso: aethryon-driver [serve|mcp|selftest URL|version|busy|hook|peer PID|preview DIR|layout DIR|clients]"); exit(2)
}
