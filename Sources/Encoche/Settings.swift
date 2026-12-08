import AppKit
import ServiceManagement
import SwiftUI

/// Réglages persistés (UserDefaults).
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    @Published var modules: [String] { didSet { d.set(modules, forKey: "modules") } }
    @Published var islands: [String] { didSet { d.set(islands, forKey: "islands") } }
    @Published var fullChargeLevel: Int { didSet { d.set(fullChargeLevel, forKey: "fullChargeLevel") } }
    @Published var accent: String { didSet { d.set(accent, forKey: "accent") } }
    @Published var panelSize: String { didSet { d.set(panelSize, forKey: "panelSize") } }
    @Published var hideInFullscreen: Bool { didSet { d.set(hideInFullscreen, forKey: "hideInFullscreen") } }
    @Published var weatherCity: String { didSet { d.set(weatherCity, forKey: "weatherCity") } }
    @Published var clocks: [String] { didSet { d.set(clocks, forKey: "clocks") } }
    @Published var batteryAlert: Bool { didSet { d.set(batteryAlert, forKey: "batteryAlert") } }
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    private init() {
        modules = d.stringArray(forKey: "modules") ?? Module.allCases.map(\.rawValue)
        islands = d.stringArray(forKey: "islands") ?? Island.allCases.map(\.rawValue)
        fullChargeLevel = d.object(forKey: "fullChargeLevel") as? Int ?? 100
        accent = d.string(forKey: "accent") ?? "orange"
        panelSize = d.string(forKey: "panelSize") ?? "regular"
        hideInFullscreen = d.object(forKey: "hideInFullscreen") as? Bool ?? true
        weatherCity = d.string(forKey: "weatherCity") ?? "Paris"
        clocks = d.stringArray(forKey: "clocks") ?? ["Europe/Paris", "America/New_York", "Asia/Tokyo"]
        batteryAlert = d.object(forKey: "batteryAlert") as? Bool ?? true
    }

    static let accents: [(id: String, name: String, color: Color)] = [
        ("orange", "Orange", .orange), ("blue", "Bleu", .blue), ("green", "Vert", .green),
        ("pink", "Rose", .pink), ("purple", "Violet", .purple), ("yellow", "Jaune", .yellow),
    ]

    var accentColor: Color { Self.accents.first { $0.id == accent }?.color ?? .orange }

    var visibleModules: [Module] {
        let list = Module.allCases.filter { modules.contains($0.rawValue) }
        return list.isEmpty ? [.home] : list
    }

    func island(_ i: Island) -> Bool { islands.contains(i.rawValue) }

    var openSize: CGSize {
        switch panelSize {
        case "compact": CGSize(width: 680, height: 290)
        case "large": CGSize(width: 820, height: 360)
        default: CGSize(width: 740, height: 320)
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Encoche login item: \(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Fenêtre « Studio »

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    let model: NotchModel
    init(model: NotchModel) { self.model = model }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Encoche · Réglages"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(settings: .shared, model: model))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: NotchModel
    @State private var newClock = ""
    @State private var connected = ConnectionsInstaller.isInstalled
    @State private var connectMessage: String?

    var body: some View {
        Form {
            ForEach(["Essentiels", "IA & code", "Fichiers & notes", "Mac & quotidien"], id: \.self) { group in
                Section(group) {
                    ForEach(Module.allCases.filter { $0.group == group }) { m in
                        Toggle(isOn: Binding(
                            get: { settings.modules.contains(m.rawValue) },
                            set: { on in
                                if on { settings.modules.append(m.rawValue) } else { settings.modules.removeAll { $0 == m.rawValue } }
                            })) {
                            HStack(spacing: 10) {
                                Image(systemName: m.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                                    .frame(width: 24, height: 24).background(RoundedRectangle(cornerRadius: 6).fill(m.tint))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(m.label)
                                    Text(m.summary).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Section("Îlots") {
                ForEach(Island.allCases) { i in
                    Toggle(isOn: Binding(
                        get: { settings.islands.contains(i.rawValue) },
                        set: { on in
                            if on { settings.islands.append(i.rawValue) } else { settings.islands.removeAll { $0 == i.rawValue } }
                        })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Label(i.label, systemImage: i.symbol)
                            Text(i.summary).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Stepper("Charge complète à \(settings.fullChargeLevel) %", value: $settings.fullChargeLevel, in: 50...100, step: 5)
            }
            Section("Limites Claude") {
                Text("Encoche lit tes vraies limites (session de 5 h, semaine) sur claude.ai. Connecte-toi une fois, la session reste enregistrée dans Encoche.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(ClaudeWeb.shared.connected ? "Reconnecter Claude" : "Se connecter à Claude") { ClaudeWeb.shared.showLogin() }
                    if ClaudeWeb.shared.connected { Button("Déconnecter") { ClaudeWeb.shared.logout() } }
                }
            }
            Section("Apparence") {
                Picker("Couleur d'accent", selection: $settings.accent) {
                    ForEach(AppSettings.accents, id: \.id) { a in
                        Label(a.name, systemImage: "circle.fill").foregroundStyle(a.color).tag(a.id)
                    }
                }
                Picker("Taille du panneau", selection: $settings.panelSize) {
                    Text("Compacte").tag("compact")
                    Text("Normale").tag("regular")
                    Text("Grande").tag("large")
                }
                .pickerStyle(.segmented)
                Toggle("Masquer en plein écran (réapparaît au survol)", isOn: $settings.hideInFullscreen)
            }
            Section("Agents IA") {
                Text("Relie Encoche à Claude Code, Cursor et Codex : demandes d'autorisation dans l'encoche, agents en cours, fin de tâche. Tes réglages sont sauvegardés avant (*.bak-encoche).")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(connected ? "Réinstaller les connexions" : "Installer les connexions") {
                        do {
                            let list = try ConnectionsInstaller.install()
                            connectMessage = "Branché : " + list.joined(separator: ", ") + ". Relance tes sessions d'agent."
                        } catch { connectMessage = "Échec : \(error.localizedDescription)" }
                        connected = ConnectionsInstaller.isInstalled
                    }
                    if connected {
                        Button("Retirer") {
                            do { try ConnectionsInstaller.uninstall(); connectMessage = "Connexions retirées." }
                            catch { connectMessage = "Échec : \(error.localizedDescription)" }
                            connected = ConnectionsInstaller.isInstalled
                        }
                    }
                }
                if let m = connectMessage { Text(m).font(.caption).foregroundStyle(.secondary) }
                LabeledContent("Règles « Toujours autoriser »", value: "\(model.rules.count)")
                if !model.rules.isEmpty {
                    ForEach(model.rules, id: \.self) { rule in
                        HStack {
                            Text(rule.replacingOccurrences(of: "|", with: " · "))
                                .font(.system(size: 11, design: .monospaced)).lineLimit(1)
                            Spacer()
                            Button(role: .destructive) { model.rules.removeAll { $0 == rule } } label: {
                                Image(systemName: "trash")
                            }.buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section("Météo & horloges") {
                TextField("Ville", text: $settings.weatherCity)
                    .onSubmit { model.weather.refresh(force: true) }
                ForEach(settings.clocks, id: \.self) { id in
                    HStack {
                        Text(id)
                        Spacer()
                        Button { settings.clocks.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("Fuseau (ex. America/Los_Angeles)", text: $newClock)
                    Button("Ajouter") {
                        if TimeZone(identifier: newClock) != nil { settings.clocks.append(newClock); newClock = "" }
                    }
                }
            }
            Section("Système") {
                Toggle("Alerte quand la batterie est chargée", isOn: $settings.batteryAlert)
                Toggle("Ouvrir Encoche au démarrage du Mac", isOn: Binding(
                    get: { settings.launchAtLogin }, set: { settings.setLaunchAtLogin($0) }))
                LabeledContent("API locale", value: "127.0.0.1:\(NotifyServer.defaultPort)")
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, minHeight: 560)
    }
}
