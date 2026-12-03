import AppKit

/// Qué está atendiendo el driver. Se actualiza desde los hilos de herramientas.
final class Activity {
    static let shared = Activity()
    struct Snapshot { var running: [(client: String, tool: String, since: Date)]; var waiting: Int; var sessions: Int; var done: Int; var failed: Int; var tasks: [Task]; var busy: Bool { !running.isEmpty || waiting > 0 || !tasks.isEmpty } }
    /// Trabajo que el agente declaró en curso: entre solicitudes el driver no puede saberlo de otra forma.
    struct Task { let id: String; let session: String; let client: String; let label: String; let since: Date; var seen: Date }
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
    func begin(session: String, client: String, label: String) -> String {
        lock.lock(); marks += 1; let id = "t\(marks)"; tasks[id] = Task(id: id, session: session, client: client, label: label, since: Date(), seen: Date()); lock.unlock(); changed(); return id
    }
    /// Sin 'id' cierra todas las de esa conexión; nunca las de otra.
    @discardableResult
    func end(session: String, id: String? = nil) -> Int {
        lock.lock(); let gone = tasks.values.filter { $0.session == session && (id == nil || $0.id == id) }.map(\.id); gone.forEach { tasks[$0] = nil }; lock.unlock(); changed(); return gone.count
    }
    func clearTasks() { lock.lock(); tasks.removeAll(); lock.unlock(); changed() }
    func touch(session: String, now: Date = Date()) { lock.lock(); for (k, v) in tasks where v.session == session { tasks[k]?.seen = now }; lock.unlock() }
    func session(_ delta: Int) { lock.lock(); sessions += delta; lock.unlock(); changed() }
    func queued() { lock.lock(); waiting += 1; lock.unlock(); changed() }
    func start(_ client: String, _ tool: String) -> Int { lock.lock(); waiting = max(0, waiting - 1); next += 1; let n = next; running[n] = (client, tool, Date()); lock.unlock(); changed(); return n }
    func finish(_ n: Int, ok: Bool) { lock.lock(); running[n] = nil; done += 1; if !ok { failed += 1 }; lock.unlock(); changed() }
    func snapshot(now: Date = Date()) -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        tasks = tasks.filter { now.timeIntervalSince($0.value.seen) <= Activity.silence }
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

/// Panel en vivo dentro del menú.
final class ActivityView: NSView {
    private let labels: [NSTextField] = (0..<7).map { _ in NSTextField(labelWithString: "") }
    private var timer: Timer?
    private var usage = ["Midiendo CPU y RAM…", "", "", ""]
    private var measuring = false
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 7 * 18 + 8))
        for (i, l) in labels.enumerated() {
            l.font = i == 0 ? .boldSystemFont(ofSize: 12) : .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
            l.textColor = i == 0 ? .labelColor : .secondaryLabelColor; l.lineBreakMode = .byTruncatingTail
            l.frame = NSRect(x: 16, y: bounds.height - CGFloat(i + 1) * 18 - 4, width: 374, height: 16); addSubview(l)
        }
        render()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidMoveToWindow() {
        timer?.invalidate(); timer = nil
        guard window != nil else { return }        // solo mide con el menú abierto
        measure()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.render(); self?.measure() }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    private func measure() {
        if measuring { return }; measuring = true
        let me = getpid()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let r = Usage.report(Usage.processes(), app: me)
            RunLoop.main.perform(inModes: [.common, .eventTracking]) { self?.usage = r; self?.measuring = false; self?.render() }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }
    private func render() {
        let s = Activity.shared.snapshot()
        func ago(_ d: Date) -> String { let n = Int(Date().timeIntervalSince(d)); return n < 90 ? "\(n) s" : "\(n / 60) min" }
        let task = s.tasks.first.map { "\($0.client) trabajando · \(ago($0.since)) · última solicitud hace \(ago($0.seen))\(s.tasks.count > 1 ? " · +\(s.tasks.count - 1)" : "")\($0.label.isEmpty ? "" : " · " + $0.label)" }
        let now = s.running.first.map { "\($0.client) · \($0.tool) · \(ago($0.since))" } ?? task ?? "En reposo (ningún agente ha declarado una tarea)"
        let text = ["Solicitudes: \(s.running.count) en curso · \(s.waiting) en espera · \(s.sessions) conexiones",
                    "   \(now)", "   Atendidas desde que se abrió: \(s.done) (\(s.failed) con error)"] + usage
        for (i, l) in labels.enumerated() { l.stringValue = i < text.count ? text[i] : "" }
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
        began = Date()
        let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common); RunLoop.main.add(t, forMode: .modalPanel); timer = t
    }
    private func tick() {
        guard let b = button(), let i = base else { return }
        if idleSince == nil && !Activity.shared.snapshot().busy { idleSince = Date() }   // una tarea pudo caducar
        if Glow.finished(idle: idleSince.map { Date().timeIntervalSince($0) }, paused: Policy.shared.paused) { timer?.invalidate(); timer = nil; idleSince = nil; restore(); return }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let level = still ? 0.7 : CGFloat((1 - cos(Date().timeIntervalSince(began) / 2.4 * 2 * .pi)) / 2)
        b.image = Glow.frame(i, level: level)
    }
}
