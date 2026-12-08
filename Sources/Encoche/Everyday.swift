import AppKit
import AVFoundation
import IOKit.ps
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Étagère (fichiers glissés sur l'encoche)

@MainActor
final class ShelfService: ObservableObject {
    @Published var files: [URL] = [] { didSet { save() } }

    init() {
        files = (UserDefaults.standard.stringArray(forKey: "shelf") ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(_ urls: [URL]) {
        for u in urls where !files.contains(u) { files.insert(u, at: 0) }
        if files.count > 30 { files = Array(files.prefix(30)) }
    }

    private func save() { UserDefaults.standard.set(files.map(\.path), forKey: "shelf") }
}

// MARK: - Historique du presse-papiers

struct ClipItem: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var image: NSImage?
    var app: String
    var date = Date()
}

@MainActor
final class ClipboardService: ObservableObject {
    @Published var items: [ClipItem] = []
    @Published var copiedID: UUID?
    private var lastCount = NSPasteboard.general.changeCount

    func start() {
        Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    private func check() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastCount else { return }
        lastCount = pb.changeCount
        // Contenus confidentiels (gestionnaires de mots de passe) : ignorés.
        let types = pb.types ?? []
        if types.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) ||
            types.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) { return }
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        if let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s.count < 20_000 {
            items.removeAll { $0.text == s }
            items.insert(ClipItem(text: s, app: app), at: 0)
        } else if let img = NSImage(pasteboard: pb) {
            items.insert(ClipItem(text: "Image \(Int(img.size.width))×\(Int(img.size.height))", image: img, app: app), at: 0)
        } else { return }
        if items.count > 40 { items.removeLast() }
    }

    func copy(_ item: ClipItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let img = item.image { pb.writeObjects([img]) } else { pb.setString(item.text, forType: .string) }
        lastCount = pb.changeCount
        copiedID = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.copiedID == item.id { self?.copiedID = nil }
        }
    }

    func copy(_ s: String) { copy(ClipItem(text: s, app: "")) }
}

// MARK: - Notes & to-do

struct TodoItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var text: String
    var done = false
}

@MainActor
final class NotesService: ObservableObject {
    @Published var note: String = UserDefaults.standard.string(forKey: "note") ?? "" {
        didSet { UserDefaults.standard.set(note, forKey: "note") }
    }
    @Published var todos: [TodoItem] = {
        guard let data = UserDefaults.standard.data(forKey: "todos"),
              let list = try? JSONDecoder().decode([TodoItem].self, from: data) else { return [] }
        return list
    }() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(todos), forKey: "todos") }
    }

    func add(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        todos.insert(TodoItem(text: t), at: 0)
    }
}

// MARK: - Météo (Open-Meteo, sans clé)

struct HourForecast: Identifiable, Equatable { let id = UUID(); var date: Date; var temp: Double; var code: Int }
struct DayForecast: Identifiable, Equatable { let id = UUID(); var date: Date; var high: Double; var low: Double; var code: Int }

@MainActor
final class WeatherService: ObservableObject {
    @Published var temperature: Double?
    @Published var feels: Double?
    @Published var code: Int = 0
    @Published var high: Double?
    @Published var low: Double?
    @Published var humidity: Double?
    @Published var wind: Double?
    @Published var rain: Double?
    @Published var uv: Double?
    @Published var hours: [HourForecast] = []
    @Published var days: [DayForecast] = []
    @Published var city = ""
    private var lastFetch = Date.distantPast

