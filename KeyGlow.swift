import SwiftUI
import AppKit
import IOKit
import ServiceManagement

// MARK: - Switching rule (no hardware access)

/// Decides whether the keys should be lit. Off at or above `threshold`, on again
/// below 80% of it, and only after `needed` readings in a row agree, so small
/// changes such as a passing shadow do not make the keys flicker.
struct Switcher {
    var threshold: Double
    var needed = 3
    private(set) var lit: Bool?
    private var streak = 0

    init(threshold: Double) { self.threshold = threshold }

    /// Returns the new state when it changes, otherwise nil.
    mutating func feed(_ lux: Double) -> Bool? {
        guard let now = lit else {
            lit = lux < threshold
            return lit
        }
        let want = now ? lux < threshold : lux < threshold * 0.8
        if want == now { streak = 0; return nil }
        streak += 1
        if streak < needed { return nil }
        streak = 0
        lit = want
        return want
    }

    mutating func reset() { lit = nil; streak = 0 }
}

// MARK: - Hardware

/// The parts of Apple's private KeyboardBrightnessClient that we use.
@objc protocol KeyboardClient {
    @objc(copyKeyboardBacklightIDs) func keyboardIDs() -> Unmanaged<NSArray>?
    @objc(isKeyboardBuiltIn:) func isBuiltIn(_ id: UInt64) -> Bool
    @objc(brightnessForKeyboard:) func brightness(_ id: UInt64) -> Float
    @objc(setBrightness:forKeyboard:) func setBrightness(_ v: Float, id: UInt64) -> Bool
    @objc(isAutoBrightnessEnabledForKeyboard:) func isAuto(_ id: UInt64) -> Bool
    @objc(enableAutoBrightness:forKeyboard:) func setAuto(_ on: Bool, id: UInt64) -> Bool
}

final class Backlight {
    private let client: KeyboardClient
    private let id: UInt64

    init?() {
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
        guard let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        let object = cls.init()
        for name in ["copyKeyboardBacklightIDs", "isKeyboardBuiltIn:", "brightnessForKeyboard:",
                     "setBrightness:forKeyboard:", "isAutoBrightnessEnabledForKeyboard:",
                     "enableAutoBrightness:forKeyboard:"] {
            guard object.responds(to: NSSelectorFromString(name)) else { return nil }
        }
        client = unsafeBitCast(object, to: KeyboardClient.self)
        let ids = (client.keyboardIDs()?.takeRetainedValue() as? [NSNumber] ?? []).map(\.uint64Value)
        let c = client
        guard let found = ids.first(where: { c.isBuiltIn($0) }) else { return nil }
        id = found
    }

    var brightness: Float {
        get { client.brightness(id) }
        set { _ = client.setBrightness(newValue, id: id) }
    }
    var systemAuto: Bool {
        get { client.isAuto(id) }
        set { _ = client.setAuto(newValue, id: id) }
    }
}

final class LightSensor {
    private var service: io_service_t = 0

    init() {
        var iterator: io_iterator_t = 0
        guard IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane,
                                       IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS
        else { return }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            if IORegistryEntryCreateCFProperty(entry, "CurrentLux" as CFString, kCFAllocatorDefault, 0) != nil {
                service = entry
                return
            }
            IOObjectRelease(entry)
        }
    }
    deinit { if service != 0 { IOObjectRelease(service) } }

    var lux: Double? {
        guard service != 0 else { return nil }
        let value = IORegistryEntryCreateCFProperty(service, "CurrentLux" as CFString, kCFAllocatorDefault, 0)
        return (value?.takeRetainedValue() as? NSNumber)?.doubleValue
    }
}

// MARK: - App state

final class Controller: ObservableObject {
    static let shared = Controller()

    @Published var lux: Double?
    @Published var lit = false
    @Published var loginError: String?
    @Published var enabled: Bool { didSet { store.set(enabled, forKey: "enabled"); enabled ? takeOver() : handBack() } }
    @Published var threshold: Double {
        didSet { store.set(threshold, forKey: "threshold"); switcher.threshold = threshold; switcher.reset() }
    }
    @Published var level: Double {
        didSet { store.set(level, forKey: "level"); if enabled && lit { backlight?.brightness = Float(level) } }
    }

    let backlight = Backlight()
    private let sensor = LightSensor()
    private let store = UserDefaults.standard
    private var switcher: Switcher
    private var timer: Timer?

    var problem: String? {
        if backlight == nil { return "Can't control the keyboard light on this Mac." }
        if lux == nil { return "Can't read the light sensor." }
        return nil
    }

    private init() {
        store.register(defaults: ["enabled": true, "threshold": 100.0, "level": 0.5])
        enabled = store.bool(forKey: "enabled")
        let t = store.double(forKey: "threshold")
        threshold = t
        level = store.double(forKey: "level")
        switcher = Switcher(threshold: t)
    }

    func start() {
        lux = sensor.lux
        if enabled { takeOver() }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.enabled else { return }
                self.takeOver()
            }
    }

    private func tick() {
        let reading = sensor.lux
        if reading != lux { lux = reading }
        guard enabled, let reading, let change = switcher.feed(reading) else { return }
        lit = change
        backlight?.brightness = change ? Float(level) : 0
    }

    /// Turn off macOS's own adjustment so the two don't fight, then decide afresh.
    private func takeOver() {
        guard let backlight, lux != nil else { return }
        backlight.systemAuto = false
        switcher.reset()
    }

    /// Give control back to macOS with the keys lit, so its adjustment isn't stuck at zero.
    func handBack() {
        guard let backlight else { return }
        if backlight.brightness == 0 { backlight.brightness = Float(level) }
        backlight.systemAuto = true
        lit = false
    }

    func stop() {
        timer?.invalidate()
        if enabled { handBack() }
    }

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginError = nil
            } catch { loginError = error.localizedDescription }
            objectWillChange.send()
        }
    }
}

