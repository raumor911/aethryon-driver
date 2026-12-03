import Foundation
import AppKit

let appName = "Aethryon Driver"
let appVersion = "0.93.0"
let supportDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AethryonDriver")
let socketPath = supportDir.appendingPathComponent("driver.sock").path
let auditURL = supportDir.appendingPathComponent("audit.log")

struct ToolError: Error { let message: String; init(_ m: String) { message = m } }

typealias JSON = [String: Any]

func jsonData(_ o: Any) -> Data { (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data("{}".utf8) }
func jsonString(_ o: Any) -> String { String(decoding: jsonData(o), as: UTF8.self) }
func textContent(_ s: String) -> [JSON] { [["type": "text", "text": s]] }
func imageContent(_ b64: String) -> JSON { ["type": "image", "data": b64, "mimeType": "image/png"] }

func str(_ a: JSON, _ k: String) throws -> String {
    guard let v = a[k] as? String, !v.isEmpty else { throw ToolError("Falta el parámetro '\(k)'") }
    return v
}
func num(_ a: JSON, _ k: String) -> Double? { (a[k] as? NSNumber)?.doubleValue }

/// La autoprueba no ensucia tus registros.
var auditEnabled = true
/// Registro local. Nunca guarda el texto que se escribe, solo su longitud.
func audit(_ session: String, _ tool: String, _ target: String, _ outcome: String) {
    if !auditEnabled { return }
    let entry: JSON = ["ts": ISO8601DateFormatter().string(from: Date()), "session": session, "tool": tool, "target": target, "outcome": outcome]
    var line = jsonData(entry.merging(["app": SessionApps.name(session)]) { a, _ in a }); line.append(0x0A)
    appendLine(auditURL, line)                                                   // registro general
    try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    appendLine(logsDir.appendingPathComponent(SessionApps.name(session) + ".log"), line)   // y uno por aplicación
}

func onMain<T>(_ f: () -> T) -> T { Thread.isMainThread ? f() : DispatchQueue.main.sync(execute: f) }
