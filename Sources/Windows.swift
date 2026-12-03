import AppKit
import ApplicationServices

/// Accesibilidad solo enumera las ventanas del escritorio actual. Estas dos funciones privadas de macOS permiten
/// llegar a las demás (otros escritorios y pantalla completa). Si una versión futura las cambia, queda la lista normal.
@_silgen_name("_AXUIElementCreateWithRemoteToken") private func axRemote(_ token: CFData) -> Unmanaged<AXUIElement>?
@_silgen_name("_AXUIElementGetWindow") @discardableResult private func axGetWindow(_ e: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

final class Windows {
    static let shared = Windows()
    private let lock = NSRecursiveLock()
    private var cache: [pid_t: [CGWindowID: AXUIElement]] = [:]
    private var missed: [pid_t: [CGWindowID: Date]] = [:]

    static func id(_ e: AXUIElement) -> CGWindowID { var i: CGWindowID = 0; axGetWindow(e, &i); return i }
    private static func attr(_ e: AXUIElement, _ k: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
    static func standard(_ e: AXUIElement) -> Bool { (attr(e, kAXSubroleAttribute) as? String) == "AXStandardWindow" }
    /// Ventanas del sistema que parecen de contenido, en cualquier escritorio.
    private func expected(_ pid: pid_t) -> Set<CGWindowID> {
        Set((CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [JSON] ?? []).compactMap { w in
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid, (w[kCGWindowLayer as String] as? Int) == 0,
                  !((w[kCGWindowName as String] as? String) ?? "").isEmpty,
                  let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d), r.height > 200 else { return nil }
            return w[kCGWindowNumber as String] as? CGWindowID
        })
    }
    /// Ventanas normales de la app, estén o no al frente o a la vista.
    func all(_ pid: pid_t) -> [(id: CGWindowID, element: AXUIElement)] {
        lock.lock(); defer { lock.unlock() }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 3)
        var found = (cache[pid] ?? [:]).filter { Windows.standard($0.value) }
        for w in (Windows.attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] where Windows.standard(w) { let i = Windows.id(w); if i != 0 { found[i] = w } }
        let now = Date()
        var wanted = expected(pid).subtracting(found.keys).filter { now.timeIntervalSince(missed[pid]?[$0] ?? .distantPast) > 60 }
        if !wanted.isEmpty {
            var token = Data(count: 20), n: UInt64 = 0
            withUnsafeBytes(of: pid) { token.replaceSubrange(0..<4, with: $0) }
            withUnsafeBytes(of: Int32(0x636f636f)) { token.replaceSubrange(8..<12, with: $0) }
            while !wanted.isEmpty && n < 300_000 && Date().timeIntervalSince(now) < 2.0 {
                withUnsafeBytes(of: n) { token.replaceSubrange(12..<20, with: $0) }; n += 1
                guard let e = axRemote(token as CFData)?.takeRetainedValue() else { continue }
                AXUIElementSetMessagingTimeout(e, 0.3)
                if Windows.standard(e) { let i = Windows.id(e); if i != 0 { found[i] = e; wanted.remove(i) } }
            }
            for i in wanted { missed[pid, default: [:]][i] = now }   // no es una ventana normal: no se busca en cada llamada
        }
        cache[pid] = found
        return found.keys.sorted().map { ($0, found[$0]!) }
    }
}
