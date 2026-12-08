import AppKit
import EventKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Étagère

struct FileTile: View {
    let url: URL
    var size: CGFloat = 54
    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: size, height: size)
            Text(url.lastPathComponent).font(.system(size: 10)).lineLimit(1).truncationMode(.middle).frame(width: size + 26)
        }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
    }
}

struct ShelfPanel: View {
    @ObservedObject var shelf: ShelfService
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 8) {
            ModuleCard(padding: 12) {
                if shelf.files.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "tray.and.arrow.down").font(.system(size: 26)).foregroundStyle(Theme.faint)
                        Text("Dépose des fichiers ici").font(.system(size: 12, weight: .semibold))
                        Text("ou colle-les avec ⌘V").font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 14) {
                            ForEach(shelf.files, id: \.self) { u in
                                FileTile(url: u, size: 62)
                                    .contextMenu {
                                        Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                                        if Converter.canConvert(u) {
                                            Menu("Convertir en…") {
                                                ForEach(Converter.formats, id: \.self) { f in
                                                    Button(f.uppercased()) { if let out = Converter.convert(u, to: f) { shelf.add([out]) } }
                                                }
                                            }
                                        }
                                        Divider()
                                        Button("Retirer de l'étagère") { shelf.files.removeAll { $0 == u } }
                                    }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .scrollIndicators(.never)
                    .frame(maxHeight: .infinity)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(targeted ? Color.accentColor : .clear, lineWidth: 2))
            .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in
                        if let url { DispatchQueue.main.async { MainActor.assumeIsolated { shelf.add([url]) } } }
                    }
                }
                return true
            }
            HStack(spacing: 6) {
                Text("\(shelf.files.count) fichier\(shelf.files.count > 1 ? "s" : "")").font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                Spacer()
                PillButton(title: "AirDrop", symbol: "dot.radiowaves.left.and.right") {
                    NSSharingService(named: .sendViaAirDrop)?.perform(withItems: shelf.files)
                }
                PillButton(title: "Partager", symbol: "square.and.arrow.up") {
                    if let s = NSSharingService(named: .composeEmail) { s.perform(withItems: shelf.files) }
                }
                PillButton(title: "Vider", symbol: "trash") { shelf.files = [] }
            }
            .disabled(shelf.files.isEmpty)
        }
        .background(PasteCatcher { urls in shelf.add(urls) })
    }
}

/// ⌘V sur l'étagère : ajoute les fichiers du presse-papiers.
struct PasteCatcher: NSViewRepresentable {
    var onPaste: ([URL]) -> Void
    final class V: NSView {
        var onPaste: (([URL]) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func performKeyEquivalent(with e: NSEvent) -> Bool {
            if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "v",
               let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
               !urls.isEmpty {
                onPaste?(urls); return true
            }
            return super.performKeyEquivalent(with: e)
        }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.onPaste = onPaste; return v }
    func updateNSView(_ v: V, context: Context) { v.onPaste = onPaste }
}

/// Conversion d'images et de PDF avec sips (inclus dans macOS).
enum Converter {
    static let formats = ["heic", "png", "jpeg", "tiff", "pdf"]
    static func canConvert(_ u: URL) -> Bool {
        ["heic", "png", "jpg", "jpeg", "tiff", "tif", "pdf", "gif", "bmp", "webp"].contains(u.pathExtension.lowercased())
    }
    static func convert(_ u: URL, to f: String) -> URL? {
        let ext = f == "jpeg" ? "jpg" : f
        let out = u.deletingPathExtension().appendingPathExtension(ext)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
        p.arguments = ["-s", "format", f, u.path, "--out", out.path]
        p.standardOutput = Pipe(); p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? out : nil
    }
}

// MARK: - Notes

struct NotesPanel: View {
    @ObservedObject var notes: NotesService

    var body: some View {
        VStack(spacing: 8) {
            ModuleCard(padding: 10) {
                TextEditor(text: $notes.note)
                    .font(.system(size: 12.5)).scrollContentBackground(.hidden)
            }
            HStack(spacing: 6) {
                let words = notes.note.split { $0.isWhitespace || $0.isNewline }.count
                Text("\(words) mot\(words > 1 ? "s" : "") · enregistré automatiquement").font(.system(size: 10)).foregroundStyle(Theme.faint)
                Spacer()
                IconButton(symbol: "doc.on.doc", help: "Copier") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(notes.note, forType: .string)
                }
                IconButton(symbol: "folder", help: "Exporter dans Documents") {
                    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Encoche - notes.txt")
                    try? notes.note.write(to: url, atomically: true, encoding: .utf8)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        }
    }
}

// MARK: - Rappels

struct RemindersPanel: View {
    @ObservedObject var reminders: RemindersService
    @State private var text = ""

