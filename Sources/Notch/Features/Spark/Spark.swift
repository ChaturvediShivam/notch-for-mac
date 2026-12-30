import SwiftUI

enum SparkState: String, CaseIterable {
    case idle, working, needsYou, done
    var title: String { self == .needsYou ? "Needs you" : rawValue.capitalized }
}

/// What Spark is doing. Any feature can call `Spark.shared.set(_:)`.
@MainActor
final class Spark: ObservableObject {
    static let shared = Spark()
    static let doneFor: TimeInterval = 2

    @Published private(set) var state: SparkState = .idle
    private var reset: DispatchWorkItem?
    /// Where "done" settles: other agent sessions may still be busy.
    var resting: SparkState = .idle

    func set(_ new: SparkState) {
        reset?.cancel(); reset = nil          // a newer state must not be overwritten by an old "done"
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(calm ? .easeOut(duration: 0.2) : NotchModel.spring) { state = new }
        guard new == .done else { return }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self { self.set(self.resting) } } }
        reset = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.doneFor, execute: w)
    }
}
