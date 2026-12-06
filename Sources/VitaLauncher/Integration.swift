import AppKit
import SwiftUI
import ServiceManagement
import VitaCore

/// English or Chinese, following the user's first preferred language.
func L(_ en: String, _ zh: String) -> String { L10n.chinese ? zh : en }
enum L10n { static let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false }

extension Key {
    static let useAppsKey = "useAppsKey", chosenKey = "chosenKey", usePinch = "usePinch", hotCorner = "hotCorner"
    static let setupDone = "setupDone", loginWanted = "openAtLoginWanted"
}

/// "Use Vita Launcher as the Mac's launcher": the triggers the user turned on, their live
/// status, and the hooks behind them. Settings and the setup wizard both show this.
final class LauncherIntegration: ObservableObject {
    private let defaults = UserDefaults.standard
    let keyHook = KeyHook()
    let pinchHook = PinchHook()
    let corner = HotCornerWatcher()

    @Published var useAppsKey: Bool { didSet { defaults.set(useAppsKey, forKey: Key.useAppsKey); apply() } }
    @Published var chosenKey: ChosenKey? {
        didSet { defaults.set(chosenKey.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.chosenKey); apply() }
    }
    @Published var usePinch: Bool { didSet { defaults.set(usePinch, forKey: Key.usePinch); apply() } }
    @Published var hotCorner: HotCorner { didSet { defaults.set(hotCorner.rawValue, forKey: Key.hotCorner); apply() } }
    @Published var setupDone: Bool { didSet { defaults.set(setupDone, forKey: Key.setupDone) } }

    // Live status (refreshed while a window shows it).
    @Published private(set) var accessibility = false
    @Published private(set) var keyHookRunning = false
    @Published private(set) var pinchRunning = false
    @Published private(set) var trackpad = false
    @Published private(set) var systemPinchOn = true
    @Published private(set) var inApplications = false
    @Published private(set) var openAtLogin = false
    @Published private(set) var inDock = false
    @Published private(set) var systemLauncherInDock = true
    /// The last time something opened the launcher, and how (for the test step).
    @Published private(set) var lastTrigger: (source: TriggerSource, at: Date)?
    @Published var recording = false

    /// What a trigger does: open (or close) the launcher.
    var onOpen: ((TriggerSource) -> Void)?
    var onClose: (() -> Void)?
    var log: ((String) -> Void)?
    private var timer: Timer?
    private var watchers = 0

    init() {
        let d = UserDefaults.standard
        useAppsKey = d.object(forKey: Key.useAppsKey) as? Bool ?? false
        chosenKey = d.data(forKey: Key.chosenKey).flatMap { try? JSONDecoder().decode(ChosenKey.self, from: $0) }
        usePinch = d.object(forKey: Key.usePinch) as? Bool ?? false
        hotCorner = HotCorner(rawValue: d.string(forKey: Key.hotCorner) ?? "") ?? .off
        setupDone = d.bool(forKey: Key.setupDone)
        keyHook.onTrigger = { [weak self] s in self?.fire(s) }
        pinchHook.onPinch = { [weak self] e in
            guard let self, self.usePinch else { return }
            if e == .pinchIn { self.fire(.pinch) } else { self.lastTrigger = (.spread, Date()); self.onClose?() }
        }
        corner.onTrigger = { [weak self] in self?.fire(.hotCorner) }
        refresh()
    }

    private func fire(_ s: TriggerSource) {
        lastTrigger = (s, Date())
        log?("opened by \(s.rawValue)")
        onOpen?(s)
    }

    /// Starts or stops each hook to match the settings; missing permissions just leave a hook off.
    func apply() {
        keyHook.useAppsKey = useAppsKey
        keyHook.chosen = chosenKey
        if useAppsKey || chosenKey != nil || recording {
            if !keyHook.start() { log?("Apps key: not hooked (Accessibility not granted)") }
        } else { keyHook.stop() }
        if usePinch { pinchHook.start() } else { pinchHook.stop() }
        corner.corner = hotCorner
        refresh()
    }

    func refresh() {
        let a = SystemState.accessibilityGranted
        if a != accessibility { accessibility = a }
        // Granted since the hook was asked for: start it now, without a relaunch.
        if a, (useAppsKey || chosenKey != nil), !keyHook.isRunning { keyHook.start() }
        set(\.keyHookRunning, keyHook.isRunning)
        set(\.pinchRunning, pinchHook.isRunning)
        set(\.trackpad, PinchHook.available)
        set(\.systemPinchOn, SystemState.systemPinchOn)
        set(\.inApplications, SystemState.inApplications)
        set(\.openAtLogin, SystemState.openAtLogin)
        set(\.inDock, SystemState.inDock)
        set(\.systemLauncherInDock, SystemState.systemLauncherInDock)
    }
    private func set(_ k: ReferenceWritableKeyPath<LauncherIntegration, Bool>, _ v: Bool) { if self[keyPath: k] != v { self[keyPath: k] = v } }

