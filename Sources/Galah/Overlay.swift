import AppKit
import SwiftUI

/// Design notes:
/// - Invisible until you hold the key; fades out right after.
/// - One small fixed footprint (112×32). States cross-fade inside it, nothing resizes.
/// - Waveform = one smoothed loudness value shaping 9 bars, not raw per-buffer peaks.
/// - Native dark material, hairline edge, soft shadow.
/// - Calm states: transcribing is a slow shimmer on the same bars; done is a quick check.

enum PillMode: Equatable {
    case hidden, idle, recording, locked, busy, done, error
    case command(String, symbol: String)  // short message with an SF Symbol, e.g. "Copied · press ⌘V"
}

/// Raw mic loudness from the audio thread, smoothed at display rate.
final class LevelMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var target: Double = 0
    private var level: Double = 0
    private var last = CACurrentMediaTime()

    func push(_ rms: Float) {
        // Perceptual curve: quiet speech still moves the bars, loud speech doesn't clip.
        let v = min(1, pow(Double(rms) * 18, 0.6))
        lock.lock(); target = max(target * 0.6, v); lock.unlock()
    }

    func reset() { lock.lock(); target = 0; level = 0; lock.unlock() }

    /// Exponential smoothing: ~60 ms attack, ~200 ms release.
    func value(at now: CFTimeInterval) -> Double {
        lock.lock(); defer { lock.unlock() }
        let dt = min(0.05, max(0, now - last)); last = now
        let tau = target > level ? 0.06 : 0.2
        level += (target - level) * (1 - exp(-dt / tau))
        target *= exp(-dt / 0.12)  // decay toward silence between audio buffers
        return level
    }
}

final class OverlayModel: ObservableObject {
    @Published var mode: PillMode = .hidden
    let meter = LevelMeter()
}

// MARK: - Views

private let red = Color(red: 1.0, green: 0.36, blue: 0.34)
private let pink = Color(red: 0.96, green: 0.50, blue: 0.65)   // Galah pink
private let pillHeight: CGFloat = 32
private let pillWidth: CGFloat = 112

struct PillView: View {
    @ObservedObject var model: OverlayModel

    private var visible: Bool { model.mode != .hidden && model.mode != .idle }

    private var width: CGFloat {
        if case .command(let label, _) = model.mode { return min(260, 52 + CGFloat(label.count) * 6.6) }
        return pillWidth
    }

    var body: some View {
        ZStack {
            content
        }
        .frame(width: width, height: pillHeight)
        .background { MatteGlass(error: model.mode == .error) }
        .scaleEffect(visible ? 1 : 0.88)
        .opacity(visible ? 1 : 0)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: visible)
        .animation(.easeOut(duration: 0.2), value: width)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var content: some View {
        ZStack {
            Bars(meter: model.meter, mode: model.mode)
                .opacity(showsBars ? 1 : 0)
            CheckMark(active: model.mode == .done)
                .opacity(model.mode == .done ? 1 : 0)
            if case .command(let label, let symbol) = model.mode {
                HStack(spacing: 6) {
                    Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(pink)
                    Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                }
                .padding(.horizontal, 14)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.mode)
    }

    private var showsBars: Bool {
        switch model.mode {
        case .recording, .locked, .busy, .error: return true
        default: return false
        }
    }
}

/// Matte Liquid Glass: the frosted "regular" glass (not the clear, glossy variant), tinted dark
/// and dulled with a soft matte layer so it reads like frosted stone rather than a lens.
struct MatteGlass: View {
    let error: Bool

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                Capsule()
                    .fill(Color(white: 0.06).opacity(0.38))  // matte layer: cuts glare and see-through
                    .glassEffect(.regular.tint(Color(white: 0.1).opacity(0.45)), in: Capsule())
            } else {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(Color(white: 0.08).opacity(0.62))
                }
            }
        }
        .overlay {
            // Soft rim: slightly brighter on top, like light catching a frosted edge.
            Capsule().strokeBorder(
                error
                    ? AnyShapeStyle(red.opacity(0.65))
                    : AnyShapeStyle(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.06)],
                                                   startPoint: .top, endPoint: .bottom)),
                lineWidth: 0.75
            )
        }
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(0.22), radius: 14, y: 5)
    }
}

