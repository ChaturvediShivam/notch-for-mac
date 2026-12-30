import AppKit

struct Approval: Identifiable {
    let id: UUID
    let session: String
    let cwd: String
    let tool: String
    let text: String                    // everything Claude Code sent for this call, invisible characters spelled out
    let key: String                     // tool + input, to recognise the same call when it finishes elsewhere
    let summary: String
    var tooBig: Bool { text.utf8.count > 30_000 || text.utf8.filter { $0 == 10 }.count > 600 }
    let resolve: (String?) -> Void      // "allow", "deny", or nil = let Claude Code ask as usual
}

struct AgentSession: Identifiable {
    enum State { case working, needsYou, finished }
    let id: String
    var cwd: String
    var state: State
    var last: Date
    var status: String { state == .working ? "Working" : state == .needsYou ? "Waiting for you" : "Finished" }
}

/// Claude Code hooks → Notch. PermissionRequest (only when Claude Code would really ask you) waits here
/// for Allow / Deny; the other events drive Spark and the glow. If Notch isn't running, or you don't answer
/// in 60 s, the hook prints nothing and Claude Code's own prompt stands. Nothing is ever allowed by itself.
@MainActor
final class AgentsService: ObservableObject {
    static let shared = AgentsService()
    static let answerTime: TimeInterval = 60
    /// ponytail: a session silent this long is forgotten; one tool running longer loses its blue until it ends.
    static let forgetAfter: TimeInterval = 30 * 60

    @Published private(set) var pending: [Approval] = []
    @Published private(set) var history: [(Date, String, String)] = []    // date, summary, decision
    @Published private(set) var sessions: [String: AgentSession] = [:]
    @Published var askInNotch = true
    @Published private(set) var installed = false      // your settings call the PermissionRequest hook
    private var forget: DispatchWorkItem?

    private static let settingsURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/settings.json")
    private static let hookURL = Paths.home.appendingPathComponent("hooks/notch-hook.sh")

    private init() {
        refreshInstalled()
        writeHookScript()
        let s = LocalServer.shared
        s.route("POST", "/hook/permission") { r in await AgentsService.shared.permission(r.json) }
        // The old PreToolUse entry, until you swap the settings block: answer nothing, show nothing.
        s.route("POST", "/hook/pretooluse") { _ in (200, [String: Any]()) }
        for event in ["prompt", "tooldone", "notification", "stop", "idle", "end"] {
            s.route("POST", "/hook/\(event)") { r in
                AgentsService.shared.event(event, r.json, ownRun: r.headers["x-notch-internal"] != nil)
                return (200, [String: Any]())
            }
        }
    }

    // MARK: State → Spark and the glow

    /// Amber beats blue; a finished session counts for nothing.
    static func light(_ states: [AgentSession.State]) -> SparkState {
        states.contains(.needsYou) ? .needsYou : states.contains(.working) ? .working : .idle
    }

    private func set(_ id: String, _ cwd: String?, _ state: AgentSession.State) {
        sessions[id] = AgentSession(id: id, cwd: cwd ?? sessions[id]?.cwd ?? "",
                                    state: pending.contains { $0.session == id } ? .needsYou : state, last: Date())
        refresh(finished: state == .finished)
    }

