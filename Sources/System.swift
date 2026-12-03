import AppKit
import ServiceManagement
import UserNotifications

/// Abrir al iniciar sesión.
enum Login {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var text: String {
        switch status {
        case .enabled: return "activado"
        case .requiresApproval: return "pendiente de que lo apruebes en Ajustes > General > Ítems de inicio"
        default: return "desactivado"
        }
    }
    static func set(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; audit("menu", "ajuste", "inicio-de-sesion", on ? "activado" : "desactivado") }
        catch { audit("menu", "ajuste", "inicio-de-sesion", "error: \(error.localizedDescription.prefix(120))") }
    }
    /// Se activa una sola vez al instalar la función; después manda lo que el usuario elija.
    static func firstRun() {
        if UserDefaults.standard.bool(forKey: "inicioConfigurado") { return }
        UserDefaults.standard.set(true, forKey: "inicioConfigurado"); set(true)
    }
}

/// Aviso de que hay un diálogo esperando, por si queda fuera de la vista.
final class Notices: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notices()
    private(set) var state = "sin consultar"
    private var active = false
    var onChange: (() -> Void)?
    private(set) var pending = false
    func start() {
        active = true
        let c = UNUserNotificationCenter.current(); c.delegate = self
        c.requestAuthorization(options: [.alert, .sound]) { ok, e in self.state = ok ? "permitidas" : "no permitidas\(e.map { " (\($0.localizedDescription))" } ?? "")" }
    }
    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "avisos") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "avisos"); audit("menu", "ajuste", "avisos", newValue ? "activados" : "desactivados") }
    }
    private var asking = ""
    /// El aviso propio se queda mientras la solicitud espera. La notificación de macOS va sin banner, solo al Centro de notificaciones.
    func waiting(_ what: String) {
        pending = true; asking = what; onChange?()
        guard active, enabled else { return }
        Toast.shared.show(title: "Aethryon espera tu permiso", detail: what, seconds: nil, action: ("Ver solicitud", { NSApp.activate(ignoringOtherApps: true); NSApp.modalWindow?.makeKeyAndOrderFront(nil) }))
        let n = UNMutableNotificationContent(); n.title = "Aethryon espera tu permiso"; n.body = what; n.interruptionLevel = .passive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "permiso", content: n, trigger: nil))
    }
    /// Si respondiste, el aviso se va. Si venció sin respuesta, queda explicado al menos 15 segundos.
    func answered(timedOut: Bool) {
        pending = false; onChange?()
        guard active else { return }
        if timedOut && enabled { Toast.shared.show(title: "Solicitud sin respuesta", detail: "Se negó: \(asking)", seconds: Toast.minimum) }
        else { Toast.shared.close(); UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["permiso"]) }
    }
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner, .sound]) }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) { onMain { NSApp.activate(ignoringOtherApps: true) }; done() }
}

/// Revisión rápida sin contenido de páginas.
enum Diagnostics {
    static func report() -> String {
        var out = ["\(appName) \(appVersion) · \(ISO8601DateFormatter().string(from: Date()))", "",
                   "Accesibilidad: \(AXIsProcessTrusted() ? "concedido" : "FALTA")",
                   "Grabación de pantalla: \(CGPreflightScreenCaptureAccess() ? "concedido" : "FALTA")",
                   "Abrir al iniciar sesión: \(Login.text)", "Notificaciones: \(Notices.shared.state)",
                   "Distintivos sobre ventanas: \(Overlay.shared.enabled ? "activados" : "desactivados")",
                   "Pausado: \(Policy.shared.paused ? "sí" : "no")", "Mac despierto: \(Awake.shared.status)", "", "Agentes conectados:"]
        let sessions = SessionApps.connected()
        out += sessions.isEmpty ? ["   ninguno"] : sessions.map { s in
            "   \(s.name) · puente \(s.proxy ?? "anterior a 0.87")\(s.proxy == appVersion ? "" : " → reinícialo (o /reload-mcp en Hermes) para ver las herramientas nuevas")" }
        out += ["", "Navegadores abiertos:"]
        var any = false
        for b in browserApps.keys.sorted() {
            guard let app = UserBrowsers.instance(b) else { continue }
            any = true; let info = browserApps[b]!, list = UserBrowsers.profiles(b)
            out.append("   \(info.name)\(Policy.shared.allowed(browser: b) ? "" : " (cerrado)")")
            for w in Computer.shared.profileWindows(app, info.name, list) {
                let p = UserBrowsers.match(title: w.title, appName: info.name, list)
                out.append("      ventana \(w.id): \(p.map { Labels.name($0) + " [" + $0.id + "]" + (Policy.shared.allowed(profile: $0.id) ? "" : " bloqueado") } ?? (list.isEmpty ? "sin perfiles" : "SIN IDENTIFICAR"))")
            }
        }
        if !any { out.append("   ninguno") }
        return out.joined(separator: "\n")
    }
}
