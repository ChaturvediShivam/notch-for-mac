import SwiftUI

/// A thin glow along the notch edge that says what is going on. It fades in, holds still and fades out:
/// nothing loops, so a long "working" costs nothing.
struct EventGlow: View {
    let shape: NotchShape
    let color: Color?

    /// needs you (amber) > system feedback (white) > working (blue) / done (green).
    static func color(spark: SparkState, feedback: Bool) -> Color? {
        if spark == .needsYou { return Theme.orange }
        if feedback { return .white }
        switch spark {
        case .working: return Theme.blue
        case .done: return Theme.green
        case .idle, .needsYou: return nil
        }
    }

    /// The last colour stays on the (invisible) line so it can fade out in that colour.
    @State private var shown = Theme.blue
    @State private var lit = false

    var body: some View {
        // The line is always there, so it takes the pill's own size animation and never comes loose from it.
        shape.stroke(shown, lineWidth: 2)
            .shadow(color: shown, radius: 3)
            .shadow(color: shown.opacity(0.7), radius: 8)
            .opacity(lit ? 1 : 0)
            // The top edge is the top of the screen (and the camera): no line there.
            .mask(Rectangle().padding(EdgeInsets(top: 1.5, leading: -30, bottom: -30, trailing: -30)))
            .allowsHitTesting(false)
            .onAppear { fade(to: color) }
            .onChange(of: color) { fade(to: $0) }
    }

    /// A transaction of its own: only colour and brightness get this timing.
    private func fade(to new: Color?) {
        withAnimation(.easeInOut(duration: 0.45)) {
            if let new { shown = new }
            lit = new != nil
        }
    }
}
