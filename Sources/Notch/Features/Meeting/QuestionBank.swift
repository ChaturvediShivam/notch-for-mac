import Foundation

/// Every question I was asked in a call, with the answer used, kept after the 24 h transcript is gone.
/// Plain Markdown (~/.notch/Question bank.md) so it can be read or edited by hand. When a question comes
/// that's like one in here, even reworded, the answer prompt gets the earlier answer to stay consistent.
@MainActor
final class QuestionBank {
    static let shared = QuestionBank()
    static let url = Paths.home.appendingPathComponent("Question bank.md")
    struct Entry: Equatable { var q: String, meta: String, a: String }
    private(set) var entries: [Entry] = []

    init() {
        entries = Self.parse((try? String(contentsOf: Self.url, encoding: .utf8)) ?? "")
        // First run: pick up the transcripts still on disk (newer than 24 h) so their questions aren't lost.
        if !FileManager.default.fileExists(atPath: Self.url.path) {
            let files = (try? FileManager.default.contentsOfDirectory(at: MeetingService.dir, includingPropertiesForKeys: nil)) ?? []
            for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where f.pathExtension == "md" {
                let md = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
                add(Self.fromTranscript(md), meta: f.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "Meeting ", with: ""))
            }
            save()
        }
    }

    /// The "## Answers and notes" cards of a saved transcript as (question, answer).
    nonisolated static func fromTranscript(_ md: String) -> [(String, String)] {
        guard let r = md.range(of: "\n## Answers and notes\n") else { return [] }
        return parse(String(md[r.upperBound...])).map { ($0.q, $0.a) }
    }

    /// Adds real questions (not "Thanks.", "Could you?", my own, summaries); a reworded one replaces the older entry.
    func add(_ qa: [(String, String)], meta: String) {
        for (q, a) in qa {
            let w = TrackerService.content(q)
            guard w.count >= 3, q.contains("?") || q.split(separator: " ").count >= 6, !a.isEmpty,
                  !q.hasPrefix(MeetingService.minePrefix), !["Delivery summary", "Summary", "Samjhao"].contains(where: q.hasPrefix) else { continue }
            entries.removeAll { Self.overlap(w, TrackerService.content($0.q)) >= 0.7 }
            entries.append(Entry(q: q, meta: meta, a: a.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
    }

    func save() {
        let md = "# Question bank\n\nQuestions from my calls and the answer used. Edit the answers freely; Notch reads this file.\n"
            + entries.map { "\n### \($0.q)\n_\($0.meta)_\n\n\($0.a)\n" }.joined()
        try? md.write(to: Self.url, atomically: true, encoding: .utf8)
    }

    func wipe() { entries = []; try? FileManager.default.removeItem(at: Self.url) }

    /// Up to 3 earlier questions like this one (shared content words), best first.
    func similar(to q: String) -> [Entry] {
        let w = TrackerService.content(q)
        guard w.count >= 2 else { return [] }
        return entries.map { ($0, Self.overlap(w, TrackerService.content($0.q))) }
            .filter { $0.1 >= 0.4 }.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
    }

    nonisolated static func overlap(_ a: Set<String>, _ b: Set<String>) -> Double {
        Double(a.intersection(b).count) / Double(max(min(a.count, b.count), 1))
    }

    /// "### question\n_meta_\n\nanswer" blocks (also reads the transcript's "### title\n\ntext" cards).
    nonisolated static func parse(_ md: String) -> [Entry] {
        md.components(separatedBy: "\n### ").dropFirst().compactMap { block in
            var lines = block.components(separatedBy: "\n")
            let q = lines.removeFirst().trimmingCharacters(in: .whitespaces)
            var meta = ""
            if let m = lines.first, m.hasPrefix("_"), m.hasSuffix("_"), m.count > 1 { meta = String(m.dropFirst().dropLast()); lines.removeFirst() }
            let a = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return q.isEmpty ? nil : Entry(q: q, meta: meta, a: a)
        }
    }
}
