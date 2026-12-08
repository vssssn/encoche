import AppKit
import SwiftUI

// MARK: - GitHub

struct GitHubPanel: View {
    @ObservedObject var gh: GitHubService
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                segment("Pull requests", 0)
                segment("Actions", 1)
                Spacer()
                IconButton(symbol: "arrow.clockwise", size: 10, help: "Actualiser") { gh.refresh() }
            }
            if let e = gh.error {
                ModuleCard { Text(e).font(.system(size: 12)).foregroundStyle(Theme.dim) }
            } else if tab == 0 {
                HStack(alignment: .top, spacing: 8) {
                    prCard("Mes PR", gh.mine, mine: true)
                    prCard("À relire", gh.review, mine: false)
                }
            } else {
                runsCard
            }
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                HStack {
                    Text("@\(gh.login.isEmpty ? "…" : gh.login)" + (gh.updated.map { " · mis à jour " + relativeTime($0, now: ctx.date) } ?? ""))
                    Spacer()
                }
                .font(.system(size: 9.5)).foregroundStyle(Theme.faint)
            }
        }
        .onAppear { gh.start() }
    }

    private func segment(_ t: String, _ i: Int) -> some View {
        Button { tab = i } label: {
            Text(t).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(tab == i ? Color.white.opacity(0.14) : .clear))
                .foregroundStyle(tab == i ? .white : Theme.dim)
        }
        .buttonStyle(.plain)
    }

    private func prCard(_ title: String, _ list: [PRItem], mine: Bool) -> some View {
        ModuleCard(padding: 11) {
            VStack(alignment: .leading, spacing: 7) {
                SectionLabel(title: title, count: list.count)
                if list.isEmpty {
                    Text(mine ? "Aucune PR ouverte." : "Rien à relire.").font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(list) { p in
                            HStack(alignment: .top, spacing: 8) {
                                Circle().fill(dot(p)).frame(width: 7, height: 7).padding(.top, 4)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                    HStack(spacing: 4) {
                                        if !mine && !p.author.isEmpty { Text("@\(p.author) ·") }
                                        Text("\(p.repo.split(separator: "/").last ?? "") #\(p.number) · \(relativeTime(p.updated))")
                                    }
                                    .font(.system(size: 10)).foregroundStyle(Theme.dim).lineLimit(1)
                                }
                                Spacer(minLength: 2)
                                if p.draft { badge("Brouillon", .gray) }
                                if p.review == "APPROVED" { badge("Approuvée", .green) }
                                if p.review == "CHANGES_REQUESTED" { badge("Changements", .orange) }
                                if p.conflict { badge("Conflit", .red) }
                            }
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.row))
                            .contentShape(Rectangle())
                            .onTapGesture { if let u = URL(string: p.url) { NSWorkspace.shared.open(u) } }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }

    private var runsCard: some View {
        ModuleCard(padding: 11) {
            VStack(alignment: .leading, spacing: 7) {
                SectionLabel(title: "Workflows récents", count: gh.runs.count)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(gh.runs) { r in
                            HStack(spacing: 8) {
                                Image(systemName: runSymbol(r)).foregroundStyle(runColor(r)).font(.system(size: 12))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(r.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                    Text("\(r.repo.split(separator: "/").last ?? "") · \(r.branch) · \(relativeTime(r.updated))")
                                        .font(.system(size: 10)).foregroundStyle(Theme.dim).lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.row))
                            .contentShape(Rectangle())
                            .onTapGesture { if let u = URL(string: r.url) { NSWorkspace.shared.open(u) } }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }

    private func dot(_ p: PRItem) -> Color {
        switch p.checks {
        case "SUCCESS": .green
        case "FAILURE", "ERROR": .red
        case "PENDING", "EXPECTED": .yellow
        default: p.draft ? .gray : .blue
        }
    }

    private func runSymbol(_ r: RunItem) -> String {
        if r.status != "completed" { return "clock.fill" }
        return r.conclusion == "success" ? "checkmark.circle.fill" : r.conclusion == "failure" ? "xmark.circle.fill" : "minus.circle.fill"
    }

    private func runColor(_ r: RunItem) -> Color {
        if r.status != "completed" { return .yellow }
        return r.conclusion == "success" ? .green : r.conclusion == "failure" ? .red : .gray
    }

    private func badge(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 9, weight: .bold)).foregroundStyle(c)
            .padding(.horizontal, 5).padding(.vertical, 2).background(Capsule().fill(c.opacity(0.18)))
    }
}

// MARK: - Serveurs

struct ServersPanel: View {
    @ObservedObject var servers: ServersService
    @State private var confirm: String?

    var body: some View {
        VStack(spacing: 8) {
            ModuleCard(padding: 11) {
                VStack(alignment: .leading, spacing: 7) {
                    SectionLabel(title: "Ports à l'écoute", count: servers.servers.count)
                    if servers.servers.isEmpty {
                        Text("Aucun serveur local lancé par toi.").font(.system(size: 11)).foregroundStyle(Theme.dim)
                    }
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(servers.servers) { s in row(s) }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
            HStack {
                Text("Actualisé toutes les 5 s · seuls tes processus sont affichés")
                Spacer()
            }
            .font(.system(size: 9.5)).foregroundStyle(Theme.faint)
        }
        .onAppear { servers.start() }
        .onDisappear { servers.stop() }
    }

    private func row(_ s: ServerItem) -> some View {
        let url = "http://localhost:\(s.port)"
        let name = s.folder.isEmpty ? s.command : (s.folder as NSString).lastPathComponent
        return HStack(spacing: 10) {
            Text(":\(s.port)").font(.system(size: 13, weight: .bold, design: .monospaced)).frame(width: 62, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                Text("\(s.command) · PID \(s.pid)").font(.system(size: 10)).foregroundStyle(Theme.dim)
            }
            Spacer()
            IconButton(symbol: "safari", help: "Ouvrir") { NSWorkspace.shared.open(URL(string: url)!) }
            IconButton(symbol: "doc.on.doc", help: "Copier l'URL") {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url, forType: .string)
            }
            if !s.folder.isEmpty {
                IconButton(symbol: "folder", help: "Ouvrir le dossier") { NSWorkspace.shared.open(URL(fileURLWithPath: s.folder)) }
            }
            if confirm == s.id {
                PillButton(title: "Confirmer", style: .danger) { servers.kill(s); confirm = nil }
            } else {
                PillButton(title: "Arrêter") {
                    confirm = s.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if confirm == s.id { confirm = nil } }
                }
            }
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.row))
    }
}

