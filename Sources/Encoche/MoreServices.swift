import AppKit
import Darwin
import EventKit
import IOKit
import SQLite3
import SwiftUI

/// Lance une commande shell (PATH Homebrew compris) hors du fil principal.
enum Sh {
    nonisolated static func run(_ command: String, timeout: TimeInterval = 20) async -> (out: String, ok: Bool) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/zsh")
                p.arguments = ["-lc", command]
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" + (env["PATH"] ?? "")
                p.environment = env
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = Pipe()
                do { try p.run() } catch { cont.resume(returning: ("", false)); return }
                let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                killer.cancel()
                cont.resume(returning: (String(decoding: data, as: UTF8.self), p.terminationStatus == 0))
            }
        }
    }
}

// MARK: - GitHub (via gh)

struct PRItem: Identifiable, Equatable {
    var id: String { url }
    var title: String
    var repo: String
    var number: Int
    var url: String
    var updated: Date
    var draft: Bool
    var author: String = ""
    var review: String = ""      // APPROVED, CHANGES_REQUESTED, REVIEW_REQUIRED
    var conflict = false
    var checks: String = ""      // SUCCESS, FAILURE, PENDING
}

struct RunItem: Identifiable, Equatable {
    var id: String { url }
    var name: String
    var repo: String
    var branch: String
    var status: String
    var conclusion: String
    var url: String
    var updated: Date
}

