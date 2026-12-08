import AppKit
import EventKit

// MARK: - Musique (Spotify / Musique via AppleScript)

@MainActor
final class MusicService: ObservableObject {
    @Published var player: String?          // "Spotify" ou "Music"
    @Published var title = ""
    @Published var artist = ""
    @Published var album = ""
    @Published var isPlaying = false
    /// Pas @Published : la vue l'extrapole ; on ne prévient que lors d'un saut.
    var position: Double = 0
    @Published var duration: Double = 0
    @Published var artworkURL: URL?
    var hasTrack: Bool { player != nil && !title.isEmpty }
    /// Morceaux écoutés récemment (le plus récent en premier), gardés entre deux lancements.
    @Published var history: [PlayedTrack] = PlayedTrack.load()
    private var currentURI = ""

    private let queue = DispatchQueue(label: "encoche.music")
    private var pollTimer: Timer?
    private var lastPoll = Date()

    func start() {
        poll()
        let t = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    /// Position estimée entre deux lectures AppleScript.
    func livePosition(at date: Date) -> Double {
        guard isPlaying else { return position }
        return min(duration, position + date.timeIntervalSince(lastPoll))
    }

    private func currentPlayer() -> String? {
        let ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        if ids.contains("com.spotify.client") { return "Spotify" }
        if ids.contains("com.apple.Music") { return "Music" }
        return nil
    }

    func poll() {
        guard let app = currentPlayer() else {
            if player != nil { clear() }
            return
        }
        let script: String
        if app == "Spotify" {
            script = """
            tell application "Spotify"
              if player state is stopped then return "stopped"
              set t to current track
              return (player state as string) & "||" & (name of t) & "||" & (artist of t) & "||" & (player position as string) & "||" & ((duration of t) / 1000 as string) & "||" & (artwork url of t) & "||" & (album of t) & "||" & (id of t)
            end tell
            """
        } else {
            script = """
            tell application "Music"
              if player state is stopped then return "stopped"
              set t to current track
              return (player state as string) & "||" & (name of t) & "||" & (artist of t) & "||" & (player position as string) & "||" & (duration of t as string) & "||" & "" & "||" & (album of t)
            end tell
            """
        }
        queue.async {
            let out = Self.run(script)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.apply(out, app: app) }
            }
        }
    }

    private func apply(_ out: String?, app: String) {
        guard let out, out != "stopped" else { clear(); return }
        let p = out.components(separatedBy: "||")
        guard p.count >= 5 else { clear(); return }
        func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        // On ne publie que ce qui change : chaque publication redessine toute l'encoche.
        func set<T: Equatable>(_ kp: ReferenceWritableKeyPath<MusicService, T>, _ v: T) { if self[keyPath: kp] != v { self[keyPath: kp] = v } }
        set(\.player, app)
        set(\.isPlaying, p[0] == "playing")
        set(\.title, p[1])
        set(\.artist, p[2])
        let pos = num(p[3])
        if abs(livePosition(at: Date()) - pos) > 1.5 { objectWillChange.send() }
        position = pos
        set(\.duration, num(p[4]))
        let art = p.count > 5 && !p[5].isEmpty ? URL(string: p[5]) : nil
        set(\.artworkURL, art)
        set(\.album, p.count > 6 ? p[6] : "")
        lastPoll = Date()
        let uri = p.count > 7 ? p[7] : "\(p[1])|\(p[2])"
        if uri != currentURI, !p[1].isEmpty {
            currentURI = uri
            var h = history.filter { $0.uri != uri }
            h.insert(PlayedTrack(uri: uri, title: p[1], artist: p[2], art: art, player: app), at: 0)
            history = Array(h.prefix(30))
            PlayedTrack.save(history)
        }
    }

    private func clear() {
        if player == nil && title.isEmpty && !isPlaying { return }
        player = nil; title = ""; artist = ""; isPlaying = false
        objectWillChange.send()
        position = 0; duration = 0; artworkURL = nil
    }

    func send(_ command: String) {
        guard let app = player ?? currentPlayer() else { return }
        if command == "playpause" { isPlaying.toggle() }
        queue.async {
            _ = Self.run("tell application \"\(app)\" to \(command)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                MainActor.assumeIsolated { self?.poll() }
            }
        }
    }

    /// Relance un morceau de l'historique (Spotify : par son URI).
    func play(_ t: PlayedTrack) {
        guard t.player == "Spotify", t.uri.hasPrefix("spotify:") else { return }
        let uri = t.uri.replacingOccurrences(of: "\"", with: "")
        queue.async {
            _ = Self.run("tell application \"Spotify\" to play track \"\(uri)\"")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                MainActor.assumeIsolated { self?.poll() }
            }
        }
    }

    nonisolated private static func run(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("Encoche AppleScript: \(error)") }
        return result?.stringValue
    }
}

struct PlayedTrack: Codable, Identifiable, Equatable {
    var uri: String
    var title: String
    var artist: String
    var art: URL?
    var player: String
    var date = Date()
    var id: String { uri }

