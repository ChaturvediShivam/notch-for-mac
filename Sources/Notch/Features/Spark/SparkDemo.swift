import AppKit
import SwiftUI

/// `NOTCH_SPARK_DEMO=<dir>`: shows the real SparkView in all states in its own window,
/// pictures only that window into frames (needs Screen Recording) and prints CPU per state.
@MainActor
enum SparkDemo {
    private final class Script: ObservableObject {
        @Published var on = false          // false = everyone idle, so the change into each state is filmed
        @Published var done = false
    }

    private struct Board: View {
        @ObservedObject var script: Script
        private let notch = CGSize(width: 185, height: 32)

        var body: some View {
            HStack(alignment: .top, spacing: 8) {
                ForEach(SparkState.allCases, id: \.self) { cell($0) }
            }
            .padding(16)
            .foregroundStyle(.white)
            .background(Color(white: 0.16))
        }

        private func cell(_ s: SparkState) -> some View {
            let state: SparkState = !script.on || (s == .done && !script.done) ? .idle : s
            let pill: Activity? = state == .idle ? nil : .spark(state)     // as in the app: idle isn't in the closed pill
            return VStack(spacing: 8) {
                SparkView(state: state, size: 100)
                Text(s.title).font(.system(size: 12))
                if let pill {                                          // real size on the closed pill's black
                    let width = notch.width + pill.side * 2 + 12      // laid out as LiveActivityView does
                    ZStack(alignment: .leading) {
                        NotchShape(topRadius: 6, bottomRadius: 10).fill(.black)
                        SparkView(state: state).padding(.leading, 16)
                    }
                    .frame(width: width, height: notch.height)
                } else {                                               // idle lives in the open header: night and day
                    HStack(spacing: 8) {
                        ForEach([Color.black, Color(white: 0.96)], id: \.self) { back in
                            SparkView(state: .idle).frame(width: 60, height: notch.height)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(back))
                        }
                    }
                }
            }
            .frame(width: 265)
        }
    }

    static func run(to dir: URL) -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        func show<V: View>(_ v: V) -> NSView {
            let host = NSHostingView(rootView: v)
            host.sizingOptions = []                 // as in the app: the window never resizes per frame
            window.contentView = host
            window.setContentSize(NSHostingView(rootView: v).fittingSize)
            window.setFrameOrigin(NSPoint(x: 80, y: 80))
            window.orderFrontRegardless()
            return host
        }
        func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
        let script = Script()
        /// Twice through: idle → each state; "done" flares and goes back to idle after `doneFor`.
        func play() async {
            for _ in 0..<2 {
                script.on = false; script.done = false
                await wait(1.2)
                withAnimation(NotchModel.spring) { script.on = true; script.done = true }
                await wait(Spark.doneFor)
                withAnimation(NotchModel.spring) { script.done = false }
                await wait(1.6)
            }
        }

        Task { @MainActor in
            _ = show(Board(script: script))
            await wait(0.5)
            // Pictures of this window only, by its number: whatever else is on screen can never get in.
            let playing = Task { await play() }
            let began = Date()
            var shots = 0
            while Date().timeIntervalSince(began) < 10 {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l\(window.windowNumber)", dir.appendingPathComponent(String(format: "f%03d.png", shots)).path]
                try? p.run()
                while p.isRunning { await wait(0.01) }
                shots += 1
            }
            print(String(format: "fps %.2f", Double(shots) / Date().timeIntervalSince(began)))
            await playing.value
            for s in SparkState.allCases {
                _ = show(SparkView(state: s).padding(5).background(.black))
                await wait(1)
                let start = cpu(); await wait(12)
                print(String(format: "CPU %@: %.1f %%", s.rawValue, (cpu() - start) / 12 * 100))
            }
            exit(0)
        }
        NSApplication.shared.run()
        exit(0)
    }

    private static func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return s(u.ru_utime) + s(u.ru_stime)
    }
}