@MainActor
final class GitHubService: ObservableObject {
    @Published var login = ""
    @Published var mine: [PRItem] = []
    @Published var review: [PRItem] = []
    @Published var runs: [RunItem] = []
    @Published var updated: Date?
    @Published var error: String?
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        refresh()
        let t = Timer(timeInterval: 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        Task {
            let q = """
            { viewer { login pullRequests(first: 12, states: OPEN, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { title number url updatedAt isDraft mergeable reviewDecision repository { nameWithOwner } commits(last: 1) { nodes { commit { statusCheckRollup { state } } } } } } }
              search(query: "is:pr is:open review-requested:@me archived:false", type: ISSUE, first: 12) { nodes { ... on PullRequest { title number url updatedAt isDraft author { login } repository { nameWithOwner } } } } }
            """
            let escaped = q.replacingOccurrences(of: "'", with: "'\\''")
            let (out, ok) = await Sh.run("gh api graphql -f query='\(escaped)'")
            guard ok, let j = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
                  let data = j["data"] as? [String: Any] else {
                error = "Connecte gh : gh auth login"
                return
            }
            error = nil
            let iso = ISO8601DateFormatter()
            func pr(_ n: [String: Any]) -> PRItem {
                let rollup = (((n["commits"] as? [String: Any])?["nodes"] as? [[String: Any]])?.first?["commit"] as? [String: Any])?["statusCheckRollup"] as? [String: Any]
                return PRItem(title: n["title"] as? String ?? "", repo: (n["repository"] as? [String: Any])?["nameWithOwner"] as? String ?? "",
                              number: n["number"] as? Int ?? 0, url: n["url"] as? String ?? "",
                              updated: (n["updatedAt"] as? String).flatMap(iso.date(from:)) ?? Date(),
                              draft: n["isDraft"] as? Bool ?? false,
                              author: (n["author"] as? [String: Any])?["login"] as? String ?? "",
                              review: n["reviewDecision"] as? String ?? "",
                              conflict: (n["mergeable"] as? String) == "CONFLICTING",
                              checks: rollup?["state"] as? String ?? "")
            }
            let viewer = data["viewer"] as? [String: Any]
            login = viewer?["login"] as? String ?? ""
            mine = ((viewer?["pullRequests"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []).map(pr)
            review = ((data["search"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []).filter { !$0.isEmpty }.map(pr)
            updated = Date()
            await loadRuns()
        }
    }

    private func loadRuns() async {
        var repos = Array(Set(mine.map(\.repo))).prefix(3).map { $0 }
        if repos.isEmpty {
            let (out, _) = await Sh.run("gh api 'user/repos?sort=pushed&per_page=3' --jq '.[].full_name'")
            repos = out.split(separator: "\n").map(String.init)
        }
        var all: [RunItem] = []
        let iso = ISO8601DateFormatter()
        for r in repos {
            // Nom de dépôt GitHub : uniquement lettres, chiffres, . _ - et /.
            guard r.allSatisfy({ $0.isLetter || $0.isNumber || "._-/".contains($0) }) else { continue }
            let (out, ok) = await Sh.run("gh api 'repos/\(r)/actions/runs?per_page=4'")
            guard ok, let j = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { continue }
            for w in j["workflow_runs"] as? [[String: Any]] ?? [] {
                all.append(RunItem(name: w["name"] as? String ?? "", repo: r, branch: w["head_branch"] as? String ?? "",
                                   status: w["status"] as? String ?? "", conclusion: w["conclusion"] as? String ?? "",
                                   url: w["html_url"] as? String ?? "",
                                   updated: (w["updated_at"] as? String).flatMap(iso.date(from:)) ?? Date()))
            }
        }
        runs = all.sorted { $0.updated > $1.updated }.prefix(8).map { $0 }
    }
}

// MARK: - Serveurs locaux (lsof)

struct ServerItem: Identifiable, Equatable {
    var id: String { "\(pid):\(port)" }
    var port: Int
    var pid: Int32
    var command: String
    var folder: String
}

@MainActor
final class ServersService: ObservableObject {
    @Published var servers: [ServerItem] = []
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        refresh()
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { timer?.invalidate(); timer = nil }

    func refresh() {
        Task {
            let (out, _) = await Sh.run("lsof -nP -iTCP -sTCP:LISTEN -a -u \(getuid()) -Fpcn")
            var list: [ServerItem] = []
            var pid: Int32 = 0, cmd = ""
            for line in out.split(separator: "\n") {
                guard let f = line.first else { continue }
                let v = String(line.dropFirst())
                switch f {
                case "p": pid = Int32(v) ?? 0
                case "c": cmd = v
                case "n":
                    if let port = Int(v.split(separator: ":").last ?? ""), !list.contains(where: { $0.port == port && $0.pid == pid }) {
                        list.append(ServerItem(port: port, pid: pid, command: cmd, folder: ""))
                    }
                default: break
                }
            }
            // Dossier de travail de chaque processus.
            for pid in Set(list.map(\.pid)) {
                let (cwd, _) = await Sh.run("lsof -a -p \(pid) -d cwd -Fn | sed -n 's/^n//p'", timeout: 3)
                let folder = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
                for i in list.indices where list[i].pid == pid { list[i].folder = folder }
            }
            servers = list.sorted { $0.port < $1.port }
        }
    }

    func kill(_ s: ServerItem) {
        Darwin.kill(s.pid, SIGTERM)
        servers.removeAll { $0.pid == s.pid }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refresh() }
    }
}

// MARK: - Snippets

struct Snippet: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var content: String
}

@MainActor
final class SnippetsService: ObservableObject {
    @Published var items: [Snippet] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: "snippets") }
    }

    init() {
        if let d = UserDefaults.standard.data(forKey: "snippets"), let l = try? JSONDecoder().decode([Snippet].self, from: d) {
            items = l
        } else {
            items = [
                Snippet(title: "Revue de code", content: "Relis ce diff : bugs, cas limites oubliés, noms peu clairs. Classe par gravité."),
                Snippet(title: "Nettoyer les branches", content: "git branch --merged | grep -v '\\*\\|main' | xargs -n 1 git branch -d"),
                Snippet(title: "Ports occupés", content: "lsof -nP -iTCP -sTCP:LISTEN"),
                Snippet(title: "Message de commit", content: "Écris un message de commit court au présent, puis une ligne vide et le pourquoi."),
            ]
        }
    }
}

// MARK: - Scripts (widgets maison)

struct ScriptWidget: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var symbol: String
    var command: String
    var interval: Double = 300
}

struct ScriptResult: Equatable {
    var value = "…"
    var subtitle = ""
    var progress: Double?
    var color: Color = .white
    var date: Date?
}