    static func load() -> [PlayedTrack] {
        guard let d = UserDefaults.standard.data(forKey: "playedTracks") else { return [] }
        return (try? JSONDecoder().decode([PlayedTrack].self, from: d)) ?? []
    }
    static func save(_ list: [PlayedTrack]) {
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: "playedTracks") }
    }
}

// MARK: - Agenda (EventKit)

@MainActor
final class CalendarService: ObservableObject {
    @Published var next: EKEvent?
    @Published var today: [EKEvent] = []
    @Published var calendars: [EKCalendar] = []
    @Published var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "hiddenCalendars") ?? []) {
        didSet { UserDefaults.standard.set(Array(hidden), forKey: "hiddenCalendars"); refresh() }
    }
    @Published var status: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    private let store = EKEventStore()
    private var refreshTimer: Timer?

    var authorized: Bool { status == .fullAccess }

    func start() {
        if status == .notDetermined {
            Task {
                _ = try? await store.requestFullAccessToEvents()
                status = EKEventStore.authorizationStatus(for: .event)
                refresh()
            }
        }
        refresh()
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        refreshTimer = t
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        status = EKEventStore.authorizationStatus(for: .event)
        guard authorized else { next = nil; today = []; return }
        let now = Date()
        calendars = store.calendars(for: .event)
        let shown = calendars.filter { !hidden.contains($0.calendarIdentifier) }
        guard !shown.isEmpty else { next = nil; today = []; return }
        let pred = store.predicateForEvents(withStart: now.addingTimeInterval(-6 * 3600),
                                            end: now.addingTimeInterval(36 * 3600), calendars: shown)
        let events = store.events(matching: pred).sorted { $0.startDate < $1.startDate }
        next = events.first { !$0.isAllDay && $0.endDate > now }
        let endOfDay = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        today = events.filter { $0.endDate > now && $0.startDate < endOfDay }
    }

    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Lien Meet / Zoom / Teams trouvé dans l'événement.
    static func joinURL(for e: EKEvent) -> URL? {
        let pattern = #"https://(meet\.google\.com|[\w.-]*zoom\.us|teams\.microsoft\.com|teams\.live\.com|whereby\.com|[\w.-]*webex\.com)/[^\s<>"]+"#
        let haystack = [e.url?.absoluteString, e.location, e.notes].compactMap { $0 }.joined(separator: " ")
        guard let r = haystack.range(of: pattern, options: .regularExpression) else { return nil }
        return URL(string: String(haystack[r]))
    }

    static func platform(for url: URL?) -> String {
        guard let host = url?.host else { return "" }
        if host.contains("meet.google") { return "Google Meet" }
        if host.contains("zoom") { return "Zoom" }
        if host.contains("teams") { return "Teams" }
        if host.contains("webex") { return "Webex" }
        return "Visio"
    }
}

// MARK: - Minuteur

@MainActor
final class TimerService: ObservableObject {
    @Published var total: TimeInterval = 25 * 60
    @Published var remaining: TimeInterval = 25 * 60
    @Published var isRunning = false
    @Published var label = "Minuteur"
    @Published var pomodoro = false
    @Published var pomodoroDone = UserDefaults.standard.string(forKey: "pomoDay") == TimerService.dayKey ? UserDefaults.standard.integer(forKey: "pomoDone") : 0
    var onFinish: (() -> Void)?

    static var dayKey: String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date()) }

    func startPomodoro(focus: Bool = true) {
        pomodoro = true
        label = focus ? "Focus" : "Pause"
        set(minutes: focus ? 25 : 5, keepMode: true)
        start()
    }

    func add(minutes: Int) {
        remaining += TimeInterval(minutes * 60)
        total = max(total, remaining)
        if isRunning { endDate = Date().addingTimeInterval(remaining) }
    }

    func stop() {
        pause()
        pomodoro = false
        label = "Minuteur"
        remaining = total
    }

    private var endDate: Date?
    private var tick: Timer?

    var isActive: Bool { isRunning || remaining < total }
    var progress: Double { total > 0 ? 1 - remaining / total : 0 }

    func set(minutes: Int, keepMode: Bool = false) {
        pause()
        if !keepMode { pomodoro = false; label = "Minuteur" }
        total = TimeInterval(minutes * 60)
        remaining = total
    }

    func toggle() { isRunning ? pause() : start() }

    func start() {
        guard remaining > 0 else { return }
        endDate = Date().addingTimeInterval(remaining)
        isRunning = true
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(t, forMode: .common)
        tick = t
    }

    func pause() {
        tick?.invalidate(); tick = nil
        isRunning = false
        endDate = nil
    }

    func reset() {
        pause()
        remaining = total
    }

    private func update() {
        guard let endDate else { return }
        let r = max(0, endDate.timeIntervalSinceNow)
        remaining = r
        if r <= 0 {
            pause()
            remaining = total
            onFinish?()
            if pomodoro {
                if label == "Focus" {
                    pomodoroDone += 1
                    UserDefaults.standard.set(Self.dayKey, forKey: "pomoDay")
                    UserDefaults.standard.set(pomodoroDone, forKey: "pomoDone")
                    startPomodoro(focus: false)
                } else {
                    startPomodoro(focus: true)
                }
            }
        }
    }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
