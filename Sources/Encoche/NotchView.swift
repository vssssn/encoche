import SwiftUI
import EventKit

// MARK: - Forme de l'encoche (oreilles concaves en haut, coins arrondis en bas)

struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + topRadius, y: r.minY + topRadius),
                       control: CGPoint(x: r.minX + topRadius, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + topRadius, y: r.maxY - bottomRadius))
        p.addQuadCurve(to: CGPoint(x: r.minX + topRadius + bottomRadius, y: r.maxY),
                       control: CGPoint(x: r.minX + topRadius, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - topRadius - bottomRadius, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - topRadius, y: r.maxY - bottomRadius),
                       control: CGPoint(x: r.maxX - topRadius, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - topRadius, y: r.minY + topRadius))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY),
                       control: CGPoint(x: r.maxX - topRadius, y: r.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Couleurs / icônes par source

enum Palette {
    static let card = Color.white.opacity(0.07)
    static let dim = Color.white.opacity(0.55)

    static func color(source: String, accent: String?) -> Color {
        switch accent {
        case "good": return .green
        case "warning": return .yellow
        case "critical": return .red
        case "neutral": return .gray
        default: break
        }
        switch accent ?? source {
        case "claude": return Color(red: 0.85, green: 0.47, blue: 0.34)
        case "codex": return Color(red: 0.35, green: 0.78, blue: 0.62)
        case "cursor": return Color(red: 0.55, green: 0.6, blue: 1)
        case "github": return .purple
        case "terminal": return .gray
        case "timer": return .orange
        case "calendar": return .red
        case "music": return .pink
        default: return .blue
        }
    }

    static func symbol(source: String) -> String {
        switch source {
        case "claude": "sparkle"
        case "codex": "chevron.left.forwardslash.chevron.right"
        case "cursor": "cursorarrow.rays"
        case "github": "arrow.triangle.branch"
        case "terminal": "terminal.fill"
        case "timer": "timer"
        case "calendar": "calendar"
        case "music": "music.note"
        case "usage": "chart.bar.fill"
        case "system", "device": "laptopcomputer"
        default: "bell.fill"
        }
    }
}

// MARK: - Vue racine

struct NotchView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let size = model.currentSize
        let open = model.isOpen
        let expanded = model.banner != nil || !model.requests.isEmpty
        let top: CGFloat = open ? 18 : (expanded ? 12 : 6)
        let bottom: CGFloat = open ? 30 : (expanded ? 24 : 13)

        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                NotchShape(topRadius: top, bottomRadius: bottom)
                    .fill(Color.black)
                    .shadow(color: .black.opacity(open ? 0.45 : 0), radius: 18, y: 8)

                Group {
                    if open {
                        OpenPanel(model: model)
                            .frame(width: size.width - 2 * top, height: size.height, alignment: .top)
                            .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
                    } else if let r = model.requests.first {
                        RequestView(request: r, queued: model.requests.count - 1,
                                    notchHeight: model.notchSize.height) { answer in
                            model.answer(r.id, answer)
                        }
                        .id(r.id)
                        .transition(.opacity)
                    } else if let b = model.banner {
                        BannerView(banner: b, notchHeight: model.notchSize.height)
                            .onTapGesture {
                                if let url = b.url { NSWorkspace.shared.open(url) }
                                model.dismissBanner()
                            }
                            .transition(.opacity)
                    } else if model.hasActivity {
                        ClosedActivity(model: model)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, top)
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(NotchShape(topRadius: top, bottomRadius: bottom))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: size)
    }
}

// MARK: - État fermé avec activité (musique / minuteur de part et d'autre)

