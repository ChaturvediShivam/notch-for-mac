import AppKit
import SwiftUI

/// `NOTCH_LENS_DEMO=<dir>`: shows the real LensView in every state in its own window, writes frames there
/// and prints the CPU each state costs. Runs beside an open Notch and needs no screen permission.
@MainActor
enum LensDemo {
    private struct Board: View {
        @ObservedObject var lens = Lens.shared

        private let notch = CGSize(width: 185, height: 32)

        var body: some View {
            Grid(horizontalSpacing: 20, verticalSpacing: 18) {
                GridRow { cell(.idle); cell(.working) }
                GridRow { cell(.needsYou); cell(.done) }
            }
            .padding(18)
            .foregroundStyle(.white)
            .background(Color(white: 0.22))
        }

        private func cell(_ s: LensState) -> some View {
            // "done" follows the shared model so the pop, the eye change and the return to idle are on film.
            let state = s == .done ? (lens.state == .done ? .done : .idle) : s
            let pill: Activity? = state == .idle ? nil : .lens(state)       // as in the app: idle isn't in the closed pill
            let width = notch.width + pill.extraWidth
            return VStack(spacing: 8) {
                LensView(state: state, size: 100)
                Text(s.title).font(.system(size: 12, weight: .semibold))
                ZStack {                               // the real closed pill
                    NotchShape(topRadius: 6, bottomRadius: 10).fill(.black)
                    if let pill { LiveActivityView(activity: pill, notchWidth: notch.width, height: notch.height).padding(.horizontal, 6) }
                }
                .frame(width: width + 12, height: notch.height)
                .clipShape(NotchShape(topRadius: 6, bottomRadius: 10))
            }
            .frame(width: 280)
        }
    }

    static func run(to dir: URL) -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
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

        Task { @MainActor in
            let host = show(Board())
            await wait(0.5)
            let began = Date()
            for i in 0..<120 {                     // about 6 s
                if i == 20 || i == 80 { Lens.shared.set(.done) }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: dir.appendingPathComponent(String(format: "f%03d.png", i)))
                }
                await wait(0.05)
            }
            // Capturing takes time too: play the frames back at the rate they were really taken.
            print(String(format: "fps %.2f", 120 / Date().timeIntervalSince(began)))
            for s in LensState.allCases {
                _ = show(LensView(state: s).padding(5).background(.black))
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
