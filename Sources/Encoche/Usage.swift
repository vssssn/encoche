import AppKit
import Security
import SQLite3
import SwiftUI

// MARK: - Données

struct UsageWindow: Equatable {
    var percent: Double          // 0…100
    var resetsAt: Date?
    var windowSeconds: TimeInterval
}

struct NamedWindow: Equatable {
    var name: String
    var window: UsageWindow
}

struct DayUsage: Equatable {
    var tokens: Int = 0
    var cost: Double = 0
}

struct ClaudeUsage: Equatable {
    var plan = "Claude"
    var session: UsageWindow?
    var week: UsageWindow?
    var extra: [NamedWindow] = []
    var error: String?
    var needsLogin = false
    var days: [DayUsage] = Array(repeating: DayUsage(), count: 7)   // [0] = il y a 6 jours … [6] = aujourd'hui
}

struct CodexUsage: Equatable {
    var plan = "ChatGPT"
    var session: UsageWindow?
    var week: UsageWindow?
    var readAt: Date?
    var today = 0
    var week7 = 0
    var found = false
}

struct CursorUsage: Equatable {
    var plan = "Cursor"
    var included: Double?        // %
    var usedDollars: Double?
    var limitDollars: Double?
    var auto: Double?
    var api: Double?
    var renews: Date?
    var error: String?
}