struct ClosedActivity: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let agents = model.agents
        let accent = model.settings.accentColor
        HStack(spacing: 0) {
            Group {
                if !model.music.isPlaying && (model.islands.cameraOn || model.islands.micOn) {
                    Image(systemName: model.islands.cameraOn ? "video.fill" : "mic.fill")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(model.islands.cameraOn ? .green : .orange)
                } else if model.music.isPlaying {
                    Artwork(url: model.music.artworkURL, size: 20, radius: 5)
                } else if agents.workingCount > 0 || agents.waitingCount > 0 || agents.progress != nil {
                    PulsingSparkle(color: agents.waitingCount > 0 ? .orange : Palette.color(source: "claude", accent: nil))
                } else {
                    Image(systemName: "timer").foregroundStyle(accent)
                        .font(.system(size: 13, weight: .semibold))
                }
            }
            .frame(width: 40, alignment: .leading)
            Spacer(minLength: 0)
            Group {
                if model.islands.cameraOn || model.islands.micOn {
                    HStack(spacing: 5) {
                        if model.islands.cameraOn { Circle().fill(Color.green).frame(width: 7, height: 7) }
                        if model.islands.micOn { Circle().fill(Color.orange).frame(width: 7, height: 7) }
                    }
                } else if let p = agents.progress {
                    Text("\(p.step)/\(p.total)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Palette.color(source: "claude", accent: nil))
                } else if model.timer.isActive {
                    Text(TimerService.format(model.timer.remaining))
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(model.timer.isRunning ? accent : Palette.dim)
                } else if agents.waitingCount > 0 {
                    Text("\(agents.waitingCount)").font(.system(size: 11, weight: .bold))
                        .frame(width: 18, height: 18).background(Circle().fill(Color.orange)).foregroundStyle(.black)
                } else if model.music.isPlaying {
                    EqualizerBars(playing: true)
                } else {
                    Text("\(agents.workingCount)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.dim)
                }
            }
            .frame(width: 40, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: model.notchSize.height)
    }
}

struct PulsingSparkle: View {
    var color: Color
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            Image(systemName: "sparkle")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(color)
                .scaleEffect(0.85 + 0.15 * sin(t * 4))
                .rotationEffect(.degrees(t * 40))
        }
    }
}

struct EqualizerBars: View {
    var playing: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let h = playing ? 4 + 8 * abs(sin(t * (3.1 + Double(i) * 0.9) + Double(i))) : 3
                    Capsule().fill(Color.pink.gradient).frame(width: 3, height: h)
                }
            }
            .frame(height: 14)
        }
    }
}

struct Artwork: View {
    var url: URL?
    var size: CGFloat
    var radius: CGFloat

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { placeholder }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note").font(.system(size: size * 0.45, weight: .bold))
        }
    }
}

// MARK: - Bannière

struct BannerView: View {
    var banner: Banner
    var notchHeight: CGFloat

