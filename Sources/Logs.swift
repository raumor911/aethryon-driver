import Foundation

let logsDir = supportDir.appendingPathComponent("logs")

/// A qué aplicación pertenece cada conexión, para llevar un registro por aplicación.
enum SessionApps {
    private static let lock = NSLock()
    private static var names: [String: String] = [:]
    private static var declared: [String: String] = [:]
    static func client(_ s: String) -> String { lock.lock(); defer { lock.unlock() }; return declared[s] ?? "" }
    /// Los agentes conectados, con la aplicación que macOS identificó en cada conexión.
    static func agents() -> [(client: String, identity: String?)] {
        lock.lock(); let all = declared; lock.unlock()
        return all.sorted { $0.key < $1.key }.map { (client: $0.value, identity: Peers.get($0.key).permit) }.filter { !$0.client.isEmpty }
    }
    static func set(_ session: String, host: String?, client: String) {
        let raw = host.map { "\($0) - \(client)" } ?? client
        let clean = String(raw.filter { $0.isLetter || $0.isNumber || " -_".contains($0) }.prefix(60)).trimmingCharacters(in: .whitespaces)
        lock.lock(); names[session] = clean.isEmpty ? "desconocida" : clean; declared[session] = client; lock.unlock()
    }
    static func name(_ session: String) -> String { if session == "menu" { return "menu del driver" }; lock.lock(); defer { lock.unlock() }; return names[session] ?? "sin identificar" }
    private static var proxies: [String: String] = [:]
    static func setProxy(_ session: String, _ v: String?) { lock.lock(); proxies[session] = v ?? ""; lock.unlock() }
    static func connected() -> [(name: String, proxy: String?)] {
        lock.lock(); defer { lock.unlock() }
        return proxies.map { (names[$0.key] ?? "sin identificar", $0.value.isEmpty ? nil : $0.value) }.sorted { $0.name < $1.name }
    }
    static func initialized(_ s: String) -> Bool { lock.lock(); defer { lock.unlock() }; return names[s] != nil }
    static func proxy(_ session: String) -> String? { lock.lock(); defer { lock.unlock() }; return proxies[session].flatMap { $0.isEmpty ? nil : $0 } }
    static func forget(_ session: String) { lock.lock(); names[session] = nil; proxies[session] = nil; declared[session] = nil; lock.unlock() }
}

func appendLine(_ url: URL, _ line: Data) {
    if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
    if let h = try? FileHandle(forWritingTo: url) { _ = try? h.seekToEnd(); try? h.write(contentsOf: line); try? h.close() }
}

/// El puente mira qué proceso lo lanzó: el mismo cliente (p. ej. Claude Code) puede correr dentro de apps distintas.
func hostApplication() -> String {
    func parent(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        return sysctl(&mib, 4, &info, &size, nil, 0) == 0 ? info.kp_eproc.e_ppid : 0
    }
    var paths: [String] = [], pid = getppid()
    for _ in 0..<8 where pid > 1 {
        var buf = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 { paths.append(String(cString: buf)) }
        pid = parent(pid)
    }
    return hostLabel(paths)
}
func hostLabel(_ paths: [String]) -> String {
    func has(_ s: String) -> Bool { paths.contains { $0.contains(s) } }
    if has("Antigravity") { return "Antigravity" }
    if has("Cursor.app") { return "Cursor" }
    if has("/.vscode/extensions/") || has("Visual Studio Code.app") || has("Code Helper") { return "VS Code" }
    if has("/.hermes/") || has("Hermes.app") { return "Hermes" }
    if has("ChatGPT Classic.app") { return "ChatGPT Classic" }
    if has("ChatGPT.app") { return "ChatGPT" }
    if has("LM Studio.app") || has("/.lmstudio/") { return "LM Studio" }
    if has("Claude.app") || has("/Application Support/Claude/") { return "Claude escritorio" }
    if has("Gemini") { return "Gemini" }
    if has("Terminal.app") { return "Terminal" }
    if has("iTerm.app") { return "iTerm" }
    if has("Warp.app") { return "Warp" }
    if has("Ghostty.app") { return "Ghostty" }
    return "otra"
}