@MainActor
final class ScriptsService: ObservableObject {
    @Published var widgets: [ScriptWidget] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(widgets), forKey: "scripts") }
    }
    @Published var results: [UUID: ScriptResult] = [:]
    private var timer: Timer?

    init() {
        if let d = UserDefaults.standard.data(forKey: "scripts"), let l = try? JSONDecoder().decode([ScriptWidget].self, from: d) {
            widgets = l
        } else {
            widgets = [
                ScriptWidget(title: "Disque", symbol: "internaldrive",
                             command: #"df -H / | awk 'NR==2{gsub("%","",$5); printf "{\"value\":\"%s\",\"subtitle\":\"libres sur %s\",\"progress\":%.2f,\"color\":\"blue\"}", $4, $2, $5/100}'"#),
                ScriptWidget(title: "Charge", symbol: "speedometer",
                             command: #"sysctl -n vm.loadavg | awk '{printf "{\"value\":\"%s\",\"subtitle\":\"charge moyenne sur 1 min\",\"color\":\"green\"}", $2}'"#, interval: 30),
                ScriptWidget(title: "Homebrew", symbol: "mug.fill",
                             command: #"n=$(brew outdated -q 2>/dev/null | wc -l | tr -d ' '); printf '{"value":"%s","subtitle":"paquets à mettre à jour","color":"orange"}' "$n""#, interval: 3600),
                ScriptWidget(title: "Docker", symbol: "shippingbox.fill",
                             command: #"n=$(docker ps -q 2>/dev/null | wc -l | tr -d ' '); printf '{"value":"%s","subtitle":"conteneurs actifs","color":"cyan"}' "$n""#, interval: 60),
            ]
        }
    }

    func start() {
        guard timer == nil else { return }
        for w in widgets { run(w) }
        let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                for w in self.widgets where Date().timeIntervalSince(self.results[w.id]?.date ?? .distantPast) >= w.interval { self.run(w) }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func run(_ w: ScriptWidget) {
        Task {
            let (out, _) = await Sh.run(w.command)
            let text = out.trimmingCharacters(in: .whitespacesAndNewlines)
            var r = ScriptResult(date: Date())
            if let j = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
                r.value = (j["value"] as? String) ?? (j["value"] as? NSNumber)?.stringValue ?? "—"
                r.subtitle = j["subtitle"] as? String ?? ""
                r.progress = (j["progress"] as? NSNumber)?.doubleValue
                r.color = Self.color(j["color"] as? String)
            } else {
                let lines = text.split(separator: "\n", maxSplits: 1).map(String.init)
                r.value = lines.first ?? "—"
                r.subtitle = lines.count > 1 ? lines[1] : ""
            }
            results[w.id] = r
        }
    }

    static func color(_ s: String?) -> Color {
        switch s {
        case "red": .red
        case "orange": .orange
        case "yellow": .yellow
        case "green": .green
        case "blue": .blue
        case "purple": .purple
        case "pink": .pink
        case "cyan": .cyan
        default: .white
        }
    }
}

// MARK: - Rappels (EventKit)

@MainActor
final class RemindersService: ObservableObject {
    @Published var items: [EKReminder] = []
    @Published var authorized = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    private let store = EKEventStore()
    private var started = false

    func start() {
        guard !started else { refresh(); return }
        started = true
        Task {
            if !authorized { _ = try? await store.requestFullAccessToReminders() }
            authorized = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
            refresh()
        }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        guard authorized else { return }
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        store.fetchReminders(matching: pred) { list in
            let sorted = (list ?? []).sorted {
                ($0.dueDateComponents?.date ?? .distantFuture) < ($1.dueDateComponents?.date ?? .distantFuture)
            }
            let box = ReminderBox(sorted)
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.items = box.list } }
        }
    }

    func add(_ title: String) {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard authorized, !t.isEmpty, let cal = store.defaultCalendarForNewReminders() else { return }
        let r = EKReminder(eventStore: store)
        r.title = t
        r.calendar = cal
        r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        try? store.save(r, commit: true)
        refresh()
    }

    func complete(_ r: EKReminder) {
        r.isCompleted = true
        try? store.save(r, commit: true)
        withAnimation { items.removeAll { $0.calendarItemIdentifier == r.calendarItemIdentifier } }
    }
}

private final class ReminderBox: @unchecked Sendable {
    let list: [EKReminder]
    init(_ l: [EKReminder]) { list = l }
}

// MARK: - Performances

@MainActor
final class PerformanceService: ObservableObject {
    @Published var cpu: Double = 0
    @Published var cores: [Double] = []
    @Published var gpu: Double?
    @Published var memUsed: Double = 0
    @Published var memTotal = Double(ProcessInfo.processInfo.physicalMemory)
    @Published var netIn: Double = 0
    @Published var netOut: Double = 0
    @Published var diskFree: Double = 0
    @Published var diskTotal: Double = 0
    @Published var diskRead: Double = 0
    @Published var diskWrite: Double = 0
    @Published var cpuHist: [Double] = []
    @Published var memHist: [Double] = []
    @Published var netHist: [Double] = []
    @Published var diskHist: [Double] = []

    private var prevTicks: [[UInt32]] = []
    private var prevNet: (UInt64, UInt64)?
    private var prevDisk: (UInt64, UInt64)?
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        sample()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sample() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func push(_ a: inout [Double], _ v: Double) { a.append(v); if a.count > 40 { a.removeFirst() } }

    private func sample() {
        // CPU par cœur
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        if host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS, let info {
            var ticks: [[UInt32]] = []
            for i in 0..<Int(count) {
                let b = Int(CPU_STATE_MAX) * i
                ticks.append((0..<Int(CPU_STATE_MAX)).map { UInt32(bitPattern: info[b + $0]) })
            }
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
            if prevTicks.count == ticks.count {
                cores = zip(ticks, prevTicks).map { now, old in
                    let d = (0..<4).map { Double(now[$0] &- old[$0]) }
                    let total = d.reduce(0, +)
                    return total > 0 ? (total - d[Int(CPU_STATE_IDLE)]) / total : 0
                }
                cpu = cores.isEmpty ? 0 : cores.reduce(0, +) / Double(cores.count)
                push(&cpuHist, cpu)
            }
            prevTicks = ticks
        }
        // Mémoire
        var vm = vm_statistics64()
        var n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &n) }
        }
        if kr == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size)
            memUsed = (Double(vm.active_count) + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page
            push(&memHist, memUsed / memTotal)
        }
        // Réseau
        var ifa: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifa) == 0 {
            var rx: UInt64 = 0, tx: UInt64 = 0
            var p = ifa
            while let cur = p {
                let name = String(cString: cur.pointee.ifa_name)
                if cur.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), !name.hasPrefix("lo"),
                   let data = cur.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                    rx += UInt64(data.pointee.ifi_ibytes); tx += UInt64(data.pointee.ifi_obytes)
                }
                p = cur.pointee.ifa_next
            }
            freeifaddrs(ifa)
            if let (r0, t0) = prevNet { netIn = Double(rx &- r0); netOut = Double(tx &- t0); push(&netHist, netIn + netOut) }
            prevNet = (rx, tx)
        }
        // Disque
        if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            diskFree = Double(v.volumeAvailableCapacityForImportantUsage ?? 0)
            diskTotal = Double(v.volumeTotalCapacity ?? 0)
        }
        let (r, w) = Self.diskBytes()
        if let (r0, w0) = prevDisk { diskRead = Double(r &- r0); diskWrite = Double(w &- w0); push(&diskHist, diskRead + diskWrite) }
        prevDisk = (r, w)
        gpu = Self.gpuUtilization()
    }

    nonisolated static func diskBytes() -> (UInt64, UInt64) {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &it) == KERN_SUCCESS else { return (0, 0) }
        defer { IOObjectRelease(it) }
        var r: UInt64 = 0, w: UInt64 = 0
        while case let s = IOIteratorNext(it), s != 0 {
            if let stats = IORegistryEntryCreateCFProperty(s, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                r += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                w += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            }
            IOObjectRelease(s)
        }
        return (r, w)
    }

    nonisolated static func gpuUtilization() -> Double? {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        var best: Double?
        while case let s = IOIteratorNext(it), s != 0 {
            if let stats = IORegistryEntryCreateCFProperty(s, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let u = (stats["Device Utilization %"] as? NSNumber)?.doubleValue {
                best = max(best ?? 0, u / 100)
            }
            IOObjectRelease(s)
        }
        return best
    }
}

