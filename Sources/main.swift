import Cocoa
import QuartzCore

// MARK: - Private Touch Bar API (the same calls Pock / MTMR use to own the Touch Bar globally)

enum PrivateTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias F = @convention(c) (CFString, Bool) -> Void
        unsafeBitCast(sym, to: F.self)(id.rawValue as CFString, on)
    }

    static func showCloseBox(_ on: Bool) {
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        typealias F = @convention(c) (Bool) -> Void
        unsafeBitCast(sym, to: F.self)(on)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard let m = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBarItem.self, sel, item)
    }

    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, trayId.rawValue as NSString)
    }

    static func minimize(_ bar: NSTouchBar) {
        let sel = NSSelectorFromString("minimizeSystemModalTouchBar:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar)
    }
}

// MARK: - Status model (reads the files the Claude Code hook and the Orca plugin write)

final class StatusModel {
    struct Session {
        var id: String; var state: String; var since: Double; var workStart: Double; var updated: Double; var tool: String
        /// The Orca agent this session runs in, when Orca runs it (its terminal is where taps and commands go).
        var orca: OrcaBridge.Agent? = nil
    }

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/sessions")
    static let doneHold: Double = 60         // wave the flag this long, then go back to idle
    static let staleWorking: Double = 20 * 60
    /// A hook-only "waiting" this old is a session that went away without saying so (a closed Orca
    /// chat, a killed process): the prompt isn't there any more. Orca's own sessions never go stale.
    static let staleWaiting: Double = 30 * 60

