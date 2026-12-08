import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - Raccourci global (Carbon, sans permission d'accessibilité)

final class HotKey {
    nonisolated(unsafe) private static var handler: (() -> Void)?
    private var ref: EventHotKeyRef?

    init(keyCode: Int, modifiers: Int, handler: @escaping () -> Void) {
        HotKey.handler = handler
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.handler?() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x454E_4348), id: 1)  // "ENCH"
        RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref)
    }
}

// MARK: - Éléments de la palette

struct PaletteItem: Identifiable {
    let id: String
    var title: String
    var subtitle: String = ""
    var symbol: String
    var color: Color = .white
    var keywords: String = ""
    var run: @MainActor () -> Void
}

@MainActor
enum PaletteEngine {
    static func items(for raw: String, model: NotchModel) -> [PaletteItem] {
        let query = raw.trimmingCharacters(in: .whitespaces)
        let q = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        var parsed: [PaletteItem] = []

        // Demandes d'agents en attente : toujours en tête.
        for r in model.requests {
            parsed.append(PaletteItem(id: "allow-\(r.id)", title: "Autoriser : \(r.source.capitalized) · \(r.tool)",
                                      subtitle: r.detail, symbol: "checkmark.circle.fill", color: .green) {
                model.answer(r.id, "allow")
            })
            parsed.append(PaletteItem(id: "deny-\(r.id)", title: "Refuser : \(r.source.capitalized) · \(r.tool)",
                                      subtitle: r.detail, symbol: "xmark.circle.fill", color: .red) {
                model.answer(r.id, "deny")
            })
        }

        // « timer 25 » / « minuteur 10 »
        let words = q.split(separator: " ")
        if words.count == 2, ["timer", "minuteur", "focus"].contains(String(words[0])), let m = Int(words[1]), m > 0, m <= 600 {
            parsed.append(PaletteItem(id: "timer-n", title: "Minuteur de \(m) min", subtitle: "Démarre tout de suite",
                                      symbol: "timer", color: .orange) {
                model.timer.set(minutes: m); model.timer.start()
            })
        }

        // « $ commande » : lancée en arrière-plan, résultat en bannière.
        if query.hasPrefix("$") {
            let cmd = query.dropFirst().trimmingCharacters(in: .whitespaces)
            if !cmd.isEmpty {
                parsed.append(PaletteItem(id: "shell", title: "Exécuter : \(cmd)", subtitle: "Dans zsh, dossier personnel",
                                          symbol: "terminal.fill", color: .gray) {
                    Shell.run(cmd, model: model)
                })
            }
        }

        // « kill 3000 » : arrête ce qui écoute sur ce port.
        if words.count == 2, words[0] == "kill", let port = Int(words[1]), port > 0, port < 65536 {
            parsed.append(PaletteItem(id: "kill", title: "Arrêter le serveur sur le port \(port)",
                                      symbol: "stop.circle.fill", color: .red) {
                Shell.run("lsof -ti tcp:\(port) -sTCP:LISTEN | xargs kill", model: model, label: "Port \(port) libéré")
            })
        }

        var all = parsed + baseItems(model) + ClipboardTools.items(model: model)
        if !q.isEmpty {
            all = all.filter { item in
                parsed.contains { $0.id == item.id } ||
                (item.title + " " + item.keywords).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).contains(q)
            }
        }
        return all
    }

    private static func baseItems(_ model: NotchModel) -> [PaletteItem] {
        var items: [PaletteItem] = Module.allCases.map { tab in
            PaletteItem(id: "tab-\(tab.rawValue)", title: "Ouvrir : \(tab.label)", symbol: tab.symbol, color: .blue,
                        keywords: "module encoche") {
                model.tab = tab
                model.setOpen(true, pinned: true)
            }
        }
        let m = model.music
        if m.player != nil {
            items.append(PaletteItem(id: "play", title: m.isPlaying ? "Mettre en pause" : "Lecture",
                                     subtitle: m.title, symbol: m.isPlaying ? "pause.fill" : "play.fill", color: .pink,
                                     keywords: "musique play pause spotify") { m.send("playpause") })
            items.append(PaletteItem(id: "next", title: "Morceau suivant", symbol: "forward.fill", color: .pink,
                                     keywords: "musique next") { m.send("next track") })
            items.append(PaletteItem(id: "prev", title: "Morceau précédent", symbol: "backward.fill", color: .pink,
                                     keywords: "musique previous") { m.send("previous track") })
        }
        let t = model.timer
        items.append(PaletteItem(id: "timer-toggle", title: t.isRunning ? "Mettre le minuteur en pause" : "Démarrer le minuteur",
                                 subtitle: TimerService.format(t.remaining), symbol: "timer", color: .orange,
                                 keywords: "focus pomodoro timer") { t.toggle() })
        if t.isActive {
            items.append(PaletteItem(id: "timer-reset", title: "Réinitialiser le minuteur", symbol: "arrow.counterclockwise",
                                     color: .orange, keywords: "timer") { t.reset() })
        }
        if let e = model.calendar.next, let url = CalendarService.joinURL(for: e) {
            items.append(PaletteItem(id: "join", title: "Rejoindre : \(e.title ?? "réunion")",
                                     subtitle: CalendarService.platform(for: url), symbol: "video.fill", color: .green,
                                     keywords: "meet zoom teams reunion") { NSWorkspace.shared.open(url) })
        }
        if !model.rules.isEmpty {
            items.append(PaletteItem(id: "rules", title: "Effacer les règles « Toujours autoriser »",
                                     subtitle: "\(model.rules.count) règle(s)", symbol: "trash", color: .red,
                                     keywords: "agents permissions") { model.rules = [] })
        }
        return items
    }
}

