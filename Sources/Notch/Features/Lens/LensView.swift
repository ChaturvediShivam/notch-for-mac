import SwiftUI

/// Lens: a little magnifying glass with one big eye. Shapes only, everything inside a `size` square.
/// Motion comes in short bursts with rests between them, so an idle Lens costs next to nothing.
struct LensView: View {
    let state: LensState
    var size: CGFloat = 22
    /// Rim and handle colour: white on the black pill, `Theme.ink` in the open panel.
    var ink: Color = .white

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var blink = false
    @State private var breath = false
    @State private var glance: CGFloat = 0      // -1 left … 1 right
    @State private var bounce = false
    @State private var popped = false           // the done check

    /// One unit = 1 pt at the normal 22 pt size.
    private var u: CGFloat { size / 22 }
    private var tint: Color { state == .needsYou ? Theme.orange : ink }

    var body: some View {
        ZStack {
            lens
                .scaleEffect(bounce ? 1.14 : breath ? 1.06 : 1)
            if state == .working { ring.transition(.opacity) }
            if state == .done { check }
        }
        .frame(width: size, height: size)
        .task(id: "\(state.rawValue)\(reduceMotion)") { await animate() }
        .accessibilityElement()
        .accessibilityLabel("Lens: \(state.title)")
    }

    private var lens: some View {
        ZStack {
            Capsule().fill(tint)                       // handle, to the bottom right
                .frame(width: 6 * u, height: 2.8 * u)
                .rotationEffect(.degrees(45))
                .offset(x: 6.6 * u, y: 6.6 * u)
            Circle()                                   // glass
                .fill(RadialGradient(colors: [Color(hex: "BFE3FF"), Color(hex: "5B8DB8")],
                                     center: .topLeading, startRadius: 0, endRadius: 16 * u))
                .overlay(Circle().fill(Theme.orange.opacity(state == .needsYou ? 0.75 : 0)))
                .frame(width: 15 * u, height: 15 * u)
            eye
            Circle().strokeBorder(tint, lineWidth: 1.8 * u)
                .frame(width: 15.6 * u, height: 15.6 * u)
        }
    }

    @ViewBuilder private var eye: some View {
        if state == .done {
            HappyEye().stroke(Color(hex: "14233A"), style: StrokeStyle(lineWidth: 2 * u, lineCap: .round))
                .frame(width: 8 * u, height: 4 * u)
                .transition(.opacity)
        } else {
            ZStack {
                Ellipse().fill(.white).frame(width: 10 * u, height: 10 * u)
                Circle().fill(Color(hex: "14233A")).frame(width: 5.4 * u, height: 5.4 * u)
                    .overlay(alignment: .topTrailing) {
                        Circle().fill(.white).frame(width: 1.8 * u, height: 1.8 * u).offset(x: -0.6 * u, y: 0.6 * u)
                    }
                    .offset(x: glance * 2 * u)
            }
            .scaleEffect(y: blink ? 0.1 : 1)
            .transition(.opacity)
        }
    }

    /// Spins only while working, at 30 fps. Still arc with Reduce Motion.
    private var ring: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { ctx in
            Circle().trim(from: 0, to: 0.3)
                .stroke(Theme.blue, style: StrokeStyle(lineWidth: 1.5 * u, lineCap: .round))
                .frame(width: 20 * u, height: 20 * u)
                .rotationEffect(.degrees(reduceMotion ? -90 : ctx.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: 1.2) / 1.2 * 360))
        }
    }

    private var check: some View {
        ZStack {
            Circle().fill(Theme.green)
            Checkmark().stroke(.white, style: StrokeStyle(lineWidth: 1.4 * u, lineCap: .round, lineJoin: .round))
                .frame(width: 4.6 * u, height: 3.4 * u)
        }
        .frame(width: 9 * u, height: 9 * u)
        .scaleEffect(popped || reduceMotion ? 1 : 0.1)
        .offset(x: 6.5 * u, y: -6.5 * u)
        .transition(.opacity)
    }

    private func animate() async {
        // Start every state from the rest pose.
        withAnimation(.easeOut(duration: 0.15)) { blink = false; breath = false; glance = 0; bounce = false }
        popped = false
        if state == .done { withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { popped = true }; return }
        guard !reduceMotion else { return }
        func wait(_ s: Double) async -> Bool { (try? await Task.sleep(nanoseconds: UInt64(s * 1e9))) != nil }
        func move(_ a: Animation, _ change: () -> Void) { withAnimation(a, change) }

        switch state {
        case .idle:
            while await wait(.random(in: 2.5...4.5)) {
                move(.easeIn(duration: 0.09)) { blink = true }
                guard await wait(0.11) else { return }
                move(.spring(response: 0.22, dampingFraction: 0.7)) { blink = false }
                guard await wait(0.8) else { return }
                move(.easeInOut(duration: 0.9)) { breath = true }
                guard await wait(0.9) else { return }
                move(.easeInOut(duration: 0.9)) { breath = false }
            }
        case .working:
            var side: CGFloat = -1
            repeat {
                move(.spring(response: 0.35, dampingFraction: 0.75)) { glance = side }
                side = -side
            } while await wait(0.8)
        case .needsYou:
            repeat {
                move(.spring(response: 0.18, dampingFraction: 0.5)) { bounce = true }
                guard await wait(0.18) else { return }
                move(.spring(response: 0.35, dampingFraction: 0.45)) { bounce = false }
            } while await wait(2)
        case .done: break
        }
    }
}

private struct HappyEye: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.midX, y: r.maxY + r.height))
        return p
    }
}

private struct Checkmark: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.36, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}
