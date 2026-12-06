import AppKit
import ApplicationServices
import ServiceManagement
import VitaCore

// The ways the system opens its own launcher (the Apps key, the four-finger pinch, the Dock),
// taken over for Vita Launcher once the user has set it up. macOS has no setting for "default
// launcher": each trigger is hooked here, and the user turns the system's own one off in
// System Settings (the setup wizard shows where). The one exception is the system's pinch on
// macOS 26, which has no switch in System Settings: `setSystemPinch` changes it, and only when
// the user clicks the button for it in the setup wizard.

/// Opens a pane of System Settings.
enum SystemPane: String {
    case accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    case inputMonitoring = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
    case trackpad = "x-apple.systempreferences:com.apple.Trackpad-Settings.extension"
    case loginItems = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    case desktopDock = "x-apple.systempreferences:com.apple.Desktop-Settings.extension"

    func open() { if let u = URL(string: rawValue) { NSWorkspace.shared.open(u) } }
}

/// What the system says now (read only).
enum SystemState {
    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    /// Asks once (macOS shows its own dialog that leads to the Accessibility list).
    static func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }

    static var inApplications: Bool { Bundle.main.bundlePath.hasPrefix("/Applications/") }
    static var openAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    private static func dock(_ key: String) -> Any? {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        return CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString)
    }

    /// The system's pinch for its launcher (Trackpad › More Gestures). On unless turned off.
    static var systemPinchOn: Bool {
        if let v = dock("showLaunchpadGestureEnabled") as? Bool { return v }
        if let v = dock("showLaunchpadGestureEnabled") as? Int { return v != 0 }
        return true
    }

    /// Whether System Settings › Trackpad › More Gestures still has a "Launchpad" row with a
    /// switch. macOS 26 dropped the row (the tab lists Swipe between pages, Swipe between
    /// full-screen applications, Notification Center, Mission Control, App Exposé and Show
    /// Desktop) but the Dock still reads the same preference.
    static var pinchSwitchInSettings: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26 }

    /// Turns the system's pinch on or off: the preference the old Launchpad switch wrote, then a
    /// Dock restart so it is read (the Dock's icons blink once). Only from a button the user clicks.
    @discardableResult
    static func setSystemPinch(_ on: Bool) -> Bool {
        CFPreferencesSetAppValue("showLaunchpadGestureEnabled" as CFString, on as CFBoolean, "com.apple.dock" as CFString)
        guard CFPreferencesAppSynchronize("com.apple.dock" as CFString) else { return false }
        restartDock()
        return systemPinchOn == on
    }

    /// Restarts the Dock so it reads its preferences again (its icons blink once).
    static func restartDock() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["Dock"]
        try? p.run()
        p.waitUntilExit()
    }

    /// Puts Vita Launcher in the Dock where the system's Apps icon was (or Apps back where Vita
    /// Launcher was, for `restore`), in one Dock restart. Only from a button the user clicks;
    /// the Dock as it was first is kept in Vita Launcher's own defaults.
    @discardableResult
    static func swapDockIcon(restore: Bool) -> Bool {
        let dockID = "com.apple.dock" as CFString
        CFPreferencesAppSynchronize(dockID)
        guard var items = CFPreferencesCopyAppValue("persistent-apps" as CFString, dockID) as? [[String: Any]] else { return false }
        if UserDefaults.standard.object(forKey: "dockBackup") == nil { UserDefaults.standard.set(items, forKey: "dockBackup") }
        func path(_ item: [String: Any]) -> String {
            let s = ((item["tile-data"] as? [String: Any])?["file-data"] as? [String: Any])?["_CFURLString"] as? String ?? ""
            return URL(string: s)?.path ?? s
        }
        func tile(_ appPath: String) -> [String: Any] {
            let url = URL(fileURLWithPath: appPath, isDirectory: true)
            return ["tile-type": "file-tile",
                    "tile-data": ["file-data": ["_CFURLString": url.absoluteString, "_CFURLStringType": 15],
                                  "file-label": url.deletingPathExtension().lastPathComponent,
                                  "bundle-identifier": Bundle(url: url)?.bundleIdentifier ?? ""] as [String: Any]]
        }
        let isVita: (String) -> Bool = { $0.hasSuffix("/Vita Launcher.app") || $0.hasSuffix("/VitaLauncher.app") }
        let isApps: (String) -> Bool = { $0.hasSuffix("/Apps.app") || $0.hasSuffix("/Launchpad.app") }
        let (remove, add, addPath) = restore ? (isVita, isApps, systemLauncherPath) : (isApps, isVita, "/Applications/Vita Launcher.app")
        let at = items.firstIndex { remove(path($0)) } ?? (restore ? 0 : 1)
        items.removeAll { remove(path($0)) }
        if !items.contains(where: { add(path($0)) }) { items.insert(tile(addPath), at: min(at, items.count)) }
        CFPreferencesSetAppValue("persistent-apps" as CFString, items as CFArray, dockID)
        guard CFPreferencesAppSynchronize(dockID) else { return false }
        restartDock()
        return true
    }

    /// The apps kept in the Dock (their file paths).
    static var dockApps: [String] {
        guard let items = dock("persistent-apps") as? [[String: Any]] else { return [] }
        return items.compactMap { ($0["tile-data"] as? [String: Any])?["file-data"] as? [String: Any] }
            .compactMap { $0["_CFURLString"] as? String }
            .compactMap { URL(string: $0)?.path ?? $0 }
    }
    static var inDock: Bool { dockApps.contains { $0.hasSuffix("/Vita Launcher.app") || $0.hasSuffix("/VitaLauncher.app") } }
    /// The system launcher's Dock icon ("Apps" on macOS 26, "Launchpad" before).
    static var systemLauncherInDock: Bool { dockApps.contains { $0.hasSuffix("/Apps.app") || $0.hasSuffix("/Launchpad.app") } }
    static var systemLauncherPath: String {
        FileManager.default.fileExists(atPath: "/System/Applications/Apps.app") ? "/System/Applications/Apps.app" : "/System/Applications/Launchpad.app"
    }
}