/// Vrais quotas : Claude (API OAuth de Claude Code), Codex (journaux de session), Cursor (API du compte).
@MainActor
final class UsageService: ObservableObject {
    @Published var claude = ClaudeUsage()
    @Published var codex = CodexUsage()
    @Published var cursor = CursorUsage()
    @Published var updated: Date?
    private var loading = false
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
        let t = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        guard !loading else { return }
        loading = true
        Task.detached(priority: .utility) {
            let days = Self.claudeLocalDays()
            let codex = Self.readCodex()
            let cursor = await Self.readCursor()
            var c = await Self.readClaude()
            c.days = days
            let claude = c
            await MainActor.run {
                self.claude = claude
                self.codex = codex
                self.cursor = cursor
                self.updated = Date()
                self.loading = false
            }
        }
    }

    // MARK: Claude — quotas

    nonisolated static func keychainString(service: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    nonisolated static func readClaude() async -> ClaudeUsage {
        var u = ClaudeUsage()
        if let plan = ClaudeWeb.account().plan { u.plan = plan }
        switch await ClaudeWeb.shared.fetchUsage() {
        case .notLogged:
            u.needsLogin = true
            u.error = "Connecte-toi à claude.ai une fois pour voir tes vraies limites."
        case .failed(let e):
            u.error = e
        case .ok(let j):
            u.session = window(j["five_hour"], seconds: 5 * 3600)
            u.week = window(j["seven_day"], seconds: 7 * 86400)
            for (key, name) in [("seven_day_opus", "Semaine · Opus"), ("seven_day_sonnet", "Semaine · Sonnet"),
                                ("seven_day_fable", "Semaine · Fable")] {
                if let w = window(j[key], seconds: 7 * 86400) { u.extra.append(NamedWindow(name: name, window: w)) }
            }
            if u.session == nil && u.week == nil { u.error = "Aucune limite renvoyée par claude.ai." }
        }
        return u
    }

    nonisolated private static func window(_ any: Any?, seconds: TimeInterval) -> UsageWindow? {
        guard let d = any as? [String: Any] else { return nil }
        let pct = (d["utilization"] as? Double) ?? (d["utilization"] as? Int).map(Double.init) ?? 0
        var reset: Date?
        if let s = d["resets_at"] as? String {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            reset = f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
        }
        return UsageWindow(percent: pct, resetsAt: reset, windowSeconds: seconds)
    }

    // MARK: Claude — jetons et coût local (transcripts)

    nonisolated static let prices: [(String, Double, Double, Double)] = [
        ("claude-fable-5-2", 8, 40, 0.2), ("claude-mythos-5-2", 8, 40, 0.2),
        ("claude-fable-5", 10, 50, 1), ("claude-mythos-5", 10, 50, 1),
        ("claude-opus-5-5", 4, 20, 0.2), ("claude-opus", 5, 25, 0.5),
        ("claude-sonnet-5-5", 2, 10, 0.1), ("claude-sonnet-5", 2, 10, 0.2), ("claude-sonnet", 3, 15, 0.3),
        ("claude-haiku-5-5", 0.1, 0.5, 0.01), ("claude-haiku", 1, 5, 0.1),
    ]

    nonisolated static func price(_ model: String) -> (Double, Double, Double) {
        for (p, i, o, r) in prices where model.hasPrefix(p) { return (i, o, r) }
        return (4, 20, 0.2)
    }

    /// Cache par fichier : on ne relit que la fin des fichiers qui ont grandi.
    nonisolated(unsafe) static var fileCache: [String: (offset: UInt64, perDay: [Date: DayUsage])] = [:]
    nonisolated static let cacheLock = NSLock()

    nonisolated static func claudeLocalDays() -> [DayUsage] {
        cacheLock.lock(); defer { cacheLock.unlock() }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let since = cal.date(byAdding: .day, value: -6, to: today)!
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let needle = Data("\"usage\"".utf8)
        if let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) {
            for case let url as URL in en where url.pathExtension == "jsonl" {
                guard let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let mod = v.contentModificationDate, mod >= since else { continue }
                let size = UInt64(v.fileSize ?? 0)
                var entry = fileCache[url.path] ?? (0, [:])
                if size < entry.offset { entry = (0, [:]) }       // fichier réécrit
                guard size > entry.offset, let fh = try? FileHandle(forReadingFrom: url) else { continue }
                try? fh.seek(toOffset: entry.offset)
                let data = (try? fh.readToEnd()) ?? Data()
                try? fh.close()
                // On ne traite que les lignes complètes.
                guard let lastNL = data.lastIndex(of: 0x0A) else { continue }
                let chunk = data[data.startIndex...lastNL]
                entry.offset += UInt64(chunk.count)
                var seen = Set<String>()
                var start = chunk.startIndex
                while start < chunk.endIndex {
                    let end = chunk[start...].firstIndex(of: 0x0A) ?? chunk.endIndex
                    let line = chunk[start..<end]
                    start = end + 1
                    guard line.range(of: needle) != nil,
                          let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          let msg = j["message"] as? [String: Any], let u = msg["usage"] as? [String: Any],
                          let ts = (j["timestamp"] as? String).flatMap(iso.date(from:)) else { continue }
                    if let id = msg["id"] as? String, !seen.insert(id).inserted { continue }
                    func n(_ k: String) -> Double { (u[k] as? NSNumber)?.doubleValue ?? 0 }
                    let (i, o, r) = price(msg["model"] as? String ?? "")
                    let day = cal.startOfDay(for: ts)
                    var d = entry.perDay[day] ?? DayUsage()
                    d.cost += (n("input_tokens") * i + n("output_tokens") * o
                               + n("cache_creation_input_tokens") * i * 1.25 + n("cache_read_input_tokens") * r) / 1_000_000
                    d.tokens += Int(n("input_tokens") + n("output_tokens") + n("cache_creation_input_tokens") + n("cache_read_input_tokens"))
                    entry.perDay[day] = d
                }
                fileCache[url.path] = entry
            }
        }
        var days = Array(repeating: DayUsage(), count: 7)
        for (_, e) in fileCache {
            for (day, u) in e.perDay {
                let idx = 6 - (cal.dateComponents([.day], from: day, to: today).day ?? 7)
                guard (0..<7).contains(idx) else { continue }
                days[idx].tokens += u.tokens
                days[idx].cost += u.cost
            }
        }
        return days
    }

    // MARK: Codex

    nonisolated static func readCodex() -> CodexUsage {
        var c = CodexUsage()
        let home = FileManager.default.homeDirectoryForCurrentUser
        // Formule dans le jeton d'identité.
        if let data = try? Data(contentsOf: home.appendingPathComponent(".codex/auth.json")),
           let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let idt = (j["tokens"] as? [String: Any])?["id_token"] as? String,
           let claims = jwtClaims(idt),
           let auth = claims["https://api.openai.com/auth"] as? [String: Any],
           let plan = auth["chatgpt_plan_type"] as? String {
            c.plan = "ChatGPT " + plan.prefix(1).uppercased() + plan.dropFirst()
        }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var latest: (Date, [String: Any])?
        for back in 0..<7 {
            let day = cal.date(byAdding: .day, value: -back, to: today)!
            let comps = cal.dateComponents([.year, .month, .day], from: day)
            let dir = home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", comps.year!, comps.month!, comps.day!))
            guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for f in files where f.pathExtension == "jsonl" {
                guard let text = try? String(contentsOf: f, encoding: .utf8) else { continue }
                for line in text.split(separator: "\n") where line.contains("\"token_count\"") {
                    guard let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                          let p = j["payload"] as? [String: Any],
                          let ts = (j["timestamp"] as? String).flatMap(iso.date(from:)) else { continue }
                    c.found = true
                    if let last = (p["info"] as? [String: Any])?["last_token_usage"] as? [String: Any] {
                        let t = (last["total_tokens"] as? Int) ?? 0
                        c.week7 += t
                        if ts >= today { c.today += t }
                    }
                    if let rl = p["rate_limits"] as? [String: Any], latest == nil || ts > latest!.0 {
                        latest = (ts, rl)
                    }
                }
            }
        }
        if let (ts, rl) = latest {
            c.readAt = ts
            func w(_ any: Any?) -> UsageWindow? {
                guard let d = any as? [String: Any] else { return nil }
                let pct = (d["used_percent"] as? Double) ?? Double(d["used_percent"] as? Int ?? 0)
                let mins = (d["window_minutes"] as? Double) ?? Double(d["window_minutes"] as? Int ?? 0)
                let reset = (d["resets_at"] as? Double).map { Date(timeIntervalSince1970: $0) }
                    ?? (d["resets_at"] as? Int).map { Date(timeIntervalSince1970: Double($0)) }
                return UsageWindow(percent: pct, resetsAt: reset, windowSeconds: mins * 60)
            }
            // primary = fenêtre courte, secondary = semaine (selon la formule, l'une peut manquer).
            let a = w(rl["primary"]), b = w(rl["secondary"])
            for x in [a, b].compactMap({ $0 }) {
                if x.windowSeconds <= 6 * 3600 { c.session = x } else if c.week == nil { c.week = x }
            }
            if c.session == nil && c.week == nil { c.week = a }
        }
        return c
    }

    nonisolated static func jwtClaims(_ jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var s = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        guard let d = Data(base64Encoded: s) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    // MARK: Cursor

    nonisolated static func cursorValue(_ key: String) -> String? {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb").path
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_close(db) }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM ItemTable WHERE key = ?", -1, &st, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(st) == SQLITE_ROW else { return nil }
        if let p = sqlite3_column_text(st, 0) { return String(cString: p) }
        if let b = sqlite3_column_blob(st, 0) {
            return String(data: Data(bytes: b, count: Int(sqlite3_column_bytes(st, 0))), encoding: .utf8)
        }
        return nil
    }

    nonisolated static func readCursor() async -> CursorUsage {
        var c = CursorUsage()
        if let m = cursorValue("cursorAuth/stripeMembershipType"), !m.isEmpty {
            c.plan = "Plan " + m.prefix(1).uppercased() + m.dropFirst()
        }
        guard let token = cursorValue("cursorAuth/accessToken"), !token.isEmpty else {
            c.error = "Connecte-toi dans Cursor pour voir ton forfait."
            return c
        }
        let sub = (jwtClaims(token)?["sub"] as? String) ?? ""
        let user = sub.split(separator: "|").last.map(String.init) ?? sub
        var req = URLRequest(url: URL(string: "https://cursor.com/api/usage-summary")!)
        req.setValue("WorkosCursorSessionToken=\(user)%3A%3A\(token)", forHTTPHeaderField: "Cookie")
        req.timeoutInterval = 15
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                c.error = "Forfait Cursor indisponible."
                return c
            }
            if let m = j["membershipType"] as? String { c.plan = "Plan " + m.prefix(1).uppercased() + m.dropFirst() }
            if let end = j["billingCycleEnd"] as? String {
                let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                c.renews = f.date(from: end) ?? ISO8601DateFormatter().date(from: end)
            }
            let plan = (j["individualUsage"] as? [String: Any])?["plan"] as? [String: Any] ?? [:]
            func d(_ k: String) -> Double? { (plan[k] as? Double) ?? (plan[k] as? Int).map(Double.init) }
            if let used = d("used") { c.usedDollars = used / 100 }
            if let limit = d("limit") { c.limitDollars = limit / 100 }
            c.included = d("totalPercentUsed") ?? {
                guard let u = c.usedDollars, let l = c.limitDollars, l > 0 else { return nil }
                return u / l * 100
            }()
            c.auto = d("autoPercentUsed")
            c.api = d("apiPercentUsed")
        } catch {
            c.error = "Cursor injoignable."
        }
        return c
    }
}

