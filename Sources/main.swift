import AppKit
import ApplicationServices

signal(SIGPIPE, SIG_IGN)

/// Prueba local del motor de navegador contra una página sintética servida en 127.0.0.1.
func selftest(_ url: String) -> Int32 {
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
        check("sin permiso permanente por defecto", !p.isAlways("agente-de-prueba", .read, "app:x"))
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

let argv = CommandLine.arguments
switch argv.count > 1 ? argv[1] : "serve" {
case "mcp":
    let exe = URL(fileURLWithPath: argv[0]).resolvingSymlinksInPath()
    runProxy(bundle: exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path)
case "selftest": exit(selftest(argv.count > 2 ? argv[2] : ""))
case "version": print(appVersion)
case "serve":
    if let s = connectSocket() { close(s); exit(0) }   // ya hay una instancia
    let app = NSApplication.shared
    let d = Delegate(); app.delegate = d
    app.setActivationPolicy(.accessory)
    app.run()
default: print("uso: aethryon-driver [serve|mcp|selftest URL|version]"); exit(2)
}
