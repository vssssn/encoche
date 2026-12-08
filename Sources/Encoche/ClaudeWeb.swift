import AppKit
import WebKit

/// Vraies limites Claude lues sur claude.ai, avec la session de l'utilisateur
/// enregistrée dans Encoche (il se connecte une fois dans une fenêtre claude.ai).
@MainActor
final class ClaudeWeb: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    static let shared = ClaudeWeb()

    @Published var connected = UserDefaults.standard.bool(forKey: "claudeWebConnected") {
        didSet { UserDefaults.standard.set(connected, forKey: "claudeWebConnected") }
    }
    var onConnected: (() -> Void)?

    private static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private var worker: WKWebView?
    private var loadWaiters: [CheckedContinuation<Void, Never>] = []
    private var loginWindow: NSWindow?
    private var loginView: WKWebView?

    private func makeWebView() -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let v = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 700), configuration: cfg)
        v.customUserAgent = Self.safariUA
        return v
    }

    // MARK: Lecture des limites

    enum Outcome { case ok([String: Any]), notLogged, failed(String) }

    /// Organisation de l'utilisateur (dans ~/.claude.json, aucun secret).
    nonisolated static func account() -> (org: String?, plan: String?) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
        guard let d = try? Data(contentsOf: url),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let a = j["oauthAccount"] as? [String: Any] else { return (nil, nil) }
        let type = (a["organizationType"] as? String) ?? ""
        let plan: String? = type.contains("max") ? "Plan Max" : type.contains("pro") ? "Plan Pro"
            : type.contains("team") ? "Plan Team" : type.contains("enterprise") ? "Plan Enterprise" : nil
        return (a["organizationUuid"] as? String, plan)
    }

    func fetchUsage() async -> Outcome {
        let v = worker ?? makeWebView()
        worker = v
        v.navigationDelegate = self
        if v.url?.host != "claude.ai" || v.isLoading {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                loadWaiters.append(c)
                if !v.isLoading { v.load(URLRequest(url: URL(string: "https://claude.ai/api/organizations")!)) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.releaseWaiters() }
            }
        }
        let js = """
        const o = await fetch('/api/organizations', {credentials: 'include'});
        if (o.status === 401 || o.status === 403) return JSON.stringify({auth: false, status: o.status});
        if (!o.ok) return JSON.stringify({auth: true, status: o.status});
        const orgs = await o.json();
        const org = orgs.find(x => x.uuid === wanted)
          || orgs.find(x => (x.capabilities || []).includes('chat')) || orgs[0];
        if (!org) return JSON.stringify({auth: false});
        const u = await fetch('/api/organizations/' + org.uuid + '/usage', {credentials: 'include'});
        if (u.status === 401 || u.status === 403) return JSON.stringify({auth: false, status: u.status});
        if (!u.ok) return JSON.stringify({auth: true, status: u.status});
        return JSON.stringify({auth: true, usage: await u.json()});
        """
        do {
            let raw = try await v.callAsyncJavaScript(js, arguments: ["wanted": Self.account().org ?? ""],
                                                      in: nil, contentWorld: .page)
            guard let s = raw as? String,
                  let j = try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else {
                return .failed("Réponse illisible de claude.ai.")
            }
            if (j["auth"] as? Bool) == false {
                if connected { connected = false }
                return .notLogged
            }
            if let u = j["usage"] as? [String: Any] {
                if !connected { connected = true }
                return .ok(u)
            }
            return .failed("claude.ai a répondu \((j["status"] as? Int) ?? 0).")
        } catch {
            worker = nil   // on repartira d'une page propre
            return .failed("claude.ai injoignable.")
        }
    }

    private func releaseWaiters() {
        let w = loadWaiters
        loadWaiters.removeAll()
        w.forEach { $0.resume() }
    }

    // MARK: Connexion

    func showLogin() {
        if let w = loginWindow {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let v = makeWebView()
        v.navigationDelegate = self
        v.uiDelegate = self
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 700),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Connexion à Claude — Encoche"
        w.contentView = v
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        loginWindow = w
        loginView = v
        v.load(URLRequest(url: URL(string: "https://claude.ai/login")!))
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func logout() {
        let store = WKWebsiteDataStore.default()
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            let mine = records.filter { $0.displayName.contains("claude.ai") || $0.displayName.contains("anthropic") }
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: mine) {}
        }
        worker = nil
        connected = false
        onConnected?()
    }

    /// Après chaque page de la fenêtre de connexion : connecté dès que l'app claude.ai s'affiche.
    private func checkLogin(_ v: WKWebView) {
        guard v === loginView, let u = v.url, u.host == "claude.ai" else { return }
        let p = u.path
        guard !p.hasPrefix("/login"), !p.hasPrefix("/magic-link"), !p.hasPrefix("/onboarding") else { return }
        Task {
            let r = try? await v.callAsyncJavaScript("return (await fetch('/api/organizations')).status",
                                                     arguments: [:], in: nil, contentWorld: .page)
            if (r as? Int) == 200 {
                connected = true
                worker = nil
                loginWindow?.close()
                onConnected?()
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        loginWindow = nil
        loginView = nil
        onConnected?()
    }

    // MARK: WKNavigationDelegate / WKUIDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === worker { releaseWaiters() } else { checkLogin(webView) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === worker { releaseWaiters() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === worker { releaseWaiters() }
    }

    /// Les fenêtres surgissantes (Google, Apple) s'ouvrent dans leur propre fenêtre, reliée à la page.
    private var popups: [NSWindow] = []

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Pas de fenêtre ouverte sans clic de l'utilisateur (invite Google automatique).
        let v = WKWebView(frame: NSRect(x: 0, y: 0, width: 460, height: 620), configuration: configuration)
        v.customUserAgent = Self.safariUA
        v.uiDelegate = self
        v.navigationDelegate = self
        let w = NSWindow(contentRect: v.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Connexion"
        w.contentView = v
        w.isReleasedWhenClosed = false
        if let parent = loginWindow {
            w.setFrameTopLeftPoint(NSPoint(x: parent.frame.minX + 20, y: parent.frame.maxY - 40))
        } else { w.center() }
        popups.append(w)
        w.makeKeyAndOrderFront(nil)
        return v
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let w = popups.first(where: { $0.contentView === webView }) {
            w.close()
            popups.removeAll { $0 === w }
        }
        if let lv = loginView { checkLogin(lv) }
    }
}