// MARK: - Shell

@MainActor
enum Shell {
    static func run(_ command: String, model: NotchModel, label: String? = nil) {
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lc", command]
            p.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            var status: Int32 = -1
            var output = ""
            do {
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                status = p.terminationStatus
                output = String(decoding: data, as: UTF8.self)
            } catch {
                output = error.localizedDescription
            }
            let last = output.split(separator: "\n").last.map(String.init) ?? ""
            let ok = status == 0
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    model.show(Banner(title: ok ? (label ?? "✓ \(command)") : "✗ \(command) · code \(status)",
                                      message: last, source: "terminal", accent: ok ? "good" : "critical"))
                }
            }
        }
    }
}

// MARK: - Outils du presse-papiers

@MainActor
enum ClipboardTools {
    static func items(model: NotchModel) -> [PaletteItem] {
        guard let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, text.count < 200_000 else { return [] }
        let preview = String(text.prefix(60))
        var items: [PaletteItem] = []

        func copy(_ result: String, _ title: String) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(result, forType: .string)
            model.show(Banner(title: title, message: String(result.prefix(80)), source: "system", accent: "good",
                              symbol: "doc.on.clipboard"))
        }

        // JSON
        if let data = text.data(using: .utf8), (text.hasPrefix("{") || text.hasPrefix("[")),
           let obj = try? JSONSerialization.jsonObject(with: data),
           let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            items.append(PaletteItem(id: "clip-json", title: "Presse-papiers : formater le JSON", subtitle: preview,
                                     symbol: "curlybraces", color: .yellow, keywords: "clipboard json") {
                copy(String(decoding: pretty, as: UTF8.self), "JSON formaté et copié")
            })
        }

        // JWT
        let parts = text.split(separator: ".")
        if text.hasPrefix("eyJ"), parts.count == 3,
           let header = base64URL(String(parts[0])), let payload = base64URL(String(parts[1])) {
            items.append(PaletteItem(id: "clip-jwt", title: "Presse-papiers : décoder le JWT", subtitle: preview,
                                     symbol: "key.fill", color: .purple, keywords: "clipboard jwt token") {
                copy(prettyJSON(header) + "\n" + prettyJSON(payload), "JWT décodé et copié")
            })
        }

        // Timestamp Unix (secondes ou millisecondes)
        if text.allSatisfy(\.isNumber), text.count == 10 || text.count == 13, let n = Double(text) {
            let date = Date(timeIntervalSince1970: text.count == 13 ? n / 1000 : n)
            let human = date.formatted(date: .complete, time: .standard)
            items.append(PaletteItem(id: "clip-ts", title: "Presse-papiers : timestamp → date", subtitle: human,
                                     symbol: "clock.fill", color: .teal, keywords: "clipboard timestamp unix date") {
                copy(ISO8601DateFormatter().string(from: date), "Date ISO copiée")
            })
        }

        // Base64
        if text.count >= 8, text.count % 4 == 0, !text.contains(" "),
           let data = Data(base64Encoded: text), let decoded = String(data: data, encoding: .utf8),
           decoded.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) || $0 == "\n" || $0 == "\t" }) {
            items.append(PaletteItem(id: "clip-b64d", title: "Presse-papiers : décoder le Base64", subtitle: String(decoded.prefix(60)),
                                     symbol: "lock.open.fill", color: .mint, keywords: "clipboard base64 decode") {
                copy(decoded, "Base64 décodé et copié")
            })
        } else if text.count < 10_000 {
            items.append(PaletteItem(id: "clip-b64e", title: "Presse-papiers : encoder en Base64", subtitle: preview,
                                     symbol: "lock.fill", color: .mint, keywords: "clipboard base64 encode") {
                copy(Data(text.utf8).base64EncodedString(), "Base64 copié")
            })
        }
        return items
    }

    private static func base64URL(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }

    private static func prettyJSON(_ data: Data) -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let out = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        else { return String(decoding: data, as: UTF8.self) }
        return String(decoding: out, as: UTF8.self)
    }
}

