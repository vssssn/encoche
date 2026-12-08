import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = NotchModel()
    var controller: NotchController!
    var server: NotifyServer?
    var statusItem: NSStatusItem!
    var palette: PaletteController!
    var settingsWindow: SettingsWindowController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = NotchController(model: model)
        controller.show()
        model.start()

        server = NotifyServer(port: NotifyServer.defaultPort) { [weak self] banner in
            self?.model.show(banner)
        }
        server?.onRequest = { [weak self] request, reply in
            self?.model.receive(request, reply: reply)
        }
        server?.onSession = { [weak self] j in
            let files = (j["files"] as? [[String: Any]])?.compactMap { f -> FileChange? in
                guard let path = f["path"] as? String else { return nil }
                return FileChange(path: path, added: f["added"] as? Int ?? 0, removed: f["removed"] as? Int ?? 0)
            }
            self?.model.agents.update(id: j["session_id"] as? String ?? "default",
                                      agent: (j["agent"] as? String ?? "claude").lowercased(),
                                      cwd: j["cwd"] as? String ?? "",
                                      state: j["state"] as? String ?? "working",
                                      message: j["message"] as? String ?? "",
                                      cost: (j["cost"] as? NSNumber)?.doubleValue,
                                      tokens: (j["tokens"] as? NSNumber)?.intValue,
                                      activity: j["activity"] as? String,
                                      files: files)
        }
        server?.onProgress = { [weak self] j in
            self?.model.agents.setProgress(task: j["task"] as? String ?? "Tâche",
                                           step: (j["step"] as? NSNumber)?.intValue ?? 0,
                                           total: (j["total"] as? NSNumber)?.intValue ?? 1)
        }
        server?.onDebug = { [weak self] q in
            guard let self else { return }
            NSLog("Encoche debug: \(q)")
            switch q["cmd"] {
            case "open":
                if let m = Module(rawValue: q["module"] ?? "") { self.model.tab = m }
                self.model.keepOpen = true
                self.model.setOpen(true)
            case "state":
                try? "tab=\(self.model.tab.rawValue) open=\(self.model.isOpen)".write(toFile: q["path"] ?? "/tmp/encoche-state.txt", atomically: true, encoding: .utf8)
            case "close":
                self.model.keepOpen = false
                self.model.setOpen(false)
            case "usage":
                let c = self.model.usage.claude
                let line = "plan=\(c.plan) session=\(c.session.map { "\($0.percent)" } ?? "nil") week=\(c.week.map { "\($0.percent)" } ?? "nil") err=\(c.error ?? "-") today=\(c.days.last?.cost ?? 0) codex=\(self.model.usage.codex.plan)/\(self.model.usage.codex.week?.percent ?? -1)"
                try? line.write(toFile: q["path"] ?? "/tmp/encoche-usage.txt", atomically: true, encoding: .utf8)
            case "snapshot":
                self.controller.snapshot(to: q["path"] ?? "/tmp/encoche.png")
            default: break
            }
        }
        do { try server?.start() } catch { NSLog("Encoche: serveur indisponible: \(error)") }

        palette = PaletteController(model: model)
        settingsWindow = SettingsWindowController(model: model)
        model.openSettings = { [weak self] in self?.settingsWindow.show() }
        setupStatusItem()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.controller.reposition() }
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled",
                                           accessibilityDescription: "Encoche")
        let menu = NSMenu()
        menu.addItem(withTitle: "Tester une bannière", action: #selector(testBanner), keyEquivalent: "t").target = self
        let pal = menu.addItem(withTitle: "Palette de commandes", action: #selector(openPalette), keyEquivalent: "k")
        pal.keyEquivalentModifierMask = [.option, .command]
        pal.target = self
        menu.addItem(withTitle: "Ouvrir l'encoche", action: #selector(openNotch), keyEquivalent: "o").target = self
        menu.addItem(withTitle: "Réglages…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        let info = NSMenuItem(title: "API : 127.0.0.1:\(NotifyServer.defaultPort)/notify", action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quitter Encoche", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func testBanner() {
        model.show(Banner(title: "Build terminé", message: "42 tests passés", source: "terminal", accent: "good"))
    }

    @objc private func openPalette() { palette.show() }
    @objc private func openSettings() { settingsWindow.show() }

    @objc private func openNotch() {
        model.setOpen(true, pinned: true)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