    /// Polls the system's state twice a second while a window shows it.
    func watch(_ on: Bool) {
        watchers = max(0, watchers + (on ? 1 : -1))
        if watchers > 0, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
        } else if watchers == 0 { timer?.invalidate(); timer = nil }
    }

    func setOpenAtLogin(_ on: Bool) {
        defaults.set(on, forKey: Key.loginWanted)
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { log?("login item: \(error.localizedDescription)") }
        refresh()
    }

    /// Records the next key pressed as the one that opens the launcher.
    func recordKey() {
        recording = true
        keyHook.onRecord = { [weak self] k in
            guard let self else { return }
            self.keyHook.onRecord = nil
            self.recording = false
            // Esc cancels.
            if !(k.kind == .key && k.code == 53) { self.chosenKey = k } else { self.apply() }
        }
        apply()
    }

    static func describe(_ k: ChosenKey) -> String {
        switch k.kind {
        case .aux:
            let names = [13: L("🚀 Apps key", "🚀 应用键"), 7: L("Mute key", "静音键"), 16: L("Play key", "播放键")]
            return names[k.code] ?? L("Special key \(k.code)", "特殊键 \(k.code)")
        case .key:
            let f = NSEvent.ModifierFlags(rawValue: UInt(k.modifiers))
            var s = ""
            if f.contains(.control) { s += "⌃" }; if f.contains(.option) { s += "⌥" }
            if f.contains(.shift) { s += "⇧" }; if f.contains(.command) { s += "⌘" }
            let named: [Int: String] = [122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
                                        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
                                        131: L("Launchpad key", "启动台键"), 160: L("Mission Control key", "调度中心键"),
                                        177: L("Spotlight key", "聚焦搜索键"), 176: L("Dictation key", "听写键"), 49: L("Space", "空格")]
            return s + (named[k.code] ?? L("key \(k.code)", "按键 \(k.code)"))
        }
    }

    /// The system's own pinch, from the setup wizard's button (see `SystemState.setSystemPinch`).
    func setSystemPinch(_ on: Bool) {
        let ok = SystemState.setSystemPinch(on)
        log?("system pinch \(on ? "on" : "off")\(ok ? "" : " (not confirmed)")")
        refresh()
    }

    /// Vita Launcher in the Dock in place of Apps, or back (see `SystemState.swapDockIcon`).
    func swapDock(restore: Bool) {
        let ok = SystemState.swapDockIcon(restore: restore)
        log?("dock \(restore ? "restored" : "swapped")\(ok ? "" : " (failed)")")
        refresh()
    }

    /// Moves this copy to /Applications and opens it from there (asked for by a button).
    func moveToApplications() -> Bool {
        let src = Bundle.main.bundleURL
        let dst = URL(fileURLWithPath: "/Applications/Vita Launcher.app")
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: dst.path) { try fm.trashItem(at: dst, resultingItemURL: nil) }
            try fm.copyItem(at: src, to: dst)
        } catch { log?("move to Applications: \(error.localizedDescription)"); return false }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        cfg.arguments = ["--setup"]
        NSWorkspace.shared.openApplication(at: dst, configuration: cfg) { _, _ in
            DispatchQueue.main.async {
                try? fm.trashItem(at: src, resultingItemURL: nil)
                NSApp.terminate(nil)
            }
        }
        return true
    }
}

// MARK: - Views

/// A live status line: green tick, or a grey circle.
struct StatusLine: View {
    var ok: Bool
    var text: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dotted")
                .foregroundStyle(ok ? Color.green : Color.secondary)
            Text(text).font(.callout).foregroundStyle(ok ? .primary : .secondary)
        }
    }
}

/// The Settings section: every trigger with its switch and live status.
struct IntegrationSettingsView: View {
    @ObservedObject var it: LauncherIntegration
    var openSetup: (Bool) -> Void

