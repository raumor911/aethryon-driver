import SwiftUI
import AppKit

enum Answer { case deny, session, once, always, timeout }

/// Lo que se muestra al pedir permiso.
struct Question { let client: String; let access: Access; let main: String; let detail: String; var color: NSColor? = nil; var canRemember = true; var verified = "" }

struct AskView: View {
    let q: Question; let seconds: Double; let reply: (Answer) -> Void
    @State private var confirm = false
    @State private var left: CGFloat = 1
    @State private var shown = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let i = Brand.icon { Image(nsImage: i).resizable().frame(width: 34, height: 34) }
                Text("AETHRYON PIDE TU DECISIÓN").font(.system(size: 10.5, weight: .semibold)).kerning(1.4).foregroundStyle(.secondary)
            }
            Text("\(q.client) quiere \(q.access == .act ? "controlar" : "ver")").font(Brand.title(23)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 3).fill(q.color.map { Color(nsColor: $0) } ?? Brand.gold).frame(width: 5)
                VStack(alignment: .leading, spacing: 3) {
                    Text(q.main).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if !q.detail.isEmpty { Text(q.detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
            }.padding(14).fixedSize(horizontal: false, vertical: true).background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.07)))
            Text(q.access == .act ? "Podrá hacer clic y escribir." : "Podrá leer y capturar, sin hacer clic ni escribir.").font(.system(size: 12)).foregroundStyle(.secondary)
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.primary.opacity(0.1)); Capsule().fill(Brand.gold).frame(width: g.size.width * left) } }.frame(height: 3)
            if confirm {
                Text("No volverá a preguntar, tampoco cuando no estés frente al Mac. Se revoca en Permisos.").font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                Button("Confirmar: permitir siempre") { reply(.always) }.buttonStyle(Pill(primary: true))
                HStack { Button("Volver") { confirm = false }.buttonStyle(Pill()); Spacer(); Button("Negar  ↩") { reply(.deny) }.buttonStyle(Pill()).keyboardShortcut(.defaultAction) }
            } else {
                Button("Permitir esta sesión") { reply(.session) }.buttonStyle(Pill(primary: true))
                HStack(spacing: 8) {
                    Button { reply(.once) } label: { Text("Solo una vez").frame(maxWidth: .infinity) }.buttonStyle(Pill())
                    Button { reply(.deny) } label: { Text("Negar  ↩").frame(maxWidth: .infinity) }.buttonStyle(Pill()).keyboardShortcut(.defaultAction)
                }
                if q.canRemember { Button("Permitir siempre…") { confirm = true }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity) }
                else { Text("No pude verificar la aplicación: no se puede recordar.").font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity) }
                if !q.verified.isEmpty { Text("Identificada por macOS: \(q.verified)").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity) }
            }
            Text("Sesión: caduca tras 15 minutos sin uso o 60 en total. Sin respuesta, se niega.").font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 22).padding(.bottom, 20).padding(.top, 22).frame(width: 404)
        .background(Button("") { reply(.deny) }.keyboardShortcut(.cancelAction).opacity(0))
        .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 14)
        .onAppear { withAnimation(Brand.motion(.timingCurve(0.2, 0.7, 0.2, 1, duration: 0.5))) { shown = true }; withAnimation(.linear(duration: seconds)) { left = 0 } }
    }
}

/// Aprobación de un mensaje entre agentes: el texto completo a la vista. No existe "siempre".
struct SendView: View {
    let client: String; let target: String; let send: Bool; let text: String; let seconds: Double; let reply: (Bool) -> Void
    @State private var left: CGFloat = 1
    @State private var shown = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let i = Brand.icon { Image(nsImage: i).resizable().frame(width: 34, height: 34) }
                Text("MENSAJE ENTRE AGENTES").font(.system(size: 10.5, weight: .semibold)).kerning(1.4).foregroundStyle(.secondary)
            }
            Text("\(client) quiere \(send ? "enviar" : "dejar como borrador") un mensaje en \(target)").font(Brand.title(21)).fixedSize(horizontal: false, vertical: true)
            ScrollView { Text(text).font(.system(size: 12)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12) }
                .frame(height: 190).background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.07)))
            Text("Revisa el texto completo. \(send ? "Se enviará tal cual." : "Quedará sin enviar; tú decides.")").font(.system(size: 12)).foregroundStyle(.secondary)
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.primary.opacity(0.1)); Capsule().fill(Brand.gold).frame(width: g.size.width * left) } }.frame(height: 3)
            Button(send ? "Enviar" : "Escribir borrador") { reply(true) }.buttonStyle(Pill(primary: true))
            Button { reply(false) } label: { Text("Negar  ↩").frame(maxWidth: .infinity) }.buttonStyle(Pill()).keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 22).padding(.bottom, 20).padding(.top, 22).frame(width: 464)
        .background(Button("") { reply(false) }.keyboardShortcut(.cancelAction).opacity(0))
        .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 14)
        .onAppear { withAnimation(Brand.motion(.timingCurve(0.2, 0.7, 0.2, 1, duration: 0.5))) { shown = true }; withAnimation(.linear(duration: seconds)) { left = 0 } }
    }
}