/// 9 bars with a fixed bell-shaped profile, modulated by smoothed loudness plus a slow drift
/// so speech looks alive without per-frame jitter. Busy = slow shimmer on the same bars.
struct Bars: View {
    let meter: LevelMeter
    let mode: PillMode
    private static let profile: [Double] = [0.35, 0.55, 0.75, 0.9, 1.0, 0.9, 0.75, 0.55, 0.35]

    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let now = tl.date.timeIntervalSinceReferenceDate
                let level = meter.value(at: CACurrentMediaTime())
                let n = Self.profile.count
                let barW: CGFloat = 3, gap: CGFloat = 3.5
                let total = CGFloat(n) * barW + CGFloat(n - 1) * gap
                let locked = mode == .locked
                var x0 = (size.width - total) / 2
                if locked {
                    // Steady recording dot to the left; bars shift right a little.
                    x0 += 7
                    let dot = CGRect(x: x0 - 15, y: size.height / 2 - 3, width: 6, height: 6)
                    let breathe = 0.75 + 0.25 * sin(now * 2.4)
                    ctx.fill(Circle().path(in: dot), with: .color(red.opacity(breathe)))
                }
                let minH: CGFloat = 3, maxH: CGFloat = 18
                for i in 0..<n {
                    let p = Self.profile[i]
                    var h: CGFloat
                    var alpha: Double
                    switch mode {
                    case .busy, .error:
                        // Travelling shimmer: low, even bars with a soft highlight moving across.
                        let wave = (sin(now * 4.2 - Double(i) * 0.7) + 1) / 2
                        h = minH + 3 * CGFloat(wave)
                        alpha = 0.35 + 0.55 * wave
                    default:
                        let drift = 0.82 + 0.18 * sin(now * 5.3 + Double(i) * 1.7)
                        h = minH + (maxH - minH) * CGFloat(level * p * drift)
                        alpha = 0.6 + 0.4 * min(1, level * 1.6)
                    }
                    let rect = CGRect(x: x0 + CGFloat(i) * (barW + gap), y: (size.height - h) / 2, width: barW, height: h)
                    let color: Color = mode == .error ? red : .white
                    ctx.fill(Capsule().path(in: rect), with: .color(color.opacity(alpha)))
                }
            }
        }
    }
}

struct CheckMark: View {
    let active: Bool
    @State private var progress: CGFloat = 0
    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 0, y: 5.5)); p.addLine(to: CGPoint(x: 4, y: 9.5)); p.addLine(to: CGPoint(x: 12, y: 1))
        }
        .trim(from: 0, to: progress)
        .stroke(pink, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        .frame(width: 12, height: 10.5)
        .onChange(of: active) { _, on in
            if on {
                progress = 0
                withAnimation(.easeOut(duration: 0.22)) { progress = 1 }
            }
        }
    }
}

// MARK: - Panel

/// Borderless, click-through panel above the Dock on the screen you're using.
/// It is ordered out entirely when idle, so nothing sits on screen.
final class Overlay {
    let model = OverlayModel()
    private let panel: NSPanel
    private var flashWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var base: PillMode = .idle

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 64),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: PillView(model: model))
        host.frame = panel.contentView!.bounds
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
    }

    private func place() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: vf.midX - panel.frame.width / 2, y: vf.minY + 10))
    }

    private func show() {
        hideWork?.cancel(); hideWork = nil
        if !panel.isVisible { place(); panel.orderFrontRegardless() }
    }

    /// Order the panel out after the fade-out animation finishes.
    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func apply(_ mode: PillMode) {
        if mode == .idle || mode == .hidden {
            model.mode = .hidden
            scheduleHide()
        } else {
            show()
            model.mode = mode
        }
    }

    /// Persistent state from the app (idle / recording / locked / busy).
    func set(_ mode: PillMode) {
        if (mode == .recording || mode == .locked) && base != .recording && base != .locked {
            model.meter.reset()
        }
        base = mode
        if flashWork == nil { apply(mode) }
    }

    /// Brief feedback (done / error / command) that then fades away.
    func flash(_ mode: PillMode, for seconds: Double) {
        flashWork?.cancel()
        apply(mode)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.flashWork = nil
            self.apply(self.base)
        }
        flashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
