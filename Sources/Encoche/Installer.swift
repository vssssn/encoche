import Foundation

/// Branche Encoche sur Claude Code, Cursor et Codex (hooks + serveur MCP), et l'en débranche.
/// Chaque fichier modifié est d'abord sauvegardé une fois en *.bak-encoche.
enum ConnectionsInstaller {
    private static let fm = FileManager.default
    private static var home: URL { fm.homeDirectoryForCurrentUser }
    static var hookDir: URL { home.appendingPathComponent(".claude/hooks/encoche") }
    private static let scripts = ["encoche_agent.py", "encoche_permission.py", "encoche_mcp.py", "encoche_hook.py"]

    static var isInstalled: Bool {
        fm.fileExists(atPath: hookDir.appendingPathComponent("encoche_agent.py").path)
    }

    /// Renvoie un résumé lisible de ce qui a été branché.
    @discardableResult
    static func install() throws -> [String] {
        var done: [String] = []
        try copyScripts()
        let agent = hookDir.appendingPathComponent("encoche_agent.py").path
        let perm = hookDir.appendingPathComponent("encoche_permission.py").path
        let mcp = hookDir.appendingPathComponent("encoche_mcp.py").path

        // Claude Code : hooks
        let settingsURL = home.appendingPathComponent(".claude/settings.json")
        var settings = readJSON(settingsURL) ?? [:]
        var hooks = removeEncoche(from: settings["hooks"] as? [String: Any] ?? [:])
        func add(_ event: String, _ command: String, timeout: Int, matcher: String? = nil) {
            var list = hooks[event] as? [[String: Any]] ?? []
            var group: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": timeout]]]
            if let matcher { group["matcher"] = matcher }
            list.append(group)
            hooks[event] = list
        }
        let a = "python3 \"\(agent)\""
        add("PermissionRequest", "python3 \"\(perm)\"", timeout: 70, matcher: "*")
        for e in ["SessionStart", "UserPromptSubmit", "Notification", "Stop", "SessionEnd"] { add(e, a, timeout: 10) }
        add("PreToolUse", a, timeout: 5, matcher: "*")
        settings["hooks"] = hooks
        try writeJSON(settings, to: settingsURL)
        done.append("Claude Code (hooks)")

        // Claude Code : serveur MCP
        let claudeJSON = home.appendingPathComponent(".claude.json")
        if var j = readJSON(claudeJSON) {
            var servers = j["mcpServers"] as? [String: Any] ?? [:]
            servers["encoche"] = ["type": "stdio", "command": "python3", "args": [mcp], "env": [String: String]()]
            j["mcpServers"] = servers
            try writeJSON(j, to: claudeJSON)
            done.append("Claude Code (MCP)")
        }

        // Cursor
        let cursor = home.appendingPathComponent(".cursor")
        if fm.fileExists(atPath: cursor.path) {
            let mcpURL = cursor.appendingPathComponent("mcp.json")
            var m = readJSON(mcpURL) ?? [:]
            var servers = m["mcpServers"] as? [String: Any] ?? [:]
            servers["encoche"] = ["command": "python3", "args": [mcp]]
            m["mcpServers"] = servers
            try writeJSON(m, to: mcpURL)

            let hooksURL = cursor.appendingPathComponent("hooks.json")
            var h = readJSON(hooksURL) ?? ["version": 1]
            var hk = removeEncoche(from: h["hooks"] as? [String: Any] ?? [:])
            var stop = hk["stop"] as? [[String: Any]] ?? []
            stop.append(["command": "python3 \"\(agent)\" --cursor"])
            hk["stop"] = stop
            h["hooks"] = hk
            try writeJSON(h, to: hooksURL)
            done.append("Cursor")
        }

        // Codex (MCP seulement)
        let codex = home.appendingPathComponent(".codex/config.toml")
        if fm.fileExists(atPath: codex.deletingLastPathComponent().path) {
            var toml = (try? String(contentsOf: codex, encoding: .utf8)) ?? ""
            if !toml.contains("[mcp_servers.encoche]") {
                backup(codex)
                toml += "\n[mcp_servers.encoche]\ncommand = \"python3\"\nargs = [\"\(mcp)\"]\n"
                try toml.write(to: codex, atomically: true, encoding: .utf8)
            }
            done.append("Codex")
        }
        return done
    }