/// Aprobación para trabajar sin ti durante horas.
struct LongView: View {
    let client: String; let hours: Double; let until: Date; let label: String; let battery: Bool; let seconds: Double; let reply: (Bool) -> Void
    @State private var left: CGFloat = 1
    @State private var shown = false
    private var h: String { hours == hours.rounded() ? "\(Int(hours)) h" : String(format: "%.1f h", hours) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let i = Brand.icon { Image(nsImage: i).resizable().frame(width: 34, height: 34) }
                Text("TAREA LARGA").font(.system(size: 10.5, weight: .semibold)).kerning(1.4).foregroundStyle(.secondary)
            }
            Text("\(client) quiere trabajar sin ti hasta las \(clock(until))").font(Brand.title(22)).fixedSize(horizontal: false, vertical: true)
            if !label.isEmpty { Text(label).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true) }
            VStack(alignment: .leading, spacing: 7) {
                point("moon.zzz", "El Mac no se suspenderá por inactividad; la pantalla sí puede apagarse y bloquearse.")
                point("key", "Los permisos de sesión que le des no caducarán hasta que termine.")
                point("lock", "Con la pantalla bloqueada no podrá escribir ni hacer clic en tus apps.")
                point("stop.circle", "Puedes cortarlo en el panel con «Detener» o pausando.")
                if battery { point("exclamationmark.triangle", "Estás con batería: conecta el cargador o el Mac se suspenderá.") }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.07)))
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.primary.opacity(0.1)); Capsule().fill(Brand.gold).frame(width: g.size.width * left) } }.frame(height: 3)
            Button("Aprobar \(h)") { reply(true) }.buttonStyle(Pill(primary: true))
            Button { reply(false) } label: { Text("Negar  ↩").frame(maxWidth: .infinity) }.buttonStyle(Pill()).keyboardShortcut(.defaultAction)
            Text("Sin respuesta, se niega.").font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 22).padding(.bottom, 20).padding(.top, 22).frame(width: 424)
        .background(Button("") { reply(false) }.keyboardShortcut(.cancelAction).opacity(0))
        .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 14)
        .onAppear { withAnimation(Brand.motion(.timingCurve(0.2, 0.7, 0.2, 1, duration: 0.5))) { shown = true }; withAnimation(.linear(duration: seconds)) { left = 0 } }
    }
    private func point(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) { Image(systemName: icon).frame(width: 16).foregroundStyle(.secondary); Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
    }
}

enum Ask {
    static func longPanel(client: String, hours: Double, until: Date, label: String, battery: Bool, reply: @escaping (Bool) -> Void) -> NSPanel {
        glassPanel(LongView(client: client, hours: hours, until: until, label: label, battery: battery, seconds: seconds, reply: reply))
    }
    static func longRun(client: String, hours: Double, until: Date, label: String) -> (approved: Bool, timedOut: Bool) {
        var yes: Bool?
        let opened = Date()
        modal(longPanel(client: client, hours: hours, until: until, label: label, battery: !Awake.power().ac && !Awake.shared.onBattery) { v in
            if Date().timeIntervalSince(opened) < Ask.settle { return }
            yes = v; NSApp.stopModal() }, seconds: seconds)
        return (yes ?? false, yes == nil)
    }
    static let seconds: Double = 90
    static func panel(_ q: Question, reply: @escaping (Answer) -> Void) -> NSPanel { glassPanel(AskView(q: q, seconds: seconds, reply: reply)) }
    static func glassPanel<V: View>(_ view: V) -> NSPanel {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let p = KeyPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        p.isMovableByWindowBackground = true; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false   // el cristal trae su propio borde
        p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        host.frame = NSRect(origin: .zero, size: size)
        p.contentView = GlassBack.view(host, radius: 30)
        return p
    }
    /// Solo en el hilo principal. Sin aprobación si se niega o vence el plazo.
    static func message(client: String, target: String, send: Bool, text: String, seconds: Double) -> (approved: Bool, timedOut: Bool) {
        var yes: Bool?
        let opened = Date()
        modal(glassPanel(SendView(client: client, target: target, send: send, text: text, seconds: seconds) { v in
            if Date().timeIntervalSince(opened) < Ask.settle { return }
            yes = v; NSApp.stopModal() }), seconds: seconds)
        return (yes ?? false, yes == nil)
    }
    /// Recién abierto no se acepta respuesta: una tecla o un clic que ya venían en camino no deciden por ti.
    static let settle: TimeInterval = 1
    private static func modal(_ p: NSPanel, seconds: Double) {
        p.level = .modalPanel
        if let area = Toast.screen?.visibleFrame { p.setFrameOrigin(NSPoint(x: area.midX - p.frame.width / 2, y: area.midY - p.frame.height / 2 + 40)) } else { p.center() }
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in NSApp.abortModal() }
        RunLoop.main.add(timer, forMode: .modalPanel)
        NSApp.activate(ignoringOtherApps: true); p.makeKeyAndOrderFront(nil); p.orderFrontRegardless()
        NSApp.runModal(for: p)
        timer.invalidate(); p.orderOut(nil)
    }
    /// Solo en el hilo principal. Bloquea hasta que respondas o venza el plazo.
    static func run(_ q: Question) -> Answer {
        var answer = Answer.timeout
        let opened = Date()
        modal(panel(q) { a in
            if Date().timeIntervalSince(opened) < Ask.settle { return }
            answer = a; NSApp.stopModal() }, seconds: seconds)
        return answer
    }
}
