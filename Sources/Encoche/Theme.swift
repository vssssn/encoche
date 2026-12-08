import SwiftUI

/// Les 21 modules du panneau ouvert.
enum Module: String, CaseIterable, Identifiable, Codable {
    // Essentiels
    case home, music, calendar, timer, notifications
    // IA & code
    case terminal, agents, usage, github, servers, snippets, scripts
    // Fichiers & notes
    case shelf, notes, reminders, todo, clipboard
    // Mac & quotidien
    case mirror, weather, performance, colors

    var id: String { rawValue }

    var label: String {
        switch self {
        case .home: "Accueil"
        case .music: "Musique"
        case .calendar: "Agenda"
        case .timer: "Minuteur"
        case .notifications: "Notifications"
        case .terminal: "Terminal"
        case .agents: "Agents IA"
        case .usage: "Usage IA"
        case .github: "GitHub"
        case .servers: "Serveurs"
        case .snippets: "Snippets"
        case .scripts: "Scripts"
        case .shelf: "Étagère"
        case .notes: "Notes"
        case .reminders: "Rappels"
        case .todo: "To-Do"
        case .clipboard: "Presse-papiers"
        case .mirror: "Miroir"
        case .weather: "Météo & horloges"
        case .performance: "Performances"
        case .colors: "Couleurs"
        }
    }

    var symbol: String {
        switch self {
        case .home: "square.grid.2x2.fill"
        case .music: "music.note"
        case .calendar: "calendar"
        case .timer: "timer"
        case .notifications: "bell"
        case .terminal: "apple.terminal.fill"
        case .agents: "sparkle"
        case .usage: "gauge.with.dots.needle.33percent"
        case .github: "chevron.left.forwardslash.chevron.right"
        case .servers: "server.rack"
        case .snippets: "curlybraces"
        case .scripts: "chevron.left.slash.chevron.right"
        case .shelf: "tray.full.fill"
        case .notes: "note.text"
        case .reminders: "checklist"
        case .todo: "checkmark.circle"
        case .clipboard: "doc.on.clipboard"
        case .mirror: "camera.fill"
        case .weather: "cloud.sun.fill"
        case .performance: "cpu"
        case .colors: "eyedropper"
        }
    }

    /// Couleur de l'icône dans les Réglages (comme le Studio).
    var tint: Color {
        switch self {
        case .home: .blue
        case .music: .pink
        case .calendar: .red
        case .timer: .orange
        case .notifications: .red
        case .terminal: Color(white: 0.25)
        case .agents: .purple
        case .usage: .green
        case .github: Color(white: 0.2)
        case .servers: .gray
        case .snippets: .indigo
        case .scripts: .cyan
        case .shelf: .teal
        case .notes: .yellow
        case .reminders: .orange
        case .todo: .blue
        case .clipboard: .brown
        case .mirror: .gray
        case .weather: .cyan
        case .performance: .green
        case .colors: .pink
        }
    }

    var group: String {
        switch self {
        case .home, .music, .calendar, .timer, .notifications: "Essentiels"
        case .terminal, .agents, .usage, .github, .servers, .snippets, .scripts: "IA & code"
        case .shelf, .notes, .reminders, .todo, .clipboard: "Fichiers & notes"
        case .mirror, .weather, .performance, .colors: "Mac & quotidien"
        }
    }

    var summary: String {
        switch self {
        case .home: "La musique en cours et la file d'attente Spotify, côte à côte."
        case .music: "Pochette, lecture/pause, morceau suivant et progression pour Spotify et Musique."
        case .calendar: "Tes prochaines réunions, un compte à rebours et un bouton Rejoindre (Meet, Zoom, Teams)."
        case .timer: "Minuteur et Pomodoro, avec le temps restant affiché à côté de l'encoche."
        case .notifications: "Les notifications du Mac au même endroit. Nécessite l'accès complet au disque."
        case .terminal: "Plusieurs shells, hôtes SSH et commandes favorites en un clic."
        case .agents: "Les agents en cours, et leurs demandes à valider depuis l'encoche."
        case .usage: "Les vrais quotas de Claude, Codex et Cursor, plus le coût API estimé du jour et de la semaine."
        case .github: "Tes PR, les revues demandées et les workflows GitHub Actions."
        case .servers: "Les serveurs qui écoutent sur un port, à ouvrir ou arrêter en un clic."
        case .snippets: "Bouts de code, prompts et commandes à copier en un clic."
        case .scripts: "Tes propres widgets : n'importe quelle commande shell, texte ou JSON, rafraîchie toute seule."
        case .shelf: "Dépose des fichiers sur l'encoche, garde-les sous la main et envoie-les par AirDrop."
        case .notes: "Un bloc-notes toujours à portée, enregistré automatiquement."
        case .reminders: "Les Rappels Apple du jour, à cocher ou ajouter en une ligne."
        case .todo: "Une liste de tâches simple, enregistrée sur ce Mac."
        case .clipboard: "Historique du presse-papiers avec recherche (mots de passe ignorés)."
        case .mirror: "Un aperçu de la caméra avant un appel vidéo."
        case .weather: "La météo actuelle, les prochaines heures et des horloges du monde."
        case .performance: "CPU, GPU, mémoire, réseau et disque en direct, avec petits graphiques."
        case .colors: "Une pipette pour toute couleur à l'écran, copiée en hex, RGB, HSL ou SwiftUI."
        }
    }