    private func refresh(finished: Bool = false) {
        let old = Date().addingTimeInterval(-Self.forgetAfter)
        sessions = sessions.filter { $0.value.last > old }
        let now = Self.light(sessions.values.map(\.state))
        Spark.shared.resting = now
        if finished, now != .needsYou { Spark.shared.set(.done) }              // green, then back to the others
        else if Spark.shared.state != now, !(Spark.shared.state == .done && now != .needsYou) { Spark.shared.set(now) }
        forget?.cancel()
        guard now != .idle else { return }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        forget = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.forgetAfter + 1, execute: w)
    }

    private func event(_ name: String, _ j: [String: Any], ownRun: Bool) {
        let id = j["session_id"] as? String ?? ""
        guard !id.isEmpty else { return }
        let cwd = j["cwd"] as? String
        switch name {
        case "prompt": drop { $0.session == id }; set(id, cwd, .working)
        case "tooldone":
            // Answered in the terminal: that card is stale. Another call's card stays.
            let key = Self.key(j["tool_name"] as? String ?? "", j["tool_input"])
            drop { $0.session == id && $0.key == key }
            set(id, cwd, .working)
        case "stop":
            drop { $0.session == id }
            set(id, cwd, .finished)
            if !ownRun {
                AlertsService.shared.add(title: "Claude Code finished", body: ((cwd ?? "") as NSString).lastPathComponent,
                                         source: "Claude Code", flash: false)     // the green flame says it
            }
        case "idle": drop { $0.session == id }; sessions[id] = nil; refresh()     // API error or interrupt
        case "end": drop { $0.session == id }; sessions[id] = nil; refresh()
        default:                                                                  // Notification
            let asking = j["notification_type"] as? String == "permission_prompt"
            if asking { set(id, cwd, .needsYou) }
            if !ownRun, !(asking && pending.contains { $0.session == id }) {
                AlertsService.shared.add(title: j["title"] as? String ?? "Claude Code",
                                         body: j["message"] as? String ?? "", source: "Claude Code")
            }
        }
    }

    // MARK: Approvals

    private func drop(_ match: (Approval) -> Bool) { pending.filter(match).forEach { $0.resolve(nil) } }

    /// One decision per request: the first of a button, the timeout or the hook going away wins.
    static func decision(timeout: TimeInterval, show: (@escaping (String?) -> Void) -> Void) async -> String? {
        final class Once { var finish: ((String?) -> Void)?; var cancelled = false }
        let once = Once()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
                var done = false
                let finish: (String?) -> Void = { d in
                    guard !done else { return }
                    done = true
                    cont.resume(returning: d)
                }
                once.finish = finish
                if once.cancelled { finish(nil); return }
                show(finish)
                DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(nil) }
            }
        } onCancel: {
            DispatchQueue.main.async { once.cancelled = true; once.finish?(nil) }
        }
    }

    static func reply(_ decision: String?) -> [String: Any] {
        guard decision == "allow" || decision == "deny" else { return [:] }
        var d: [String: Any] = ["behavior": decision!]
        if decision == "deny" { d["message"] = "Denied in Notch" }
        return ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": d]]
    }

    static func key(_ tool: String, _ input: Any?) -> String {
        let data = input.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .fragmentsAllowed]) }
        return tool + String(decoding: data ?? Data(), as: UTF8.self)
    }

    /// Characters you can't see (direction overrides, zero width, odd spaces, carriage returns) shown as ⟨U+…⟩.
    static func visible(_ s: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            let odd: Bool
            switch u.properties.generalCategory {
            case .control: odd = u != "\n" && u != "\t"
            case .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: odd = true
            case .spaceSeparator: odd = u != " "
            default: odd = u.properties.isDefaultIgnorableCodePoint
            }
            if odd { out += String(format: "⟨U+%04X⟩", u.value) } else { out.unicodeScalars.append(u) }
        }
        return out
    }

    /// The whole input: the command (or file) first, then every other field under its name.
    static func describe(_ input: [String: Any]) -> String {
        func value(_ v: Any) -> String {
            if let s = v as? String { return s }
            let d = try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])
            return d.map { String(decoding: $0, as: UTF8.self) } ?? "\(v)"
        }
        let first = ["command", "file_path", "notebook_path", "url"].first { input[$0] != nil }
        var parts = first.map { [value(input[$0]!)] } ?? []
        for k in input.keys.sorted() where k != first { parts.append("── \(k)\n\(value(input[k]!))") }
        return visible(parts.joined(separator: "\n\n"))
    }

    private func permission(_ j: [String: Any]) async -> (Int, Any) {
        let session = j["session_id"] as? String ?? ""
        let cwd = j["cwd"] as? String ?? ""
        let tool = j["tool_name"] as? String ?? "Tool"
        set(session, cwd, .needsYou)
        // Questions and plan approvals need their own screen: amber only.
        guard askInNotch, tool != "AskUserQuestion", tool != "ExitPlanMode" else { return (200, [String: Any]()) }
        let input = j["tool_input"] as? [String: Any] ?? [:]
        let text = Self.describe(input)
        let summary = String(text.prefix(200)).replacingOccurrences(of: "\n", with: " ")
        let id = UUID()
        let decision = await Self.decision(timeout: Self.answerTime) { finish in
            pending.append(Approval(id: id, session: session, cwd: cwd, tool: Self.visible(tool), text: text,
                                    key: Self.key(tool, j["tool_input"]), summary: summary, resolve: finish))
            NSSound(named: "Pop")?.play()
            NotchModel.shared.show(.agents)
        }
        pending.removeAll { $0.id == id }
        history.insert((Date(), "\(tool): \(summary)", decision ?? "terminal"), at: 0)
        if history.count > 30 { history.removeLast() }
        if pending.isEmpty, NotchModel.shared.tab == .agents { NotchModel.shared.pinned = false }
        // Unanswered stays amber: the terminal prompt is still waiting for you.
        if decision != nil, sessions[session] != nil { set(session, cwd, .working) }
        return (200, Self.reply(decision))
    }

    // MARK: Hook script and settings snippet (the app never edits your settings)

    static func script(port: Int) -> String {
        """
        #!/bin/sh
        # Forwards a Claude Code hook event to Notch. If Notch isn't running this prints nothing
        # and exits 0, so Claude Code carries on exactly as normal. The token is read from a file
        # descriptor, never put on a command line where other processes could see it.
        read -r TOKEN 2>/dev/null < "$HOME/.notch/token"
        [ -n "$TOKEN" ] || exit 0
        send() {
          curl -sf --noproxy '*' --connect-timeout 1 --max-time "$1" -X POST "http://127.0.0.1:\(port)/hook/$2" \\
            -H @/dev/fd/3 -H 'Content-Type: application/json' ${NOTCH_INTERNAL:+-H 'X-Notch-Internal: 1'} \\
            --data-binary @- 3<<END
        X-Notch-Token: $TOKEN
        END
        }
        # Only the permission answer goes back to Claude Code.
        case "$1" in
          permission) send \(Int(answerTime) + 5) permission ;;
          *) send 2 "$1" >/dev/null ;;
        esac
        exit 0

        """
    }

    static var snippet: String {
        let events = [("PermissionRequest", "permission", Int(answerTime) + 10), ("UserPromptSubmit", "prompt", 5),
                      ("PostToolUse", "tooldone", 5), ("PostToolUseFailure", "tooldone", 5), ("Notification", "notification", 5),
                      ("Stop", "stop", 5), ("StopFailure", "idle", 5), ("Interrupt", "idle", 5), ("SessionEnd", "end", 1)]
        let lines = events.map { e, arg, timeout in
            "  \"\(e)\": [{\"hooks\": [{\"type\": \"command\", \"command\": \"\(hookURL.path) \(arg)\", \"timeout\": \(timeout)}]}]"
        }
        return "\"hooks\": {\n" + lines.joined(separator: ",\n") + "\n}"
    }

    private func writeHookScript() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.hookURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Self.script(port: Store.shared.config.apiPort).write(to: Self.hookURL, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Self.hookURL.path)
    }

    func refreshInstalled() {
        let s = (try? String(contentsOf: Self.settingsURL, encoding: .utf8)) ?? ""
        installed = s.contains("notch-hook.sh permission") || s.contains("notch-hook.sh\\\" permission")
    }

    func copySnippet() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.snippet, forType: .string)
    }
}
