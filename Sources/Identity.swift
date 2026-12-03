import Foundation
import Security
import CryptoKit

/// Quién está de verdad al otro lado del socket, preguntando al sistema. El nombre que declara un cliente no basta.
/// No protege contra quien pueda alterar el propio cliente o sus scripts: es una barrera contra la suplantación simple.
struct CodeInfo: Equatable {
    let identifier: String; let team: String?; let cdhash: String; let valid: Bool
    var stable: String { team.map { "\($0):\(identifier)" } ?? "local:\(identifier):\(cdhash.prefix(16))" }
}

struct Peer { var permit: String? = nil; var description = "no verificada"; var fromClaude = false }

enum Identity {
    private static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "csh", "tcsh", "ksh"]
    private static let interpreters = ["python", "node", "ruby", "perl", "deno", "bun", "osascript", "java"]
    static let claudeTeam = "Q6L2SF6YDW"

    /// Clave a la que se puede ligar un «permitir siempre». nil = no se puede recordar.
    static func key(launcherName: String, launcher: CodeInfo?, args: [String], host: CodeInfo?) -> String? {
        let name = launcherName.lowercased()
        guard let l = launcher, l.valid, !shells.contains(name) else { return nil }
        var k = l.stable
        if interpreters.contains(where: name.hasPrefix) {   // un intérprete es muchas apps: cuenta también lo que ejecuta
            k += "#" + SHA256.hash(data: Data(args.dropFirst().joined(separator: "\u{1}").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        }
        if let h = host, h.valid { k += ">" + h.stable }
        return k.replacingOccurrences(of: "|", with: "_")
    }

    static func peerPID(_ fd: Int32) -> pid_t? {
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        return getsockopt(fd, 0 /* SOL_LOCAL */, 0x002 /* LOCAL_PEERPID */, &pid, &size) == 0 && pid > 0 ? pid : nil
    }
    static func parent(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        return sysctl(&mib, 4, &info, &size, nil, 0) == 0 ? info.kp_eproc.e_ppid : 0
    }
    static func path(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
    }
    private static func code(_ pid: pid_t) -> SecCode? {
        var c: SecCode?
        return SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &c) == errSecSuccess ? c : nil
    }
    static func info(_ pid: pid_t) -> CodeInfo? {
        guard let c = code(pid) else { return nil }
        var s: SecStaticCode?
        guard SecCodeCopyStaticCode(c, [], &s) == errSecSuccess, let st = s else { return nil }
        var d: CFDictionary?
        guard SecCodeCopySigningInformation(st, SecCSFlags(rawValue: kSecCSSigningInformation), &d) == errSecSuccess, let i = d as? [String: Any],
              let id = i[kSecCodeInfoIdentifier as String] as? String else { return nil }
        let hash = (i[kSecCodeInfoUnique as String] as? Data)?.map { String(format: "%02x", $0) }.joined() ?? ""
        return CodeInfo(identifier: id, team: i[kSecCodeInfoTeamIdentifier as String] as? String, cdhash: hash, valid: SecCodeCheckValidity(c, [], nil) == errSecSuccess)
    }
    /// El proceso cumple el requisito de firma del propio driver (un puente de cualquier versión firmada igual).
    static func isOwnBinary(_ pid: pid_t) -> Bool {
        var me: SecCode?, mine: SecStaticCode?, req: SecRequirement?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let m = me, SecCodeCopyStaticCode(m, [], &mine) == errSecSuccess, let st = mine,
              SecCodeCopyDesignatedRequirement(st, [], &req) == errSecSuccess, let r = req, let other = code(pid) else { return false }
        return SecCodeCheckValidity(other, [], r) == errSecSuccess
    }
    static func inspect(_ fd: Int32) -> Peer {
        guard let bridge = peerPID(fd) else { return Peer() }
        return inspect(bridge: bridge)
    }
    static func inspect(bridge: pid_t) -> Peer {
        guard isOwnBinary(bridge) else { return Peer(description: "conexión que no viene del puente del driver") }
        var chain: [pid_t] = [], p = parent(bridge)
        while p > 1 && chain.count < 7 { chain.append(p); p = parent(p) }
        guard let launcher = chain.first else { return Peer() }
        let name = (path(launcher) as NSString).lastPathComponent
        let hostPID = chain.dropFirst().first { path($0).contains(".app/Contents/MacOS/") }
        let li = info(launcher), hi = hostPID.flatMap(info)
        var peer = Peer(permit: key(launcherName: name, launcher: li, args: UserBrowsers.arguments(launcher), host: hi))
        peer.description = li.map { "\($0.identifier)\($0.team.map { " (equipo \($0))" } ?? " (firma local)")" } ?? name
        peer.fromClaude = chain.contains { pid in info(pid).map { $0.valid && $0.team == claudeTeam } ?? false }
        return peer
    }
}

/// La identidad verificada de cada conexión.
enum Peers {
    private static let lock = NSLock()
    private static var map: [String: Peer] = [:]
    static func set(_ s: String, _ p: Peer) { lock.lock(); map[s] = p; lock.unlock() }
    static func get(_ s: String) -> Peer { lock.lock(); defer { lock.unlock() }; return map[s] ?? Peer() }
    static func forget(_ s: String) { lock.lock(); map[s] = nil; lock.unlock() }
}