// MARK: - Fenêtre de la palette

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class PaletteController: NSObject, NSWindowDelegate {
    let model: NotchModel
    private var panel: KeyPanel?
    private var hotKey: HotKey?

    init(model: NotchModel) {
        self.model = model
        super.init()
        // ⌥⌘K
        hotKey = HotKey(keyCode: kVK_ANSI_K, modifiers: optionKey | cmdKey) { [weak self] in
            MainActor.assumeIsolated { self?.toggle() }
        }
    }

    func toggle() {
        if let panel, panel.isVisible { hide() } else { show() }
    }

    func show() {
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 420),
                         styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                         backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isMovableByWindowBackground = false
        p.delegate = self
        p.contentView = NSHostingView(rootView: PaletteView(model: model) { [weak self] in self?.hide() })

        let screen = NSScreen.main ?? NSScreen.screens[0]
        let f = screen.visibleFrame
        p.setFrameOrigin(NSPoint(x: f.midX - 310, y: f.maxY - f.height * 0.22 - 420))
        p.makeKeyAndOrderFront(nil)
        panel = p
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    func windowDidResignKey(_ notification: Notification) { hide() }
}

struct PaletteView: View {
    @ObservedObject var model: NotchModel
    var close: () -> Void

    @State private var query = ""
    @State private var selection = 0
    @FocusState private var focused: Bool

    var body: some View {
        let items = PaletteEngine.items(for: query, model: model)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Un module, « timer 25 », « $ npm test », « kill 3000 »…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($focused)
                    .onSubmit { run(items) }
                Text("esc").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.4)))
            }
            .padding(16)
            Divider().opacity(0.4)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            row(item, selected: i == selection)
                                .id(i)
                                .onTapGesture { selection = i; run(items) }
                        }
                        if items.isEmpty {
                            Text("Aucun résultat").foregroundStyle(.secondary).padding(30)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: selection) { _, s in proxy.scrollTo(s) }
            }
        }
        .frame(width: 620, height: 420)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.12)))
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selection = 0 }
        .onKeyPress(.downArrow) { selection = min(selection + 1, max(items.count - 1, 0)); return .handled }
        .onKeyPress(.upArrow) { selection = max(selection - 1, 0); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
    }

    private func run(_ items: [PaletteItem]) {
        guard items.indices.contains(selection) else { return }
        let item = items[selection]
        close()
        item.run()
    }

    private func row(_ item: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(item.color)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(item.color.opacity(0.18)))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if selected { Text("↵").foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? Color.accentColor.opacity(0.25) : .clear))
        .contentShape(Rectangle())
    }
}
