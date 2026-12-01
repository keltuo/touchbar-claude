import Cocoa

extension NSRunningApplication {
    /// Brings the app's windows to the front. `activateIgnoringOtherApps` does nothing from macOS 14
    /// on (and is deprecated there), so it's only passed to older systems.
    func bringForward() {
        if #available(macOS 14, *) {
            activate(options: [.activateAllWindows])
        } else {
            activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
        }
    }
}

// MARK: - Orca (the agent workspace app), through the Touchbar Claude Orca plugin
//
// The plugin (github.com/keltuo/touchbar-claude-orca) runs inside Orca and shares two things in
// ~/.claude/claudebar/orca:
//   state.json       every agent Orca runs (Claude, Codex...), its workspace and what it's doing,
//                    rewritten at least every 4 s while Orca runs
//   inbox/<id>.json  what we ask of it: focus a terminal, type a slash command into one, or pick a
//                    choice in the permission prompt on its screen
// Orca types into its own terminals, so commands for Orca sessions need no Accessibility permission.

enum OrcaBridge {
    static let bundleId = "com.stablyai.orca"
    static let dir: URL = {
        if let d = ProcessInfo.processInfo.environment["TOUCHBAR_CLAUDE_BRIDGE_DIR"], !d.isEmpty { return URL(fileURLWithPath: d) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/orca")
    }()
    /// state.json older than this means the plugin stopped (Orca quit or crashed, plugin turned off).
    static let staleAfter: Double = 15

    struct Agent: Equatable {
        var key: String
        var terminalId: String?
        var workspaceId: String?
        var workspaceName: String
        var project: String
        var branch: String
        var path: String
        var title: String
        var agent: String          // "claude", "codex"...
        var state: String          // working | blocked | waiting | done
        var since: Double          // seconds since 1970
        var workStart: Double
        var updated: Double
        var sessionId: String?
        var tool: String
        var projectCommands: [String]
        /// The permission prompt on its screen while it waits on you (read by the plugin).
        var prompt: Prompt?

        var isClaude: Bool { agent.isEmpty || agent == "claude" }
        /// "Claude", "Codex"...
        var displayName: String {
            if agent.isEmpty { return "Agent" }
            return agent == "claude" ? "Claude" : agent.prefix(1).uppercased() + agent.dropFirst()
        }
        /// The status the rest of the app uses: working | waiting | done.
        var mood: String {
            switch state {
            case "blocked", "waiting": return "waiting"
            default: return state
            }
        }
    }

    struct Prompt: Equatable {
        struct Option: Equatable { var key: String; var label: String; var short: String }
        var question: String
        var options: [Option]
    }

    struct Snapshot {
        /// Inbox actions the plugin takes now ("focus", "send", "answer"); older plugins: focus + send.
        var accepts: Set<String>
        var updated: Double
        var focusedWorkspaceId: String?
        var focusedTerminals: Set<String>
        var agents: [Agent]
    }

    private static var cache: (at: Double, stamp: Date?, snap: Snapshot?)?

    /// What Orca's agents are doing, or nil when the plugin isn't running.
    static func read() -> Snapshot? {
        let now = CACurrentMediaTime()
        if let c = cache, now - c.at < 0.3 { return c.snap }
        let url = dir.appendingPathComponent("state.json")
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        var snap: Snapshot?
        if let c = cache, c.stamp == stamp, stamp != nil {
            snap = c.snap   // unchanged on disk
        } else if let data = try? Data(contentsOf: url),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            snap = parse(o)
        }
        // Stale: the heartbeat stopped (Orca quit without the plugin cleaning up).
        if let s = snap, Date().timeIntervalSince1970 - s.updated > staleAfter { snap = nil }
        if snap != nil, !isRunning { snap = nil }
        cache = (now, stamp, snap)
        return snap
    }

    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty }
    static var app: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first }

    /// Orca is up with the plugin running and at least one agent open.
    static var hasAgents: Bool { !(read()?.agents.isEmpty ?? true) }

    private static func parse(_ o: [String: Any]) -> Snapshot? {
        guard let updated = o["updated"] as? Double else { return nil }
        let rows = o["agents"] as? [[String: Any]] ?? []
        let agents: [Agent] = rows.compactMap { r in
            guard let key = r["key"] as? String, let state = r["state"] as? String else { return nil }
            func s(_ k: String) -> String { r[k] as? String ?? "" }
            func t(_ k: String) -> Double { (r[k] as? Double ?? 0) / 1000 }
            return Agent(key: key, terminalId: r["terminalId"] as? String, workspaceId: r["workspaceId"] as? String,
                         workspaceName: s("workspaceName"), project: s("project"), branch: s("branch"), path: s("path"),
                         title: s("title"), agent: s("agent").lowercased(), state: state,
                         since: t("since"), workStart: t("workStart"), updated: t("updated"),
                         sessionId: r["sessionId"] as? String, tool: s("tool"),
                         projectCommands: (r["projectCommands"] as? [String]) ?? [],
                         prompt: parsePrompt(r["prompt"]))
        }
        let accepts = Set(o["accepts"] as? [String] ?? ["focus", "send"])
        return Snapshot(accepts: accepts, updated: updated / 1000, focusedWorkspaceId: o["focusedWorkspaceId"] as? String,
                        focusedTerminals: Set(o["focusedTerminals"] as? [String] ?? []), agents: agents)
    }

    private static func parsePrompt(_ any: Any?) -> Prompt? {
        guard let p = any as? [String: Any], let raw = p["options"] as? [[String: Any]] else { return nil }
        let options = raw.compactMap { o -> Prompt.Option? in
            guard let key = o["key"] as? String, key.count == 1, key.first?.isNumber == true else { return nil }
            let label = o["label"] as? String ?? key
            return Prompt.Option(key: key, label: label, short: o["short"] as? String ?? label)
        }
        return options.count >= 2 ? Prompt(question: p["question"] as? String ?? "", options: options) : nil
    }

    // MARK: Asking the plugin to act

    /// Shows the agent's terminal in Orca and brings Orca to the front.
    @discardableResult
    static func focus(_ terminalId: String) -> Bool {
        let ok = post(["action": "focus", "terminalId": terminalId])
        app?.bringForward()
        return ok
    }

    /// Types a slash command into the agent's terminal (Return too, if asked).
    @discardableResult
    static func send(_ text: String, to terminalId: String, enter: Bool) -> Bool {
        post(["action": "send", "terminalId": terminalId, "text": text, "enter": enter])
    }

    /// Picks a choice ("1", "2"...) in the permission prompt on the agent's screen. The plugin types
    /// it only while that prompt is still there and offers that choice.
    @discardableResult
    static func answer(_ key: String, to terminalId: String) -> Bool {
        post(["action": "answer", "terminalId": terminalId, "key": key])
    }

    private static func post(_ body: [String: Any]) -> Bool {
        let inbox = dir.appendingPathComponent("inbox")
        let ms = Int(Date().timeIntervalSince1970 * 1000)
        var b = body
        b["at"] = ms
        guard (try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)) != nil,
              let data = try? JSONSerialization.data(withJSONObject: b) else { return false }
        // Named so they sort in the order they were asked; written aside, then moved in whole.
        let name = "\(ms)-\(UUID().uuidString.prefix(8))"
        let tmp = dir.appendingPathComponent(".\(name).tmp")
        do {
            try data.write(to: tmp)
            try FileManager.default.moveItem(at: tmp, to: inbox.appendingPathComponent("\(name).json"))
            return true
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
    }

    // MARK: Transcripts of Claude sessions Orca runs

    /// Every folder that holds Claude Code transcripts (`projects/<project>/<session>.jsonl`): yours in
    /// ~/.claude (or CLAUDE_CONFIG_DIR), and those of the Claude accounts Orca runs its agents under.
    /// Orca starts Claude with its own profile folder, so its sessions never land in ~/.claude.
    static func claudeProjectRoots() -> [URL] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var roots = [home.appendingPathComponent(".claude/projects")]
        if let env = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] {
            roots.append(URL(fileURLWithPath: env).appendingPathComponent("projects"))
        }
        let profiles = home.appendingPathComponent("Library/Application Support/orca/claude-profiles")
        for p in (try? fm.contentsOfDirectory(atPath: profiles.path)) ?? [] {
            let base = profiles.appendingPathComponent(p)
            for sub in ["home/.claude/projects", "home/projects"] {
                let u = base.appendingPathComponent(sub)
                var dir: ObjCBool = false
                if fm.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue { roots.append(u) }
            }
        }
        // The same folder by two names (a symlink, CLAUDE_CONFIG_DIR=~/.claude) only once.
        var seen = Set<String>()
        return roots.filter { seen.insert($0.resolvingSymlinksInPath().path).inserted }
    }

    private static var transcriptCache: [String: String] = [:]
    private static var transcriptMiss: [String: Double] = [:]

    /// Where a Claude session's transcript lives: ~/.claude, or one of Orca's own Claude account folders.
    static func transcript(sessionId: String) -> String? {
        if let hit = transcriptCache[sessionId], FileManager.default.fileExists(atPath: hit) { return hit }
        // Not there yet (no message sent): look again every 10 s, not on every frame.
        let now = CACurrentMediaTime()
        if let miss = transcriptMiss[sessionId], now - miss < 10 { return nil }
        transcriptMiss[sessionId] = now
        let fm = FileManager.default
        let file = "\(sessionId).jsonl"
        for root in claudeProjectRoots() {
            for project in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
                let candidate = root.appendingPathComponent(project).appendingPathComponent(file).path
                if fm.fileExists(atPath: candidate) {
                    transcriptCache[sessionId] = candidate
                    transcriptMiss[sessionId] = nil
                    return candidate
                }
            }
        }
        return nil
    }
}
