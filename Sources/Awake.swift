import Foundation
import AppKit
import IOKit.pwr_mgt
import IOKit.ps

/// Evita que el Mac se suspenda mientras haya trabajo de agentes. La pantalla puede apagarse y bloquearse.
/// No cambia tus ajustes de macOS: es una petición temporal que se suelta al terminar o al cerrar el driver.
final class Awake {
    static let shared = Awake()
    static let batteryFloor = 20
    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "despierto") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "despierto"); audit("menu", "ajuste", "mac-despierto", newValue ? "activado" : "desactivado"); update() }
    }
    var onBattery: Bool {
        get { UserDefaults.standard.bool(forKey: "despiertoConBateria") }
        set { UserDefaults.standard.set(newValue, forKey: "despiertoConBateria"); audit("menu", "ajuste", "despierto-con-bateria", newValue ? "activado" : "desactivado"); update() }
    }
    private var assertion: IOPMAssertionID = 0
    private(set) var holding = false
    private var timer: Timer?

    static func shouldHold(enabled: Bool, working: Bool, ac: Bool, battery: Int?, allowBattery: Bool) -> Bool {
        enabled && working && (ac || (allowBattery && (battery ?? 0) > batteryFloor))
    }
    static func power() -> (ac: Bool, battery: Int?) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return (true, nil) }
        let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        var percent: Int?
        if let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for s in list {
                if let d = IOPSGetPowerSourceDescription(info, s)?.takeUnretainedValue() as? [String: Any], let c = d[kIOPSCurrentCapacityKey] as? Int, let m = d[kIOPSMaxCapacityKey] as? Int, m > 0 { percent = c * 100 / m }
            }
        }
        return (source != kIOPSBatteryPowerValue, percent)
    }
    /// Pantalla apagada: no tiene sentido dibujar.
    static var displayOff: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }
    var status: String {
        let p = Awake.power()
        if holding { return "el Mac no se suspenderá mientras trabajan" }
        if !enabled { return "desactivado" }
        if !p.ac && !(onBattery && (p.battery ?? 0) > Awake.batteryFloor) { return "con batería no se mantiene despierto" }
        return "sin trabajo en curso"
    }
    func start() {
        let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.update() }
        RunLoop.main.add(t, forMode: .common); RunLoop.main.add(t, forMode: .modalPanel); timer = t
        update()
    }
    /// Solo en el hilo principal.
    func update() {
        let p = Awake.power()
        let want = Awake.shouldHold(enabled: enabled, working: Activity.shared.snapshot().busy && !Policy.shared.paused, ac: p.ac, battery: p.battery, allowBattery: onBattery)
        if want && !holding {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Aethryon Driver: un agente está trabajando" as CFString, &id) == kIOReturnSuccess { assertion = id; holding = true }
        } else if !want && holding { IOPMAssertionRelease(assertion); holding = false }
    }
}