// MARK: - Notifications du Mac (base de usernoted, accès complet au disque)

struct MacNotification: Identifiable, Equatable {
    let id: Int64
    var bundle: String
    var title: String
    var body: String
    var date: Date
}

@MainActor
final class NotificationsService: ObservableObject {
    @Published var items: [MacNotification] = []
    @Published var needsAccess = false
    @Published var seenUntil = Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: "notifSeen")) {
        didSet { UserDefaults.standard.set(seenUntil.timeIntervalSince1970, forKey: "notifSeen") }
    }

    func refresh() {
        Task.detached(priority: .utility) {
            let (list, ok) = Self.read()
            await MainActor.run { self.items = list; self.needsAccess = !ok }
        }
    }

    func markRead() { seenUntil = Date() }

    nonisolated static func dbPath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let a = home + "/Library/Group Containers/group.com.apple.usernoted/db2/db"
        if FileManager.default.fileExists(atPath: a) { return a }
        let tmp = (NSTemporaryDirectory() as NSString).deletingLastPathComponent   // …/T → …/0/
        let b = tmp + "/0/com.apple.notificationcenter/db2/db"
        return FileManager.default.fileExists(atPath: b) ? b : a
    }

    nonisolated static func read() -> ([MacNotification], Bool) {
        guard let path = dbPath() else { return ([], false) }
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return ([], false) }
        defer { sqlite3_close(db) }
        var st: OpaquePointer?
        let sql = "SELECT r.rec_id, r.data, r.delivered_date, a.identifier FROM record r JOIN app a ON a.app_id = r.app_id ORDER BY r.delivered_date DESC LIMIT 40"
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return ([], false) }
        defer { sqlite3_finalize(st) }
        var list: [MacNotification] = []
        while sqlite3_step(st) == SQLITE_ROW {
            let id = sqlite3_column_int64(st, 0)
            guard let blob = sqlite3_column_blob(st, 1) else { continue }
            let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(st, 1)))
            let date = Date(timeIntervalSinceReferenceDate: sqlite3_column_double(st, 2))
            let bundle = sqlite3_column_text(st, 3).map { String(cString: $0) } ?? ""
            guard let pl = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let req = pl["req"] as? [String: Any] else { continue }
            let title = (req["titl"] as? String) ?? ""
            let sub = (req["subt"] as? String).map { $0 + " · " } ?? ""
            list.append(MacNotification(id: id, bundle: bundle, title: title, body: sub + ((req["body"] as? String) ?? ""), date: date))
        }
        return (list, true)
    }
}

