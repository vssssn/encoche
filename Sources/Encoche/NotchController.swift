import AppKit
import SwiftUI

final class NotchPanel: NSPanel {
    /// Nécessaire pour taper dans Notes / To-do (le panneau ne réactive pas l'app).
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Fenêtre transparente posée sur l'encoche + suivi de la souris.
@MainActor
final class NotchController {
    let model: NotchModel
    private var panel: NotchPanel!
    private var trackTimer: Timer?
    private var hoverStart: Date?
    private var leaveStart: Date?
    private var mouseEnteredWhilePinned = false

    private let windowSize = CGSize(width: 900, height: 420)
    private var fullscreenCheck = Date.distantPast
    private var isFullscreen = false
    /// Un menu (« +N », Commandes…) est ouvert : il déborde du panneau, on ne ferme pas.
    private var menuTracking = false
    private var menuClosedAt = Date.distantPast

    init(model: NotchModel) { self.model = model }

    /// Écran qui a une encoche, sinon l'écran principal.
    var screen: NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    func show() {
        panel = NotchPanel(contentRect: .zero,
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        panel.contentView = FirstMouseHostingView(rootView: NotchView(model: model))

        reposition()
        panel.orderFrontRegardless()

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuTracking = true }
        }
        nc.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuTracking = false; self?.menuClosedAt = Date() }
        }

        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.track() }
        }
        RunLoop.main.add(t, forMode: .common)
        trackTimer = t
    }

    func reposition() {
        let s = screen
        let f = s.frame
        let height: CGFloat = s.safeAreaInsets.top > 0 ? s.safeAreaInsets.top : max(24, f.maxY - s.visibleFrame.maxY)
        var width: CGFloat = 185
        if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            width = f.width - l.width - r.width
        }
        model.notchSize = CGSize(width: width, height: height)
        panel.setFrame(NSRect(x: f.midX - windowSize.width / 2,
                              y: f.maxY - windowSize.height,
                              width: windowSize.width, height: windowSize.height),
                       display: true)
    }

    private func rect(for size: CGSize) -> NSRect {
        let f = screen.frame
        return NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height,
                      width: size.width, height: size.height + 4)
    }

    private func track() {
        let mouse = NSEvent.mouseLocation
        let shape = rect(for: model.currentSize)
        let now = Date()

        if model.isOpen {
            let inside = shape.insetBy(dx: -14, dy: -14).contains(mouse)
            if model.keepOpen || menuTracking || now.timeIntervalSince(menuClosedAt) < 0.4 {
                // Épinglé, ou un menu du panneau est ouvert : reste ouvert.
                leaveStart = nil
            } else if model.pinned {
                if inside { mouseEnteredWhilePinned = true }
                let expired = !mouseEnteredWhilePinned && now.timeIntervalSince(model.pinnedSince) > 5
                if (mouseEnteredWhilePinned && !inside) || expired {
                    mouseEnteredWhilePinned = false
                    model.setOpen(false)
                }
            } else if inside {
                leaveStart = nil
            } else {
                if leaveStart == nil { leaveStart = now }
                if now.timeIntervalSince(leaveStart!) > 0.12 {
                    leaveStart = nil
                    model.setOpen(false)
                }
            }
        } else {
            // Zone de survol : l'encoche physique, un peu élargie.
            let n = model.notchSize
            let f = screen.frame
            let hot = NSRect(x: f.midX - max(n.width, shape.width) / 2 - 6,
                             y: f.maxY - n.height - 4,
                             width: max(n.width, shape.width) + 12,
                             height: n.height + 8)
            if hot.contains(mouse) && model.banner == nil && model.requests.isEmpty {
                if hoverStart == nil { hoverStart = now }
                if now.timeIntervalSince(hoverStart!) > 0.12 {
                    hoverStart = nil
                    model.setOpen(true)
                }
            } else {
                hoverStart = nil
            }
        }

        let ignore = !(model.isOpen || shape.contains(mouse))
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
        if !model.isOpen && panel.isKeyWindow { panel.resignKey() }
        // Ouvert et survolé : la fenêtre prend le clavier/souris tout de suite, le premier clic compte.
        if model.isOpen && !panel.isKeyWindow && shape.contains(mouse) && !menuTracking { panel.makeKey() }

        // Plein écran : on cache l'encoche tant qu'il ne se passe rien.
        if now.timeIntervalSince(fullscreenCheck) > 1 {
            fullscreenCheck = now
            isFullscreen = AppSettings.shared.hideInFullscreen && Self.frontAppIsFullscreen(on: screen)
        }
        let idle = !model.isOpen && model.banner == nil && model.requests.isEmpty
        let hovering = rect(for: model.currentSize).insetBy(dx: -8, dy: -8).contains(mouse)
        let alpha: CGFloat = (isFullscreen && idle && !hovering) ? 0 : 1
        if panel.alphaValue != alpha { panel.animator().alphaValue = alpha }
    }

    /// Une fenêtre de l'app au premier plan couvre tout l'écran (barre des menus comprise).
    static func frontAppIsFullscreen(on screen: NSScreen) -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let size = screen.frame.size
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            if let b = w[kCGWindowBounds as String] as? [String: CGFloat],
               b["Width"] == size.width, b["Height"] == size.height { return true }
        }
        return false
    }

    /// Rendu du panneau dans un PNG (débogage).
    func snapshot(to path: String) {
        guard let v = panel.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else {
            NSLog("Encoche snapshot: pas de rendu"); return
        }
        v.cacheDisplay(in: v.bounds, to: rep)
        do { try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
        catch { NSLog("Encoche snapshot: \(error)") }
    }
}

/// Journal de diagnostic dans ~/Library/Logs/Encoche.log.
func dlog(_ s: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Encoche.log")
    let line = "\(Date().timeIntervalSince1970) \(s)\n"
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
    else { try? line.write(to: url, atomically: true, encoding: .utf8) }
}