// MARK: - Snippets

struct SnippetsPanel: View {
    @ObservedObject var snippets: SnippetsService
    var terminal: TerminalStore
    var onRunInTerminal: () -> Void
    @State private var query = ""
    @State private var editing: Snippet?
    @State private var copied: UUID?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                DarkField(placeholder: "Rechercher un snippet…", text: $query)
                PillButton(title: "Nouveau", symbol: "plus", style: .primary) {
                    let s = Snippet(title: "Nouveau snippet", content: "")
                    snippets.items.insert(s, at: 0)
                    editing = s
                }
            }
            if let e = editing { editor(e) } else { grid }
        }
    }

    private var filtered: [Snippet] {
        query.isEmpty ? snippets.items : snippets.items.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.content.localizedCaseInsensitiveContains(query)
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(filtered) { s in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(s.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Menu {
                                Button("Modifier") { editing = s }
                                Button("Dupliquer") { snippets.items.append(Snippet(title: s.title + " (copie)", content: s.content)) }
                                Divider()
                                Button("Supprimer", role: .destructive) { snippets.items.removeAll { $0.id == s.id } }
                            } label: { Image(systemName: "ellipsis").font(.system(size: 11)) }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                        Text(s.content).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.dim).lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 6) {
                            PillButton(title: copied == s.id ? "Copié" : "Copier", symbol: copied == s.id ? "checkmark" : "doc.on.doc") {
                                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s.content, forType: .string)
                                copied = s.id
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copied == s.id { copied = nil } }
                            }
                            PillButton(title: "Lancer dans le terminal", symbol: "play.fill") {
                                onRunInTerminal()
                                terminal.run(s.content)
                            }
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.cardStroke))
                }
            }
        }
        .scrollIndicators(.never)
    }

    private func editor(_ e: Snippet) -> some View {
        let idx = snippets.items.firstIndex { $0.id == e.id }
        return ModuleCard(padding: 10) {
            if let idx {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Titre", text: $snippets.items[idx].title).textFieldStyle(.plain).font(.system(size: 13, weight: .semibold))
                    TextEditor(text: $snippets.items[idx].content)
                        .font(.system(size: 11, design: .monospaced)).scrollContentBackground(.hidden)
                        .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.3)))
                    HStack { Spacer(); PillButton(title: "Terminé", style: .primary) { editing = nil } }
                }
            }
        }
    }
}