/// Where a trigger came from (shown in setup's test step and logged).
enum TriggerSource: String { case appsKey = "Apps key", chosenKey = "chosen key", pinch = "pinch", spread = "spread", hotCorner = "hot corner" }

/// The Apps (🚀) key and a key the user chose, through a session event tap. The tap needs
/// Accessibility; without it nothing is hooked and the rest of the app works as before.
final class KeyHook {
    fileprivate static var shared: KeyHook?
    var onTrigger: ((TriggerSource) -> Void)?
    /// While set, the next key pressed is reported here (and swallowed) instead of acting.
    var onRecord: ((ChosenKey) -> Void)?
    var useAppsKey = true
    var chosen: ChosenKey?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// Starts the tap if it can (Accessibility granted). Returns whether it runs.
    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        stop()
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << 14)   // 14: NX_SYSDEFINED
        KeyHook.shared = self
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(mask), callback: keyTapCallback, userInfo: nil) else { return false }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
    }

    /// Decides what to do with one event: nil swallows it.
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let pass = Unmanaged.passUnretained(event)
        if type.rawValue == 14 {
            guard let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == Int16(LaunchKey.auxControlSubtype) else { return pass }
            let aux = LaunchKey.decode(data1: ns.data1)
            if let rec = onRecord {
                if aux.isDown { DispatchQueue.main.async { rec(ChosenKey(kind: .aux, code: aux.code)) } }
                return nil
            }
            let mine = (useAppsKey && aux.code == LaunchKey.launchPanelAuxCode) || (chosen?.kind == .aux && chosen?.code == aux.code)
            guard mine else { return pass }
            if aux.isDown && !aux.isRepeat {
                let src: TriggerSource = aux.code == LaunchKey.launchPanelAuxCode && useAppsKey ? .appsKey : .chosenKey
                DispatchQueue.main.async { [weak self] in self?.onTrigger?(src) }
            }
            return nil
        }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let mods = event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
        if let rec = onRecord {
            if type == .keyDown { DispatchQueue.main.async { rec(ChosenKey(kind: .key, code: code, modifiers: UInt(mods.rawValue))) } }
            return nil
        }
        let mine = (useAppsKey && code == LaunchKey.launchpadKeyCode)
            || (chosen?.kind == .key && chosen?.code == code && chosen?.modifiers == UInt(mods.rawValue))
        guard mine else { return pass }
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            let src: TriggerSource = code == LaunchKey.launchpadKeyCode && useAppsKey ? .appsKey : .chosenKey
            DispatchQueue.main.async { [weak self] in self?.onTrigger?(src) }
        }
        return nil
    }
}

