import AppKit
import SwiftTerm
import SwiftUI

struct TermTab: Identifiable {
    let id = UUID()
    var title: String
    var symbol: String
    let view: LocalProcessTerminalView
}

/// Les shells vivent ici : changer de module ne les tue pas.
@MainActor
final class TerminalStore: NSObject, ObservableObject, LocalProcessTerminalViewDelegate {
    @Published var tabs: [TermTab] = []
    @Published var selected: UUID?

    static let commands: [(String, String)] = [
        ("git status", "git status"), ("git pull", "git pull"), ("npm run dev", "npm run dev"),
        ("Claude Code", "claude"), ("Codex", "codex"), ("Ports ouverts", "lsof -nP -iTCP -sTCP:LISTEN"),
        ("Vider le DNS", "sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder"),
    ]

    var current: TermTab? { tabs.first { $0.id == selected } ?? tabs.first }

    func ensure() { if tabs.isEmpty { open(title: "zsh", symbol: "terminal", command: nil) } }

    func open(title: String, symbol: String, command: String?) {
        let v = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 600, height: 220))
        v.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        v.nativeBackgroundColor = NSColor(white: 0.07, alpha: 1)
        v.nativeForegroundColor = NSColor(white: 0.92, alpha: 1)
        v.processDelegate = self
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env.append("LANG=fr_FR.UTF-8")
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        FileManager.default.changeCurrentDirectoryPath(home)
        if let command {
            v.startProcess(executable: shell, args: ["-l", "-i", "-c", command + "; exec \(shell) -l"], environment: env, execName: "-zsh")
        } else {
            v.startProcess(executable: shell, args: ["-l"], environment: env, execName: "-zsh")
        }
        let tab = TermTab(title: title, symbol: symbol, view: v)
        tabs.append(tab)
        selected = tab.id
    }

    func close(_ id: UUID) {
        guard let t = tabs.first(where: { $0.id == id }) else { return }
        t.view.send(txt: "\u{03}exit\r")   // Ctrl-C puis exit : le shell se ferme
        tabs.removeAll { $0.id == id }
        if selected == id { selected = tabs.last?.id }
    }

    func run(_ command: String) {
        ensure()
        current?.view.send(txt: command + "\r")
    }

    /// Hôtes de ~/.ssh/config.
    static func sshHosts() -> [String] {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2, parts[0].lowercased() == "host" else { return nil }
            let h = String(parts[1])
            return h.contains("*") ? nil : h
        }
    }

    // MARK: Délégué SwiftTerm

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        let ref = ObjectIdentifier(source)
        Task { @MainActor in
            if let t = self.tabs.first(where: { ObjectIdentifier($0.view) == ref }) {
                self.tabs.removeAll { $0.id == t.id }
                if self.selected == t.id { self.selected = self.tabs.last?.id }
            }
        }
    }
}

/// Héberge la vue du terminal courant et lui donne le focus clavier.
struct TermHost: NSViewRepresentable {
    let view: LocalProcessTerminalView

    func makeNSView(context: Context) -> NSView {
        let c = NSView()
        attach(to: c)
        return c
    }

    func updateNSView(_ c: NSView, context: Context) {
        if view.superview !== c { attach(to: c) }
    }

    private func attach(to c: NSView) {
        c.subviews.forEach { $0.removeFromSuperview() }
        view.frame = c.bounds
        view.autoresizingMask = [.width, .height]
        c.addSubview(view)
        DispatchQueue.main.async {
            c.window?.makeKey()
            c.window?.makeFirstResponder(view)
        }
    }
}

struct TerminalPanel: View {
    @ObservedObject var store: TerminalStore

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(store.tabs) { t in
                    let on = t.id == store.current?.id
                    HStack(spacing: 5) {
                        Image(systemName: t.symbol).font(.system(size: 9, weight: .semibold))
                        Text(t.title).font(.system(size: 11, weight: .medium))
                        Button { store.close(t.id) } label: { Image(systemName: "xmark").font(.system(size: 7, weight: .bold)) }
                            .buttonStyle(.plain).foregroundStyle(Theme.faint)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(on ? Color.white.opacity(0.14) : Color.clear))
                    .foregroundStyle(on ? .white : Theme.dim)
                    .contentShape(Capsule())
                    .onTapGesture { store.selected = t.id }
                }
                Menu {
                    Button("zsh") { store.open(title: "zsh", symbol: "terminal", command: nil) }
                    Button("claude") { store.open(title: "claude", symbol: "sparkle", command: "claude") }
                    Button("codex") { store.open(title: "codex", symbol: "chevron.left.forwardslash.chevron.right", command: "codex") }
                    let hosts = TerminalStore.sshHosts()
                    if !hosts.isEmpty {
                        Divider()
                        ForEach(hosts, id: \.self) { h in
                            Button("ssh \(h)") { store.open(title: h, symbol: "network", command: "ssh \(h)") }
                        }
                    }
                } label: {
                    Image(systemName: "plus").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 20)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                Spacer()
                Menu {
                    ForEach(TerminalStore.commands, id: \.0) { c in
                        Button(c.0) { store.run(c.1) }
                    }
                } label: {
                    Label("Commandes", systemImage: "bolt.fill").font(.system(size: 11, weight: .medium))
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.07))
                if let t = store.current {
                    TermHost(view: t.view).id(t.id).padding(8)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.cardStroke))
        }
        .onAppear { store.ensure() }
    }
}