    var body: some View {
        Section {
            Toggle(L("Apps (🚀) key opens Vita Launcher", "应用（🚀）键打开 Vita Launcher"), isOn: $it.useAppsKey)
            HStack {
                Text(L("Your own key", "自定义按键"))
                Spacer()
                Text(it.recording ? L("Press a key… (Esc cancels)", "请按一个键…（Esc 取消）") : it.chosenKey.map(LauncherIntegration.describe) ?? L("None", "无"))
                    .foregroundStyle(.secondary)
                Button(L("Record…", "录制…")) { it.recordKey() }.disabled(it.recording || !it.accessibility)
                if it.chosenKey != nil { Button(L("Clear", "清除")) { it.chosenKey = nil } }
            }
            if it.useAppsKey || it.chosenKey != nil {
                StatusLine(ok: it.keyHookRunning, text: it.keyHookRunning ? L("Keys hooked", "按键已接管")
                           : L("Needs Accessibility permission", "需要“辅助功能”权限"))
                if !it.accessibility {
                    Button(L("Open Privacy & Security › Accessibility", "打开 隐私与安全性 › 辅助功能")) { SystemState.requestAccessibility(); SystemPane.accessibility.open() }
                }
            }
            Toggle(L("Four-finger pinch opens, spread closes", "四指捏合打开，张开关闭"), isOn: $it.usePinch)
            if it.usePinch {
                StatusLine(ok: it.pinchRunning, text: it.pinchRunning ? L("Watching the trackpad", "正在识别触控板")
                           : it.trackpad ? L("Not running", "未运行") : L("No trackpad found", "未找到触控板"))
                StatusLine(ok: !it.systemPinchOn, text: it.systemPinchOn ? (SystemState.pinchSwitchInSettings
                    ? L("The system's pinch is still on: turn off “Launchpad” in Trackpad › More Gestures", "系统的捏合手势仍开着：请到 触控板 › 更多手势 关闭“启动台”")
                    : L("The system's pinch is still on: turn it off in Set Up Step by Step › step 3", "系统的捏合手势仍开着：请在 分步设置 › 第 3 步 关闭"))
                           : L("System pinch is off", "系统捏合手势已关闭"))
            }
            Picker(L("Hot corner", "触发角"), selection: $it.hotCorner) {
                Text(L("Off", "关")).tag(HotCorner.off)
                Text(L("Top left", "左上角")).tag(HotCorner.topLeft)
                Text(L("Top right", "右上角")).tag(HotCorner.topRight)
                Text(L("Bottom left", "左下角")).tag(HotCorner.bottomLeft)
                Text(L("Bottom right", "右下角")).tag(HotCorner.bottomRight)
            }
            StatusLine(ok: it.inDock, text: it.inDock ? L("Kept in the Dock", "已固定在程序坞") : L("Not kept in the Dock", "未固定在程序坞"))
            StatusLine(ok: !it.systemLauncherInDock, text: it.systemLauncherInDock ? L("The system's Apps icon is in the Dock", "程序坞里还有系统的“应用程序”图标")
                       : L("System Apps icon removed from the Dock", "已从程序坞移除系统“应用程序”图标"))
            HStack {
                Button(L("Set Up Step by Step…", "分步设置…")) { openSetup(false) }
                Button(L("Restore the System Launcher…", "恢复系统启动器…")) { openSetup(true) }
            }
        } header: {
            Text(L("Use as the Mac's Launcher", "作为 Mac 的默认启动器"))
        }
    }
}

/// The setup wizard: one step a screen, one big button a step. A step moves on by itself
/// as soon as its check turns green, and steps already done are passed over, so setup takes
/// a few clicks. `undo` walks the same ground back to the system's launcher.
struct SetupWizardView: View {
    @ObservedObject var it: LauncherIntegration
    var undo: Bool
    var finish: () -> Void
    @State var step = 0
    /// Opened at a given step on purpose: stay there rather than jump to the first open step.
    var pinned = false

    static let size = CGSize(width: 540, height: 470)

    /// `ready`: when to move on by itself (defaults to `done`).
    private struct Step { var title: String; var body: AnyView; var done: Bool; var ready: Bool? = nil }

    private var steps: [Step] { undo ? undoSteps : setupSteps }
    private var current: Step { steps[min(step, steps.count - 1)] }
    private var isLast: Bool { step >= steps.count - 1 }