    private(set) var mood: Mood = .idle
    private(set) var animStart = CACurrentMediaTime()
    private(set) var sessions: [Session] = []
    private var lastPoll = 0.0
    private var preview: (mood: Mood, until: Double)?
    var onMoodChange: ((Mood) -> Void)?

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastPoll >= 0.2 else { return }
        lastPoll = now
        sessions = Self.readSessions()
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else { preview = nil }
        }
        setMood(m)
    }

    func startPreview(_ m: Mood) {
        preview = (m, CACurrentMediaTime() + (m == .done ? 20 : 12))
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        lastPoll = 0
        tick()
    }

    private func setMood(_ m: Mood) {
        guard m != mood else { return }
        mood = m
        animStart = CACurrentMediaTime()
        onMoodChange?(m)
    }

    private static func readSessions() -> [Session] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [Session] = []
        for f in files where !f.hasPrefix(".") {
            let url = dir.appendingPathComponent(f)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 4).map(String.init)
            guard parts.count >= 4, let since = Double(parts[1]), let ws = Double(parts[2]), let up = Double(parts[3]) else { continue }
            if now - up > 12 * 3600 { try? fm.removeItem(at: url); continue }   // abandoned session
            out.append(Session(id: f, state: parts[0], since: since, workStart: ws, updated: up, tool: parts.count > 4 ? parts[4] : ""))
        }
        return merged(hooks: out, orca: OrcaBridge.read())
    }

    /// Adds Orca's agents. A Claude session that the hook already reports (same session id) stays
    /// one session, told which Orca terminal it is in, and Orca's view of its state wins: Orca knows
    /// of a permission prompt the moment it opens, while the hook may only hear of it seconds later.
    static func merged(hooks: [Session], orca: OrcaBridge.Snapshot?) -> [Session] {
        guard let orca, !orca.agents.isEmpty else { return hooks }
        var out = hooks
        for a in orca.agents {
            if let sid = a.sessionId, let i = out.firstIndex(where: { $0.id == sid }) {
                let hook = out[i]
                out[i].orca = a
                out[i].state = a.mood
                out[i].since = a.since
                out[i].updated = max(hook.updated, a.updated)
                // The hook saw the prompt start when it was already working; Orca may have joined late.
                if !((hook.state == "working" || hook.state == "waiting") && hook.workStart > 0) { out[i].workStart = a.workStart }
                // The tool: Orca's when it reports one, else the hook's while both say it's working.
                out[i].tool = !a.tool.isEmpty ? a.tool : (a.mood == "working" && hook.state == "working" ? hook.tool : "")
                continue
            }
            out.append(Session(id: "orca-" + a.key.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" },
                               state: a.mood, since: a.since, workStart: a.workStart, updated: a.updated,
                               tool: a.tool, orca: a))
        }
        return out
    }

    var working: [Session] {
        let now = Date().timeIntervalSince1970
        // Orca's own status is live (its rows go away with the terminal), so it never goes stale.
        return sessions.filter { $0.state == "working" && ($0.id.hasPrefix("orca-") || now - $0.updated < Self.staleWorking) }
    }
    var waiting: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "waiting" && ($0.orca != nil || now - $0.updated < Self.staleWaiting) }
    }
    var done: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "done" && now - $0.since < Self.doneHold }
    }

    private func computeMood() -> Mood {
        if !waiting.isEmpty { return .waiting }
        if !working.isEmpty { return .working }
        if !done.isEmpty { return .done }
        return .idle
    }

    // MARK: Details (shown when you tap the mascot)

    private let reader = TranscriptReader()
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: Limits?)?

    /// The session the bar is currently about: the one driving the mood, else the most recent.
    var focusSession: Session? {
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .working: group = working
        case .done: group = done
        case .idle: group = sessions
        }
        return (group.isEmpty ? sessions : group).max { $0.updated < $1.updated }
    }

    func detailInfo() -> (SessionDetails?, Limits?) {
        let now = CACurrentMediaTime()
        let sid = focusSession?.id
        if let c = detailCache, now - c.at < 1, c.sid == sid { return (c.details, c.limits) }
        var d: SessionDetails?
        var limitsId = sid
        if let sid {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            if let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n"), lines.count > 1 {
                var info = reader.details(transcript: lines[0]) ?? SessionDetails()
                // Lines 5-6 come from the hook; a session last seen by an older hook only has its folder.
                info.project = lines.count > 5 ? lines[4] : (lines[1] as NSString).lastPathComponent
                info.branch = lines.count > 5 ? lines[5] : ""
                d = info
            } else if let a = focusSession?.orca {
                // Only Orca knows this one: its workspace, and for Claude the transcript by session id.
                var info = SessionDetails()
                if a.isClaude, let s = a.sessionId, let path = OrcaBridge.transcript(sessionId: s) {
                    info = reader.details(transcript: path) ?? info
                    limitsId = s
                }
                info.project = !a.project.isEmpty ? a.project : (a.path as NSString).lastPathComponent
                info.branch = a.branch
                if info.model.isEmpty, !a.isClaude { info.model = a.displayName }
                d = info
            }
        }
        var l: Limits?
        if let id = limitsId, let d { l = Limits.read(sessionId: id, details: d) }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// Brings the app running the focus session to the front (Terminal, iTerm, VS Code, Claude...).
    func activateFocusApp() {
        // In Orca: straight to the agent's own terminal, not just the app.
        if let t = focusSession?.orca?.terminalId, OrcaBridge.read() != nil {
            OrcaBridge.focus(t)
            return
        }
        focusApp()?.bringForward()
    }

    /// The hook's notes on a session: transcript, cwd, app, ancestor pids, project, branch, project commands.
    func meta(_ sid: String) -> [String] {
        let url = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
        return (try? String(contentsOf: url, encoding: .utf8))?.components(separatedBy: "\n") ?? []
    }

    /// The GUI app hosting a session: walk up from its first ancestor still alive, else its bundle id.
    static func hostApp(_ lines: [String]) -> NSRunningApplication? {
        let pids = (lines.count > 3 ? lines[3] : "").split(separator: " ").compactMap { pid_t($0) }
        if let live = pids.first(where: { kill($0, 0) == 0 }), let app = guiApp(above: live) { return app }
        if lines.count > 2, !lines[2].isEmpty {
            return NSRunningApplication.runningApplications(withBundleIdentifier: lines[2]).first
        }
        return nil
    }

    func focusApp() -> NSRunningApplication? {
        if let s = focusSession, s.orca != nil || isOrcaBackground(s), let orca = OrcaBridge.app { return orca }
        if let sid = focusSession?.id, let app = Self.hostApp(meta(sid)) { return app }
        // No session info: fall back to the Claude desktop app if it's open.
        return NSRunningApplication.runningApplications(withBundleIdentifier: CommandCatalog.desktopBundleId).first
    }

    /// Where a slash command goes. `orca`: the Orca agent whose terminal the plugin types it into.
    struct CommandTarget {
        var app: NSRunningApplication?
        var meta: [String]
        var orca: OrcaBridge.Agent?
    }

    /// Where a slash command should go: the app you're in, if it runs a Claude session (its most
    /// recent one), else the app of the session the bar is about. In Orca, the Claude agent in the
    /// workspace you're looking at.
    func commandTarget() -> CommandTarget {
        let byRecent = sessions.sorted(by: { $0.updated > $1.updated })
        if let front = NSWorkspace.shared.frontmostApplication {
            if front.bundleIdentifier == OrcaBridge.bundleId, let snap = OrcaBridge.read() {
                let claude = byRecent.filter { $0.orca?.isClaude == true && $0.orca?.terminalId != nil }
                // The one you're looking at (focused workspace), else any Claude agent in Orca.
                let visible = claude.first { s in s.orca.flatMap { $0.terminalId }.map(snap.focusedTerminals.contains) ?? false }
                    ?? claude.first { s in snap.focusedWorkspaceId != nil && s.orca?.workspaceId == snap.focusedWorkspaceId }
                if let s = visible ?? claude.first { return CommandTarget(app: front, meta: meta(s.id), orca: s.orca) }
            }
            for s in byRecent where s.orca == nil {
                let lines = meta(s.id)
                if Self.hostApp(lines)?.processIdentifier == front.processIdentifier { return CommandTarget(app: front, meta: lines, orca: nil) }
            }
        }
        let s = focusSession
        let orca = (s?.orca?.isClaude == true && OrcaBridge.read() != nil) ? s?.orca : nil
        return CommandTarget(app: focusApp(), meta: s.map { meta($0.id) } ?? [], orca: orca)
    }

    // MARK: Agents page and permission prompts

    /// Every session, for the agents page. Done fades to idle after the same hold as the mascot.
    func agentEntries() -> [AgentEntry] {
        let now = Date().timeIntervalSince1970
        let busy = Set(working.map(\.id))
        let waitingIds = Set(waiting.map(\.id))
        return sessions.sorted { $0.updated > $1.updated }.map { s in
            var state = s.state
            if state == "working", !busy.contains(s.id) { state = "idle" }        // stale
            if state == "waiting", !waitingIds.contains(s.id) { state = "idle" }  // stale
            if state == "done", now - s.since >= Self.doneHold { state = "idle" }
            if let a = s.orca {
                let title = !a.workspaceName.isEmpty ? a.workspaceName : (!a.project.isEmpty ? a.project : a.title)
                return AgentEntry(id: s.id, title: title.isEmpty ? a.displayName : title, detail: a.displayName,
                                  state: state, terminalId: a.terminalId)
            }
            let lines = meta(s.id)
            let project = lines.count > 4 && !lines[4].isEmpty ? lines[4] : (lines.count > 1 ? (lines[1] as NSString).lastPathComponent : "")
            if isOrcaBackground(s) {
                return AgentEntry(id: s.id, title: project.isEmpty ? "Automation" : project, detail: "Orca bot",
                                  state: state, terminalId: nil)
            }
            let app = Self.hostApp(lines)?.localizedName ?? ""
            return AgentEntry(id: s.id, title: project.isEmpty ? "Claude" : project, detail: app.isEmpty ? "Claude" : app,
                              state: state, terminalId: nil)
        }
    }

    /// Brings a session from the agents page forward: its Orca terminal, or its app.
    func activate(_ e: AgentEntry) {
        if let t = e.terminalId, OrcaBridge.read() != nil {
            OrcaBridge.focus(t)
        } else if e.detail == "Orca bot" {
            OrcaBridge.app?.bringForward()   // no terminal to show: Orca itself
        } else {
            Self.hostApp(meta(e.id))?.bringForward()
        }
    }

    /// The Orca agent whose permission prompt the bar can answer now: the newest one waiting on you.
    var promptTarget: OrcaBridge.Agent? {
        guard mood == .waiting, preview == nil, let snap = OrcaBridge.read(), snap.accepts.contains("answer") else { return nil }
        return waiting.sorted { $0.updated > $1.updated }.compactMap(\.orca).first { $0.prompt != nil && $0.terminalId != nil }
    }

    private var usageCache: (at: Double, usage: AccountUsage?)?
    /// Plan usage from the newest status line snapshot of any session (account-wide).
    func accountUsage() -> AccountUsage? {
        let now = CACurrentMediaTime()
        if let c = usageCache, now - c.at < 2 { return c.usage }
        let u = AccountUsage.latest()
        usageCache = (now, u)
        return u
    }

    private static func guiApp(above pid: pid_t) -> NSRunningApplication? {
        var p = pid
        for _ in 0..<20 where p > 1 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular { return app }
            p = parentPid(p)
        }
        return nil
    }

    private static func parentPid(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: Text for the bar

    func scene() -> Scene {
        let t = CACurrentMediaTime() - animStart
        let now = Date().timeIntervalSince1970
        let isPreview = preview != nil
        switch mood {
        case .idle:
            return Scene(mood: .idle, t: t, title: "Ready", subtitle: "Waiting for your prompt")
        case .waiting:
            let n = waiting.count
            var sub = n > 1 ? "\(n) sessions are asking for permission" : "Claude is asking for permission"
            let place = { (a: OrcaBridge.Agent) in a.workspaceName.isEmpty ? a.branch : a.workspaceName }
            // A prompt you can answer from the bar: its buttons say what's asked, so the title says
            // who asks, the session's name, with its workspace after it.
            if !isPreview, let a = promptTarget {
                let name = Self.sessionName(a)
                let ws = place(a)
                return Scene(mood: .waiting, t: t, title: name, subtitle: ws.isEmpty || ws == name ? a.displayName : ws)
            }
            if !isPreview, !waiting.isEmpty, waiting.allSatisfy(isOrcaBackground) {
                return Scene(mood: .waiting, t: t, title: "Needs you",
                             subtitle: n > 1 ? "\(n) Orca automations need you" : "Orca automation needs you")
            }
            if n == 1, !isPreview, let a = waiting.first?.orca {
                sub = place(a).isEmpty ? "\(a.displayName) needs you in Orca" : "\(a.displayName) needs you · \(place(a))"
            }
            return Scene(mood: .waiting, t: t, title: "Needs you", subtitle: sub)
        case .working:
            let dots = String(repeating: ".", count: Int(t * 2.5) % 4)
            let w = working.sorted { $0.updated > $1.updated }
            var sub: String
            if let s = w.first, !isPreview {
                // Other agents in Orca (Codex...) don't report tools: name the agent instead.
                let what = s.tool.isEmpty && s.orca.map({ !$0.isClaude }) == true ? "\(s.orca!.displayName) at work" : Self.label(for: s.tool)
                sub = "\(what) · \(Self.duration(now - s.workStart))"
                if w.count > 1 { sub += " · \(w.count) sessions" }
            } else {
                sub = "Editing files · \(Self.duration(t))"
            }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = Int(working.first?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + Int(t / 3.2) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count, so every verb comes up
            return Scene(mood: .working, t: t, title: verb + dots, subtitle: sub)
        case .done:
            var sub = "All finished"
            if let s = done.max(by: { $0.since < $1.since }), !isPreview, s.workStart > 0, s.since > s.workStart {
                sub = "Finished in \(Self.duration(s.since - s.workStart))"
            }
            return Scene(mood: .done, t: t, title: "Done!", subtitle: sub)
        }
    }

    /// A session Orca started outside a terminal pane: one of its bots or automations (Claude Code's
    /// entrypoint is "orca"). Orca's agent list leaves these out, so only our hooks report them, and
    /// with no terminal they can't be answered from the bar.
    func isOrcaBackground(_ s: Session) -> Bool {
        guard s.orca == nil else { return false }
        let lines = meta(s.id)
        return lines.count > 7 && lines[7] == "orca"
    }

    /// What a session is called: the title its agent gives its terminal ("Fix the login bug"), without
    /// the spinner glyph in front; else its workspace, else the agent's name.
    static func sessionName(_ a: OrcaBridge.Agent) -> String {
        var t = a.title.trimmingCharacters(in: .whitespaces)
        while let c = t.unicodeScalars.first, !CharacterSet.alphanumerics.contains(c) { t.unicodeScalars.removeFirst() }
        t = t.trimmingCharacters(in: .whitespaces)
        let generic = ["", a.agent, a.displayName.lowercased(), "claude code", "codex"]
        if !generic.contains(t.lowercased()) { return t }
        return a.workspaceName.isEmpty ? a.displayName : a.workspaceName
    }

    static func label(for tool: String) -> String {
        switch tool {
        case "": return "Thinking"
        case "Bash", "BashOutput", "KillShell": return "Running a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Editing files"
        case "Read": return "Reading files"
        case "Grep", "Glob", "LS": return "Searching the code"
        case "WebFetch", "WebSearch": return "Browsing the web"
        case "Task", "Agent": return "Running a subagent"
        case "TodoWrite": return "Planning"
        default: return tool.hasPrefix("mcp__") ? "Using a tool" : tool
        }
    }

    static func duration(_ s: Double) -> String {
        let s = Int(max(0, s))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}

// MARK: - Spinner verbs (the playful words Claude Code shows while it works)

enum SpinnerVerbs {
    // Only words of similar width (about 65-86 pt at the title font), so the subtitle column
    // stays tight: no gap left by one very long word, no tiny ones that look lost.
    static let all = [
        "Forging", "Herding", "Stewing", "Brewing", "Ideating", "Crafting", "Honking",
        "Hustling", "Whirring", "Thinking", "Clauding", "Doodling", "Noodling", "Hatching",
        "Finagling", "Churning", "Shucking", "Puttering", "Tinkering", "Moseying", "Conjuring",
        "Mustering", "Wrangling", "Pondering", "Crunching", "Cogitating", "Marinating", "Simmering",
    ]
}

// MARK: - Views

final class MascotView: NSView {
    let model: StatusModel
    let compact: Bool
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    private var swallowTap = false
    /// Full bar only: show model / context / usage instead of the status text.
    var detailsUntil: Double = 0
    var showingDetails: Bool { !compact && CACurrentMediaTime() < detailsUntil }
    /// Full bar only: width the permission buttons cover on the right, kept clear of the text.
    var reservedRight: CGFloat = 0
    func toggleDetails() { detailsUntil = showingDetails ? 0 : CACurrentMediaTime() + 15 }

    init(model: StatusModel, compact: Bool) {
        self.model = model
        self.compact = compact
        super.init(frame: NSRect(x: 0, y: 0, width: compact ? 46 : MascotView.fullWidth, height: 30))
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedTouchTypes = .direct
        hold.minimumPressDuration = 0.45
        addGestureRecognizer(hold)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Room for the page + the page switcher (148). The 15"/16" Touch Bar has 660 pt for apps; the 13" one
    /// (2008 px, not 2170) about 81 pt less, and the switcher buttons would be dropped if the page didn't shrink.
    /// Override with `defaults write com.touchbarclaude.app pageWidth -float <pt>`.
    static let fullWidth: CGFloat = {
        if let w = UserDefaults.standard.object(forKey: "pageWidth") as? Double, w >= 300 { return CGFloat(w) }
        return smallTouchBar ? 419 : 504
    }()

    /// 13-inch MacBook Pros with a Touch Bar (2016-2022).
    static var smallTouchBar: Bool {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        let model = String(cString: buf)
        return ["MacBookPro13,2", "MacBookPro13,1", "MacBookPro14,2", "MacBookPro15,2", "MacBookPro15,4",
                "MacBookPro16,2", "MacBookPro16,3", "MacBookPro17,1", "Mac14,7"].contains(model)
    }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 46 : Self.fullWidth, height: 30) }

    @objc private func tapped() {
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        onTap?()
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        onLongPress?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if showingDetails {
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, l) = model.detailInfo()
            DetailsRenderer.draw(c, bounds: bounds, details: d, limits: l)
        } else {
            var b = bounds
            b.size.width -= reservedRight
            Renderer.draw(c, bounds: b, scene: model.scene(), compact: compact)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate {
    let model = StatusModel()
    let trayId = NSTouchBarItem.Identifier("com.touchbarclaude.tray")
    let mainId = NSTouchBarItem.Identifier("com.touchbarclaude.main")
    let navId = NSTouchBarItem.Identifier("com.touchbarclaude.nav")
    var bar: NSTouchBar!
    var trayView: MascotView!
    var fullView: MascotView!
    var statusItem: NSStatusItem!

    // Pages: the mascot (status), the agents, "/" (slash commands) and stats, switched from the right of the bar.
    enum Page: Int { case status, agents, commands, stats }
    private(set) var page: Page = .status
    let pageHost = NSView()
    let commandsPage = CommandsPage(frame: .zero)
    let agentsPage = AgentsPage(frame: .zero)
    let promptBar = PromptBar(frame: .zero)
    private var lastAgentsRefresh = 0.0
    private var answeredUntil = 0.0
    let today = TodayStats()
    var statsView: StatsView!
    var nav: NSSegmentedControl!
    static let navWidth: CGFloat = 148

    /// Press Return after typing a command (off: it's typed and you press Return yourself).
    var runCommands: Bool {
        get { UserDefaults.standard.object(forKey: "runCommands") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "runCommands") }
    }
    var timer: Timer?
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let accountLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    /// Bring the bar back on every status change, Ready included. Closing it with ✕ (or Hide)
    /// still works: it stays closed until Claude's status next changes.
    var keepShowing: Bool {
        get { UserDefaults.standard.object(forKey: "keepShowing") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepShowing") }
    }
    let keepItem = NSMenuItem(title: "Keep on Touch Bar", action: nil, keyEquivalent: "")
    /// While any screenshot UI is on screen (⌘⇧3 thumbnail, ⌘⇧4 crosshair, ⌘⇧5 toolbar, ⌘⇧6),
    /// the bar steps aside so the Touch Bar shows the screenshot controls (Cancel, Options...).
    private var steppedAside = false
    private var lastScreenshotCheck = 0.0
    private static let screenshotApps: Set<String> = ["com.apple.screencaptureui", "com.apple.screencapture", "com.apple.Screenshot"]

    /// Checks window owners only (no window titles or contents, so no Screen Recording permission).
    private static func screenshotOnScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            let name = (w[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            if name.contains("screencapture") || name == "screenshot" { return true }
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t else { return false }
            return screenshotApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
    }

    private func checkScreenshot() {
        let now = CACurrentMediaTime()
        guard now - lastScreenshotCheck > 0.4 else { return }
        lastScreenshotCheck = now
        let on = Self.screenshotOnScreen()
        if on, !steppedAside {
            steppedAside = true
            PrivateTouchBar.minimize(bar)
        } else if !on, steppedAside {
            steppedAside = false
            if keepShowing { showBar() }
        }
    }

    var autoShow: Bool {
        get { UserDefaults.standard.object(forKey: "autoShow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoShow") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }
            .max() ?? 82
        fullView = MascotView(model: model, compact: false)
        fullView.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        trayView = MascotView(model: model, compact: true)
        trayView.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Tap: jump to the app running Claude. Long-press: model / context / usage details.
        trayView.onTap = { [weak self] in self?.showBar() }
        trayView.onLongPress = { [weak self] in
            self?.showBar()
            self?.setPage(.status)
            self?.fullView.detailsUntil = CACurrentMediaTime() + 15
        }
        fullView.onTap = { [weak self] in self?.model.activateFocusApp() }
        fullView.onLongPress = { [weak self] in self?.fullView.toggleDetails() }
        setupPages()

        bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [mainId, navId]

        let tray = NSCustomTouchBarItem(identifier: trayId)
        tray.view = trayView
        PrivateTouchBar.addSystemTrayItem(tray)
        PrivateTouchBar.setControlStripPresence(trayId, true)
        PrivateTouchBar.showCloseBox(false)   // no ✕: hide the bar from the menu bar icon instead

        setupMenuBar()

        model.onMoodChange = { [weak self] m in
            guard let self, !self.steppedAside else { return }
            if self.keepShowing || (self.autoShow && m != .idle) { self.showBar() }
            if m == .waiting { self.setPage(.status) }   // Claude needs you: show that, whatever page is up
        }
        model.tick()
        if onlyWithClaude && !ClaudePresence.isRunning() {
            sleep()   // started at login with no Claude around: stay out of sight until one starts
        } else {
            startAnimating()
            showBar()
        }
        watchForClaude()
    }

    // MARK: Only while Claude is running

    /// Show the bar, the Control Strip mascot and the menu bar icon only while the Claude app or
    /// Claude Code in a terminal is running. Otherwise everything is hidden and the animation stops.
    var onlyWithClaude: Bool {
        get { UserDefaults.standard.object(forKey: "onlyWithClaude") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "onlyWithClaude") }
    }
    private(set) var asleep = false
    private var goneSince: Double?
    private var presenceTimer: Timer?

    private func watchForClaude() {
        // The Claude app opening or quitting is announced; Claude Code in a terminal is checked every 2 s.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == CommandCatalog.desktopBundleId { self?.checkForClaude() }
            }
        }
        presenceTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkForClaude() }
        RunLoop.main.add(presenceTimer!, forMode: .common)
    }

    private func checkForClaude() {
        if !onlyWithClaude || ClaudePresence.isRunning() {
            goneSince = nil
            if asleep { wake() }
        } else if !asleep {
            // Wait a moment first, so quitting and restarting Claude doesn't make the bar flicker.
            let now = CACurrentMediaTime()
            if let since = goneSince, now - since >= 3 { sleep() } else if goneSince == nil { goneSince = now }
        }
    }

    private func sleep() {
        asleep = true
        goneSince = nil
        PrivateTouchBar.minimize(bar)
        PrivateTouchBar.setControlStripPresence(trayId, false)
        statusItem.isVisible = false
        timer?.invalidate()
        timer = nil
        setPage(.status)
    }

    private func wake() {
        asleep = false
        PrivateTouchBar.setControlStripPresence(trayId, true)
        statusItem.isVisible = true
        model.tick()
        startAnimating()
        showBar()
    }

    private func startAnimating() {
        guard timer == nil else { return }
        timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    @objc private func toggleOnlyWithClaude(_ sender: NSMenuItem) {
        onlyWithClaude.toggle()
        sender.state = onlyWithClaude ? .on : .off
        checkForClaude()
    }

    private func frame() {
        model.tick()
        checkScreenshot()
        updatePromptBar()
        switch page {
        case .status: fullView.needsDisplay = true
        case .agents:
            let now = CACurrentMediaTime()
            if now - lastAgentsRefresh >= 1 { lastAgentsRefresh = now; agentsPage.setEntries(model.agentEntries()) }
        case .stats:
            today.refresh(ifOlderThan: 15)
            statsView.needsDisplay = true
        case .commands: break
        }
        trayView.needsDisplay = true
    }

    // MARK: Pages

    private func setupPages() {
        statsView = StatsView(model: model, today: today)
        commandsPage.onPick = { [weak self] cmd in self?.send(cmd) }
        agentsPage.onPick = { [weak self] e in self?.model.activate(e) }
        promptBar.onPick = { [weak self] o in self?.answer(o) }
        promptBar.isHidden = true
        pageHost.translatesAutoresizingMaskIntoConstraints = false
        pageHost.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        pageHost.heightAnchor.constraint(equalToConstant: 30).isActive = true
        for v in [fullView!, agentsPage, commandsPage, statsView!] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            pageHost.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor),
                v.topAnchor.constraint(equalTo: pageHost.topAnchor),
                v.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor),
            ])
        }

        // The permission buttons sit over the right end of the status page.
        promptBar.translatesAutoresizingMaskIntoConstraints = false
        pageHost.addSubview(promptBar)
        NSLayoutConstraint.activate([
            promptBar.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor, constant: -4),
            promptBar.topAnchor.constraint(equalTo: pageHost.topAnchor),
            promptBar.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor),
        ])

        nav = NSSegmentedControl(labels: ["", "", "/", ""], trackingMode: .selectOne, target: self, action: #selector(navChanged(_:)))
        nav.setImage(Self.menuIcon(), forSegment: 0)
        if let stack = NSImage(systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: "Agents") {
            nav.setImage(stack, forSegment: 1)
        } else {
            nav.setLabel("All", forSegment: 1)
        }
        if let chart = NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "Stats") {
            nav.setImage(chart, forSegment: 3)
        } else {
            nav.setLabel("Stats", forSegment: 3)
        }
        nav.setLabel("/", forSegment: 2)
        nav.font = .systemFont(ofSize: 17, weight: .semibold)
        for i in 0..<4 { nav.setWidth((Self.navWidth - 8) / 4, forSegment: i) }
        nav.widthAnchor.constraint(equalToConstant: Self.navWidth).isActive = true
        setPage(.status)
    }

    func setPage(_ p: Page) {
        page = p
        fullView.isHidden = p != .status
        agentsPage.isHidden = p != .agents
        commandsPage.isHidden = p != .commands
        statsView.isHidden = p != .stats
        nav.selectedSegment = p.rawValue
        updatePromptBar()
        switch p {
        case .agents:
            lastAgentsRefresh = CACurrentMediaTime()
            agentsPage.setEntries(model.agentEntries())
        case .commands: loadCommands()
        case .stats: today.refresh(ifOlderThan: 5)
        case .status: break
        }
    }

    @objc private func navChanged(_ sender: NSSegmentedControl) {
        setPage(Page(rawValue: sender.selectedSegment) ?? .status)
    }

    /// The commands for the session you'd be typing into (its app decides which built-ins apply).
    private func loadCommands() {
        let target = model.commandTarget()
        let desktop = target.app?.bundleIdentifier == CommandCatalog.desktopBundleId
            || (target.meta.count > 2 && target.meta[2] == CommandCatalog.desktopBundleId)
            // No terminal in the VS Code / Cursor extension panel or the Claude app: leave out terminal-only commands.
            || (target.meta.count > 7 && ["claude-vscode", "claude-desktop"].contains(target.meta[7]))
        var project = target.meta.count > 6 ? target.meta[6].split(separator: " ").map(String.init) : []
        if project.isEmpty, let a = target.orca { project = a.projectCommands }   // Orca's plugin lists them instead
        commandsPage.setCommands(CommandCatalog.load(desktop: desktop, projectCommands: project))
    }

    /// Types "/name" into the app running Claude (bringing it forward first), and Return if that's on.
    /// For a session in Orca, the Orca plugin types it into that agent's own terminal instead.
    private func send(_ cmd: SlashCommand) {
        let target = model.commandTarget()
        if let a = target.orca, let terminal = a.terminalId {
            guard OrcaBridge.read()?.accepts.contains("send") ?? false else {
                commandsPage.toast("Slash commands are turned off in Orca → Settings → Plugins → Touchbar Claude")
                return
            }
            let text = "/" + cmd.name, run = runCommands
            guard OrcaBridge.send(text, to: terminal, enter: run) else {
                commandsPage.toast("Couldn't reach the Orca plugin. Is it turned on in Orca?")
                return
            }
            OrcaBridge.focus(terminal)
            let place = a.workspaceName.isEmpty ? "Orca" : a.workspaceName
            commandsPage.toast(run ? "Ran \(text) in \(place)" : "Typed \(text) in \(place). Press Return to run it")
            return
        }
        guard KeyTyper.allowed else {
            KeyTyper.requestAccess()
            commandsPage.toast("Allow Touchbar Claude in Settings → Privacy & Security → Accessibility, then tap again", seconds: 5)
            return
        }
        guard let app = target.app else {
            commandsPage.toast("No Claude session found. Start Claude first")
            return
        }
        let text = "/" + cmd.name, run = runCommands
        let name = app.localizedName ?? "Claude"
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            app.bringForward()
        }
        // Only type once that app is really in front, so keystrokes never land somewhere else.
        func attempt(_ n: Int) {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                DispatchQueue.main.asyncAfter(deadline: .now() + (n == 0 ? 0 : 0.15)) { [weak self] in
                    KeyTyper.type(text, pressReturn: run) {
                        self?.commandsPage.toast(run ? "Ran \(text) in \(name)" : "Typed \(text) in \(name). Press Return to run it")
                    }
                }
            } else if n < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(n + 1) }
            } else {
                commandsPage.toast("Couldn't bring \(name) to the front. Click it, then tap again")
            }
        }
        attempt(0)
    }

    // MARK: Permission prompts

    /// Shows the waiting agent's choices next to the mascot, or hides them.
    private func updatePromptBar() {
        // Just answered: the plugin takes a moment to clear the prompt; don't offer it again meanwhile.
        let answering = CACurrentMediaTime() < answeredUntil
        let target = page == .status && !fullView.showingDetails && !answering ? model.promptTarget : nil
        promptBar.set(target?.prompt)
        let room = target == nil ? 0 : promptBar.width
        if fullView.reservedRight != room { fullView.reservedRight = room; fullView.needsDisplay = true }
    }

    /// Picks a choice in the waiting agent's prompt; the Orca plugin types it if the prompt is still up.
    private func answer(_ o: OrcaBridge.Prompt.Option) {
        guard let a = model.promptTarget, let t = a.terminalId else { return }
        OrcaBridge.answer(o.key, to: t)
        answeredUntil = CACurrentMediaTime() + 2
        promptBar.set(nil)
        updatePromptBar()
    }

    @objc func showBar() {
        guard !asleep else { return }
        PrivateTouchBar.present(bar, trayId: trayId)
    }
    @objc func hideBar() { PrivateTouchBar.minimize(bar) }

    @objc private func toggleKeep(_ sender: NSMenuItem) {
        keepShowing.toggle()
        sender.state = keepShowing ? .on : .off
        if keepShowing { showBar() }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: id)
        switch id {
        case mainId: item.view = pageHost
        case navId: item.view = nav
        default: return nil
        }
        return item
    }

    // MARK: Menu bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.isVisible = true   // macOS remembers it hidden from the last time Claude wasn't running
        statusItem.button?.image = Self.menuIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        accountLine.isEnabled = false
        menu.addItem(accountLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show on Touch Bar", action: #selector(showBar), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Hide from Touch Bar", action: #selector(hideBar), keyEquivalent: "").target = self
        keepItem.action = #selector(toggleKeep(_:))
        keepItem.target = self
        keepItem.state = keepShowing ? .on : .off
        menu.addItem(keepItem)
        let auto = menu.addItem(withTitle: "Pop up when status changes", action: #selector(toggleAuto(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = autoShow ? .on : .off
        let run = menu.addItem(withTitle: "Run slash commands right away", action: #selector(toggleRun(_:)), keyEquivalent: "")
        run.target = self
        run.state = runCommands ? .on : .off
        let only = menu.addItem(withTitle: "Only while Claude is running", action: #selector(toggleOnlyWithClaude(_:)), keyEquivalent: "")
        only.target = self
        only.state = onlyWithClaude ? .on : .off
        menu.addItem(.separator())
        let previewMenu = NSMenu()
        for (title, m) in [("Idle", Mood.idle), ("Building", .working), ("Needs you", .waiting), ("Done + flag", .done)] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(preview(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = m.rawValue
        }
        let p = menu.addItem(withTitle: "Preview animation", action: nil, keyEquivalent: "")
        menu.setSubmenu(previewMenu, for: p)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Touchbar Claude", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        let s = model.scene()
        statusLine.title = "\(s.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))) — \(s.subtitle)"
        // Who is logged in: the Stats page leaves it out to make room when it shows Codex usage too.
        if let a = ClaudeAccount.current() {
            accountLine.title = "Account: \(a.name)" + (a.plan.isEmpty ? "" : " (\(a.plan.capitalized))")
        } else {
            accountLine.title = "Account: logged out"
        }
    }

    @objc private func toggleAuto(_ sender: NSMenuItem) {
        autoShow.toggle()
        sender.state = autoShow ? .on : .off
    }

    @objc private func toggleRun(_ sender: NSMenuItem) {
        runCommands.toggle()
        sender.state = runCommands ? .on : .off
    }

    @objc private func preview(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = Mood(rawValue: raw) else { return }
        showBar()
        setPage(.status)
        model.startPreview(m)
    }

    private static func menuIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 26, height: 18), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            Renderer.draw(c, bounds: r.insetBy(dx: 0, dy: 0), scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""), compact: true)
            return true
        }
        return img
    }
}

// `TouchbarClaude --version` style CLI flags are not needed; just run the app.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