// MARK: - Couleurs

@MainActor
final class ColorsService: ObservableObject {
    @Published var current: NSColor = .systemOrange
    @Published var history: [String] = UserDefaults.standard.stringArray(forKey: "colorHistory") ?? [] {
        didSet { UserDefaults.standard.set(history, forKey: "colorHistory") }
    }
    private let sampler = NSColorSampler()

    func pick() {
        sampler.show { [weak self] c in
            guard let c else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.current = c.usingColorSpace(.sRGB) ?? c
                let h = self.hex
                self.history.removeAll { $0 == h }
                self.history.insert(h, at: 0)
                if self.history.count > 12 { self.history.removeLast() }
            }
        }
    }

    func select(hex: String) { if let c = NSColor(hex: hex) { current = c } }

    private var rgb: (Int, Int, Int) {
        let c = current.usingColorSpace(.sRGB) ?? current
        return (Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    var hex: String { let (r, g, b) = rgb; return String(format: "#%02X%02X%02X", r, g, b) }
    var rgbText: String { let (r, g, b) = rgb; return "rgb(\(r), \(g), \(b))" }
    var hslText: String {
        let c = current.usingColorSpace(.sRGB) ?? current
        let r = c.redComponent, g = c.greenComponent, b = c.blueComponent
        let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2
        var h: CGFloat = 0, s: CGFloat = 0
        if mx != mn {
            let d = mx - mn
            s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
            h = mx == r ? (g - b) / d + (g < b ? 6 : 0) : mx == g ? (b - r) / d + 2 : (r - g) / d + 4
            h /= 6
        }
        return "hsl(\(Int(h * 360)), \(Int(s * 100))%, \(Int(l * 100))%)"
    }
    var swiftUIText: String {
        let c = current.usingColorSpace(.sRGB) ?? current
        return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", c.redComponent, c.greenComponent, c.blueComponent)
    }
    var hexIntText: String { "0x" + hex.dropFirst() }
}

extension NSColor {
    convenience init?(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