    func start() {
        refresh(force: true)
        Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(force: true) }
        }
    }

    func refresh(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastFetch) > 900 else { return }
        lastFetch = Date()
        let name = AppSettings.shared.weatherCity
        Task {
            do {
                var geo = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
                geo.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "1"),
                                  .init(name: "language", value: "fr")]
                let (gd, _) = try await URLSession.shared.data(from: geo.url!)
                guard let g = (try JSONSerialization.jsonObject(with: gd) as? [String: Any])?["results"] as? [[String: Any]],
                      let first = g.first, let lat = first["latitude"] as? Double, let lon = first["longitude"] as? Double
                else { return }
                var f = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
                f.queryItems = [.init(name: "latitude", value: "\(lat)"), .init(name: "longitude", value: "\(lon)"),
                                .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,relative_humidity_2m,wind_speed_10m"),
                                .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,uv_index"),
                                .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,weather_code"),
                                .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "7")]
                let (fd, _) = try await URLSession.shared.data(from: f.url!)
                guard let j = try JSONSerialization.jsonObject(with: fd) as? [String: Any] else { return }
                let cur = j["current"] as? [String: Any]
                let daily = j["daily"] as? [String: Any] ?? [:]
                let hourly = j["hourly"] as? [String: Any] ?? [:]
                let tz = TimeZone(identifier: j["timezone"] as? String ?? "") ?? .current
                let hf = DateFormatter(); hf.dateFormat = "yyyy-MM-dd'T'HH:mm"; hf.timeZone = tz
                let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; df.timeZone = tz
                temperature = cur?["temperature_2m"] as? Double
                feels = cur?["apparent_temperature"] as? Double
                code = cur?["weather_code"] as? Int ?? 0
                humidity = (cur?["relative_humidity_2m"] as? NSNumber)?.doubleValue
                wind = cur?["wind_speed_10m"] as? Double
                let dHigh = daily["temperature_2m_max"] as? [Double] ?? [], dLow = daily["temperature_2m_min"] as? [Double] ?? []
                let dCode = daily["weather_code"] as? [Int] ?? [], dTime = daily["time"] as? [String] ?? []
                high = dHigh.first; low = dLow.first
                days = dTime.indices.compactMap { i in
                    guard i < dHigh.count, i < dLow.count, let d = df.date(from: dTime[i]) else { return nil }
                    return DayForecast(date: d, high: dHigh[i], low: dLow[i], code: i < dCode.count ? dCode[i] : 0)
                }.prefix(6).map { $0 }
                let hTime = hourly["time"] as? [String] ?? [], hTemp = hourly["temperature_2m"] as? [Double] ?? []
                let hCode = hourly["weather_code"] as? [Int] ?? []
                let hRain = hourly["precipitation_probability"] as? [NSNumber] ?? [], hUV = hourly["uv_index"] as? [NSNumber] ?? []
                let now = Date()
                let start = hTime.firstIndex { (hf.date(from: $0) ?? .distantPast) > now.addingTimeInterval(-3600) } ?? 0
                rain = start < hRain.count ? hRain[start].doubleValue : nil
                uv = start < hUV.count ? hUV[start].doubleValue : nil
                hours = (start..<min(start + 6, hTime.count)).compactMap { i in
                    guard let d = hf.date(from: hTime[i]), i < hTemp.count else { return nil }
                    return HourForecast(date: d, temp: hTemp[i], code: i < hCode.count ? hCode[i] : 0)
                }
                city = first["name"] as? String ?? name
            } catch {
                NSLog("Encoche météo: \(error)")
            }
        }
    }

    var symbol: String { Self.symbol(code) }
    var condition: String { Self.condition(code) }

    static func symbol(_ code: Int) -> String {
        switch code {
        case 0: "sun.max.fill"
        case 1, 2: "cloud.sun.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }

    static func condition(_ code: Int) -> String {
        switch code {
        case 0: "Ciel dégagé"
        case 1: "Plutôt dégagé"
        case 2: "Partiellement nuageux"
        case 3: "Couvert"
        case 45, 48: "Brouillard"
        case 51...57: "Bruine"
        case 61...67: "Pluie"
        case 71...77: "Neige"
        case 80...82: "Averses"
        case 85, 86: "Averses de neige"
        case 95...99: "Orage"
        default: "Nuageux"
        }
    }
}

// MARK: - Batterie

@MainActor
final class BatteryService: ObservableObject {
    @Published var percent: Int?
    @Published var charging = false
    @Published var plugged = false
    var onFull: (() -> Void)?
    private var alerted = false

    func start() {
        update()
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    private func update() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            percent = max > 0 ? cur * 100 / max : cur
            charging = d[kIOPSIsChargingKey] as? Bool ?? false
            plugged = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        }
        if let p = percent {
            let level = AppSettings.shared.fullChargeLevel
            if plugged && p >= level && !alerted && AppSettings.shared.batteryAlert && AppSettings.shared.island(.fullCharge) {
                alerted = true
                onFull?()
            }
            if !plugged || p < level - 5 { alerted = false }
        }
    }

    var symbol: String {
        guard let p = percent else { return "battery.100" }
        if charging || plugged { return "battery.100.bolt" }
        switch p {
        case 0..<13: return "battery.0"
        case 13..<38: return "battery.25"
        case 38..<63: return "battery.50"
        case 63..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

// MARK: - Micro (sourdine de l'entrée par défaut)

@MainActor
final class MicService: ObservableObject {
    @Published var muted = false
    private var previousVolume = 75

    func refresh() {
        DispatchQueue.global().async {
            let v = Self.run("input volume of (get volume settings)")
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.muted = (Int(v ?? "") ?? 1) == 0 }
            }
        }
    }

    func toggle() {
        let target: Int
        if muted { target = previousVolume } else {
            target = 0
        }
        muted.toggle()
        DispatchQueue.global().async { [weak self] in
            if target == 0, let v = Int(Self.run("input volume of (get volume settings)") ?? ""), v > 0 {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.previousVolume = v } }
            }
            _ = Self.run("set volume input volume \(target)")
        }
    }

    nonisolated private static func run(_ s: String) -> String? {
        var e: NSDictionary?
        return NSAppleScript(source: s)?.executeAndReturnError(&e).stringValue
    }
}