// MARK: - Vue « Usage IA » (trois cartes)

struct UsagePanel: View {
    @ObservedObject var usage: UsageService

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                claudeCard
                codexCard
                cursorCard
            }
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                HStack(spacing: 4) {
                    Text(usage.updated.map { "Mis à jour " + relativeTime($0, now: ctx.date) } ?? "Lecture…")
                    Text("·")
                    Text("montants en $ = coût API équivalent estimé")
                    Spacer()
                    Button { usage.refresh() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
                }
                .font(.system(size: 9.5)).foregroundStyle(Theme.faint)
            }
        }
        .onAppear {
            usage.start()
            // Après une mise en veille, le minuteur a pu manquer des rafraîchissements.
            if let u = usage.updated, Date().timeIntervalSince(u) > 60 { usage.refresh() }
        }
    }

    // Claude
    private static let claudeOrange = Color(red: 0.85, green: 0.47, blue: 0.34)

    private var claudeCard: some View {
        let c = usage.claude
        let today = c.days.last ?? DayUsage()
        let total7 = c.days.reduce(0) { $0 + $1.cost }
        let tokens7 = c.days.reduce(0) { $0 + $1.tokens }
        let o = Self.claudeOrange
        return ModuleCard(padding: 11) {
            VStack(alignment: .leading, spacing: 6) {
                header("Claude", c.plan, logo: .claude, color: o)
                if let s = c.session {
                    meter("Session (5 h)", s, color: o, big: true)
                    Text(pace(s)).font(.system(size: 9.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                if let w = c.week { meter("Semaine (tous modèles)", w, color: o) }
                ForEach(c.extra, id: \.name) { e in meter(e.name, e.window, color: o.opacity(0.75)) }
                if let e = c.error, c.session == nil {
                    Text(e).font(.system(size: 10)).foregroundStyle(o).fixedSize(horizontal: false, vertical: true)
                    if c.needsLogin {
                        PillButton(title: "Se connecter à Claude", symbol: "person.crop.circle", style: .accent(o)) {
                            ClaudeWeb.shared.showLogin()
                        }
                    }
                }
                Spacer(minLength: 0)
                legend(o, "Aujourd'hui", "\(dollars(today.cost))",
                       total7 > 0 ? "\(Int((today.cost / total7 * 100).rounded())) %" : "—")
                legend(o.opacity(0.45), "7 jours", "\(dollars(total7))", formatTokens(tokens7))
                if c.session == nil { bars(c.days.map(\.cost), color: o) }
            }
        }
    }

    /// Ligne de légende façon panneau « Context » : carré coloré, libellé, valeur, part.
    private func legend(_ color: Color, _ label: String, _ value: String, _ share: String) -> some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2.5).fill(color).frame(width: 9, height: 9)
            Text(label).font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(1).fixedSize()
            Spacer(minLength: 4)
            Text(value).font(.system(size: 10.5, weight: .medium).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
            if !share.isEmpty {
                Text(share).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Theme.dim).frame(width: 46, alignment: .trailing)
            }
        }
    }

    // Codex
    private var codexCard: some View {
        let c = usage.codex
        return ModuleCard(padding: 11) {
            VStack(alignment: .leading, spacing: 7) {
                header("Codex", c.plan, logo: .openai, color: .white)
                if let s = c.session { meter("Session", s, color: .green) }
                if let w = c.week { meter(w.windowSeconds > 8 * 86400 ? "Mois" : "Semaine", w, color: .green) }
                if c.session == nil && c.week == nil {
                    Text(c.found ? "Pas encore de limite lue." : "Aucune session Codex sur 7 jours.")
                        .font(.system(size: 10)).foregroundStyle(Theme.dim)
                }
                if let at = c.readAt {
                    Text("Limites lues \(relativeTime(at)) (dernière session Codex).")
                        .font(.system(size: 9.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(Color.white.opacity(0.08))
                row("Aujourd'hui", "\(formatTokens(c.today)) jetons")
                row("7 jours", "\(formatTokens(c.week7)) jetons")
                Spacer(minLength: 0)
            }
        }
    }

    // Cursor
    private var cursorCard: some View {
        let c = usage.cursor
        return ModuleCard(padding: 11) {
            VStack(alignment: .leading, spacing: 7) {
                header("Cursor", c.plan, logo: .cursor, color: .white)
                if let inc = c.included {
                    meter("Forfait inclus", UsageWindow(percent: inc, resetsAt: nil, windowSeconds: 0), color: .blue,
                          trailing: c.usedDollars.flatMap { u in c.limitDollars.map { "\(dollars(u)) / \(dollars($0))" } })
                }
                if let a = c.auto { meter("Mode Auto", UsageWindow(percent: a, resetsAt: nil, windowSeconds: 0), color: .blue) }
                if let a = c.api { meter("Modèles choisis", UsageWindow(percent: a, resetsAt: nil, windowSeconds: 0), color: .blue) }
                if let e = c.error, c.included == nil {
                    Text(e).font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let r = c.renews {
                    Divider().overlay(Color.white.opacity(0.08))
                    row("Renouvellement", "dans " + formatDuration(r.timeIntervalSinceNow))
                }
            }
        }
    }

    // MARK: Briques

    private func header(_ name: String, _ plan: String, logo: BrandLogo, color: Color) -> some View {
        HStack(spacing: 7) {
            LogoView(logo: logo, size: 13, color: color)
                .frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
            Text(name).font(.system(size: 12.5, weight: .semibold))
            Spacer()
            Text(plan).font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.dim)
                .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.white.opacity(0.08)))
        }
    }

    /// Jauge façon « 76 % used ……… 304K / 400K » du panneau Context de Claude.
    private func meter(_ label: String, _ w: UsageWindow, color: Color, trailing: String? = nil, big: Bool = false) -> some View {
        let pct = Int(w.percent.rounded())
        let right = w.resetsAt.map { "reset dans " + formatDuration($0.timeIntervalSinceNow) } ?? trailing ?? ""
        return VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.faint)
            HStack(alignment: .firstTextBaseline) {
                (Text("\(pct) %").font(.system(size: big ? 22 : 14, weight: .semibold).monospacedDigit())
                    + Text(" utilisé").font(.system(size: 11)).foregroundColor(Theme.dim))
                    .lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                Text(right).font(.system(size: 10).monospacedDigit()).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.8)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule().fill(w.percent >= 90 ? .red : color).frame(width: g.size.width * min(1, max(0.015, w.percent / 100)))
                }
            }
            .frame(height: 5)
        }
    }

    private func row(_ l: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(l).font(.system(size: 10)).foregroundStyle(Theme.dim)
            Spacer()
            Text(v).font(.system(size: 11, weight: .semibold).monospacedDigit())
        }
    }

    private func bars(_ values: [Double], color: Color) -> some View {
        let m = max(values.max() ?? 0, 0.0001)
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(values.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(i == values.count - 1 ? color : color.opacity(0.45))
                    .frame(height: max(2, 22 * values[i] / m))
            }
        }
        .frame(height: 22, alignment: .bottom)
    }

    /// « À ce rythme… » : projection linéaire sur la fenêtre de 5 h.
    private func pace(_ w: UsageWindow) -> String {
        guard let r = w.resetsAt, w.windowSeconds > 0 else { return "" }
        let left = max(0, r.timeIntervalSinceNow)
        let elapsed = max(60, w.windowSeconds - left)
        let rate = w.percent / elapsed                  // % par seconde
        guard rate > 0 else { return "À ce rythme, ça tient jusqu'au reset." }
        let toLimit = (100 - w.percent) / rate
        return toLimit >= left ? "À ce rythme, ça tient jusqu'au reset."
            : "À ce rythme, limite atteinte dans \(formatDuration(toLimit))."
    }

    private func dollars(_ v: Double) -> String { String(format: "$%.2f", v) }
}
