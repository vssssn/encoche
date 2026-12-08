import Foundation
import Network

/// Mini serveur HTTP local : POST /notify → bannière dans l'encoche.
/// N'écoute que sur la boucle locale et exige l'en-tête X-Encoche
/// (une page web ne peut pas l'envoyer sans pré-vol CORS, qu'on ne valide jamais).
final class NotifyServer: @unchecked Sendable {
    static let defaultPort: UInt16 = 47830

    private let port: UInt16
    private let onBanner: @MainActor (Banner) -> Void
    var onRequest: (@MainActor (AgentRequest, ReplyOnce) -> Void)?
    /// /session et /progress : JSON brut transmis au fil principal.
    var onSession: (@MainActor ([String: Any]) -> Void)?
    var onProgress: (@MainActor ([String: Any]) -> Void)?
    /// Retour de la connexion Spotify (code, state).
    /// /debug?cmd=open&module=x | close | snapshot&path=… (tests locaux).
    var onDebug: (@MainActor ([String: String]) -> Void)?
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "encoche.server")

    init(port: UInt16, onBanner: @escaping @MainActor (Banner) -> Void) {
        self.port = port
        self.onBanner = onBanner
    }

    func start() throws {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        l.newConnectionHandler = { [weak self] conn in
            guard let self else { return }
            conn.start(queue: self.queue)
            self.receive(conn, buffer: Data())
        }
        l.start(queue: queue)
        listener = l
    }

    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let req = Request(buf) {
                self.handle(req, conn)
            } else if done || error != nil || buf.count > 256_000 {
                conn.cancel()
            } else {
                self.receive(conn, buffer: buf)
            }
        }
    }

    private func handle(_ req: Request, _ conn: NWConnection) {
        if req.method == "GET" && req.path == "/health" {
            return reply(conn, 200, #"{"ok":true,"app":"encoche"}"#)
        }
        // Outil de test, désactivé par défaut : `defaults write local.encoche.app debugAPI -bool true`.
        if req.path == "/debug" && req.headers["x-encoche"] != nil && UserDefaults.standard.bool(forKey: "debugAPI") {
            let q = Dictionary(req.query.split(separator: "&").compactMap { pair -> (String, String)? in
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                return kv.count == 2 ? (kv[0], kv[1].removingPercentEncoding ?? kv[1]) : nil
            }, uniquingKeysWith: { a, _ in a })
            let cb = onDebug
            let box = DebugBox(q)
            DispatchQueue.main.async { MainActor.assumeIsolated { cb?(box.q) } }
            return reply(conn, 200, cb == nil ? #"{"ok":false,"why":"no handler"}"# : #"{"ok":true}"#)
        }
        guard req.method == "POST", ["/notify", "/ask", "/session", "/progress"].contains(req.path) else {
            return reply(conn, 404, #"{"error":"not found"}"#)
        }
        guard req.headers["x-encoche"] != nil else {
            return reply(conn, 403, #"{"error":"missing X-Encoche header"}"#)
        }
        if req.path == "/ask" { return handleAsk(req, conn) }
        if req.path == "/session" || req.path == "/progress" {
            guard let json = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any] else {
                return reply(conn, 400, #"{"error":"invalid json"}"#)
            }
            let box = JSONBox(json)
            let cb = req.path == "/session" ? onSession : onProgress
            Task { @MainActor in cb?(box.value) }
            return reply(conn, 200, #"{"ok":true}"#)
        }

        var banner = Banner(title: "", message: "")
        if let json = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any] {
            func s(_ k: String) -> String? { (json[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
            banner.title = s("title") ?? "Notification"
            banner.message = s("message") ?? s("body") ?? s("subtitle") ?? ""
            banner.source = s("source")?.lowercased() ?? "custom"
            banner.accent = s("accent")?.lowercased()
            banner.symbol = s("symbol")
            // Seuls les liens web : une notification ne doit pas pouvoir lancer un fichier ou une app.
            banner.url = s("url").flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        } else {
            let text = String(decoding: req.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return reply(conn, 400, #"{"error":"empty body"}"#) }
            banner.title = String(text.prefix(140))
        }

        let deliver = onBanner
        let b = banner
        Task { @MainActor in deliver(b) }
        reply(conn, 200, #"{"ok":true}"#)
    }

    /// POST /ask : la connexion reste ouverte jusqu'à la réponse dans l'encoche.
    private func handleAsk(_ req: Request, _ conn: NWConnection) {
        guard let json = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any],
              let onRequest else {
            return reply(conn, 400, #"{"error":"invalid json"}"#)
        }
        func s(_ k: String) -> String { (json[k] as? String) ?? "" }
        let r = AgentRequest(source: s("source").isEmpty ? "claude" : s("source").lowercased(),
                             project: s("project"), tool: s("tool").isEmpty ? "Outil" : s("tool"),
                             detail: s("detail"), message: s("message"),
                             options: (json["options"] as? [String] ?? []).prefix(4).map { String($0.prefix(40)) })
        let once = ReplyOnce { [weak self] answer in
            self?.queue.async { self?.reply(conn, 200, #"{"answer":"\#(answer)"}"#) }
        }
        Task { @MainActor in onRequest(r, once) }
    }

    private func replyHTML(_ conn: NWConnection, _ html: String) {
        let bytes = Data(html.utf8)
        let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(head.utf8) + bytes, completion: .contentProcessed { _ in conn.cancel() })
    }

    private func reply(_ conn: NWConnection, _ code: Int, _ body: String) {
        let reason = [200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found"][code] ?? "OK"
        let bytes = Data(body.utf8)
        let head = "HTTP/1.1 \(code) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(head.utf8) + bytes, completion: .contentProcessed { _ in conn.cancel() })
    }
}

private final class DebugBox: @unchecked Sendable {
    let q: [String: String]
    init(_ q: [String: String]) { self.q = q }
}

private final class JSONBox: @unchecked Sendable {
    let value: [String: Any]
    init(_ v: [String: Any]) { value = v }
}

private struct Request {
    var method = ""
    var path = ""
    var query = ""
    var headers: [String: String] = [:]
    var body = Data()

    /// nil tant que la requête n'est pas complète.
    init?(_ data: Data) {
        guard let sep = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<sep.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        method = String(first[0])
        let target = first[1].split(separator: "?", maxSplits: 1)
        path = String(target.first ?? "")
        query = target.count > 1 ? String(target[1]) : ""
        for line in lines {
            guard let i = line.firstIndex(of: ":") else { continue }
            headers[line[..<i].lowercased()] = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let rest = data[sep.upperBound...]
        guard rest.count >= length else { return nil }
        body = Data(rest.prefix(length))
    }
}
