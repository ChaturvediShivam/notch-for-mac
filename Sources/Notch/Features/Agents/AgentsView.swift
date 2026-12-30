import SwiftUI

struct AgentsView: View {
    @ObservedObject private var svc = AgentsService.shared

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Card(title: svc.pending.isEmpty ? "Approvals" : "Waiting for approval (\(svc.pending.count))") {
                if let a = svc.pending.first {
                    ApprovalCard(a: a).id(a.id)          // a new request starts locked again
                } else if !svc.installed && svc.history.isEmpty {
                    VStack(spacing: 10) {
                        Hint("To approve Claude Code's permission requests here, replace the \"hooks\" block in\n~/.claude/settings.json with Notch's snippet. Notch never edits that file.")
                        Button("Copy snippet") { svc.copySnippet() }.buttonStyle(PillButtonStyle(tint: Theme.accent))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    history
                }
            }
            .frame(width: 400)

            Card(title: "Sessions", trailing: AnyView(Toggle("Ask in Notch", isOn: $svc.askInNotch)
                .toggleStyle(.switch).controlSize(.mini).font(.system(size: 11)))) {
                VStack(alignment: .leading, spacing: 6) {
                    if svc.sessions.isEmpty {
                        Hint("Claude Code sessions show up here once a hook fires.")
                    } else {
                        ScrollView {
                            ForEach(svc.sessions.values.sorted { $0.last > $1.last }) { s in
                                HStack {
                                    Circle().fill(s.state == .working ? Theme.blue : s.state == .finished ? Color.gray : Theme.orange)
                                        .frame(width: 7, height: 7)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text((s.cwd as NSString).lastPathComponent).font(Theme.caption).lineLimit(1)
                                        Text(s.status).font(.system(size: 11)).foregroundStyle(Theme.ink.opacity(0.5))
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { svc.refreshInstalled() }
    }

    private var history: some View {
        Group {
            if svc.history.isEmpty {
                Hint("Hooks installed. Nothing to approve right now.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(svc.history.enumerated()), id: \.offset) { _, h in
                            HStack {
                                Text(h.2).font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(h.2 == "allow" ? Theme.green : h.2 == "deny" ? Theme.red : .gray)
                                    .frame(width: 60, alignment: .leading)
                                Text(h.1).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Allow stays off until the end of the text has been on screen, and for 1.5 s after the card appears.
private struct ApprovalCard: View {
    let a: Approval
    @State private var seen = false
    @State private var armed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: a.tool == "Bash" ? "terminal.fill" : "pencil").foregroundStyle(Theme.orange)
                Text(a.tool).font(Theme.title)
                Text((a.cwd as NSString).lastPathComponent).font(Theme.caption).foregroundStyle(Theme.ink.opacity(0.5))
                Spacer()
                if !a.tooBig && !seen { Text("Scroll to the end to allow").font(.system(size: 11)).foregroundStyle(Theme.orange) }
            }
            GeometryReader { box in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(a.tooBig ? "Too long to show here (\(a.text.utf8.count) bytes). Read it in the terminal." : a.text)
                            .font(.system(size: 12, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        GeometryReader { end in
                            Color.clear.preference(key: EndOfText.self, value: end.frame(in: .named("command")).maxY)
                        }
                        .frame(height: 1)
                    }
                }
                .coordinateSpace(name: "command")
                .onPreferenceChange(EndOfText.self) { if $0 <= box.size.height + 2 { seen = true } }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.75)))
            .foregroundStyle(.white)             // the box is dark, day or night
            HStack {
                Button("Deny") { a.resolve("deny") }.buttonStyle(PillButtonStyle(tint: Theme.red))
                Button("Ask in terminal") { a.resolve(nil) }.buttonStyle(PillButtonStyle())
                Spacer()
                if !a.tooBig {
                    Button("Allow") { a.resolve("allow") }.buttonStyle(PillButtonStyle(tint: Theme.green))
                        .disabled(!(seen && armed))
                }
            }
        }
        .task {
            // The notch opens by itself: a click already on its way must not land on Allow.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            armed = !Task.isCancelled
        }
    }
}

private struct EndOfText: PreferenceKey {
    static let defaultValue = CGFloat.greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}
