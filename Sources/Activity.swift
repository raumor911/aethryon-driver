import AppKit

/// Qué está atendiendo el driver. Se actualiza desde los hilos de herramientas.
final class Activity {
    static let shared = Activity()
    struct Snapshot { var running: [(client: String, tool: String, since: Date)]; var waiting: Int; var sessions: Int; var done: Int; var failed: Int; var tasks: [Task]; var busy: Bool { !running.isEmpty || waiting > 0 || !tasks.isEmpty } }
    /// Trabajo que el agente declaró en curso: entre solicitudes el driver no puede saberlo de otra forma.
    struct Task { let id: String; let session: String; let client: String; let label: String; let since: Date; var seen: Date; var until: Date? = nil }
    /// Sin ninguna solicitud durante este tiempo se da por perdida (agente detenido sin avisar).
    static let silence: TimeInterval = 15 * 60
    private var tasks: [String: Task] = [:]
    private var marks = 0
    private let lock = NSLock()
    private var running: [Int: (client: String, tool: String, since: Date)] = [:]
    private var waiting = 0, sessions = 0, done = 0, failed = 0, next = 0
    var onChange: (() -> Void)?

    private func changed() {
        guard let f = onChange else { return }
        // En modos comunes: también debe llegar con un diálogo o el menú abiertos.
        RunLoop.main.perform(inModes: [.common, .modalPanel, .eventTracking]) { f() }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
    func begin(session: String, client: String, label: String, until: Date? = nil) -> String {
        lock.lock(); marks += 1; let id = "t\(marks)"; tasks[id] = Task(id: id, session: session, client: client, label: label, since: Date(), seen: Date(), until: until); lock.unlock(); changed(); return id
    }
    /// Hasta cuándo tiene esta conexión una tarea larga aprobada por el usuario.
    func longRun(session: String, now: Date = Date()) -> Date? { lock.lock(); defer { lock.unlock() }; return tasks.values.filter { $0.session == session }.compactMap(\.until).filter { $0 > now }.max() }
    /// Sin 'id' cierra todas las de esa conexión; nunca las de otra.
    @discardableResult
    func end(session: String, id: String? = nil) -> Int {
        lock.lock(); let gone = tasks.values.filter { $0.session == session && (id == nil || $0.id == id) }.map(\.id); gone.forEach { tasks[$0] = nil }; lock.unlock(); changed(); return gone.count
    }
    func clearTasks() { lock.lock(); tasks.removeAll(); lock.unlock(); changed() }
    private var calls: [String: Date] = [:]
    func touch(session: String, now: Date = Date()) { lock.lock(); calls[session] = now; for (k, v) in tasks where v.session == session { tasks[k]?.seen = now }; lock.unlock() }
    func recentCalls(within: TimeInterval) -> [(session: String, at: Date)] { lock.lock(); defer { lock.unlock() }; calls = calls.filter { Date().timeIntervalSince($0.value) <= within }; return calls.map { ($0.key, $0.value) } }
    func session(_ delta: Int) { lock.lock(); sessions += delta; lock.unlock(); changed() }
    func queued() { lock.lock(); waiting += 1; lock.unlock(); changed() }
    func start(_ client: String, _ tool: String) -> Int { lock.lock(); waiting = max(0, waiting - 1); next += 1; let n = next; running[n] = (client, tool, Date()); lock.unlock(); changed(); return n }
    func finish(_ n: Int, ok: Bool) { lock.lock(); running[n] = nil; done += 1; if !ok { failed += 1 }; lock.unlock(); changed() }
    func snapshot(now: Date = Date()) -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        tasks = tasks.filter { t in t.value.until.map { now <= $0 } ?? (now.timeIntervalSince(t.value.seen) <= Activity.silence) }   // la larga vive hasta su hora aunque calle
        return Snapshot(running: running.keys.sorted().map { running[$0]! }, waiting: waiting, sessions: sessions, done: done, failed: failed, tasks: tasks.values.sorted { $0.since < $1.since })
    }
}

