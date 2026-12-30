import SwiftUI

/// Spark: a small living flame, drawn with SwiftUI shapes and gradients inside a `size` square.
///
/// Redrawing it in SwiftUI many times a second cost 4–5 % CPU for as long as it was on screen, so each
/// state's flicker is drawn once into a short seamless loop that Core Animation plays in the window server.
struct SparkView: View {
    let state: SparkState
    var size: CGFloat = 20

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hop = false
    @State private var flare = false

    var body: some View {
        SparkLoop(state: state, size: size, still: reduceMotion)
            .frame(width: size, height: size)
            .scaleEffect(flare ? 1.2 : 1, anchor: .bottom)
            .offset(y: hop ? -3 * size / 20 : 0)
            .task(id: "\(state.rawValue)\(reduceMotion)") { await react() }
            .accessibilityElement()
            .accessibilityLabel("Spark: \(state.title)")
    }

    /// The one-off moves on top of the loop.
    private func react() async {
        withAnimation(.easeOut(duration: 0.15)) { hop = false; flare = false }
        guard !reduceMotion else { return }
        func wait(_ s: Double) async -> Bool { (try? await Task.sleep(nanoseconds: UInt64(s * 1e9))) != nil }
        switch state {
        case .needsYou:                       // one small hop
            guard await wait(0.2) else { return }
            withAnimation(.spring(response: 0.2, dampingFraction: 0.6)) { hop = true }
            guard await wait(0.2) else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.45)) { hop = false }
        case .done:                           // flare, then settle
            withAnimation(.spring(response: 0.25, dampingFraction: 0.5)) { flare = true }
            guard await wait(0.6) else { return }
            withAnimation(.easeInOut(duration: 0.6)) { flare = false }
        case .idle, .working: break
        }
    }
}

/// Plays the frames of one state on a layer.
private struct SparkLoop: NSViewRepresentable {
    let state: SparkState, size: CGFloat, still: Bool

    func makeNSView(context: Context) -> LoopView { LoopView() }
    func updateNSView(_ view: LoopView, context: Context) { view.show(state, size: size, still: still) }

    final class LoopView: NSView {
        private static var cache: [String: [CGImage]] = [:]
        private var wanted: (state: SparkState, size: CGFloat, still: Bool)?
        private var render: Task<Void, Never>?

        func show(_ state: SparkState, size: CGFloat, still: Bool) {
            if let w = wanted, w == (state, size, still) { return }      // SwiftUI updates often; only changes restart
            wanted = (state, size, still)
            play()
        }

        // Layer animations are dropped while off screen, so (re)add them when we get a window.
        override func viewDidMoveToWindow() { play() }

        private func play() {
            render?.cancel()
            guard window != nil, let (state, size, still) = wanted else { return }
            wantsLayer = true
            let scale = window?.backingScaleFactor ?? 2
            let fps: Double = state == .idle ? 12 : 24
            let count = still ? 1 : Int((SparkFrame.period(state) * fps).rounded())
            let key = "\(state.rawValue) \(size) \(scale) \(count)"
            func frame(_ i: Int) -> CGImage? {
                let r = ImageRenderer(content: SparkFrame(state: state, size: size, phase: Double(i) / Double(count), still: still))
                r.scale = scale
                return r.cgImage
            }
            func start(_ frames: [CGImage]) {
                let fade = CATransition()
                fade.duration = 0.2
                layer?.add(fade, forKey: "change")
                layer?.contents = frames.first
                layer?.removeAnimation(forKey: "flicker")
                guard frames.count > 1 else { return }
                let a = CAKeyframeAnimation(keyPath: "contents")
                a.values = frames
                a.calculationMode = .discrete
                a.duration = SparkFrame.period(state)
                a.repeatCount = .infinity
                layer?.add(a, forKey: "flicker")
            }
            if let frames = Self.cache[key] { start(frames); return }
            // First use: show a frame at once, draw the rest one per run-loop turn so nothing stalls.
            guard let first = frame(0) else { return }
            start([first])
            render = Task { @MainActor in
                var frames = [first]
                for i in 1..<max(count, 1) {
                    await Task.yield()
                    guard !Task.isCancelled, let f = frame(i) else { return }
                    frames.append(f)
                }
                Self.cache[key] = frames
                start(frames)
            }
        }
    }
}

