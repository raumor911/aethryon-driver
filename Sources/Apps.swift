import AppKit
import SwiftUI

/// Lo que el usuario decide para una app, para todos los agentes.
enum AppMode: String { case ask = "preguntar", view = "ver", closed = "cerrada" }
/// Lo que el usuario decide para un agente concreto en una app.
enum AppRule: String { case ask, view, control, blocked }

struct AppAgent: Identifiable {
    var id: String { client + "|" + (identity ?? "") }
    let client: String; let identity: String?; let connected: Bool; let rule: AppRule
    var label: String { friendlyAgent(client) }
}
struct AppRow: Identifiable { let id: String; let name: String; let mode: AppMode; let viewOnly: Bool; let windows: [String]; let running: Bool; var agents: [AppAgent] }

enum AppScan {
    /// Títulos de ventanas de todos los escritorios con una sola consulta al sistema (usa Grabación de pantalla).
    static func titles() -> [pid_t: [String]] {
        var out: [pid_t: [String]] = [:]
        for w in CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [JSON] ?? [] {
            guard (w[kCGWindowLayer as String] as? Int) == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d), r.height > 200,
                  let n = w[kCGWindowName as String] as? String, !n.isEmpty else { continue }
            out[pid, default: []].append(n)
        }
        return out
    }
    static func displayName(_ bundle: String) -> String { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundle }

    /// Agentes conectados ahora y los que ya tienen una regla para esa app.
    static func agents(_ bundle: String, connected: [(client: String, identity: String?)]) -> [AppAgent] {
        let p = Policy.shared
        var seen = Set<String>(), out: [AppAgent] = []
        for c in connected where seen.insert(c.client + "|" + (c.identity ?? "")).inserted {
            out.append(AppAgent(client: c.client, identity: c.identity, connected: true, rule: p.appRule(c.client, bundle, identity: c.identity)))
        }
        for k in p.appRuleKeys(bundle) where !out.contains(where: { $0.client == k.client && ($0.identity == k.identity || k.identity == nil) }) {
            out.append(AppAgent(client: k.client, identity: k.identity, connected: false, rule: p.appRule(k.client, bundle, identity: k.identity)))
        }
        return out.sorted { ($0.connected ? 0 : 1, $0.label, $0.id) < ($1.connected ? 0 : 1, $1.label, $1.id) }
    }
    static func row(_ bundle: String, name: String, windows: [String], running: Bool, connected: [(client: String, identity: String?)]) -> AppRow {
        let only = viewOnlyBundles.contains(bundle)
        return AppRow(id: bundle, name: name, mode: Policy.shared.appMode(bundle), viewOnly: only, windows: windows, running: running, agents: agents(bundle, connected: connected))
    }
    /// Apps abiertas que no son navegadores (esos tienen su vista) y las que ya tienen una decisión aunque estén cerradas.
    static func read() -> (rows: [AppRow], locked: [String]) {
        let running = onMain { NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { (bundle: $0.bundleIdentifier ?? "", name: $0.localizedName ?? $0.bundleIdentifier ?? "?", pid: $0.processIdentifier) } }
        let windows = titles(), connected = SessionApps.agents()
        var rows: [AppRow] = [], locked: [String] = [], listed = Set<String>()
        for a in running where !a.bundle.isEmpty && browserApps[a.bundle] == nil && a.pid != getpid() && a.bundle != "mx.rauvia.aethryon-driver" {
            if !listed.insert(a.bundle).inserted { continue }
            if isBlocked(a.bundle) { locked.append(a.name); continue }
            rows.append(row(a.bundle, name: a.name, windows: windows[a.pid] ?? [], running: true, connected: connected))
        }
        for b in Policy.shared.appsWithDecision() where !listed.contains(b) && !isBlocked(b) && browserApps[b] == nil {
            rows.append(row(b, name: displayName(b), windows: [], running: false, connected: connected))
        }
        return (rows.sorted { ($0.running ? 0 : 1, $0.name.lowercased()) < ($1.running ? 0 : 1, $1.name.lowercased()) }, locked.sorted())
    }
}

/// Una app en una línea.
func appSummary(_ r: AppRow) -> String {
    var parts = [r.running ? (r.windows.isEmpty ? "sin ventanas" : r.windows.count == 1 ? "1 ventana" : "\(r.windows.count) ventanas") : "no está abierta"]
    switch r.mode {
    case .closed: parts.append("cerrada a los agentes")
    case .view: parts.append("solo ver")
    case .ask: parts.append(r.viewOnly ? "solo ver, con tu permiso" : "pregunta antes")
    }
    let own = r.agents.filter { $0.rule != .ask }.count
    if own > 0 && r.mode != .closed { parts.append(own == 1 ? "1 regla" : "\(own) reglas") }
    return parts.joined(separator: " · ")
}

func appsSummary(_ rows: [AppRow]) -> String {
    let open = rows.filter(\.running).count, closed = rows.filter { $0.mode == .closed }.count, view = rows.filter { $0.mode == .view }.count
    var parts = [open == 1 ? "1 abierta" : "\(open) abiertas"]
    if closed > 0 { parts.append(closed == 1 ? "1 cerrada" : "\(closed) cerradas") }
    if view > 0 { parts.append("\(view) solo ver") }
    return parts.joined(separator: " · ")
}

struct AppIcon: View {
    let bundle: String; var size: CGFloat = 22
    var body: some View {
        if let i = AppIcons.icon([bundle]) { Image(nsImage: i).resizable().frame(width: size, height: size) }
        else { Image(systemName: "app").frame(width: size, height: size).foregroundStyle(.secondary) }
    }
}