/// Consumo de la app, de los puentes de cada agente y del Chrome del driver.
enum Usage {
    struct Group { var count = 0; var cpu = 0.0; var kb = 0.0 }
    struct Row { let pid: Int32; let ppid: Int32; let cpu: Double; let kb: Double; let command: String }
    static func classify(_ rows: [Row], app: Int32) -> (app: Group, bridges: Group, browser: Group) {
        var a = Group(), b = Group(), c = Group()
        var chrome = Set(rows.filter { $0.command.contains("--user-data-dir=\(supportDir.appendingPathComponent("browser-profile").path)") }.map(\.pid))
        var grew = true
        while grew { grew = false; for r in rows where chrome.contains(r.ppid) && !chrome.contains(r.pid) { chrome.insert(r.pid); grew = true } }
        func add(_ g: inout Group, _ r: Row) { g.count += 1; g.cpu += r.cpu; g.kb += r.kb }
        for r in rows {
            if r.pid == app { add(&a, r) }
            else if chrome.contains(r.pid) { add(&c, r) }
            else if r.command.hasSuffix("aethryon-driver mcp") { add(&b, r) }
        }
        return (a, b, c)
    }
    static func processes() -> [Row] {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/ps"); p.arguments = ["-axww", "-o", "pid=,ppid=,%cpu=,rss=,command="]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard f.count == 5, let pid = Int32(f[0]), let pp = Int32(f[1]), let cpu = Double(f[2].replacingOccurrences(of: ",", with: ".")), let kb = Double(f[3]) else { return nil }
            return Row(pid: pid, ppid: pp, cpu: cpu, kb: kb, command: String(f[4]).trimmingCharacters(in: .whitespaces))
        }
    }
    static func report(_ rows: [Row], app: Int32) -> [String] {
        let g = classify(rows, app: app), total = g.app.cpu + g.bridges.cpu + g.browser.cpu, kb = g.app.kb + g.bridges.kb + g.browser.kb
        let ram = Double(ProcessInfo.processInfo.physicalMemory) / 1024
        func line(_ n: String, _ x: Group) -> String { String(format: "%@: CPU %.1f %% · RAM %.0f MB", n, x.cpu, x.kb / 1024) }
        return [String(format: "Total: CPU %.1f %% · RAM %.0f MB (%.1f %% del equipo)", total, kb / 1024, kb / ram * 100),
                line("   Driver", g.app), line("   Puentes de agentes (\(g.bridges.count))", g.bridges),
                g.browser.count == 0 ? "   Navegador del driver: cerrado" : line("   Navegador del driver (\(g.browser.count) procesos)", g.browser)]
    }
}

/// Respiración dorada del ícono mientras hay trabajo.
final class Glow {
    private var timer: Timer?
    private var began = Date(), idleSince: Date?
    /// Entre una solicitud y otra el agente piensa varios segundos: la respiración sigue durante esa pausa.
    static let hold: TimeInterval = 30
    static func finished(idle: TimeInterval?, paused: Bool) -> Bool { paused || (idle.map { $0 > hold } ?? false) }
    private let button: () -> NSStatusBarButton?
    static let steps = 24
    private lazy var frames: [NSImage] = (0...Glow.steps).map { i in base.map { Glow.raster(Glow.frame($0, level: CGFloat(i) / CGFloat(Glow.steps))) } ?? NSImage() }
    private var last = -1
    static func raster(_ image: NSImage) -> NSImage {
        let size = image.size, scale = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return image }
        rep.size = size
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size); out.addRepresentation(rep); out.isTemplate = false; return out
    }
    private let base: NSImage?
    private let restore: () -> Void
    init(base: NSImage?, button: @escaping () -> NSStatusBarButton?, restore: @escaping () -> Void) { self.base = base; self.button = button; self.restore = restore }
    static func frame(_ base: NSImage, level: CGFloat) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let gold = NSColor(srgbRed: 0.97 , green: 0.76 + 0.08 * level, blue: 0.22 + 0.20 * level, alpha: 0.70 + 0.30 * level)
        let tinted = NSImage(size: size, flipped: false) { r in
            base.draw(in: r); gold.set(); r.fill(using: .sourceIn); return true
        }
        let out = NSImage(size: size, flipped: false) { r in
            let s = NSShadow(); s.shadowColor = NSColor(srgbRed: 1, green: 0.74, blue: 0.18, alpha: 0.25 + 0.75 * level); s.shadowBlurRadius = 0.5 + 3.5 * level; s.shadowOffset = .zero
            s.set(); let body = r.insetBy(dx: 1, dy: 1); tinted.draw(in: body); if level > 0.5 { tinted.draw(in: body) }
            return true
        }
        out.isTemplate = false; return out
    }
    func update(busy: Bool) {
        if busy { idleSince = nil; if timer == nil { start() } }
        else if timer != nil && idleSince == nil { idleSince = Date() }
    }
    private func start() {
        guard base != nil else { return }
        began = Date(); last = -1
        let t = Timer(timeInterval: 1.0 / 10, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common); RunLoop.main.add(t, forMode: .modalPanel); timer = t
    }
    private func tick() {
        guard let b = button(), base != nil else { return }
        if idleSince == nil && !Activity.shared.snapshot().busy { idleSince = Date() }   // una tarea pudo caducar
        if Glow.finished(idle: idleSince.map { Date().timeIntervalSince($0) }, paused: Policy.shared.paused) { timer?.invalidate(); timer = nil; idleSince = nil; restore(); return }
        if Awake.displayOff { return }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let level = still ? 0.7 : CGFloat((1 - cos(Date().timeIntervalSince(began) / 2.4 * 2 * .pi)) / 2)
        let n = Int((level * CGFloat(Glow.steps)).rounded())
        if n != last || b.image !== frames[n] { b.image = frames[n]; last = n }
    }
}
