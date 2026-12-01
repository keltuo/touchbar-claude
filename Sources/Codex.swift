import Foundation

// MARK: - Codex plan usage (5-hour and weekly), like the Claude usage on the Stats page
//
// Codex CLI writes its session log ("rollout") to <codex home>/sessions/YYYY/MM/DD/rollout-*.jsonl,
// and each reply's token_count event carries the account's rate limits:
//   "rate_limits": { "primary":   { "used_percent": 4.0, "window_minutes": 300,   "resets_at": 1788441183 },
//                    "secondary": { "used_percent": 6.0, "window_minutes": 10080, "resets_at": 1788978191 } }
// (older versions give "resets_in_seconds" instead of "resets_at"). Limits are account-wide, so the
// newest one any session saw holds for all of them. Orca runs Codex with its own homes, read too.

struct CodexUsage: Equatable {
    var fiveHour: Double?, fiveReset: Double?
    var week: Double?, weekReset: Double?
    var at: Date   // when Codex reported it

    /// Older than this, it's not shown at all (Codex wasn't used lately).
    static let maxAge: Double = 7 * 24 * 3600

    private static var cache: (checked: Double, newest: String?, stamp: Date?, usage: CodexUsage?)?

    /// The newest limits any Codex session reported, or nil (no Codex, or not used for a week).
    static func latest(now: Date = Date(), homes: [URL] = codexHomes()) -> CodexUsage? {
        let t = Date().timeIntervalSinceReferenceDate
        if let c = cache, t - c.checked < 15 { return c.usage.flatMap { $0.current(now: now) } }
        // The newest few rollouts across every home; the latest reply with limits wins.
        let files = homes.flatMap { newestRollouts(in: $0.appendingPathComponent("sessions"), count: 4) }
            .sorted { $0.1 > $1.1 }.prefix(6)
        if let c = cache, let first = files.first, c.newest == first.0.path, c.stamp == first.1 {
            cache?.checked = t   // nothing new written since
            return c.usage.flatMap { $0.current(now: now) }
        }
        var found: CodexUsage?
        for (url, _) in files {
            if let u = lastLimits(in: url) { found = u; break }
        }
        cache = (t, files.first?.0.path, files.first?.1, found)
        return found?.current(now: now)
    }

    /// Windows whose reset has passed are over (a fresh window has started), so they're left out.
    func current(now: Date) -> CodexUsage? {
        guard now.timeIntervalSince(at) <= Self.maxAge else { return nil }
        var u = self
        let n = now.timeIntervalSince1970
        if let r = u.fiveReset, r <= n { u.fiveHour = nil; u.fiveReset = nil }
        if let r = u.weekReset, r <= n { u.week = nil; u.weekReset = nil }
        return u.fiveHour == nil && u.week == nil ? nil : u
    }

    /// Codex homes: $CODEX_HOME or ~/.codex, and the ones Orca runs Codex with.
    static func codexHomes() -> [URL] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var out: [URL] = []
        if let env = ProcessInfo.processInfo.environment["CODEX_HOME"], !env.isEmpty { out.append(URL(fileURLWithPath: env)) }
        out.append(home.appendingPathComponent(".codex"))
        let orca = home.appendingPathComponent("Library/Application Support/orca")
        out.append(orca.appendingPathComponent("codex-runtime-home/home"))
        let accounts = orca.appendingPathComponent("codex-accounts")
        for a in (try? fm.contentsOfDirectory(atPath: accounts.path)) ?? [] where !a.hasPrefix(".") {
            out.append(accounts.appendingPathComponent(a))
            out.append(accounts.appendingPathComponent(a).appendingPathComponent("home"))
        }
        var seen = Set<String>()
        return out.filter { u in
            var dir: ObjCBool = false
            return fm.fileExists(atPath: u.appendingPathComponent("sessions").path, isDirectory: &dir) && dir.boolValue
                && seen.insert(u.resolvingSymlinksInPath().path).inserted
        }
    }

    /// The `count` most recently written rollouts under sessions/YYYY/MM/DD, newest first. Walks the
    /// newest day folders only, so a long history costs nothing.
    static func newestRollouts(in sessions: URL, count: Int) -> [(URL, Date)] {
        let fm = FileManager.default
        func sub(_ u: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                .sorted { $0.lastPathComponent > $1.lastPathComponent }   // 2026 > 2025, 12 > 11 (zero-padded)
        }
        var out: [(URL, Date)] = []
        for y in sub(sessions) {
            for m in sub(y) {
                for d in sub(m) {
                    for f in sub(d) where f.pathExtension == "jsonl" {
                        if let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
                            out.append((f, date))
                        }
                    }
                    if out.count >= count { return Array(out.sorted { $0.1 > $1.1 }.prefix(count)) }
                }
            }
        }
        return out.sorted { $0.1 > $1.1 }
    }

    /// The last rate limits in a rollout, reading only its end (rollouts can grow to many megabytes).
    static func lastLimits(in url: URL) -> CodexUsage? {
        guard let fh = FileHandle(forReadingAtPath: url.path) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        let chunk: UInt64 = 512 * 1024
        try? fh.seek(toOffset: size > chunk ? size - chunk : 0)
        let data = fh.readDataToEndOfFile()
        let marker = Data("\"rate_limits\"".utf8)
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() where line.range(of: marker) != nil {
            if let u = parse(Data(line)) { return u }
        }
        return nil
    }

    static func parse(_ line: Data) -> CodexUsage? {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let rl = find("rate_limits", in: o) as? [String: Any] else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let at = (o["timestamp"] as? String).flatMap { iso.date(from: $0) } ?? Date()
        var u = CodexUsage(at: at)
        for key in ["primary", "secondary"] {
            guard let w = rl[key] as? [String: Any], let used = (w["used_percent"] as? NSNumber)?.doubleValue else { continue }
            var reset = (w["resets_at"] as? NSNumber)?.doubleValue
            if reset == nil, let inS = (w["resets_in_seconds"] as? NSNumber)?.doubleValue { reset = at.timeIntervalSince1970 + inS }
            // Which window it is: by its length (5 hours vs a week), else primary is the short one.
            let minutes = (w["window_minutes"] as? NSNumber)?.doubleValue
            let short = minutes.map { $0 <= 24 * 60 } ?? (key == "primary")
            if short { u.fiveHour = used; u.fiveReset = reset } else { u.week = used; u.weekReset = reset }
        }
        return u.fiveHour == nil && u.week == nil ? nil : u
    }

    private static func find(_ key: String, in x: Any) -> Any? {
        if let d = x as? [String: Any] {
            if let v = d[key], !(v is NSNull) { return v }
            for v in d.values { if let r = find(key, in: v) { return r } }
        } else if let a = x as? [Any] {
            for v in a { if let r = find(key, in: v) { return r } }
        }
        return nil
    }
}
