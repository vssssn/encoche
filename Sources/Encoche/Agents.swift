import AppKit
import SwiftUI

struct FileChange: Identifiable, Hashable, Sendable {
    var id: String { path }
    var path: String
    var added: Int
    var removed: Int
}

struct AgentSession: Identifiable, Sendable {
    enum State: String, Sendable { case working, waiting, idle, done, ended }
    let id: String
    var agent: String
    var cwd: String
    var state: State
    var message: String = ""
    var cost: Double = 0
    var tokens: Int = 0
    var activity: String = ""
    var started = Date()
    var files: [FileChange] = []
    var updated = Date()
    var waitingSince: Date?
    var project: String { cwd.isEmpty ? "agent" : (cwd as NSString).lastPathComponent }
}

struct AgentProgress: Sendable, Equatable {
    var task: String
    var step: Int
    var total: Int
    var updated = Date()
}

/// Sessions d'agents (Claude Code, Codex, Cursor), coût du jour et « pendant ton absence ».
@MainActor
final class AgentsService: ObservableObject {
    @Published var sessions: [String: AgentSession] = [:]
    @Published var progress: AgentProgress?
    @Published var finished: [AgentSession] = []

    var onBanner: ((Banner) -> Void)?

    private let d = UserDefaults.standard
    private var lockedAt: Date?
    private var awayEvents: [String] = []

    init() {
        let dn = DistributedNotificationCenter.default()
        dn.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lockedAt = Date(); self?.awayEvents = [] }
        }
        dn.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didUnlock() }
        }
        // Les sessions sans nouvelles depuis 2 h disparaissent.
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let limit = Date().addingTimeInterval(-7200)
                self.sessions = self.sessions.filter { $0.value.updated > limit }
                if let p = self.progress, p.updated < Date().addingTimeInterval(-600) { self.progress = nil }
            }
        }
    }

    var sorted: [AgentSession] {
        sessions.values.sorted {
            let rank: [AgentSession.State: Int] = [.waiting: 0, .working: 1, .idle: 2, .done: 2, .ended: 3]
            return (rank[$0.state]!, $1.updated) < (rank[$1.state]!, $0.updated)
        }
    }
    var workingCount: Int { sessions.values.filter { $0.state == .working }.count }
    var waitingCount: Int { sessions.values.filter { $0.state == .waiting }.count }

    // MARK: Événements reçus de /session

    func update(id: String, agent: String, cwd: String, state: String, message: String,
                cost: Double?, tokens: Int? = nil, activity: String? = nil, files: [FileChange]?) {
        var s = sessions[id] ?? AgentSession(id: id, agent: agent, cwd: cwd, state: .working)
        let previous = s.state
        s.agent = agent
        if !cwd.isEmpty { s.cwd = cwd }
        s.state = AgentSession.State(rawValue: state) ?? .working
        if !message.isEmpty { s.message = message }
        if let files { s.files = files }
        s.updated = Date()
        s.waitingSince = s.state == .waiting ? (previous == .waiting ? s.waitingSince : Date()) : nil
        if let cost { s.cost = cost }
        if let tokens { s.tokens = tokens }
        if let activity, !activity.isEmpty { s.activity = activity }
        if s.state == .working && previous != .working { s.started = Date(); if activity == nil { s.activity = "" } }
        sessions[id] = s
        if s.state == .done && previous != .done {
            finished.removeAll { $0.id == s.id }
            finished.insert(s, at: 0)
            if finished.count > 8 { finished.removeLast() }
        }

        if lockedAt != nil, previous != s.state {
            switch s.state {
            case .done: awayEvents.append("done:\(s.project)")
            case .waiting: awayEvents.append("waiting:\(s.project)")
            default: break
            }
        }

        if s.state == .done, previous != .done {
            let add = s.files.reduce(0) { $0 + $1.added }, del = s.files.reduce(0) { $0 + $1.removed }
            let summary = s.files.isEmpty ? (s.message.isEmpty ? "Tâche terminée." : s.message)
                : "\(s.files.count) fichier\(s.files.count > 1 ? "s" : "") · +\(add) −\(del)"
            onBanner?(Banner(title: "\(s.agent.capitalized) a terminé · \(s.project)", message: summary,
                             source: s.agent, accent: "good"))
        } else if s.state == .waiting, previous != .waiting {
            onBanner?(Banner(title: "\(s.agent.capitalized) attend · \(s.project)",
                             message: s.message.isEmpty ? "Ta réponse est attendue." : s.message,
                             source: s.agent, accent: "warning"))
        }
    }

    func setProgress(task: String, step: Int, total: Int) {
        if total > 0 && step >= total {
            progress = nil
            onBanner?(Banner(title: "Terminé : \(task)", message: "\(total)/\(total) étapes", source: "claude", accent: "good"))
        } else {
            progress = AgentProgress(task: task, step: step, total: max(total, 1))
        }
    }

    // MARK: Pendant ton absence

    private func didUnlock() {
        guard let since = lockedAt else { return }
        lockedAt = nil
        let done = Set(awayEvents.filter { $0.hasPrefix("done:") }.map { String($0.dropFirst(5)) })
        let waiting = sessions.values.filter { $0.state == .waiting }
        guard !done.isEmpty || !waiting.isEmpty else { return }
        var parts: [String] = []
        if !done.isEmpty { parts.append("\(done.count) terminé\(done.count > 1 ? "s" : "") (\(done.sorted().joined(separator: ", ")))") }
        if let oldest = waiting.compactMap(\.waitingSince).min() {
            let mins = Int(Date().timeIntervalSince(oldest) / 60)
            parts.append("\(waiting.count) en attente depuis \(mins) min")
        }
        _ = since
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            self?.onBanner?(Banner(title: "Pendant ton absence", message: parts.joined(separator: " · "),
                                   source: "claude", symbol: "moon.zzz.fill"))
        }
    }

    // MARK: Actions

    static func openProject(_ cwd: String) {
        let ws = NSWorkspace.shared
        let url = URL(fileURLWithPath: cwd)
        for id in ["com.todesktop.230313mzl4w4u92", "com.microsoft.VSCode", "dev.zed.Zed"] {
            if let app = ws.urlForApplication(withBundleIdentifier: id) {
                ws.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                return
            }
        }
        ws.open(url)
    }

    /// Ouvre le diff du dépôt dans Terminal.
    static func openDiff(_ cwd: String) {
        // Chemin entre apostrophes pour le shell (aucune expansion $(...) possible), puis échappé pour AppleScript.
        let shellQuoted = "'" + cwd.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let command = "cd \(shellQuoted) && git --no-pager diff --stat && git diff"
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
          activate
          do script "\(escaped)"
        end tell
        """
        DispatchQueue.global().async {
            var err: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&err)
        }
    }
}

