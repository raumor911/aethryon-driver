import SwiftUI
import AppKit

/// Aviso propio arriba a la derecha. macOS cierra sus notificaciones en pocos segundos y una app no puede alargarlas.
final class Toast {
    static let shared = Toast()
    /// Ningún aviso dura menos que esto, salvo que ya hayas respondido la solicitud.
    static let minimum: TimeInterval = 15
    static func lifetime(_ wanted: TimeInterval) -> TimeInterval { max(minimum, wanted) }
    /// La pantalla donde está el puntero: ahí estás mirando.
    static var screen: NSScreen? { NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main }
    private var panel: NSPanel?
    private var timer: Timer?
    var window: NSWindow? { panel }

    /// 'seconds' nil = se queda hasta que se cierre desde fuera.
    func show(title: String, detail: String, seconds: TimeInterval?, action: (label: String, run: () -> Void)? = nil) {
        close(animated: false)
        let view = ToastView(title: title, detail: detail, action: action?.label, run: { action?.run() }, dismiss: { [weak self] in self?.close() })
        let host = NSHostingView(rootView: view), size = host.fittingSize
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.level = .statusBar; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]; p.worksWhenModal = true; p.becomesKeyOnlyIfNeeded = true
        host.frame = NSRect(origin: .zero, size: size)
        p.contentView = GlassBack.view(host, radius: 24)
        let area = Toast.screen?.visibleFrame ?? .zero
        let end = NSRect(x: area.maxX - size.width - 14, y: area.maxY - size.height - 12, width: size.width, height: size.height)
        panel = p
        if Brand.reduceMotion { p.setFrame(end, display: true); p.orderFrontRegardless() }
        else {
            p.setFrame(end.offsetBy(dx: 30, dy: 0), display: true); p.alphaValue = 0; p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.45; $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.2, 1); p.animator().setFrame(end, display: true); p.animator().alphaValue = 1 }
        }
        if let s = seconds {
            let t = Timer(timeInterval: Toast.lifetime(s), repeats: false) { [weak self] _ in self?.close() }
            RunLoop.main.add(t, forMode: .common); RunLoop.main.add(t, forMode: .modalPanel); timer = t
        }
    }
    func close(animated: Bool = true) {
        timer?.invalidate(); timer = nil
        guard let p = panel else { return }; panel = nil
        if !animated || Brand.reduceMotion { p.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
    }
}

struct ToastView: View {
    let title: String; let detail: String; let action: String?; let run: () -> Void; let dismiss: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            if let i = Brand.icon { Image(nsImage: i).resizable().frame(width: 34, height: 34) }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Brand.title(15)).fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if let a = action { Button(a) { run() }.buttonStyle(Pill()).padding(.top, 4) }
            }
            Spacer(minLength: 0)
            Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 18, height: 18) }.buttonStyle(.plain).accessibilityLabel("Cerrar aviso")
        }
        .padding(14).frame(width: 360)
        .overlay(alignment: .leading) { Capsule().fill(Brand.gold).frame(width: 3).padding(.vertical, 14).padding(.leading, 5) }
    }
}
