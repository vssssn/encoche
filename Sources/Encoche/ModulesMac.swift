import AppKit
import SwiftUI

// MARK: - Miroir

struct MirrorPanel: View {
    var body: some View {
        VStack(spacing: 6) {
            CameraMirror()
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.cardStroke))
            Label("Aperçu privé, rien n'est enregistré", systemImage: "lock.fill")
                .font(.system(size: 10)).foregroundStyle(Theme.faint)
        }
    }
}

// MARK: - Météo & horloges

struct WeatherPanel: View {
    @ObservedObject var weather: WeatherService
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        HStack(spacing: 8) {
            ModuleCard(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 1) {
                            Label(weather.city.isEmpty ? settings.weatherCity : weather.city, systemImage: "location.fill")
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
                            Text(weather.temperature.map { "\(Int($0.rounded()))°" } ?? "—")
                                .font(.system(size: 40, weight: .semibold, design: .rounded))
                            Text(weather.condition).font(.system(size: 12, weight: .medium))
                            Text(details).font(.system(size: 10)).foregroundStyle(Theme.dim)
                        }
                        Spacer()
                        Image(systemName: weather.symbol).symbolRenderingMode(.multicolor).font(.system(size: 34))
                        VStack(alignment: .leading, spacing: 3) {
                            stat("drop.fill", weather.humidity.map { "\(Int($0)) %" })
                            stat("wind", weather.wind.map { "\(Int($0)) km/h" })
                            stat("umbrella.fill", weather.rain.map { "\(Int($0)) %" })
                            stat("sun.max", weather.uv.map { "UV \(Int($0.rounded()))" })
                        }
                        .padding(.leading, 6)
                    }
                    Divider().overlay(Color.white.opacity(0.08))
                    HStack {
                        ForEach(weather.hours) { h in
                            VStack(spacing: 3) {
                                Text(h.date.formatted(.dateTime.hour())).font(.system(size: 9.5)).foregroundStyle(Theme.dim)
                                Image(systemName: WeatherService.symbol(h.code)).symbolRenderingMode(.multicolor).font(.system(size: 13))
                                Text("\(Int(h.temp.rounded()))°").font(.system(size: 11, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    HStack {
                        ForEach(weather.days) { d in
                            VStack(spacing: 2) {
                                Text(Calendar.current.isDateInToday(d.date) ? "Auj." : d.date.formatted(.dateTime.weekday(.abbreviated)))
                                    .font(.system(size: 9.5)).foregroundStyle(Theme.dim)
                                Image(systemName: WeatherService.symbol(d.code)).symbolRenderingMode(.multicolor).font(.system(size: 11))
                                Text("\(Int(d.high.rounded()))° \(Int(d.low.rounded()))°").font(.system(size: 9.5).monospacedDigit())
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            ModuleCard(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(title: "Horloges")
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        VStack(spacing: 8) {
                            clock("Ici", .current, ctx.date)
                            ForEach(settings.clocks.filter { $0 != TimeZone.current.identifier }, id: \.self) { id in
                                if let tz = TimeZone(identifier: id) {
                                    clock(id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id, tz, ctx.date)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(width: 210)
        }
        .onAppear { weather.refresh() }
    }

    private var details: String {
        var parts: [String] = []
        if let f = weather.feels { parts.append("ressenti \(Int(f.rounded()))°") }
        if let lo = weather.low, let hi = weather.high { parts.append("min \(Int(lo.rounded()))° · max \(Int(hi.rounded()))°") }
        return parts.joined(separator: " · ")
    }

    private func stat(_ s: String, _ v: String?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: s).font(.system(size: 9)).foregroundStyle(Theme.dim).frame(width: 12)
            Text(v ?? "—").font(.system(size: 10).monospacedDigit())
        }
    }

    private func clock(_ name: String, _ tz: TimeZone, _ now: Date) -> some View {
        var f = Date.FormatStyle(date: .omitted, time: .shortened)
        f.timeZone = tz
        let diff = (tz.secondsFromGMT(for: now) - TimeZone.current.secondsFromGMT(for: now)) / 3600
        return HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.system(size: 11.5, weight: .semibold))
                Text(diff == 0 ? "heure locale" : "\(diff > 0 ? "+" : "")\(diff) h").font(.system(size: 9.5)).foregroundStyle(Theme.dim)
            }
            Spacer()
            Text(now.formatted(f)).font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
        }
    }
}

// MARK: - Performances

struct PerformancePanel: View {
    @ObservedObject var perf: PerformanceService
    @ObservedObject var battery: BatteryService

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                tile("CPU", "\(Int(perf.cpu * 100)) %", "\(perf.cores.count) cœurs", .green) {
                    VStack(spacing: 4) {
                        HStack(alignment: .bottom, spacing: 1.5) {
                            ForEach(perf.cores.indices, id: \.self) { i in
                                RoundedRectangle(cornerRadius: 1).fill(Color.green.opacity(0.8)).frame(height: max(2, 16 * perf.cores[i]))
                            }
                        }
                        .frame(height: 16, alignment: .bottom)
                        Spark(values: perf.cpuHist, color: .green)
                    }
                }
                tile("GPU", perf.gpu.map { "\(Int($0 * 100)) %" } ?? "—", "utilisation", .purple) {
                    Meter(value: perf.gpu ?? 0, color: .purple)
                }
                tile("Mémoire", gb(perf.memUsed), "sur \(gb(perf.memTotal))", .blue) { Spark(values: perf.memHist, color: .blue) }
            }
            HStack(spacing: 8) {
                tile("Réseau", "↓ \(rate(perf.netIn))", "↑ \(rate(perf.netOut))", .cyan) { Spark(values: perf.netHist, color: .cyan, normalize: true) }
                tile("Disque", "\(gb(perf.diskFree)) libres", "lecture \(rate(perf.diskRead)) · écriture \(rate(perf.diskWrite))", .orange) {
                    Spark(values: perf.diskHist, color: .orange, normalize: true)
                }
                ModuleCard(padding: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("SYSTÈME").font(.system(size: 9, weight: .semibold)).kerning(0.6).foregroundStyle(Theme.dim)
                        HStack {
                            Text(thermal).font(.system(size: 14, weight: .bold)).foregroundStyle(thermalColor)
                            Spacer()
                        }
                        if let p = battery.percent {
                            HStack(spacing: 6) {
                                Image(systemName: battery.symbol).font(.system(size: 11))
                                Meter(value: Double(p) / 100, color: p < 20 ? .red : .green)
                                Text("\(p) %").font(.system(size: 10).monospacedDigit())
                            }
                        }
                        Text("Allumé depuis \(formatDuration(ProcessInfo.processInfo.systemUptime))").font(.system(size: 10)).foregroundStyle(Theme.dim)
                    }
                }
            }
        }
        .onAppear { perf.start() }
        .onDisappear { perf.stop() }
    }

    private func tile<C: View>(_ title: String, _ value: String, _ sub: String, _ color: Color, @ViewBuilder _ chart: () -> C) -> some View {
        ModuleCard(padding: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.uppercased()).font(.system(size: 9, weight: .semibold)).kerning(0.6).foregroundStyle(Theme.dim)
                Text(value).font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit()).lineLimit(1)
                Text(sub).font(.system(size: 9.5)).foregroundStyle(Theme.faint).lineLimit(1)
                Spacer(minLength: 2)
                chart()
            }
        }
    }

    private var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "Normal"
        case .fair: "Tiède"
        case .serious: "Chaud"
        case .critical: "Critique"
        @unknown default: "—"
        }
    }

    private var thermalColor: Color {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: .green
        case .fair: .yellow
        default: .red
        }
    }

    private func gb(_ b: Double) -> String { String(format: "%.1f Go", b / 1_000_000_000) }

    private func rate(_ b: Double) -> String {
        if b >= 1_000_000 { return String(format: "%.1f Mo/s", b / 1_000_000) }
        if b >= 1_000 { return String(format: "%.0f ko/s", b / 1_000) }
        return "\(Int(b)) o/s"
    }
}

