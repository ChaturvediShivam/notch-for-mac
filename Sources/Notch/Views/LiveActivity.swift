import SwiftUI

/// What the closed pill shows beside the camera, highest priority first.
enum Activity {
    case approval(Int)
    case hud(HUD)
    case voice(String, listening: Bool)
    case meeting(String)
    case alert(NotchAlert)
    case spark(SparkState)
    case timer
    case media(playing: Bool)

    @MainActor
    static func current() -> Activity? {
        let m = NotchModel.shared!
        if !AgentsService.shared.pending.isEmpty { return .approval(AgentsService.shared.pending.count) }
        if let h = m.hud { return .hud(h) }
        let mt = MeetingService.shared
        if mt.active { return .meeting(mt.lines.last.map { "\($0.speaker): \($0.text)" } ?? "") }
        let v = VoiceService.shared
        if v.mode != .idle { return .voice(v.tail, listening: v.mode == .listening) }
        if let a = AlertsService.shared.flash { return .alert(a) }
        // Idle Spark stays in the open header only, so the closed pill doesn't widen over the menu bar.
        if Spark.shared.state != .idle { return .spark(Spark.shared.state) }
        if TimerService.shared.running { return .timer }
        if let n = MediaService.shared.now, n.playing, !n.title.isEmpty { return .media(playing: true) }
        return nil
    }

    /// Width added to the closed pill (both sides together).
    var side: CGFloat {
        switch self {
        case .hud(let h): h.level == nil ? 64 : 90
        case .voice, .alert, .meeting: 120
        case .approval: 70
        case .timer, .media: 44
        case .spark: 34
        }
    }

    @MainActor static var extra: CGFloat { (current()?.side ?? 0) * 2 }
}

extension Optional where Wrapped == Activity {
    var extraWidth: CGFloat { (self?.side ?? 0) * 2 }
}

struct LiveActivityView: View {
    let activity: Activity
    let notchWidth: CGFloat
    let height: CGFloat
    @ObservedObject private var media = MediaService.shared
    @ObservedObject private var timer = TimerService.shared

    var body: some View {
        HStack(spacing: 0) {
            // `side` includes the 10 pt inset, so the row is exactly as wide as the pill.
            leading.frame(width: activity.side - 10, alignment: .leading).padding(.leading, 10)
            Spacer(minLength: notchWidth)
            trailing.frame(width: activity.side - 10, alignment: .trailing).padding(.trailing, 10)
        }
        .frame(height: height)
        .foregroundStyle(.white)
    }

    @ViewBuilder private var leading: some View {
        switch activity {
        case .approval: Image(systemName: "terminal.fill").foregroundStyle(Theme.orange)
        case .hud(let h): Image(systemName: h.symbol).font(.system(size: 12, weight: .semibold))
        case .voice(_, let listening):
            Image(systemName: listening ? "captions.bubble.fill" : "mic.fill").foregroundStyle(Theme.red)
        case .alert(let a): Text(a.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
        case .meeting:
            HStack(spacing: 5) {
                Circle().fill(Theme.red).frame(width: 7, height: 7)
                Text("Meeting").font(.system(size: 11, weight: .semibold))
            }
        case .timer: Image(systemName: "timer").foregroundStyle(Theme.orange)
        case .spark(let s): SparkView(state: s, size: min(20, height - 4))
        case .media: Artwork(image: media.artwork, size: max(16, height - 10))
        }
    }

    @ViewBuilder private var trailing: some View {
        switch activity {
        case .approval(let n): Text("\(n) waiting").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.orange)
        case .hud(let h):
            if let level = h.level {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.18))      // the closed pill is black, day or night
                        Capsule().fill(.white).frame(width: g.size.width * level)
                    }
                }
                .frame(width: 70, height: 5)
            } else {
                Text(h.text ?? "").font(.system(size: 11, weight: .semibold))
            }
        case .meeting(let t): Text(t.isEmpty ? "Listening…" : String(t.suffix(60))).font(.system(size: 10)).lineLimit(1).truncationMode(.head)
        case .voice(let t, _): Text(t.isEmpty ? "Listening…" : t).font(.system(size: 10)).lineLimit(1).truncationMode(.head)
        case .alert(let a): Text(a.body).font(.system(size: 10)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
        case .timer:
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(TimerService.format(timer.remaining)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.orange)
            }
        case .media: Equalizer()
        case .spark: EmptyView()
        }
    }
}

/// Bouncing bars while music plays. Core Animation runs them in the window server: redrawing them in
/// SwiftUI instead cost about 1.5 % CPU the whole time a song played.
struct Equalizer: View {
    var body: some View { Bars().frame(width: 16, height: 14) }

    private struct Bars: NSViewRepresentable {
        func makeNSView(context: Context) -> BarsView { BarsView() }
        func updateNSView(_ view: BarsView, context: Context) {}
    }

    private final class BarsView: NSView {
        override func viewDidMoveToWindow() {       // animations are dropped off screen, so (re)add them here
            guard window != nil else { return }
            wantsLayer = true
            layer?.sublayers = (0..<4).map { i in
                let bar = CALayer()
                bar.backgroundColor = NSColor(Theme.green).cgColor
                bar.cornerRadius = 1.25
                bar.frame = CGRect(x: CGFloat(i) * 4.5, y: 3, width: 2.5, height: 8)
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    let a = CABasicAnimation(keyPath: "bounds.size.height")
                    a.fromValue = 4
                    a.toValue = 12
                    a.duration = 1.5 / (2.6 + Double(i) * 0.9)
                    a.timeOffset = Double(i) * 0.23
                    a.autoreverses = true
                    a.repeatCount = .infinity
                    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    bar.add(a, forKey: "bounce")
                }
                return bar
            }
        }
    }
}
