import SwiftUI

struct NotchView: View {
    @EnvironmentObject private var model: NotchModel
    // Observed so the closed pill re-evaluates its live activity.
    @ObservedObject private var media = MediaService.shared
    @ObservedObject private var timer = TimerService.shared
    @ObservedObject private var alerts = AlertsService.shared
    @ObservedObject private var agents = AgentsService.shared
    @ObservedObject private var voice = VoiceService.shared
    @ObservedObject private var meeting = MeetingService.shared
    @ObservedObject private var store = Store.shared
    @ObservedObject private var look = Look.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var spark = Spark.shared

    var body: some View {
        let g = model.geometry
        let open = model.isOpen
        let activity = open ? nil : Activity.current()
        let size = currentSize(g, activity)
        let topR: CGFloat = open ? 12 : 6
        let botR: CGFloat = open ? 32 : (g.hasHardwareNotch ? 10 : size.height / 2)   // iOS 26: rounder
        let shape = NotchShape(topRadius: topR, bottomRadius: botR)

        ZStack(alignment: .top) {
            NotchBackground(shape: shape, open: open, glass: store.config.glass, opacity: store.config.opacity,
                            skin: Skin.current, glow: store.config.edgeGlow && eventColor == nil, light: look.light)
            if let activity {
                LiveActivityView(activity: activity, notchWidth: g.closedSize.width, height: g.closedSize.height)
                    .padding(.horizontal, topR)
                    .transition(.opacity.animation(.easeOut(duration: 0.15)))
            }
            if open {
                OpenPanel(bandHeight: g.closedSize.height,
                          notchWidth: g.hasHardwareNotch ? g.closedSize.width : 0)
                    .padding(.horizontal, topR)
                    // Day/night: system controls follow it, and the panel rebuilds so every Theme.ink re-reads.
                    .environment(\.colorScheme, look.light ? .light : .dark)
                    .id(look.light)
                    .transition(.asymmetric(
                        insertion: reduceMotion ? .opacity.animation(.easeOut(duration: 0.2).delay(0.08))
                            : .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
                                .animation(.spring(response: 0.34, dampingFraction: 0.72).delay(0.08)),
                        removal: .opacity.animation(.easeIn(duration: 0.08))))
            }
        }
        .frame(width: size.width + topR * 2, height: size.height)
        .clipShape(shape)
        .contentShape(shape)
        .overlay { EventGlow(shape: shape, color: eventColor) }       // outside the clip, so it shows round the camera
        // Shadows hang off a plain shape behind the panel. On the whole view they forced every
        // tab's content to be re-rendered offscreen on each frame of the open spring (lag).
        .background {
            // Behind the glass too: black made the day glass look grey, so by day it's white.
            shape.fill(open && look.light ? Color.white : .black)
                .shadow(color: .black.opacity(open ? 0.5 : 0), radius: 16, y: 8)
                // Hover: a soft glow in the theme colour, like the notch is breathing out.
                .shadow(color: (Skin.current.glow.first ?? .white).opacity(store.config.edgeGlow && model.hovering && !open ? 0.55 : 0), radius: 8)
        }
        .onTapGesture { if !model.isOpen { model.setOpen(true) } }
        .contextMenu {
            if Skin.isMaster {
                Menu("Spark (debug)") {
                    ForEach(SparkState.allCases, id: \.self) { s in Button(s.title) { spark.set(s) } }
                }
            }
            Button("Quit Notch") { NSApp.terminate(nil) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var eventColor: Color? {
        store.config.feedback ? EventGlow.color(spark: spark.state, feedback: model.hud != nil) : nil
    }

    private func currentSize(_ g: NotchGeometry, _ a: Activity?) -> CGSize {
        if model.isOpen { return g.openSize }
        let w = g.closedSize.width + a.extraWidth
        if model.hovering {
            return CGSize(width: w + 18, height: g.closedSize.height + 4)
        }
        return CGSize(width: w, height: g.closedSize.height)
    }
}

/// The open 680 x 340 panel: header band beside the camera, tab strip, tab content.
struct OpenPanel: View {
    @EnvironmentObject private var model: NotchModel
    let bandHeight: CGFloat
    let notchWidth: CGFloat
    @ObservedObject private var spark = Spark.shared

    var body: some View {
        VStack(spacing: 10) {
            header
            if model.palette {
                PaletteView().transition(.opacity)
            } else {
                TabStrip()
                content
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .foregroundStyle(Theme.ink)
    }

    private var header: some View {
        HStack(spacing: 8) {
            SparkView(state: spark.state)
            let mark = Skin.current.mark
            if !mark.isEmpty {
                Image(systemName: mark).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
            }
            Text(model.palette ? "Search" : model.tab.title).font(Theme.title)
            Spacer(minLength: notchWidth + 16)      // keep clear of the camera housing
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(ctx.date, format: .dateTime.hour().minute())
                    .font(Theme.caption.monospacedDigit())
                    .foregroundStyle(Theme.ink.opacity(0.7))
            }
            Button { NSApp.terminate(nil) } label: {
                Image(systemName: "power").font(.system(size: 12, weight: .semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(GlyphButtonStyle(radius: 11))
            .help("Quit Notch")
        }
        .frame(height: max(bandHeight, 28))
    }

    private var content: some View {
        let d = model.tabDirection
        return ZStack {
            TabContent(tab: model.tab)
                .id(model.tab)
                .transition(.asymmetric(
                    insertion: .move(edge: d > 0 ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: d > 0 ? .leading : .trailing).combined(with: .opacity)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

struct TabStrip: View {
    @EnvironmentObject private var model: NotchModel
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Skin.visibleTabs) { t in
                Button { model.setTab(t) } label: {
                    Image(systemName: t.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 29, height: 26)
                        .foregroundStyle(model.tab == t ? Theme.ink : Theme.ink.opacity(0.55))
                        .background {
                            if model.tab == t {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Skin.current.id == "classic" ? Theme.control : Theme.accent.opacity(0.3))
                                    .matchedGeometryEffect(id: "selection", in: ns)
                            }
                        }
                }
                .buttonStyle(GlyphButtonStyle())
                .help(t.title)
            }
        }
        .padding(3)
        .background(Capsule().fill(Theme.card))
    }
}

struct TabContent: View {
    let tab: NotchTab

    var body: some View {
        switch tab {
        case .home: HomeView()
        case .meeting: MeetingView()
        case .media: MediaView()
        case .clipboard: ClipboardView()
        case .timer: TimerView()
        case .ai: UsageView()
        case .alerts: AlertsView()
        case .audio: AudioView()
        case .shelf: ShelfView()
        case .notes: NotesView()
        case .today: TodayView()
        case .markets: MarketsView()
        case .scores: ScoresView()
        case .stats: StatsView()
        case .tools: ToolsView()
        case .mirror: MirrorView()
        case .agents: AgentsView()
        case .claude: ClaudeView()
        case .apps: AppsView()
        case .settings: SettingsView()
        }
    }
}

/// Closed pill: solid black (matches the camera notch). Open: Liquid Glass on macOS 26
/// (the transparency slider sets how dark the tint is), else black at that opacity,
/// then the skin's colour wash, edge glow, and one blade-glint sweep each time it opens.
private struct NotchBackground: View {
    let shape: NotchShape, open: Bool, glass: Bool, opacity: Double
    let skin: Skin, glow: Bool, light: Bool
    /// cacheDisplay can't draw glass: snapshots use the plain fill.
    static let snapshotting = ProcessInfo.processInfo.environment["NOTCH_SNAPSHOT"] != nil

    var body: some View {
        ZStack {
            if open, glass, !Self.snapshotting, #available(macOS 26, *) {
                // iOS 26 Liquid Glass: clear glass, tinted white by day and dark (or the skin's colour) at night.
                // Enough frosting that the page behind doesn't show through the text, even at low transparency.
                let tint = light ? Color.white.opacity(0.62 + opacity * 0.3) : (skin.tint.first ?? .black).opacity(max(0.4, opacity * 0.7))
                Color.clear.glassEffect(.regular.tint(tint), in: shape)
            } else if open, light {
                shape.fill(Color(white: 0.96).opacity(opacity))
            } else {
                shape.fill(Color.black.opacity(open ? opacity : 1))   // closed: always black, like the camera housing
            }
            if open, (!skin.tint.isEmpty && !light) || glow { decoration }
        }
    }

    /// Wash + glow. Gradients on an animating shape were redrawn by CoreGraphics on the CPU every frame
    /// of the open spring (the main cost of opening: ~150 ms CPU per open); drawingGroup draws them on the GPU.
    private var decoration: some View {
        ZStack {
            if !skin.tint.isEmpty {
                // Stays visible even when the panel is very see-through.
                shape.fill(LinearGradient(colors: skin.tint.map { $0.opacity(max(0.45, 0.7 * opacity)) }, startPoint: .top, endPoint: .bottom))
            }
            if glow {
                // ponytail: static gradient + one-shot sweep; a looping animation would redraw every frame (heat).
                // Inner neon: soft layered strokes, no .blur.
                let g = AngularGradient(colors: skin.glow, center: .center)
                shape.stroke(g, lineWidth: 14).opacity(0.12)
                shape.stroke(g, lineWidth: 7).opacity(0.22)
                shape.stroke(g, lineWidth: 2).opacity(0.9)
                Glint(shape: shape, open: open)
            }
        }
        .drawingGroup()
    }
}

/// The one-shot sweep has its own state, so animating it redraws one thin stroke, not the background.
private struct Glint: View {
    let shape: NotchShape, open: Bool
    @State private var x: CGFloat = -0.4

    var body: some View {
        shape.stroke(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .white.opacity(0.9), location: 0.5),
                                            .init(color: .clear, location: 1)],
                                    startPoint: UnitPoint(x: x - 0.25, y: 0), endPoint: UnitPoint(x: x + 0.25, y: 1)),
                     lineWidth: 1.5)
            .onAppear { withAnimation(.easeInOut(duration: 0.9).delay(0.1)) { x = 1.4 } }
    }
}
