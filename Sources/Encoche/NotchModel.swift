import SwiftUI
import Combine

struct Banner: Identifiable, Equatable, Sendable {
    let id = UUID()
    var title: String
    var message: String
    var source: String = "custom"
    var accent: String? = nil
    var symbol: String? = nil
    var url: URL? = nil
    var date = Date()
}

/// Demande d'un agent (autorisation) en attente de réponse dans l'encoche.
struct AgentRequest: Identifiable, Equatable, Sendable {
    let id = UUID()
    var source: String
    var project: String
    var tool: String
    var detail: String
    var message: String
    var options: [String] = []
    var date = Date()

    var isQuestion: Bool { !options.isEmpty }

    /// Commandes composées ou dangereuses : jamais de « Toujours ».
    var risky: Bool {
        let markers = ["&&", "||", ";", "|", "`", "$(", ">", "sudo ", "rm -rf", "rm -fr", "chmod ", "curl ", "git push"]
        return !isQuestion && markers.contains { detail.contains($0) }
    }

    var ruleKey: String { "\(project)|\(tool)|\(detail)" }
}

/// Réponse appelée une seule fois, depuis n'importe quel fil.
final class ReplyOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private let fn: @Sendable (String) -> Void
    init(_ fn: @escaping @Sendable (String) -> Void) { self.fn = fn }
    func callAsFunction(_ answer: String) {
        lock.lock()
        if done { lock.unlock(); return }
        done = true
        lock.unlock()
        fn(answer)
    }
}

@MainActor
final class NotchModel: ObservableObject {
    @Published var isOpen = false
    @Published var tab: Module = Module(rawValue: UserDefaults.standard.string(forKey: "lastModule") ?? "") ?? .home {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "lastModule") }
    }
    @Published var banner: Banner?
    @Published var history: [Banner] = []
    @Published var notchSize = CGSize(width: 185, height: 32)
    @Published var requests: [AgentRequest] = []
    @Published var rules: [String] = UserDefaults.standard.stringArray(forKey: "rules") ?? [] {
        didSet { UserDefaults.standard.set(rules, forKey: "rules") }
    }
    private var replies: [UUID: ReplyOnce] = [:]

    /// Ouvert depuis le menu : reste ouvert jusqu'à ce que la souris entre puis ressorte.
    var pinned = false
    /// Épingle de la barre du haut : le panneau reste ouvert.
    @Published var keepOpen = false
    var openSettings: (() -> Void)?
    var pinnedSince = Date.distantPast

    let music = MusicService()
    let calendar = CalendarService()
    let timer = TimerService()
    let agents = AgentsService()
    let shelf = ShelfService()
    let clipboard = ClipboardService()
    let notes = NotesService()
    let weather = WeatherService()
    let battery = BatteryService()
    let mic = MicService()
    let recent = RecentFilesService()
    let usage = UsageService()
    let terminal = TerminalStore()
    let github = GitHubService()
    let servers = ServersService()
    let snippets = SnippetsService()
    let scripts = ScriptsService()
    let reminders = RemindersService()
    let perf = PerformanceService()
    let notifications = NotificationsService()
    let colors = ColorsService()
    let islands = IslandService()
    let settings = AppSettings.shared

    private var bags = Set<AnyCancellable>()
    private var bannerTask: Task<Void, Never>?


    init() {
        let publishers = [music.objectWillChange, calendar.objectWillChange, timer.objectWillChange,
                          agents.objectWillChange, settings.objectWillChange, battery.objectWillChange,
                          islands.objectWillChange]
        for publisher in publishers {
            publisher.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bags)
        }
        timer.onFinish = { [weak self] in
            NSSound(named: "Glass")?.play()
            self?.show(Banner(title: "Minuteur terminé", message: "C'est l'heure de faire une pause.", source: "timer"))
        }
        agents.onBanner = { [weak self] b in self?.show(b) }
        ClaudeWeb.shared.onConnected = { [weak self] in self?.usage.refresh() }
        islands.onBanner = { [weak self] b in self?.show(b) }
        islands.onShot = { [weak self] u in self?.shelf.add([u]) }
        battery.onFull = { [weak self] in
            self?.show(Banner(title: "Batterie chargée", message: "\(AppSettings.shared.fullChargeLevel) % · tu peux débrancher.", source: "device",
                              accent: "good", symbol: "battery.100.bolt"))
        }
    }

    func start() {
        music.start()
        calendar.start()
        clipboard.start()
        weather.start()
        battery.start()
        islands.start()
    }

    var hasActivity: Bool {
        music.isPlaying || timer.isActive || islands.cameraOn || islands.micOn || agents.workingCount > 0 || agents.waitingCount > 0 || agents.progress != nil
    }

    /// Taille de la forme noire selon l'état (oreilles comprises).
    var currentSize: CGSize {
        let n = notchSize
        if isOpen { return settings.openSize }
        if let r = requests.first {
            return CGSize(width: max(n.width + 330, 540), height: n.height + (r.isQuestion && r.options.count > 3 ? 150 : 118))
        }
        if banner != nil { return CGSize(width: max(n.width + 240, 460), height: n.height + 62) }
        if hasActivity { return CGSize(width: n.width + 12 + 96, height: n.height) }
        return CGSize(width: n.width + 12, height: n.height)
    }

    func setOpen(_ open: Bool, pinned: Bool = false) {
        guard open != isOpen else { return }
        self.pinned = pinned
        if pinned { pinnedSince = Date() }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
            isOpen = open
            if open { banner = nil }
        }
    }

    func show(_ b: Banner) {
        history.insert(b, at: 0)
        if history.count > 50 { history.removeLast() }
        guard !isOpen else { return }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { banner = b }
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.dismissBanner()
        }
    }

    // MARK: Demandes d'agents

    func receive(_ r: AgentRequest, reply: ReplyOnce) {
        if !r.isQuestion && !r.risky && rules.contains(r.ruleKey) {
            reply("allow")
            show(Banner(title: "Autorisé par une règle", message: r.detail, source: r.source, accent: "good"))
            return
        }
        replies[r.id] = reply
        keepOpen = false   // une demande passe toujours devant le panneau
        NSSound(named: "Tink")?.play()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) {
            isOpen = false
            banner = nil
            requests.append(r)
        }
        // Sans réponse : on rend la main au terminal.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(55))
            self?.answer(r.id, "timeout")
        }
    }

    /// answer : allow, always, deny ou timeout.
    func answer(_ id: UUID, _ answer: String) {
        guard let r = requests.first(where: { $0.id == id }) else { return }
        if answer == "always" && !r.risky && !rules.contains(r.ruleKey) { rules.append(r.ruleKey) }
        replies.removeValue(forKey: id)?(answer == "always" ? "allow" : answer)
        if r.isQuestion {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { requests.removeAll { $0.id == id } }
            history.insert(Banner(title: "Réponse : \(answer == "timeout" ? "sans réponse" : answer)", message: r.message,
                                  source: r.source), at: 0)
            return
        }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            requests.removeAll { $0.id == id }
        }
        let verb = ["allow": "Autorisé", "always": "Toujours autorisé", "deny": "Refusé"][answer]
        history.insert(Banner(title: "\(verb ?? "Sans réponse") · \(r.tool)", message: r.detail, source: r.source,
                              accent: answer == "deny" ? "critical" : answer == "timeout" ? "neutral" : "good"), at: 0)
    }

    func dismissBanner() {
        bannerTask?.cancel()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { banner = nil }
    }
}
