import Foundation

/// Qué pasó con una solicitud. Solo 'failure' y 'denied' se devuelven como error: los clientes pausan
/// el servidor tras varios errores seguidos, y «te falta un paso» no es una falla.
enum ErrorKind: Equatable { case failure, denied, needs(reason: String, next: String) }

enum Reply {
    /// Repeticiones idénticas a partir de las cuales sí se marca error, para cortar bucles.
    static let repeatLimit = 3
    static func render(_ message: String, _ kind: ErrorKind, repeats: Int) -> (text: String, isError: Bool, cls: String, sub: String) {
        switch kind {
        case .failure: return (message, true, "error", "")
        case .denied: return (message, true, "negado", "")
        case .needs(let reason, let next):
            let loop = repeats >= repeatLimit
            let head = loop ? "NO SE EJECUTÓ y ya van \(repeats) veces igual: cambia de enfoque o avisa al usuario." : "NO SE EJECUTÓ · necesita_accion"
            return ("\(head)\nmotivo: \(reason)\n\(message)\(next.isEmpty ? "" : "\nsiguiente: \(next)")\nNo repitas la misma llamada sin hacer antes ese paso.", loop, "necesita_accion", reason)
        }
    }
}

/// Para el registro: sin correos ni parámetros de direcciones, y recortado.
func redact(_ s: String, _ max: Int) -> String {
    var t = s.replacingOccurrences(of: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", with: "<correo>", options: .regularExpression)
    t = t.replacingOccurrences(of: "\\?[^\\s\"»)]{4,}", with: "?…", options: .regularExpression)
    return String(t.filter { !$0.isNewline }.prefix(max))
}

/// Datos de la solicitud en curso que el registro debe conocer (las herramientas van en serie).
enum CallNote { static var emptySearch = false }
