import Foundation

/// Búsqueda en pantalla pensada para cómo preguntan los agentes: nunca devuelve vacío sin ayuda.
enum Search {
    enum Mode: String { case all = "todas", any = "cualquiera", outline = "esquema" }
    private static let stop: Set<String> = ["de", "la", "el", "en", "y", "a", "o", "u", "los", "las", "del", "un", "una", "por", "con", "que", "the", "of", "to"]
    /// Sin acentos ni mayúsculas (la ñ cuenta como n).
    static func norm(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "es_MX")).lowercased() }
    static func terms(_ q: String) -> [String] { norm(q).split { !($0.isLetter || $0.isNumber) }.map(String.init) }
    /// Primero lo que tenga todas las palabras; si nada, lo que tenga alguna; si nada, el esquema de la ventana.
    static func pick(_ texts: [String], outline: [Bool], query: String) -> (mode: Mode, indices: [Int]) {
        let t = terms(query), plain = texts.map(norm)
        if t.isEmpty { return (.all, Array(texts.indices)) }
        let every = plain.indices.filter { i in t.allSatisfy { plain[i].contains($0) } }
        if !every.isEmpty { return (.all, every) }
        let strong = t.filter { $0.count >= 3 && !stop.contains($0) }
        let some = plain.indices.filter { i in strong.contains { plain[i].contains($0) } }
        if !some.isEmpty { return (.any, some) }
        return (.outline, Array(texts.indices.filter { $0 < outline.count && outline[$0] }.prefix(60)))
    }
    /// Si la palabra aparece más allá del recorte, se muestra el fragmento que la rodea.
    static func snippet(_ value: String, query: String, limit: Int = 120) -> String {
        if value.count <= limit { return value }
        let plain = norm(value)
        for t in terms(query) {
            if let r = plain.range(of: t) {
                let at = plain.distance(from: plain.startIndex, to: r.lowerBound)
                if at > limit - 30 { return "…" + String(value.dropFirst(max(0, at - 40)).prefix(limit)) + "…(de \(value.count) car.; usa app_read)" }
            }
        }
        return String(value.prefix(limit)) + "…(+\(value.count - limit) car.; usa app_read)"
    }
    static func header(_ mode: Mode, _ query: String, _ n: Int) -> String {
        switch mode {
        case .all: return "Búsqueda «\(query)»: \(n) coincidencias con todas las palabras."
        case .any: return "Búsqueda «\(query)»: nada tiene todas las palabras; muestro \(n) con alguna."
        case .outline: return "Búsqueda «\(query)»: sin coincidencias. Esquema de la ventana (\(n)). Para el texto completo usa app_read sin ref; si falta contenido, app_scroll."
        }
    }
}