/// One frame of the flame. `phase` runs 0 → 1 over a loop; every wave fits a whole number of times,
/// so the last frame flows into the first.
private struct SparkFrame: View {
    let state: SparkState, size: CGFloat, phase: Double, still: Bool

    static func period(_ s: SparkState) -> Double {
        switch s {
        case .idle: 3.6
        case .working: 1.8
        case .needsYou, .done: 2.1
        }
    }

    /// One unit = 1 pt at the normal 20 pt size.
    private var u: CGFloat { size / 20 }

    var body: some View {
        // Waves per loop: two for the sway, two for the height, so it doesn't look like a metronome.
        let k: (Double, Double, Double, Double) = state == .idle ? (2, 3, 2, 1) : state == .working ? (4, 6, 5, 2) : (2, 3, 3, 1)
        let a = phase * 2 * .pi
        let sway = still ? 0.15 : sin(a * k.0) * 0.6 + sin(a * k.1) * 0.4
        let lick = still ? 0 : sin(a * k.2) * 0.6 + sin(a * k.3) * 0.4
        let pulse = state == .needsYou && !still ? 1 + 0.08 * sin(a * 2) : 1
        let height: CGFloat = state == .working ? 18 : state == .idle ? 13.5 : 16
        let width: CGFloat = state == .working ? 12.5 : state == .idle ? 11 : 13
        let (outer, inner) = colors

        ZStack(alignment: .bottom) {
            Ellipse()                                              // glow
                .fill(RadialGradient(colors: [outer[1].opacity(0.5), .clear], center: .center, startRadius: 0, endRadius: 10 * u))
                .frame(width: 20 * u, height: 20 * u)
                .opacity(1 + 0.2 * lick)
            Flame(sway: sway)
                .fill(LinearGradient(colors: outer, startPoint: .top, endPoint: .bottom))
                .frame(width: width * u, height: (height + lick) * u)
            Flame(sway: -sway * 0.6)
                .fill(LinearGradient(colors: inner, startPoint: .top, endPoint: .bottom))
                .frame(width: width * 0.55 * u, height: (height * 0.55 - lick * 0.6) * u)
                .padding(.bottom, 0.8 * u)
            if state == .working && !still { embers(colour: outer[0]) }
        }
        .frame(width: size, height: size, alignment: .bottom)
        .scaleEffect(pulse, anchor: .bottom)
    }

    /// Three tiny sparks that rise and fade, one after another, twice per loop.
    private func embers(colour: Color) -> some View {
        ForEach(0..<3, id: \.self) { i in
            let age = (phase * 2 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            Circle().fill(colour)
                .frame(width: 1.8 * u, height: 1.8 * u)
                .offset(x: (CGFloat(i - 1) * 5 + 2 * sin(age * 6)) * u, y: -(7 + 12 * age) * u)
                .opacity(1 - age)
        }
    }

    /// Top → bottom colours of the flame and of its core.
    private var colors: ([Color], [Color]) {
        func c(_ hex: String...) -> [Color] { hex.map { Color(hex: $0) } }
        switch state {
        case .idle, .working: return (c("FF8A1E", "3D8BFF", "1B45C9"), c("FFFFFF", "8FD3FF"))   // blue flame, orange tip
        case .needsYou: return (c("FFD60A", "FFB300", "FF9500"), c("FFFBE0", "FFE066"))
        case .done: return (c("D9FFE3", "4CE06F", "1FAE4B"), c("FFFFFF", "E4FFEA"))
        }
    }
}

/// A teardrop with a round base; `sway` (-1…1) leans its tip.
private struct Flame: Shape {
    var sway: Double

    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height, s = CGFloat(sway) * w
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.midX + x, y: r.minY + y * h) }
        var p = Path()
        p.move(to: pt(s * 0.2, 0))
        p.addCurve(to: pt(w / 2, 0.66), control1: pt(s * 0.08 + w * 0.08, 0.24), control2: pt(w / 2, 0.4))
        p.addCurve(to: pt(0, 1), control1: pt(w / 2, 0.88), control2: pt(w * 0.28, 1))
        p.addCurve(to: pt(-w / 2, 0.66), control1: pt(-w * 0.28, 1), control2: pt(-w / 2, 0.88))
        p.addCurve(to: pt(s * 0.2, 0), control1: pt(-w / 2, 0.38), control2: pt(s * 0.1 - w * 0.14, 0.3))
        p.closeSubpath()
        return p
    }
}
