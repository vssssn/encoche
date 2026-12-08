import AppKit
import CoreAudio
import CoreMediaIO
import IOKit.ps

/// Îlots : caméra/micro actifs, charge, téléchargements, captures d'écran.
@MainActor
final class IslandService: ObservableObject {
    @Published var cameraOn = false
    @Published var micOn = false
    var onBanner: ((Banner) -> Void)?

    private var lastDownload = Date()
    private var lastShot = Date()
    private var wasPlugged: Bool?
    private var tick = 0

    func start() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
        RunLoop.main.add(t, forMode: .common)
    }

    private var s: AppSettings { .shared }

    private var busy = false
    private var dirStamp: [String: Date] = [:]

    private func poll() {
        tick += 1
        if s.island(.battery), tick % 2 == 0 { checkPower() }
        guard !busy else { return }
        busy = true
        let wantAV = s.island(.cameraMic)
        let scan = tick % 2 == 0
        let wantDL = scan && s.island(.downloads), wantShot = scan && s.island(.screenshots)
        let since = (lastDownload, lastShot)
        let stamps = dirStamp
        Task.detached(priority: .utility) {
            let cam = wantAV ? Self.cameraInUse() : false
            let mic = wantAV ? Self.micInUse() : false
            var newStamps = stamps
            let dl = wantDL ? Self.scanDownloads(since: since.0, stamps: &newStamps) : nil
            let shot = wantShot ? Self.scanShots(since: since.1, stamps: &newStamps) : nil
            let st = newStamps
            await MainActor.run {
                self.busy = false
                self.dirStamp = st
                if self.cameraOn != cam { self.cameraOn = cam }
                if self.micOn != mic { self.micOn = mic }
                if let dl { self.announceDownload(dl) }
                if let shot { self.announceShot(shot) }
            }
        }
    }

    // MARK: Charge

    private func checkPower() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let plugged = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let toFull = d[kIOPSTimeToFullChargeKey] as? Int ?? -1
            if let was = wasPlugged, was != plugged {
                if plugged {
                    let eta = toFull > 0 ? "Environ \(formatDuration(Double(toFull * 60))) avant la charge complète" : "En charge"
                    onBanner?(Banner(title: "En charge · \(cur) %", message: eta, source: "device", accent: "good", symbol: "battery.75.bolt"))
                } else {
                    onBanner?(Banner(title: "Sur batterie · \(cur) %", message: "Chargeur débranché", source: "device", symbol: "battery.75"))
                }
            }
            wasPlugged = plugged
        }
    }

    // MARK: Téléchargements & captures

    /// Ne relit un dossier que si sa date de modification a changé.
    nonisolated private static func newest(in dir: URL, since: Date, stamps: inout [String: Date], keep: (URL) -> Bool) -> URL? {
        let mod = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if stamps[dir.path] == mod { return nil }
        stamps[dir.path] = mod
        let keys: [URLResourceKey] = [.creationDateKey, .isRegularFileKey]
        guard let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        else { return nil }
        var best: (URL, Date)?
        for u in list where keep(u) {
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, let c = v.creationDate, c > since else { continue }
            if best == nil || c > best!.1 { best = (u, c) }
        }
        return best?.0
    }

    nonisolated private static func scanDownloads(since: Date, stamps: inout [String: Date]) -> URL? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        return newest(in: dir, since: since, stamps: &stamps) {
            !["crdownload", "download", "part", "tmp"].contains($0.pathExtension.lowercased())
        }
    }

    nonisolated private static func scanShots(since: Date, stamps: inout [String: Date]) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = (UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"))
            .map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } ?? home.appendingPathComponent("Desktop")
        return newest(in: dir, since: since, stamps: &stamps) { u in
            let n = u.lastPathComponent.lowercased()
            return (n.hasPrefix("capture") || n.hasPrefix("screenshot") || n.hasPrefix("enregistrement"))
                && ["png", "jpg", "heic", "mov"].contains(u.pathExtension.lowercased())
        }
    }

    private func announceDownload(_ u: URL) {
        lastDownload = Date()
        onBanner?(Banner(title: u.lastPathComponent, message: "Téléchargements · à l'instant · clic pour l'afficher",
                         source: "device", accent: "good", symbol: "arrow.down.circle.fill", url: u.deletingLastPathComponent()))
    }

    private func announceShot(_ u: URL) {
        lastShot = Date()
        onBanner?(Banner(title: "Capture d'écran", message: u.lastPathComponent + " · ajoutée à l'étagère",
                         source: "device", symbol: "camera.viewfinder", url: u))
        onShot?(u)
    }
    var onShot: ((URL) -> Void)?

    // MARK: Caméra & micro (à l'échelle du système)

    nonisolated static func micInUse() -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        addr.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }

    nonisolated static func cameraInUse() -> Bool {
        var addr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                             mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                             mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &size) == 0, size > 0 else { return false }
        let count = Int(size) / MemoryLayout<CMIOObjectID>.size
        var ids = [CMIOObjectID](repeating: 0, count: count)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &ids) == 0 else { return false }
        for id in ids {
            var a = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                              mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                                              mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            var on: UInt32 = 0
            var u: UInt32 = 0
            if CMIOObjectGetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &u, &on) == 0, on != 0 { return true }
        }
        return false
    }
}
