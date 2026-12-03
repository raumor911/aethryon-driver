import SwiftUI
import AppKit

/// Una línea del registro general, dicha en palabras.
struct LogEntry: Identifiable {
    let id: Int; let date: Date; let app: String; let action: String; let target: String; let outcome: String
    var problem: Bool { ["error", "necesita_accion", "sin_coincidencias", "negado"].contains { outcome.hasPrefix($0) } || ["sin respuesta", "sin identificar"].contains(outcome) }
}

enum History {
    static let actions: [String: String] = [
        "status": "Estado", "list_apps": "Lista de apps", "open_app": "Abrir app", "app_tree": "Leer app", "app_read": "Leer texto", "app_screenshot": "Capturar",
        "app_click": "Clic", "app_scroll": "Desplazar", "browser_scroll": "Desplazar página", "browser_read": "Leer página completa", "app_type": "Escribir", "app_key": "Tecla", "browser_open": "Abrir en navegador del driver", "browser_snapshot": "Leer página",
        "browser_click": "Clic en página", "browser_type": "Escribir en página", "user_browsers": "Lista de ventanas", "user_browser_open": "Abrir en tu navegador",
        "user_browser_find": "Buscar pestaña", "agent_check": "Revisar agente", "agent_send": "Mensaje a agente", "work": "Aviso de tarea",
        "permiso": "Permiso", "cliente": "Cliente", "tarea-larga": "Tarea larga", "perfil": "Perfil de ventana", "ajuste": "Ajuste", "ruta": "Ruta de envío", "acceso": "Acceso", "etiqueta": "Etiqueta", "agente": "Agente", "tarea": "Tarea"]
    static func parse(_ text: String) -> [LogEntry] {
        let iso = ISO8601DateFormatter()
        return text.split(separator: "\n").enumerated().compactMap { i, line in
            guard let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? JSON, let ts = o["ts"] as? String, let date = iso.date(from: ts) else { return nil }
            let raw = o["app"] as? String ?? "", tool = o["tool"] as? String ?? ""
            let app = o["session"] as? String == "menu" ? "Tú" : raw.isEmpty || raw == "sin identificar" ? "Driver" : friendlyAgent(raw)
            return LogEntry(id: i, date: date, app: app, action: actions[tool] ?? tool, target: o["target"] as? String ?? "", outcome: o["outcome"] as? String ?? "")
        }
    }
    /// Solo el final del archivo: el registro crece sin límite. Lo más reciente primero.
    static func recent(_ url: URL = auditURL, bytes: UInt64 = 200_000) -> [LogEntry] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > bytes ? end - bytes : 0)
        var text = String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
        if end > bytes, let cut = text.firstIndex(of: "\n") { text = String(text[text.index(after: cut)...]) }   // la primera línea queda partida
        return parse(text).reversed()
    }
}

struct HistoryView: View {
    let entries: [LogEntry]
    let problemsOnly: Bool
    let who: String
    private static let time: DateFormatter = { let f = DateFormatter(); f.dateFormat = "dd/MM HH:mm:ss"; return f }()
    var shown: [LogEntry] { Array(entries.filter { (!problemsOnly || $0.problem) && (who.isEmpty || $0.app == who) }.prefix(150)) }
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if shown.isEmpty { Text(problemsOnly ? "Sin problemas recientes con este filtro." : "Sin actividad con este filtro.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 12) }
            ForEach(shown) { e in
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(e.problem ? Color.orange : Color.green.opacity(0.8)).frame(width: 7, height: 7).padding(.top, 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(e.action)\(e.target.isEmpty ? "" : " · " + e.target)").font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                        Text("\(e.app) · \(HistoryView.time.string(from: e.date))").font(.system(size: 11)).foregroundStyle(.secondary)
                        if e.problem { Text(e.outcome).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                    }
                    Spacer(minLength: 6)
                    if !e.problem && e.outcome != "ok" { Text(e.outcome).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                }.padding(.vertical, 7)
                if e.id != shown.last?.id { Divider() }
            }
        }
    }
}