// MARK: - Fichiers récents (Téléchargements + captures d'écran)

@MainActor
final class RecentFilesService: ObservableObject {
    @Published var downloads: [URL] = []
    @Published var screenshots: [URL] = []

    func refresh() {
        DispatchQueue.global().async {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser
            let dl = Self.latest(in: home.appendingPathComponent("Downloads"), limit: 4) { _ in true }
            let shotDir = (UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"))
                .map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
                ?? home.appendingPathComponent("Desktop")
            let shots = Self.latest(in: shotDir, limit: 4) { u in
                let n = u.lastPathComponent.lowercased()
                return (n.hasPrefix("capture") || n.hasPrefix("screenshot") || n.hasPrefix("enregistrement"))
                    && ["png", "jpg", "mov", "heic"].contains(u.pathExtension.lowercased())
            }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.downloads = dl; self?.screenshots = shots }
            }
        }
    }

    nonisolated private static func latest(in dir: URL, limit: Int, where keep: (URL) -> Bool) -> [URL] {
        let keys: [URLResourceKey] = [.creationDateKey, .isRegularFileKey]
        guard let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys,
                                                                       options: [.skipsHiddenFiles]) else { return [] }
        return list
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true && keep($0) }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return a > b
            }
            .prefix(limit).map { $0 }
    }
}

// MARK: - Miroir (caméra)

final class CameraPreviewView: NSView {
    private let session = AVCaptureSession()
    private var layerAdded = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
            guard ok else { return }
            DispatchQueue.main.async { self?.setup() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
        session.sessionPreset = .medium
        session.addInput(input)
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = bounds
        preview.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        preview.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))  // effet miroir
        layer?.addSublayer(preview)
        let s = session
        DispatchQueue.global().async { s.startRunning() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            let s = session
            DispatchQueue.global().async { s.stopRunning() }
        }
    }
}

struct CameraMirror: NSViewRepresentable {
    func makeNSView(context: Context) -> CameraPreviewView { CameraPreviewView(frame: .zero) }
    func updateNSView(_ nsView: CameraPreviewView, context: Context) {}
}

