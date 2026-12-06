import SwiftUI
import VitaCore

// Step 3 of the setup wizard (and step 2 of the restore one): the system's own four-finger
// pinch. One button (or, before macOS 26, the exact words System Settings uses and a drawn
// sketch of the pane), a live status line and a place to try the pinch.
//
// The labels are the system's own (TrackpadExtension's Localizable strings):
//   tabs   “Point & Click” / “Scroll & Zoom” / “More Gestures”   光标与点按 / 滚动与缩放 / 更多手势
//   row    “Launchpad” — “Pinch with thumb and three fingers”    启动台 — 捏拢拇指和其他三指
// macOS 26 dropped the Launchpad row from More Gestures, so there the switch is a button here.

struct PinchStepView: View {
    @ObservedObject var it: LauncherIntegration
    var undo: Bool
    private let inSettings = SystemState.pinchSwitchInSettings

    /// Whether our pinch detection fired in the last minute.
    static func felt(_ it: LauncherIntegration) -> Bool {
        guard let t = it.lastTrigger, t.source == .pinch || t.source == .spread else { return false }
        return Date().timeIntervalSince(t.at) < 60
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if inSettings { settingsSteps } else { buttonStep }
            systemStatus
            if !undo, !it.systemPinchOn { tryIt }
        }
    }

    /// macOS 26 and later: System Settings has no switch for it, so the switch is here.
    @ViewBuilder private var buttonStep: some View {
        Text(undo ? L("Give the pinch back to the system.", "把捏合手势还给系统。")
                  : L("Turn off the Mac's own pinch, so the pinch opens Vita Launcher.", "关掉 Mac 自带的捏合，让捏合打开 Vita Launcher。"))
            .font(.title3).fixedSize(horizontal: false, vertical: true)
        if undo {
            BigButton(L("Turn System Pinch On", "打开系统捏合"), disabled: it.systemPinchOn) { it.setSystemPinch(true) }
        } else {
            BigButton(L("Turn Off System Pinch", "关闭系统捏合"), disabled: !it.systemPinchOn && it.usePinch) {
                it.usePinch = true
                if it.systemPinchOn { it.setSystemPinch(false) }
            }
        }
        Text(L("On macOS 26 this switch is no longer in System Settings › Trackpad › More Gestures.",
               "macOS 26 的 系统设置 › 触控板 › 更多手势 里已经没有这个开关。"))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    /// Before macOS 26: the switch is in System Settings, with a sketch of where.
    @ViewBuilder private var settingsSteps: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                BigButton(L("Open Trackpad Settings", "打开触控板设置")) { if !undo { it.usePinch = true }; SystemPane.trackpad.open() }
                SubStep(n: 2, text: L("Click “More Gestures”.", "点“更多手势”。"))
                SubStep(n: 3, text: undo ? L("Turn “Launchpad” on.", "打开“启动台”的开关。") : L("Turn “Launchpad” off.", "关闭“启动台”的开关。"))
            }
            TrackpadPaneSketch(hasPinchRow: true, pinchOn: it.systemPinchOn)
        }
    }

    private var systemStatus: some View {
        let target = undo ? it.systemPinchOn : !it.systemPinchOn
        let text = it.systemPinchOn
            ? (undo ? L("System pinch: ON ✓", "系统捏合：已开启 ✓") : L("System pinch: ON → turn it off", "系统捏合：开启 → 请关闭"))
            : (undo ? L("System pinch: OFF → turn it on", "系统捏合：已关闭 → 请打开") : L("System pinch: OFF ✓", "系统捏合：已关闭 ✓"))
        return StatusLine(ok: target, text: text)
    }

    private var tryIt: some View {
        let felt = Self.felt(it)
        return HStack(spacing: 12) {
            PinchSketch(felt: felt)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Now try it: pinch thumb and three fingers.", "现在试一下：拇指和其他三指捏拢。")).fixedSize(horizontal: false, vertical: true)
                if !it.trackpad {
                    StatusLine(ok: false, text: L("No trackpad found", "没有找到触控板"))
                } else {
                    StatusLine(ok: felt, text: felt ? L("Pinch works ✓", "捏合可用 ✓") : L("Waiting for the pinch…", "等待捏合…"))
                }
            }
        }
    }
}

/// One numbered line.
private struct SubStep: View {
    var n: Int
    var text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.caption.weight(.bold)).foregroundStyle(.white)
                .frame(width: 18, height: 18).background(Circle().fill(Color.accentColor))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A drawn sketch of System Settings › Trackpad › More Gestures (not a screenshot). The tab and
