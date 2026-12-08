import AppKit
import SwiftUI

/// Module « Agents IA » : à valider, en cours, terminés récemment.
struct AgentsPanel: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var agents: AgentsService

    var body: some View {
        let working = agents.sorted.filter { $0.state == .working || $0.state == .waiting }
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 8) {
                approvalCard
                    .frame(maxHeight: model.requests.isEmpty ? 70 : .infinity)
                progressCard(working)
            }
            .frame(maxWidth: .infinity)
            finishedCard.frame(width: 230)
        }
    }

    // MARK: À valider

    private var approvalCard: some View {
        ModuleCard(padding: 11) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(title: "À valider", count: model.requests.count)
                if let r = model.requests.first {
                    let color = Palette.color(source: r.source, accent: nil)
                    HStack(spacing: 8) {
                        agentIcon(r.source)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title(for: r)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                Text("\(r.project) · \(elapsed(since: r.date, now: ctx.date))")
                                    .font(.system(size: 10)).foregroundStyle(Theme.dim)
                            }
                        }
                        Spacer()
                    }
                    if !r.detail.isEmpty {
                        Text((r.tool == "Bash" ? "$ " : "") + r.detail)
                            .font(.system(size: 10.5, design: .monospaced)).lineLimit(2)
                            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
                    }
                    HStack(spacing: 6) {
                        if r.isQuestion {
                            ForEach(r.options, id: \.self) { o in
                                PillButton(title: o, style: .normal) { model.answer(r.id, o) }
                            }
                        } else {
                            PillButton(title: "Répondre dans le terminal", symbol: "terminal") { model.answer(r.id, "terminal") }
                            Spacer()
                            PillButton(title: "Refuser", symbol: "xmark", style: .normal) { model.answer(r.id, "deny") }
                            PillButton(title: "Autoriser", symbol: "checkmark", style: .accent(color == .gray ? .green : .green)) {
                                model.answer(r.id, "allow")
                            }
                        }
                    }
                } else {
                    Text("Rien à valider. Les demandes de Claude Code arrivent ici.")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
            }
        }
    }

    // MARK: En cours

    private func progressCard(_ list: [AgentSession]) -> some View {
        ModuleCard(padding: 11) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(title: "En cours", count: list.count)
                if list.isEmpty {
                    Text("Aucun agent ne travaille.").font(.system(size: 11)).foregroundStyle(Theme.dim)
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(list) { s in workingRow(s) }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
        }
    }

    private func workingRow(_ s: AgentSession) -> some View {
        HStack(spacing: 9) {
            agentIcon(s.agent)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(s.agent.capitalized).font(.system(size: 11.5, weight: .semibold))
                    Text("· \(s.project)").font(.system(size: 11.5)).foregroundStyle(Theme.dim)
                    if s.state == .waiting {
                        Text("attend").font(.system(size: 9, weight: .bold)).foregroundStyle(.orange)
                            .padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(Color.orange.opacity(0.2)))
                    }
                }
                Text(s.activity.isEmpty ? (s.message.isEmpty ? "Réfléchit…" : s.message) : s.activity)
                    .font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(clock(ctx.date.timeIntervalSince(s.started)))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                }
                Text("≈ \(String(format: "$%.2f", s.cost)) · \(formatTokens(s.tokens))")
                    .font(.system(size: 9.5).monospacedDigit()).foregroundStyle(Theme.faint)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.row))
        .contentShape(Rectangle())
        .onTapGesture { if !s.cwd.isEmpty { AgentsService.openProject(s.cwd) } }
    }

    // MARK: Terminés récemment

    private var finishedCard: some View {
        ModuleCard(padding: 11) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(title: "Terminés récemment")
                if agents.finished.isEmpty {
                    Text("Les tâches finies s'affichent ici avec leurs fichiers modifiés.")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(agents.finished) { s in
                            let add = s.files.reduce(0) { $0 + $1.added }, del = s.files.reduce(0) { $0 + $1.removed }
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 12))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(s.agent.capitalized) · \(s.project)").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                    HStack(spacing: 4) {
                                        if !s.files.isEmpty {
                                            Text("+\(add)").foregroundStyle(.green)
                                            Text("−\(del)").foregroundStyle(.red)
                                            Text("· \(s.files.count) fichier\(s.files.count > 1 ? "s" : "")")
                                        }
                                        Text(relativeTime(s.updated))
                                    }
                                    .font(.system(size: 9.5).monospacedDigit()).foregroundStyle(Theme.dim)
                                }
                                Spacer(minLength: 0)
                                if !s.files.isEmpty && !s.cwd.isEmpty {
                                    IconButton(symbol: "plus.forwardslash.minus", size: 10, help: "Voir le diff") {
                                        AgentsService.openDiff(s.cwd)
                                    }
                                }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }

    // MARK: Briques

    private func agentIcon(_ source: String) -> some View {
        let color = Palette.color(source: source, accent: nil)
        let logo: BrandLogo? = source == "claude" ? .claude : source == "codex" ? .openai : source == "cursor" ? .cursor : nil
        return Group {
            if let logo {
                LogoView(logo: logo, size: 14, color: source == "claude" ? color : .white)
            } else {
                Image(systemName: Palette.symbol(source: source)).font(.system(size: 11, weight: .bold)).foregroundStyle(color)
            }
        }
        .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7).fill(color.opacity(0.2)))
    }

    private func title(for r: AgentRequest) -> String {
        if r.isQuestion { return r.message.isEmpty ? "\(r.source.capitalized) te pose une question" : r.message }
        let what: String = switch r.tool {
        case "Bash": "utiliser le terminal"
        case "Edit", "MultiEdit": "modifier un fichier"
        case "Write": "créer un fichier"
        case "WebFetch": "ouvrir une page web"
        case "Read": "lire un fichier"
        default: "utiliser \(r.tool)"
        }
        return "\(r.source.capitalized) veut \(what)"
    }

    private func elapsed(since d: Date, now: Date) -> String {
        let s = Int(now.timeIntervalSince(d))
        return s < 60 ? "il y a \(s) s" : "il y a \(s / 60) min"
    }

    private func clock(_ t: TimeInterval) -> String {
        let s = Int(max(0, t))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