    var body: some View {
        VStack(spacing: 8) {
            DarkField(placeholder: "Nouveau rappel pour aujourd'hui…", text: $text, leadingDot: .orange) {
                reminders.add(text); text = ""
            }
            ModuleCard(padding: 10) {
                if !reminders.authorized {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Encoche a besoin d'accéder à tes Rappels.").font(.system(size: 12)).foregroundStyle(Theme.dim)
                        PillButton(title: "Ouvrir les réglages", style: .primary) {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
                        }
                    }
                } else if reminders.items.isEmpty {
                    Text("Rien pour aujourd'hui.").font(.system(size: 12)).foregroundStyle(Theme.dim)
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(reminders.items, id: \.calendarItemIdentifier) { r in
                                let due = r.dueDateComponents?.date
                                let overdue = due.map { $0 < Calendar.current.startOfDay(for: Date()) } ?? false
                                HStack(spacing: 9) {
                                    Button { reminders.complete(r) } label: {
                                        Circle().stroke(Color(nsColor: r.calendar.color), lineWidth: 1.6).frame(width: 15, height: 15)
                                    }
                                    .buttonStyle(.plain)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(r.title ?? "").font(.system(size: 12)).lineLimit(1)
                                        HStack(spacing: 4) {
                                            Text(r.calendar.title)
                                            if let due, r.dueDateComponents?.hour != nil { Text("· " + due.formatted(date: .omitted, time: .shortened)) }
                                            if overdue { Text("· en retard").foregroundStyle(.red) }
                                        }
                                        .font(.system(size: 10)).foregroundStyle(Theme.dim)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
        }
        .onAppear { reminders.start() }
    }
}

// MARK: - To-Do

struct TodoPanel: View {
    @ObservedObject var notes: NotesService
    @State private var text = ""

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                DarkField(placeholder: "Nouvelle tâche…", text: $text, leadingDot: .blue) { notes.add(text); text = "" }
                PillButton(title: "Effacer les terminées") { withAnimation { notes.todos.removeAll { $0.done } } }
            }
            ModuleCard(padding: 10) {
                if notes.todos.isEmpty {
                    Text("Aucune tâche.").font(.system(size: 12)).foregroundStyle(Theme.dim)
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach($notes.todos) { $t in
                                HStack(spacing: 9) {
                                    Button { withAnimation { t.done.toggle() } } label: {
                                        Image(systemName: t.done ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 15)).foregroundStyle(t.done ? Color.blue : Theme.dim)
                                    }
                                    .buttonStyle(.plain)
                                    Text(t.text).font(.system(size: 12)).strikethrough(t.done).foregroundStyle(t.done ? Theme.faint : .white)
                                    Spacer()
                                    Button { notes.todos.removeAll { $0.id == t.id } } label: {
                                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.faint)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
        }
    }
}

// MARK: - Presse-papiers

struct ClipboardPanel: View {
    @ObservedObject var clipboard: ClipboardService
    @State private var query = ""

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                DarkField(placeholder: "Rechercher dans l'historique…", text: $query)
                PillButton(title: "Effacer") { clipboard.items = [] }
            }
            ModuleCard(padding: 8) {
                let list = query.isEmpty ? clipboard.items : clipboard.items.filter { $0.text.localizedCaseInsensitiveContains(query) }
                if list.isEmpty {
                    Text("Ce que tu copies apparaît ici. Les mots de passe sont ignorés.").font(.system(size: 12)).foregroundStyle(Theme.dim)
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(list) { item in
                                HStack(spacing: 9) {
                                    if let img = item.image {
                                        Image(nsImage: img).resizable().scaledToFill().frame(width: 26, height: 26).clipShape(RoundedRectangle(cornerRadius: 5))
                                    } else {
                                        Image(systemName: icon(item.text)).font(.system(size: 11)).foregroundStyle(Theme.dim)
                                            .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
                                    }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.text.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 11.5)).lineLimit(1)
                                        Text([item.app, relativeTime(item.date)].filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.system(size: 9.5)).foregroundStyle(Theme.faint)
                                    }
                                    Spacer()
                                    if clipboard.copiedID == item.id {
                                        Label("Copié", systemImage: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.green)
                                    }
                                }
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.001)))
                                .contentShape(Rectangle())
                                .onTapGesture { clipboard.copy(item) }
                            }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
        }
    }

    private func icon(_ s: String) -> String {
        if s.hasPrefix("http://") || s.hasPrefix("https://") { return "link" }
        if s.hasPrefix("#"), s.count == 7 { return "paintpalette" }
        if s.contains("{") || s.contains(";") || s.contains("$ ") { return "chevron.left.forwardslash.chevron.right" }
        return "text.alignleft"
    }
}