/// the pinch row are ringed in orange; on macOS 26 the row is missing and shows as a dashed slot.
struct TrackpadPaneSketch: View {
    var hasPinchRow: Bool
    var pinchOn: Bool
    private let ring = Color.orange

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.secondary.opacity(0.45)).frame(width: 5, height: 5) }
                Text(L("Trackpad", "触控板")).font(.system(size: 9, weight: .semibold)).padding(.leading, 6)
            }
            HStack(spacing: 0) {
                tab(L("Point & Click", "光标与点按"), on: false)
                tab(L("Scroll & Zoom", "滚动与缩放"), on: false)
                tab(L("More Gestures", "更多手势"), on: true)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(ring, lineWidth: 2).padding(-2))
                    .overlay(alignment: .topTrailing) { badge(hasPinchRow ? 2 : nil) }
            }
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.12)))
            VStack(spacing: 0) {
                row(L("Swipe between pages", "轻扫切换页面"), popup: true)
                row(L("Swipe between full-screen applications", "轻扫切换全屏显示应用程序"), popup: true)
                row(L("Notification Center", "通知中心"), popup: false, on: true)
                row(L("Mission Control", "调度中心"), popup: true)
                row(L("App Exposé", "App Exposé"), popup: true)
                if hasPinchRow { pinchRow }
                row(L("Show Desktop", "显示桌面"), popup: false, on: true)
                if !hasPinchRow { missingRow }
            }
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.08)))
        }
        .padding(8)
        .frame(width: 250)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Sketch of System Settings, Trackpad, More Gestures", "系统设置 › 触控板 › 更多手势 的示意图"))
    }

    private func tab(_ t: String, on: Bool) -> some View {
        Text(t).font(.system(size: 8, weight: on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 3).fill(on ? Color.secondary.opacity(0.3) : .clear))
    }

    private func row(_ t: String, popup: Bool, on: Bool = false) -> some View {
        HStack {
            Text(t).font(.system(size: 8)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            if popup {
                Capsule().fill(Color.secondary.opacity(0.25)).frame(width: 42, height: 8)
            } else {
                sw(on)
            }
        }
        .padding(.horizontal, 6).frame(height: 15)
    }

    private func sw(_ on: Bool) -> some View {
        Capsule().fill(on ? Color.accentColor : Color.secondary.opacity(0.35)).frame(width: 18, height: 10)
            .overlay(alignment: on ? .trailing : .leading) { Circle().fill(.white).frame(width: 8, height: 8).padding(1) }
    }

    private var pinchRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(L("Launchpad", "启动台")).font(.system(size: 8, weight: .semibold))
                Text(L("Pinch with thumb and three fingers", "捏拢拇指和其他三指")).font(.system(size: 7)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            sw(pinchOn)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(ring, lineWidth: 2).padding(-3))
                .overlay(alignment: .topTrailing) { badge(3).offset(x: 8, y: -8) }
        }
        .padding(.horizontal, 6).frame(height: 22)
        .background(ring.opacity(0.12))
    }

    private var missingRow: some View {
        HStack {
            Text(L("Launchpad — not on macOS 26", "启动台 —— macOS 26 已没有这一行"))
                .font(.system(size: 8, weight: .semibold)).foregroundStyle(ring)
            Spacer()
            Image(systemName: "nosign").font(.system(size: 9)).foregroundStyle(ring)
        }
        .padding(.horizontal, 6).frame(height: 18)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(ring, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])).padding(1))
    }

    @ViewBuilder private func badge(_ n: Int?) -> some View {
        if let n {
            Text("\(n)").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                .frame(width: 13, height: 13).background(Circle().fill(ring)).offset(x: 5, y: -7)
        }
    }
}

/// A drawn trackpad with a thumb and three fingers closing in; green once the pinch is felt.
struct PinchSketch: View {
    var felt: Bool
    var body: some View {
        Canvas { ctx, size in
            let pad = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
            let color: Color = felt ? .green : .secondary
            ctx.fill(Path(roundedRect: pad, cornerRadius: 10), with: .color(color.opacity(0.10)))
            ctx.stroke(Path(roundedRect: pad, cornerRadius: 10), with: .color(color.opacity(0.7)), lineWidth: felt ? 2 : 1)
            let c = CGPoint(x: pad.midX, y: pad.midY + 4)
            // Thumb at the bottom left, three fingers along the top, each with an arrow to the middle.
            let tips = [CGPoint(x: pad.minX + 34, y: pad.maxY - 18), CGPoint(x: pad.midX - 30, y: pad.minY + 18),
                        CGPoint(x: pad.midX + 2, y: pad.minY + 13), CGPoint(x: pad.midX + 34, y: pad.minY + 18)]
            for (i, p) in tips.enumerated() {
                let r: CGFloat = i == 0 ? 8 : 6.5
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(Color.accentColor.opacity(0.85)))
                let dx = c.x - p.x, dy = c.y - p.y, len = hypot(dx, dy)
                let ux = dx / len, uy = dy / len
                let a = CGPoint(x: p.x + ux * (r + 3), y: p.y + uy * (r + 3))
                let b = CGPoint(x: c.x - ux * 9, y: c.y - uy * 9)
                var line = Path(); line.move(to: a); line.addLine(to: b)
                ctx.stroke(line, with: .color(.primary.opacity(0.6)), lineWidth: 1.4)
                var head = Path()
                head.move(to: b)
                head.addLine(to: CGPoint(x: b.x - ux * 5 - uy * 3.5, y: b.y - uy * 5 + ux * 3.5))
                head.move(to: b)
                head.addLine(to: CGPoint(x: b.x - ux * 5 + uy * 3.5, y: b.y - uy * 5 - ux * 3.5))
                ctx.stroke(head, with: .color(.primary.opacity(0.6)), lineWidth: 1.4)
            }
            if felt {
                ctx.draw(Text(Image(systemName: "checkmark.circle.fill")).font(.system(size: 22)).foregroundColor(.green), at: c)
            }
        }
        .frame(width: 150, height: 100)
        .accessibilityLabel(L("Pinch with thumb and three fingers", "捏拢拇指和其他三指"))
    }
}