    static func uninstall() throws {
        let settingsURL = home.appendingPathComponent(".claude/settings.json")
        if var s = readJSON(settingsURL) {
            s["hooks"] = removeEncoche(from: s["hooks"] as? [String: Any] ?? [:])
            try writeJSON(s, to: settingsURL)
        }
        let claudeJSON = home.appendingPathComponent(".claude.json")
        if var j = readJSON(claudeJSON), var servers = j["mcpServers"] as? [String: Any], servers["encoche"] != nil {
            servers["encoche"] = nil
            j["mcpServers"] = servers
            try writeJSON(j, to: claudeJSON)
        }
        let cursor = home.appendingPathComponent(".cursor")
        if var m = readJSON(cursor.appendingPathComponent("mcp.json")), var servers = m["mcpServers"] as? [String: Any] {
            servers["encoche"] = nil
            m["mcpServers"] = servers
            try writeJSON(m, to: cursor.appendingPathComponent("mcp.json"))
        }
        if var h = readJSON(cursor.appendingPathComponent("hooks.json")) {
            h["hooks"] = removeEncoche(from: h["hooks"] as? [String: Any] ?? [:])
            try writeJSON(h, to: cursor.appendingPathComponent("hooks.json"))
        }
        let codex = home.appendingPathComponent(".codex/config.toml")
        if let toml = try? String(contentsOf: codex, encoding: .utf8), let r = toml.range(of: "[mcp_servers.encoche]") {
            var rest = toml[r.upperBound...]
            let end = rest.range(of: "\n[")?.lowerBound ?? rest.endIndex
            rest = rest[end...]
            try (String(toml[..<r.lowerBound]) + rest).write(to: codex, atomically: true, encoding: .utf8)
        }
        try? fm.removeItem(at: hookDir)
    }

    // MARK: Outils

    private static func copyScripts() throws {
        try fm.createDirectory(at: hookDir, withIntermediateDirectories: true)
        guard let res = Bundle.main.resourceURL?.appendingPathComponent("hooks") else { return }
        for s in scripts {
            let src = res.appendingPathComponent(s), dst = hookDir.appendingPathComponent(s)
            guard fm.fileExists(atPath: src.path) else { continue }
            try? fm.removeItem(at: dst)
            try fm.copyItem(at: src, to: dst)
        }
    }

    /// Retire toute entrée de hook qui appelle un script Encoche.
    private static func removeEncoche(from hooks: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (event, value) in hooks {
            guard let list = value as? [[String: Any]] else { out[event] = value; continue }
            let kept: [[String: Any]] = list.compactMap { group in
                if let cmd = group["command"] as? String { return cmd.contains("hooks/encoche/") ? nil : group }
                guard let inner = group["hooks"] as? [[String: Any]] else { return group }
                let f = inner.filter { !(($0["command"] as? String) ?? "").contains("hooks/encoche/") }
                if f.isEmpty { return nil }
                var g = group
                g["hooks"] = f
                return g
            }
            if !kept.isEmpty { out[event] = kept }
        }
        return out
    }

    private static func readJSON(_ url: URL) -> [String: Any]? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    private static func writeJSON(_ j: [String: Any], to url: URL) throws {
        backup(url)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let d = try JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .withoutEscapingSlashes])
        try d.write(to: url, options: .atomic)
    }

    private static func backup(_ url: URL) {
        let b = url.appendingPathExtension("bak-encoche")
        if fm.fileExists(atPath: url.path) && !fm.fileExists(atPath: b.path) { try? fm.copyItem(at: url, to: b) }
    }
}