// MARK: - Menu bar icon

/// A keycap with light rays above it: filled with rays when the keys are lit,
/// an outline without rays when they are off. A template image, so macOS
/// colours it to suit a light or dark menu bar.
func keyIcon(lit: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
        NSColor.black.set()
        let cap = NSBezierPath(roundedRect: NSRect(x: 3.75, y: 1.75, width: 12.5, height: 9), xRadius: 2.5, yRadius: 2.5)
        cap.lineWidth = 1.5
        cap.stroke()
        if lit { cap.fill() }

        // The bar on the key: cut out of the filled key, drawn on the outline.
        let bar = NSBezierPath()
        bar.move(to: NSPoint(x: 7.5, y: 4.75))
        bar.line(to: NSPoint(x: 12.5, y: 4.75))
        bar.lineWidth = 1.5
        bar.lineCapStyle = .round
        if lit { NSGraphicsContext.current?.compositingOperation = .destinationOut }
        bar.stroke()
        NSGraphicsContext.current?.compositingOperation = .sourceOver

        if lit {
            let rays = NSBezierPath()
            for (from, to) in [((10, 13.5), (10, 16.5)), ((5.5, 13.2), (4, 15.6)), ((14.5, 13.2), (16, 15.6))] as [((Double, Double), (Double, Double))] {
                rays.move(to: NSPoint(x: from.0, y: from.1))
                rays.line(to: NSPoint(x: to.0, y: to.1))
            }
            rays.lineWidth = 1.5
            rays.lineCapStyle = .round
            rays.stroke()
        }
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = lit ? "KeyGlow, keys on" : "KeyGlow, keys off"
    return image
}

// MARK: - Interface

struct Panel: View {
    @ObservedObject var c = Controller.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Control keyboard light", isOn: $c.enabled).toggleStyle(.switch).font(.headline)
            if let problem = c.problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text("Light now: \(Int(c.lux ?? 0)) lux" + (c.enabled ? (c.lit ? " · keys on" : " · keys off") : " · macOS in control"))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Keys off at \(Int(c.threshold)) lux or brighter").monospacedDigit()
                Slider(value: $c.threshold, in: 5...500).accessibilityLabel("Switch-off light level")
                Button("Turn keys off in this light") {
                    // A little under the current reading, so normal variation stays above it.
                    if let lux = c.lux { c.threshold = min(500, max(5, (lux * 0.7).rounded())) }
                }.disabled(c.lux == nil)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Brightness when on: \(Int(c.level * 100))%").monospacedDigit()
                Slider(value: $c.level, in: 0.05...1).accessibilityLabel("Key brightness when on")
            }
            Divider()
            Toggle("Open at login", isOn: Binding(get: { c.opensAtLogin }, set: { c.opensAtLogin = $0 }))
            if let e = c.loginError { Text(e).font(.caption).foregroundStyle(.red) }
            Button("Quit KeyGlow") { NSApp.terminate(nil) }
        }
        .padding(16).frame(width: 290)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var signalSource: DispatchSourceSignal?
    func applicationDidFinishLaunching(_ n: Notification) {
        signal(SIGTERM, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        s.setEventHandler { NSApp.terminate(nil) }
        s.resume()
        signalSource = s
        Controller.shared.start()
    }
    func applicationWillTerminate(_ n: Notification) { Controller.shared.stop() }
}

struct KeyGlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @ObservedObject var controller = Controller.shared
    var body: some Scene {
        MenuBarExtra { Panel() } label: { Image(nsImage: keyIcon(lit: controller.lit)) }
            .menuBarExtraStyle(.window)
    }
}

// MARK: - Checks: KeyGlow --test

func runChecks() -> Never {
    var failed = false
    func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed = true } }

    var s = Switcher(threshold: 100)
    check("dark at start: on", s.feed(0) == true)
    check("one bright reading is ignored", s.feed(200) == nil && s.feed(10) == nil)
    check("steady room light: off", s.feed(200) == nil && s.feed(200) == nil && s.feed(200) == false)
    check("just under the limit: stays off", (0..<10).allSatisfy { _ in s.feed(90) == nil })
    check("dark again: on", s.feed(10) == nil && s.feed(10) == nil && s.feed(10) == true)
    var b = Switcher(threshold: 100)
    check("bright at start: off", b.feed(229) == false)

    check("light sensor readable", LightSensor().lux != nil)
    if let k = Backlight() {
        let oldAuto = k.systemAuto, old = k.brightness
        k.systemAuto = false
        k.brightness = 0; usleep(800_000)
        check("keys go to 0", k.brightness == 0)
        k.brightness = 0.5; usleep(800_000)
        check("keys go to 50%", abs(k.brightness - 0.5) < 0.05)
        k.brightness = old
        k.systemAuto = oldAuto; usleep(300_000)
        check("macOS setting restored", k.systemAuto == oldAuto)
    } else { check("keyboard light controllable", false) }
    exit(failed ? 1 : 0)
}

@main struct Main {
    static func main() {
        if CommandLine.arguments.contains("--test") { runChecks() }
        KeyGlowApp.main()
    }
}