struct Meter: View {
    var value: Double
    var color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule().fill(color).frame(width: g.size.width * min(1, max(0.02, value)))
            }
        }
        .frame(height: 5)
    }
}

/// Mini-graphe en aire.
struct Spark: View {
    var values: [Double]
    var color: Color
    var normalize = false

    var body: some View {
        GeometryReader { g in
            let vals = values.isEmpty ? [0] : values
            let m = normalize ? max(vals.max() ?? 1, 1) : 1
            let step = g.size.width / CGFloat(max(vals.count - 1, 1))
            let pts = vals.enumerated().map { CGPoint(x: CGFloat($0.offset) * step, y: g.size.height * (1 - CGFloat(min(1, $0.element / m)))) }
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: g.size.height))
                    pts.forEach { p.addLine(to: $0) }
                    p.addLine(to: CGPoint(x: pts.last?.x ?? 0, y: g.size.height))
                    p.closeSubpath()
                }
                .fill(LinearGradient(colors: [color.opacity(0.4), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                Path { p in
                    guard let f = pts.first else { return }
                    p.move(to: f)
                    pts.dropFirst().forEach { p.addLine(to: $0) }
                }
                .stroke(color, lineWidth: 1.3)
            }
        }
        .frame(height: 26)
    }
}

// MARK: - Couleurs

struct ColorsPanel: View {
    @ObservedObject var colors: ColorsService
    @State private var copied = ""

    var body: some View {
        HStack(spacing: 8) {
            ModuleCard(padding: 12) {
                VStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: colors.current))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.15)))
                    PillButton(title: "Choisir une couleur", symbol: "eyedropper", style: .primary) { colors.pick() }
                    HStack(spacing: 5) {
                        ForEach(colors.history.prefix(9), id: \.self) { h in
                            Circle().fill(Color(nsColor: NSColor(hex: h) ?? .gray)).frame(width: 14, height: 14)
                                .overlay(Circle().stroke(Color.white.opacity(0.2)))
                                .onTapGesture { colors.select(hex: h) }
                        }
                    }
                }
            }
            .frame(width: 200)
            ModuleCard(padding: 10) {
                VStack(spacing: 4) {
                    row("HEX", colors.hex)
                    row("RGB", colors.rgbText)
                    row("HSL", colors.hslText)
                    row("SwiftUI", colors.swiftUIText)
                    row("0x", colors.hexIntText)
                }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.dim).frame(width: 52, alignment: .leading)
            Text(value).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).textSelection(.enabled)
            Spacer()
            Button {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string)
                copied = label
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if copied == label { copied = "" } }
            } label: {
                Image(systemName: copied == label ? "checkmark" : "doc.on.doc").font(.system(size: 10))
                    .foregroundStyle(copied == label ? .green : Theme.dim).frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.row))
    }
}