private func keyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    KeyHook.shared?.handle(type, event) ?? Unmanaged.passUnretained(event)
}

/// The four-finger pinch, from the trackpad's raw contacts (MultitouchSupport, loaded at run
/// time; the same source the system's own gestures use). Needs no permission. If the private
/// framework is missing or changes, the pinch is simply not available.
final class PinchHook {
    fileprivate static var shared: PinchHook?
    var onPinch: ((PinchDetector.Event) -> Void)?
    private var detector = PinchDetector()
    private let lock = NSLock()
    private var devices: [UnsafeMutableRawPointer] = []
    private(set) var lastFrame = 0.0

    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (UnsafeMutableRawPointer?, Callback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer?) -> Void

    private static let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
    private static func sym<T>(_ name: String, _: T.Type) -> T? {
        guard let lib, let p = dlsym(lib, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    var isRunning: Bool { !devices.isEmpty }
    /// A trackpad is there (built-in or Magic Trackpad).
    static var available: Bool {
        guard let create = sym("MTDeviceCreateList", CreateList.self), let list = create()?.takeRetainedValue() else { return false }
        return CFArrayGetCount(list) > 0
    }

    @discardableResult
    func start() -> Bool {
        guard devices.isEmpty, let create = Self.sym("MTDeviceCreateList", CreateList.self),
              let register = Self.sym("MTRegisterContactFrameCallback", Register.self),
              let startDev = Self.sym("MTDeviceStart", Start.self),
              let list = create()?.takeRetainedValue() else { return isRunning }
        PinchHook.shared = self
        for i in 0..<CFArrayGetCount(list) {
            guard let d = CFArrayGetValueAtIndex(list, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: d)
            register(dev, pinchCallback)
            startDev(dev, 0)
            devices.append(dev)
        }
        return isRunning
    }

    func stop() {
        if let stopDev = Self.sym("MTDeviceStop", Stop.self) { for d in devices { stopDev(d) } }
        devices = []
    }

    /// One frame of contacts, on the multitouch thread. The contact record is 96 bytes; the
    /// normalized position is two floats at offset 32 (as every MultitouchSupport client reads it).
    fileprivate func frame(_ touches: UnsafeMutableRawPointer?, _ count: Int32) {
        var pts: [(x: Double, y: Double)] = []
        if let touches, count > 0 {
            for i in 0..<Int(min(count, 11)) {
                let base = touches + i * 96
                pts.append((Double(base.load(fromByteOffset: 32, as: Float.self)), Double(base.load(fromByteOffset: 36, as: Float.self))))
            }
        }
        lock.lock()
        lastFrame = CACurrentMediaTime()
        let e = detector.frame(pts)
        lock.unlock()
        if let e { DispatchQueue.main.async { [weak self] in self?.onPinch?(e) } }
    }
}

private let pinchCallback: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32 = { _, touches, count, _, _ in
    PinchHook.shared?.frame(touches, count)
    return 0
}

/// A hot corner: the pointer resting in it for a moment opens the launcher. Watches pointer
/// moves (no permission needed) only while one is chosen.
final class HotCornerWatcher {
    var corner: HotCorner = .off { didSet { update() } }
    var onTrigger: (() -> Void)?
    private var monitor: Any?
    private var enteredAt: Double?
    private var armed = true

    private func update() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        guard corner != .off else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in self?.moved() }
    }

    private func moved() {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(p) }) else { return }
        if corner.contains(p, in: screen.frame) {
            let now = CACurrentMediaTime()
            if enteredAt == nil { enteredAt = now }
            // Rests 0.25 s: checked again shortly, as the pointer may not move any more.
            if armed {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
                    guard let self, self.armed, let t = self.enteredAt, CACurrentMediaTime() - t >= 0.25,
                          self.corner.contains(NSEvent.mouseLocation, in: screen.frame) else { return }
                    self.armed = false
                    self.onTrigger?()
                }
            }
        } else {
            enteredAt = nil
            armed = true
        }
    }
}
