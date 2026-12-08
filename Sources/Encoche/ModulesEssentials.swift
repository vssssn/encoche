import AppKit
import EventKit
import SwiftUI

// MARK: - Accueil : lecteur + morceaux récents

struct HomePanel: View {
    @ObservedObject var music: MusicService

    var body: some View {
        HStack(spacing: 8) {
            PlayerCard(music: music, spotifyAlbum: "")
            RecentTracksCard(music: music).frame(width: 290)
        }
    }
}

struct MusicPanel: View {
    @ObservedObject var music: MusicService
    var body: some View { PlayerCard(music: music, spotifyAlbum: "", large: true) }
}

/// Carte lecteur : fond flouté de la pochette, titre, artiste — album, progression, commandes.
struct PlayerCard: View {
    @ObservedObject var music: MusicService
    var spotifyAlbum: String
    var large = false

    var body: some View {
        Group { if music.hasTrack { content } else { empty } }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                Theme.card
                if let url = music.artworkURL {
                    // Le fond ne doit jamais imposer sa taille au panneau.
                    Color.clear.overlay {
                        AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { Color.clear }
                    }
                    .blur(radius: 40).opacity(0.55)
                    .clipped()
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.cardStroke))
    }

    private var content: some View {
        HStack(spacing: 14) {
            Artwork(url: music.artworkURL, size: large ? 150 : 118, radius: 12)
                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Circle().fill(music.player == "Spotify" ? Color.green : Color.pink).frame(width: 6, height: 6)
                    Text(music.player == "Music" ? "Musique" : (music.player ?? "")).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.dim)
                }
                Text(music.title).font(.system(size: large ? 18 : 16, weight: .bold)).lineLimit(1)
                let album = music.album.isEmpty ? spotifyAlbum : music.album
                Text(album.isEmpty ? music.artist : "\(music.artist) — \(album)")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim).lineLimit(1)
                Spacer(minLength: 4)
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    let pos = music.livePosition(at: ctx.date)
                    VStack(spacing: 4) {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.18))
                                Capsule().fill(Color.white)
                                    .frame(width: g.size.width * (music.duration > 0 ? min(1, pos / music.duration) : 0))
                            }
                        }
                        .frame(height: 4)
                        HStack {
                            Text(TimerService.format(pos))
                            Spacer()
                            Text("-" + TimerService.format(max(0, music.duration - pos)))
                        }
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit()).foregroundStyle(Theme.dim)
                    }
                }
                HStack(spacing: 26) {
                    control("backward.fill", 15) { music.send("previous track") }
                    control(music.isPlaying ? "pause.fill" : "play.fill", 22) { music.send("playpause") }
                    control("forward.fill", 15) { music.send("next track") }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(14)
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "music.note").font(.system(size: 26)).foregroundStyle(Theme.faint)
            Text("Rien en lecture").font(.system(size: 13, weight: .semibold))
            Button("Ouvrir Spotify") { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Spotify.app")) }
                .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(.green)
        }
    }

    private func control(_ s: String, _ size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: s).font(.system(size: size, weight: .semibold)).frame(width: 34, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Morceaux écoutés récemment : clic pour les relancer (Spotify, sans compte développeur).
struct RecentTracksCard: View {
    @ObservedObject var music: MusicService

    var body: some View {
        let list = Array(music.history.filter { !($0.title == music.title && $0.artist == music.artist) }.prefix(20))
        ModuleCard(padding: 11) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(title: "Écoutés récemment", count: list.isEmpty ? nil : list.count)
                if list.isEmpty {
                    Spacer()
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 20)).foregroundStyle(Theme.faint)
                    Text("Les morceaux que tu écoutes s'afficheront ici.")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(list) { t in
                                Button { music.play(t) } label: {
                                    HStack(spacing: 8) {
                                        Artwork(url: t.art, size: 30, radius: 5)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(t.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                            Text(t.artist).font(.system(size: 10)).foregroundStyle(Theme.dim).lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        Text(relativeTime(t.date)).font(.system(size: 9.5).monospacedDigit()).foregroundStyle(Theme.faint)
                                        Image(systemName: "play.fill").font(.system(size: 9)).foregroundStyle(Theme.dim)
                                    }
                                    .padding(.horizontal, 5).padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(t.player != "Spotify")
                                .help("Rejouer ce morceau")
                            }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
        }
    }
}

// MARK: - Agenda

struct CalendarPanel: View {
    @ObservedObject var calendar: CalendarService

    var body: some View {
        HStack(spacing: 8) {
            nextCard.frame(width: 270)
            listCard
        }
        .onAppear { calendar.refresh() }
    }

    private var nextCard: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.27, blue: 0.95), Color(red: 0.75, green: 0.3, blue: 0.75)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            if let e = calendar.next {
                TimelineView(.periodic(from: .now, by: 20)) { ctx in
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Prochaine réunion", systemImage: "video.fill").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                        Text(e.title ?? "Sans titre").font(.system(size: 16, weight: .bold)).lineLimit(2)
                        Text(dayLabel(e.startDate) + " · " + range(e)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
                        Spacer(minLength: 2)
                        Text(countdown(e, ctx.date)).font(.system(size: 28, weight: .bold, design: .rounded))
                        if let url = CalendarService.joinURL(for: e) {
                            PillButton(title: "Rejoindre sur \(CalendarService.platform(for: url))", symbol: "video.fill", style: .white) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    .padding(14)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Prochaine réunion", systemImage: "video.fill").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                    Spacer()
                    Text(calendar.authorized ? "Rien de prévu" : "Accès à l'agenda").font(.system(size: 16, weight: .bold))
                    if !calendar.authorized {
                        PillButton(title: "Autoriser", style: .white) { calendar.openSettings() }
                    } else {
                        Text("Aucune réunion dans les prochaines heures.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
                    }
                }
                .padding(14)
            }
        }
    }

    private var listCard: some View {
        ModuleCard(padding: 11) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(title: "Agendas", count: calendar.calendars.count)
                ScrollView(.horizontal) {
                    HStack(spacing: 5) {
                        ForEach(calendar.calendars, id: \.calendarIdentifier) { c in
                            let on = !calendar.hidden.contains(c.calendarIdentifier)
                            Button {
                                if on { calendar.hidden.insert(c.calendarIdentifier) } else { calendar.hidden.remove(c.calendarIdentifier) }
                            } label: {
                                HStack(spacing: 4) {
                                    Circle().fill(Color(nsColor: c.color)).frame(width: 7, height: 7)
                                    Text(c.title).font(.system(size: 10, weight: .medium)).lineLimit(1)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(on ? Color.white.opacity(0.12) : Color.clear))
                                .overlay(Capsule().stroke(Color.white.opacity(on ? 0 : 0.15)))
                                .foregroundStyle(on ? .white : Theme.faint)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.never)
                ScrollView {
                    VStack(spacing: 5) {
                        if calendar.today.isEmpty {
                            Text("Rien d'autre aujourd'hui.").font(.system(size: 11)).foregroundStyle(Theme.dim)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(calendar.today, id: \.eventIdentifier) { e in
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: e.calendar.color)).frame(width: 3, height: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(e.title ?? "Sans titre").font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                    Text(e.isAllDay ? "Toute la journée" : range(e)).font(.system(size: 10)).foregroundStyle(Theme.dim)
                                }
                                Spacer()
                                if let url = CalendarService.joinURL(for: e) {
                                    Button { NSWorkspace.shared.open(url) } label: {
                                        Image(systemName: "video.fill").font(.system(size: 9)).foregroundStyle(.black)
                                            .frame(width: 22, height: 22).background(Circle().fill(Color.green))
                                    }
                                    .buttonStyle(.plain).help("Rejoindre")
                                }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }

    private func range(_ e: EKEvent) -> String {
        e.startDate.formatted(date: .omitted, time: .shortened) + " – " + e.endDate.formatted(date: .omitted, time: .shortened)
    }

    private func dayLabel(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? "Aujourd'hui" : Calendar.current.isDateInTomorrow(d) ? "Demain" : d.formatted(.dateTime.weekday(.wide))
    }

    private func countdown(_ e: EKEvent, _ now: Date) -> String {
        if e.startDate <= now { return "En cours" }
        let m = Int(e.startDate.timeIntervalSince(now) / 60)
        if m < 1 { return "Maintenant" }
        if m < 60 { return "dans \(m) min" }
        return "dans \(m / 60) h \(String(format: "%02d", m % 60))"
    }
}

// MARK: - Minuteur

struct TimerPanel: View {
    @ObservedObject var timer: TimerService
    @ObservedObject private var settings = AppSettings.shared
    @State private var custom = 20

    var body: some View {
        let accent = settings.accentColor
        HStack(spacing: 8) {
            ModuleCard(padding: 14) {
                VStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.1), lineWidth: 7)
                        Circle().trim(from: 0, to: timer.isActive ? max(0.001, 1 - timer.progress) : 1)
                            .stroke(accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.25), value: timer.remaining)
                        VStack(spacing: 0) {
                            Text(TimerService.format(timer.remaining))
                                .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                            Text(timer.label).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.dim)
                        }
                    }
                    .frame(width: 128, height: 128)
                    HStack(spacing: 6) {
                        PillButton(title: timer.isRunning ? "Pause" : "Démarrer", symbol: timer.isRunning ? "pause.fill" : "play.fill",
                                   style: .accent(accent)) { timer.toggle() }
                        PillButton(title: "+1 min") { timer.add(minutes: 1) }
                        PillButton(title: "+5 min") { timer.add(minutes: 5) }
                        PillButton(title: "Arrêter", symbol: "stop.fill") { timer.stop() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ModuleCard(padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(title: "Minuteur")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                        ForEach([(1, "1 min"), (3, "3 min"), (5, "5 min"), (10, "10 min"), (15, "15 min"), (30, "30 min"), (60, "1 h")], id: \.0) { m, l in
                            Button { timer.set(minutes: m); timer.start() } label: {
                                Text(l).font(.system(size: 11, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack(spacing: 6) {
                        Text("\(custom) min").font(.system(size: 12, weight: .semibold).monospacedDigit()).frame(width: 56, alignment: .leading)
                        IconButton(symbol: "minus") { custom = max(1, custom - 1) }
                        IconButton(symbol: "plus") { custom = min(600, custom + 1) }
                        Spacer()
                        PillButton(title: "Lancer", symbol: "play.fill", style: .accent(accent)) { timer.set(minutes: custom); timer.start() }
                    }
                    Divider().overlay(Color.white.opacity(0.08))
                    SectionLabel(title: "Pomodoro")
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Focus 25 min").font(.system(size: 12, weight: .semibold))
                            Text("\(timer.pomodoroDone) terminé\(timer.pomodoroDone > 1 ? "s" : "") aujourd'hui")
                                .font(.system(size: 10)).foregroundStyle(Theme.dim)
                        }
                        Spacer()
                        HStack(spacing: 3) {
                            ForEach(0..<4, id: \.self) { i in
                                Circle().fill(i < timer.pomodoroDone % 5 ? accent : Color.white.opacity(0.15)).frame(width: 7, height: 7)
                            }
                        }
                        PillButton(title: timer.pomodoro ? "En cours" : "Démarrer", style: timer.pomodoro ? .normal : .accent(accent)) {
                            timer.startPomodoro()
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Notifications

struct NotificationsPanel: View {
    @ObservedObject var notes: NotificationsService

    var body: some View {
        ModuleCard(padding: 11) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionLabel(title: "Notifications", count: notes.items.count)
                    Spacer()
                    if !notes.items.isEmpty { PillButton(title: "Tout marquer comme lu") { notes.markRead() } }
                }
                if notes.needsAccess {
                    Spacer()
                    Text("Encoche a besoin de l'accès complet au disque pour lire les notifications du Mac.")
                        .font(.system(size: 12)).foregroundStyle(Theme.dim)
                    PillButton(title: "Ouvrir les réglages", symbol: "lock.open", style: .primary) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                    Spacer()
                } else {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(notes.items) { n in
                                HStack(alignment: .top, spacing: 9) {
                                    AppIcon(bundle: n.bundle, size: 26)
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack {
                                            Text(n.title.isEmpty ? appName(n.bundle) : n.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                            Spacer()
                                            Text(relativeTime(n.date)).font(.system(size: 9.5)).foregroundStyle(Theme.faint)
                                            if n.date > notes.seenUntil { Circle().fill(Color.blue).frame(width: 6, height: 6) }
                                        }
                                        Text(n.body).font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(2)
                                    }
                                }
                                .padding(7)
                                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.row))
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: n.bundle) { NSWorkspace.shared.open(u) }
                                }
                            }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
        }
        .onAppear { notes.refresh() }
    }

    private func appName(_ b: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: b).map { FileManager.default.displayName(atPath: $0.path) } ?? b
    }
}

struct AppIcon: View {
    var bundle: String
    var size: CGFloat
    var body: some View {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.1)).frame(width: size, height: size)
                .overlay(Image(systemName: "app.fill").font(.system(size: size * 0.45)).foregroundStyle(Theme.faint))
        }
    }
}