    var body: some View {
        let s = current
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(L("Step \(step + 1) of \(steps.count)", "第 \(step + 1) 步，共 \(steps.count) 步")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 5) {
                    ForEach(0..<steps.count, id: \.self) { i in
                        Capsule().fill(i == step ? Color.accentColor : (steps[i].done ? Color.green : Color.secondary.opacity(0.3)))
                            .frame(width: i == step ? 18 : 8, height: 8)
                            .onTapGesture { step = i }
                    }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: s.done ? "checkmark.circle.fill" : "circle.dotted").foregroundStyle(s.done ? .green : .secondary).font(.title)
                Text(s.title).font(.title.weight(.semibold))
            }
            s.body
            Spacer(minLength: 0)
            HStack {
                if step > 0 { Button(L("Back", "上一步")) { step -= 1 } }
                Spacer()
                if isLast {
                    Button(L("Done", "完成")) { finish() }.keyboardShortcut(.defaultAction).controlSize(.large)
                } else {
                    Button(s.done ? L("Next", "下一步") : L("Skip", "跳过")) { step = nextOpen(after: step) }
                }
            }
        }
        .padding(28)
        .frame(width: Self.size.width, height: Self.size.height)
        .onAppear {
            it.watch(true)
            if !pinned, step == 0 { step = firstOpen(from: 0) }
        }
        .onDisappear { it.watch(false) }
        .onChange(of: current.ready ?? current.done) { _, ready in
            guard ready, !isLast else { return }
            let from = step
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                if step == from, current.ready ?? current.done { withAnimation { step = nextOpen(after: from) } }
            }
        }
    }

    private func firstOpen(from i: Int) -> Int { (i..<steps.count).first { !steps[$0].done } ?? steps.count - 1 }
    private func nextOpen(after i: Int) -> Int { firstOpen(from: min(i + 1, steps.count - 1)) }

    private func text(_ en: String, _ zh: String) -> some View {
        Text(L(en, zh)).font(.title3).fixedSize(horizontal: false, vertical: true)
    }

    private var setupSteps: [Step] {
        [
            Step(title: L("Open at login", "登录时打开"), body: AnyView(VStack(alignment: .leading, spacing: 14) {
                text("So Vita Launcher is always ready.", "让 Vita Launcher 随时可用。")
                if !it.inApplications {
                    BigButton(L("Move to Applications", "移到“应用程序”")) { _ = it.moveToApplications() }
                } else {
                    BigButton(L("Turn On", "开启"), disabled: it.openAtLogin) { it.setOpenAtLogin(true) }
                }
                StatusLine(ok: it.inApplications && it.openAtLogin, text: L("Opens at login", "登录时打开"))
            }), done: it.inApplications && it.openAtLogin),

            Step(title: L("The 🚀 key", "🚀 键"), body: AnyView(VStack(alignment: .leading, spacing: 14) {
                text("Click the button, then switch on “Vita Launcher” in the list.",
                     "点下面的按钮，然后在列表里打开“Vita Launcher”的开关。")
                BigButton(L("Open Settings", "打开设置"), disabled: it.accessibility && it.keyHookRunning) {
                    it.useAppsKey = true
                    SystemState.requestAccessibility()
                    SystemPane.accessibility.open()
                }
                StatusLine(ok: it.accessibility && it.keyHookRunning && it.useAppsKey, text: L("🚀 key opens Vita Launcher", "🚀 键会打开 Vita Launcher"))
            }), done: it.accessibility && it.keyHookRunning && it.useAppsKey),

            Step(title: L("Four-finger pinch", "四指捏合"), body: AnyView(PinchStepView(it: it, undo: false)),
                 done: !it.systemPinchOn && it.pinchRunning && it.usePinch,
                 ready: !it.systemPinchOn && it.usePinch && (PinchStepView.felt(it) || !it.trackpad)),

            Step(title: L("The Dock", "程序坞"), body: AnyView(VStack(alignment: .leading, spacing: 14) {
                text("Put Vita Launcher in the Dock where Apps is now.", "用 Vita Launcher 替换程序坞里的“应用程序”。")
                BigButton(L("Replace in Dock", "替换程序坞图标"), disabled: it.inDock && !it.systemLauncherInDock) { it.swapDock(restore: false) }
                StatusLine(ok: it.inDock && !it.systemLauncherInDock, text: L("Vita Launcher is in the Dock", "Vita Launcher 已在程序坞"))
            }), done: it.inDock && !it.systemLauncherInDock),

            Step(title: L("Try it", "试一试"), body: AnyView(VStack(alignment: .leading, spacing: 14) {
                text("Press 🚀, pinch with four fingers, or press ⌃⌥V.", "按 🚀 键、四指捏合，或按 ⌃⌥V。")
                if let t = it.lastTrigger, Date().timeIntervalSince(t.at) < 120 {
                    StatusLine(ok: true, text: L("It works ✓", "设置成功 ✓"))
                } else {
                    StatusLine(ok: false, text: L("Waiting…", "等待中…"))
                }
            }), done: it.lastTrigger.map { Date().timeIntervalSince($0.at) < 120 } ?? false),
        ]
    }

    static func zhName(_ s: TriggerSource) -> String {
        switch s {
        case .appsKey: return "应用键"
        case .chosenKey: return "自定义按键"
        case .pinch: return "四指捏合"
        case .spread: return "四指张开"
        case .hotCorner: return "触发角"
        }
    }

    private var undoSteps: [Step] {
        let stopped = !it.useAppsKey && it.chosenKey == nil && !it.usePinch && it.hotCorner == .off
        return [
            Step(title: L("Stop taking over", "停止接管"), body: AnyView(VStack(alignment: .leading, spacing: 14) {
                text("The 🚀 key, pinch and hot corner go back to the system. ⌃⌥V still works.",
                     "🚀 键、捏合和触发角还给系统。⌃⌥V 仍然可用。")
                BigButton(L("Stop", "停止"), disabled: stopped) { it.useAppsKey = false; it.chosenKey = nil; it.usePinch = false; it.hotCorner = .off }
                StatusLine(ok: stopped, text: L("Nothing taken over", "已全部停止接管"))
            }), done: stopped),
            Step(title: L("Pinch back on", "恢复系统捏合"), body: AnyView(PinchStepView(it: it, undo: true)), done: it.systemPinchOn),
            Step(title: L("Apps back in the Dock", "把“应用程序”放回程序坞"), body: AnyView(VStack(alignment: .leading, spacing: 14) {
                text("Put Apps back in the Dock where Vita Launcher is.", "把程序坞里的 Vita Launcher 换回“应用程序”。")
                BigButton(L("Put Apps Back", "放回“应用程序”"), disabled: it.systemLauncherInDock) { it.swapDock(restore: true) }
                StatusLine(ok: it.systemLauncherInDock, text: L("Apps is in the Dock", "“应用程序”已在程序坞"))
            }), done: it.systemLauncherInDock),
            Step(title: L("Open at login", "登录时打开"), body: AnyView(VStack(alignment: .leading, spacing: 14) {
                text("Optional: stop Vita Launcher opening at login.", "可选：不再在登录时打开 Vita Launcher。")
                BigButton(L("Turn Off", "关闭"), disabled: !it.openAtLogin) { it.setOpenAtLogin(false) }
                StatusLine(ok: !it.openAtLogin, text: L("Does not open at login", "登录时不打开"))
            }), done: true),
        ]
    }
}