// MARK: - Scripts

struct ScriptsPanel: View {
    @ObservedObject var scripts: ScriptsService
    @State private var adding = false
    @State private var newTitle = ""
    @State private var newCommand = ""

    var body: some View {
        VStack(spacing: 8) {
            if adding {
                ModuleCard(padding: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel(title: "Nouveau widget")
                        DarkField(placeholder: "Titre", text: $newTitle, symbol: "textformat")
                        DarkField(placeholder: "Commande (texte, ou JSON {value, subtitle, progress, color})", text: $newCommand, symbol: "terminal")
                        HStack {
                            Spacer()
                            PillButton(title: "Annuler") { adding = false }
                            PillButton(title: "Ajouter", style: .primary) {
                                guard !newCommand.isEmpty else { return }
                                let w = ScriptWidget(title: newTitle.isEmpty ? "Script" : newTitle, symbol: "terminal", command: newCommand)
                                scripts.widgets.append(w); scripts.run(w)
                                newTitle = ""; newCommand = ""; adding = false
                            }
                        }
                    }
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(scripts.widgets) { w in tile(w) }
                    }
                }
                .scrollIndicators(.never)
                HStack {
                    Text("Ta propre commande shell, en texte ou JSON, rafraîchie toute seule.")
                    Spacer()
                    Button { adding = true } label: { Label("Ajouter", systemImage: "plus") }.buttonStyle(.plain)
                }
                .font(.system(size: 9.5)).foregroundStyle(Theme.faint)
            }
        }
        .onAppear { scripts.start() }
    }

    private func tile(_ w: ScriptWidget) -> some View {
        let r = scripts.results[w.id] ?? ScriptResult()
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: w.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.dim)
                Text(w.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
                Spacer()
                Menu {
                    Button("Actualiser") { scripts.run(w) }
                    Button("Supprimer", role: .destructive) { scripts.widgets.removeAll { $0.id == w.id } }
                } label: { Image(systemName: "ellipsis").font(.system(size: 10)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            Text(r.value).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(r.color).lineLimit(1)
            Text(r.subtitle).font(.system(size: 10)).foregroundStyle(Theme.dim).lineLimit(1)
            if let p = r.progress {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.1))
                        Capsule().fill(r.color == .white ? .blue : r.color).frame(width: g.size.width * min(1, max(0, p)))
                    }
                }
                .frame(height: 4)
            }
            HStack {
                Text(r.date.map { relativeTime($0) } ?? "…").font(.system(size: 9)).foregroundStyle(Theme.faint)
                Spacer()
                Button { scripts.run(w) } label: { Image(systemName: "arrow.clockwise").font(.system(size: 9)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.faint)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.cardStroke))
    }
}