    var body: some View {
        let color = Palette.color(source: banner.source, accent: banner.accent)
        VStack(spacing: 0) {
            Color.clear.frame(height: notchHeight)
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(color.opacity(0.22))
                    Image(systemName: banner.symbol ?? Palette.symbol(source: banner.source))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(color)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(banner.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if !banner.message.isEmpty {
                        Text(banner.message).font(.system(size: 12)).foregroundStyle(Palette.dim).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Text("maintenant").font(.system(size: 11)).foregroundStyle(Palette.dim)
            }
            .padding(.horizontal, 14)
            .frame(maxHeight: .infinity)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Demande d'autorisation d'un agent

struct RequestView: View {
    var request: AgentRequest
    var queued: Int
    var notchHeight: CGFloat
    var onAnswer: (String) -> Void

    var body: some View {
        let color = Palette.color(source: request.source, accent: nil)
        VStack(alignment: .leading, spacing: 8) {
            Color.clear.frame(height: notchHeight - 4)
            HStack(spacing: 8) {
                Image(systemName: Palette.symbol(source: request.source))
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(color)
                    .frame(width: 22, height: 22).background(Circle().fill(color.opacity(0.2)))
                Text("\(request.source.capitalized) · \(request.project.isEmpty ? "agent" : request.project)")
                    .font(.system(size: 12, weight: .semibold))
                Text(request.isQuestion ? "te pose une question" : "veut utiliser \(request.tool)")
                    .font(.system(size: 12)).foregroundStyle(Palette.dim)
                Spacer(minLength: 0)
                if queued > 0 {
                    Text("+\(queued)").font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.15)))
                }
            }
            Text(request.isQuestion ? request.message : (request.detail.isEmpty ? request.message : request.detail))
                .font(.system(size: request.isQuestion ? 12 : 11, design: request.isQuestion ? .default : .monospaced))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.08)))
            if request.isQuestion {
                HStack(spacing: 6) {
                    Spacer()
                    ForEach(Array(request.options.enumerated()), id: \.offset) { i, opt in
                        button(opt, bg: i == 0 ? .green : Color.white.opacity(0.12), fg: i == 0 ? .black : .white) {
                            onAnswer(opt)
                        }
                    }
                }
            } else {
            HStack(spacing: 6) {
                if request.risky {
                    Label("Commande sensible", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.yellow)
                }
                Spacer()
                button("Refuser", bg: Color.white.opacity(0.12), fg: .white) { onAnswer("deny") }
                if !request.risky {
                    button("Toujours", bg: Color.white.opacity(0.12), fg: .white) { onAnswer("always") }
                }
                button("Autoriser", bg: .green, fg: .black) { onAnswer("allow") }
            }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private func button(_ title: String, bg: Color, fg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(bg)).foregroundStyle(fg)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Panneau ouvert (barre d'icônes)

struct OpenPanel: View {
    @ObservedObject var model: NotchModel
    @ObservedObject private var settings = AppSettings.shared

    /// Nombre max d'icônes de chaque côté ; le reste va dans « +N ».
    private let maxLeft = 6
    private let maxRight = 3

    var body: some View {
        let visible = settings.visibleModules
        let rightPool = visible.filter { Module.rightGroup.contains($0) }
        let leftPool = visible.filter { !Module.rightGroup.contains($0) }
        let left = Array(leftPool.prefix(maxLeft))
        let right = Array(rightPool.prefix(maxRight))
        let overflow = visible.filter { !left.contains($0) && !right.contains($0) }

        VStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(left) { m in tabButton(m) }
                Spacer(minLength: model.notchSize.width + 10)
                ForEach(right) { m in tabButton(m) }
                if !overflow.isEmpty {
                    Menu {
                        ForEach(overflow) { m in
                            Button { model.tab = m } label: { Label(m.label, systemImage: m.symbol) }
                        }
                    } label: {
                        Text(overflow.contains(model.tab) ? "" : "+\(overflow.count)")
                            .font(.system(size: 10.5, weight: .bold))
                            .overlay { if overflow.contains(model.tab) { Image(systemName: model.tab.symbol).font(.system(size: 11, weight: .semibold)) } }
                            .frame(width: 30, height: 24)
                            .background(RoundedRectangle(cornerRadius: 7).fill(overflow.contains(model.tab) ? Color.white.opacity(0.14) : .clear))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .foregroundStyle(overflow.contains(model.tab) ? .white : Palette.dim)
                    .help("Autres modules")
                }
                iconToggle(model.keepOpen ? "pin.fill" : "pin", on: model.keepOpen, help: "Garder ouvert") {
                    model.keepOpen.toggle()
                }
                iconToggle("slider.horizontal.3", on: false, help: "Réglages") { model.openSettings?() }
            }
            .padding(.horizontal, 10)
            .frame(height: max(model.notchSize.height, 28))
            .layoutPriority(1)   // la barre garde toujours sa place, même si un module déborde

            moduleView(model.tab)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                .clipped()
                .contentShape(Rectangle())   // ce qui déborde (pochette floutée…) ne capte plus les clics de la barre
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
                .id(model.tab)
                .transaction { $0.animation = nil }
        }
    }

    private func tabButton(_ m: Module) -> some View {
        let on = model.tab == m
        return Button { model.tab = m } label: {
            Image(systemName: m.symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 30, height: 24)
                .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color.white.opacity(0.14) : .clear))
                .foregroundStyle(on ? .white : Palette.dim)
                .overlay(alignment: .topTrailing) {
                    if m == .agents && (!model.requests.isEmpty || model.agents.waitingCount > 0) {
                        Circle().fill(Color.red).frame(width: 6, height: 6).offset(x: -3, y: 3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func iconToggle(_ symbol: String, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 24)
                .foregroundStyle(on ? .white : Palette.dim)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func moduleView(_ m: Module) -> some View {
        switch m {
        case .home: HomePanel(music: model.music)
        case .music: MusicPanel(music: model.music)
        case .calendar: CalendarPanel(calendar: model.calendar)
        case .timer: TimerPanel(timer: model.timer)
        case .notifications: NotificationsPanel(notes: model.notifications)
        case .terminal: TerminalPanel(store: model.terminal)
        case .agents: AgentsPanel(model: model, agents: model.agents)
        case .usage: UsagePanel(usage: model.usage)
        case .github: GitHubPanel(gh: model.github)
        case .servers: ServersPanel(servers: model.servers)
        case .snippets: SnippetsPanel(snippets: model.snippets, terminal: model.terminal) { model.tab = .terminal }
        case .scripts: ScriptsPanel(scripts: model.scripts)
        case .shelf: ShelfPanel(shelf: model.shelf)
        case .notes: NotesPanel(notes: model.notes)
        case .reminders: RemindersPanel(reminders: model.reminders)
        case .todo: TodoPanel(notes: model.notes)
        case .clipboard: ClipboardPanel(clipboard: model.clipboard)
        case .mirror: MirrorPanel()
        case .weather: WeatherPanel(weather: model.weather)
        case .performance: PerformancePanel(perf: model.perf, battery: model.battery)
        case .colors: ColorsPanel(colors: model.colors)
        }
    }
}