/// The one big button of a step.
struct BigButton: View {
    var title: String
    var disabled = false
    var action: () -> Void
    init(_ title: String, disabled: Bool = false, action: @escaping () -> Void) { self.title = title; self.disabled = disabled; self.action = action }
    var body: some View {
        Button(action: action) { Text(title).font(.title3.weight(.semibold)).frame(minWidth: 240) }
            .buttonStyle(.borderedProminent).controlSize(.extraLarge).disabled(disabled)
    }
}

/// Pictures of every step of both wizards (`--setup-shots <dir>`), for checking the layout
/// and both languages without a window on screen.
enum SetupShots {
    static func run(dir: String) -> Int32 {
        let it = LauncherIntegration()
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for undo in [false, true] {
            for k in 0..<(undo ? 4 : 5) {
                let v = NSHostingView(rootView: SetupWizardView(it: it, undo: undo, finish: {}, step: k, pinned: true)
                    .background(Color(nsColor: .windowBackgroundColor)))
                v.frame = NSRect(origin: .zero, size: SetupWizardView.size)
                v.layoutSubtreeIfNeeded()
                guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return 1 }
                v.cacheDisplay(in: v.bounds, to: rep)
                let name = "\(dir)/\(undo ? "restore" : "setup")-\(k + 1).png"
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: name))
                print(name)
            }
        }
        return 0
    }
}

/// The window around the setup wizard.
final class SetupWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    init(integration: LauncherIntegration, undo: Bool, step: Int = 0, finish: @escaping () -> Void) {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: SetupWizardView.size), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = undo ? L("Restore the System Launcher", "恢复系统启动器") : L("Set Up Vita Launcher", "设置 Vita Launcher")
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        w.contentViewController = NSHostingController(rootView: SetupWizardView(it: integration, undo: undo, finish: finish, step: step, pinned: step > 0))
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }
    func windowWillClose(_ notification: Notification) { onClose?() }
}