    /// Modules placés à droite de la barre .
    static let rightGroup: [Module] = [.terminal, .agents, .usage]
}

/// Îlots : petites pastilles qui apparaissent sur l'encoche fermée.
enum Island: String, CaseIterable, Identifiable, Codable {
    case cameraMic, mute, sound, battery, fullCharge, downloads, screenshots, converter, calls, messages, focus
    var id: String { rawValue }
    var label: String {
        switch self {
        case .cameraMic: "Caméra & micro"
        case .mute: "Sourdine"
        case .sound: "Sortie audio"
        case .battery: "Batterie"
        case .fullCharge: "Charge complète"
        case .downloads: "Téléchargements"
        case .screenshots: "Captures d'écran"
        case .converter: "Convertisseur"
        case .calls: "Appels"
        case .messages: "Messages"
        case .focus: "Concentration"
        }
    }
    var symbol: String {
        switch self {
        case .cameraMic: "video.fill"
        case .mute: "mic.slash.fill"
        case .sound: "speaker.wave.2.fill"
        case .battery: "battery.75"
        case .fullCharge: "battery.100.bolt"
        case .downloads: "arrow.down.circle.fill"
        case .screenshots: "camera.viewfinder"
        case .converter: "arrow.triangle.2.circlepath"
        case .calls: "phone.fill"
        case .messages: "message.fill"
        case .focus: "moon.fill"
        }
    }
    var summary: String {
        switch self {
        case .cameraMic: "S'allume dès qu'une app utilise la caméra ou le micro. Vert pour la caméra, orange pour le micro."
        case .mute: "Le bouton micro de l'encoche coupe l'entrée elle-même, pour toutes les apps de visio."
        case .sound: "Haut-parleurs, AirPods ou écran, depuis le bouton haut-parleur de l'encoche."
        case .battery: "Charge et état de charge sur l'encoche, à la place de la grosse alerte batterie faible."
        case .fullCharge: "Une pastille quand la batterie atteint le niveau choisi, pour débrancher."
        case .downloads: "Apparaît quand un fichier arrive dans Téléchargements. Afficher dans le Finder depuis la pastille."
        case .screenshots: "Chaque capture attend sur l'encoche. Glisse-la dans une discussion ou un document."
        case .converter: "Clic droit sur une image ou un PDF de l'étagère : convertir en HEIC, PNG, JPEG, TIFF ou PDF."
        case .calls: "Les appels FaceTime, Zoom, Teams et WhatsApp avec leur propre chrono, séparé de la musique."
        case .messages: "Messages et SMS entrants, avec réponse depuis l'encoche. Nécessite l'accès complet au disque."
        case .focus: "Une pastille quand le mode Concentration change."
        }
    }
}

// MARK: - Styles

enum Theme {
    static let card = Color(white: 0.115)
    static let cardStroke = Color.white.opacity(0.06)
    static let row = Color.white.opacity(0.06)
    static let dim = Color.white.opacity(0.5)
    static let faint = Color.white.opacity(0.32)
}

struct ModuleCard<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.cardStroke))
    }
}

/// En-tête de section en petites capitales grises (« CALENDARS 4 »).
struct SectionLabel: View {
    var title: String
    var count: Int? = nil
    var body: some View {
        HStack(spacing: 5) {
            Text(title.uppercased()).font(.system(size: 9, weight: .semibold)).kerning(0.6)
            if let count {
                Text("\(count)").font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            }
        }
        .foregroundStyle(Theme.dim)
    }
}

struct PillButton: View {
    var title: String
    var symbol: String? = nil
    var style: Style = .normal
    var action: () -> Void

    enum Style { case normal, primary, white, danger, accent(Color) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
                Text(title).font(.system(size: 11, weight: .semibold))
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(bg))
            .foregroundStyle(fg)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var bg: Color {
        switch style {
        case .normal: Color.white.opacity(0.1)
        case .primary: .blue
        case .white: .white
        case .danger: .red
        case .accent(let c): c
        }
    }
    private var fg: Color {
        switch style {
        case .white: .black
        default: .white
        }
    }
}

struct IconButton: View {
    var symbol: String
    var size: CGFloat = 11
    var help: String = ""
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
                .frame(width: 24, height: 24).contentShape(Rectangle())
                .foregroundStyle(Theme.dim)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Champ de recherche / saisie sombre arrondi.
struct DarkField: View {
    var placeholder: String
    @Binding var text: String
    var symbol: String? = "magnifyingglass"
    var leadingDot: Color? = nil
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            if let leadingDot {
                Image(systemName: "plus.circle.fill").foregroundStyle(leadingDot).font(.system(size: 14))
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(Theme.dim)
            }
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain).font(.system(size: 12))
                .onSubmit(onSubmit)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
    }
}

func relativeTime(_ date: Date, now: Date = Date()) -> String {
    let s = Int(now.timeIntervalSince(date))
    if s < 45 { return "à l'instant" }
    if s < 3600 { return "il y a \(max(1, s / 60)) min" }
    if s < 86400 { return "il y a \(s / 3600) h" }
    return "il y a \(s / 86400) j"
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let s = Int(max(0, seconds))
    if s >= 86400 { return "\(s / 86400) j \((s % 86400) / 3600) h" }
    if s >= 3600 { return "\(s / 3600) h \(String(format: "%02d", (s % 3600) / 60))" }
    return "\(s / 60) min"
}

func formatTokens(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
    if n >= 1_000 { return "\(n / 1000)K" }
    return "\(n)"
}
