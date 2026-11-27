import SwiftUI

final class Model: ObservableObject {
    @Published var s = Snapshot()
    @Published var expanded = false
    @Published var dimmed = false
    @Published var apps: [AppStat] = []
    /// Lugar da linha "Apps" dentro do widget (topo-esquerda), pra saber quando o mouse está nela.
    var appsRowFrame: CGRect = .zero
    var appsPopupVisible = false
    private let metrics = Metrics()
    private let usage = AppUsage()
    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 0.3
    }

    private func refresh() {
        s = metrics.read()
        if expanded || appsPopupVisible { refreshApps() }
    }

    /// Só lê os apps com o widget expandido (economiza CPU).
    func refreshApps() {
        guard UserDefaults.standard.object(forKey: Pref.rowApps) as? Bool ?? true else { return }
        apps = usage.read()
    }
}

// MARK: - Formatação

private func deg(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°" } ?? "–" }
private func pct(_ v: Double?) -> String { v.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }
private func gb(_ v: Double) -> String {
    let f = NumberFormatter(); f.locale = .current; f.minimumFractionDigits = 1; f.maximumFractionDigits = 1
    return (f.string(from: NSNumber(value: v)) ?? "\(v)") + " GB"
}
func memText(_ bytes: UInt64) -> String {
    let g = Double(bytes) / 1_073_741_824
    if g >= 1 { return gb(g) }
    return "\(Int((Double(bytes) / 1_048_576).rounded())) MB"
}
func cpuText(_ v: Double) -> String {
    let p = v * 100
    if p > 0 && p < 1 { return "<1%" }
    return "\(Int(p.rounded()))%"
}
private func rate(_ b: Double) -> String {
    let f = NumberFormatter(); f.locale = .current; f.maximumFractionDigits = 1; f.minimumFractionDigits = 0
    if b >= 1_000_000 { return (f.string(from: NSNumber(value: b / 1_000_000)) ?? "") + " MB/s" }
    f.maximumFractionDigits = 0
    return (f.string(from: NSNumber(value: b / 1_000)) ?? "") + " KB/s"
}

// MARK: - Componentes

private let label = Color.white.opacity(0.65)

struct Ring: View {
    let title: String
    let symbol: String
    let progress: Double
    let value: String

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 11)).foregroundStyle(label).padding(.bottom, 6)
            ZStack {
                Circle().stroke(Color.white.opacity(0.2), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: max(0.001, min(1, progress)))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.6), value: progress)
                Image(systemName: symbol).font(.system(size: 15, weight: .regular))
            }
            .frame(width: 40, height: 40)
            .padding(3)
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }
}

struct DetailRow: View {
    let symbol: String
    let title: String
    let value: String
    var chevron = false

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 16)
                Text(title)
            }
            .foregroundStyle(Color.white.opacity(0.75))
            Spacer()
            Text(value).fontWeight(.medium).monospacedDigit().lineLimit(1)
            if chevron { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.white.opacity(0.6)) }
        }
        .font(.system(size: 12))
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

/// O N da Neo Co., redesenhado em vetor a partir de neoco-simbolo-n-branco.png.
struct NeoN: Shape {
    func path(in r: CGRect) -> Path {
        let ox = 230.0, oy = 225.0, w = 1425.0, h = 1495.0
        func p(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: r.minX + (x - ox) / w * r.width, y: r.minY + (y - oy) / h * r.height)
        }
        var path = Path()
        path.move(to: p(230, 280))
        path.addQuadCurve(to: p(285, 225), control: p(230, 225))
        path.addLine(to: p(515, 225))
        path.addQuadCurve(to: p(580, 255), control: p(555, 225))
        path.addLine(to: p(1255, 1010))
        path.addLine(to: p(1255, 280))
        path.addQuadCurve(to: p(1310, 225), control: p(1255, 225))
        path.addLine(to: p(1600, 225))
        path.addQuadCurve(to: p(1655, 290), control: p(1655, 225))
        path.addLine(to: p(1655, 1665))
        path.addQuadCurve(to: p(1600, 1720), control: p(1655, 1720))
        path.addLine(to: p(285, 1720))
        path.addQuadCurve(to: p(230, 1665), control: p(230, 1720))
        path.closeSubpath()
        path.move(to: p(615, 795))
        path.addLine(to: p(615, 1360))
        path.addLine(to: p(1080, 1360))
        path.closeSubpath()
        return path
    }
}

// MARK: - Widget

/// Tamanhos iguais aos widgets do macOS: médio 342x162, grande 342x342.
enum WidgetSize {
    static let width: CGFloat = 342
    static let compact: CGFloat = 162
    static let expanded: CGFloat = 342
}

struct WidgetView: View {
    @ObservedObject var model: Model
    @AppStorage(Pref.ringTemp) private var ringTemp = true
    @AppStorage(Pref.ringCPU) private var ringCPU = true
    @AppStorage(Pref.ringRAM) private var ringRAM = true
    @AppStorage(Pref.ringBattery) private var ringBattery = true
    @AppStorage(Pref.rowCores) private var rowCores = true
    @AppStorage(Pref.rowGPU) private var rowGPU = true
    @AppStorage(Pref.rowCharge) private var rowCharge = true
    @AppStorage(Pref.rowHealth) private var rowHealth = true
    @AppStorage(Pref.rowNetwork) private var rowNetwork = true
    @AppStorage(Pref.rowDisk) private var rowDisk = true
    @AppStorage(Pref.rowApps) private var rowApps = true

    var body: some View {
        let s = model.s
        VStack(alignment: .leading, spacing: 0) {
            // Parte compacta: exatamente o tamanho do widget médio.
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: Device.symbol).font(.system(size: 12))
                    Text(Device.name).font(.system(size: 13, weight: .medium))
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    if ringTemp { Ring(title: L("Temp.", "Temp."), symbol: "thermometer.medium", progress: (s.cpuTemp ?? 0) / 100, value: deg(s.cpuTemp)) }
                    if ringCPU { Ring(title: "CPU", symbol: "cpu", progress: s.cpuUsage, value: pct(s.cpuUsage)) }
                    if ringRAM { Ring(title: "RAM", symbol: "memorychip", progress: s.ramTotalGB > 0 ? s.ramUsedGB / s.ramTotalGB : 0, value: gb(s.ramUsedGB)) }
                    if ringBattery && Device.hasBattery { Ring(title: L("Bateria", "Battery"), symbol: "battery.75percent", progress: (s.batteryTemp ?? 0) / 100, value: deg(s.batteryTemp)) }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 15)
            .padding(.bottom, 14)
            .frame(height: WidgetSize.compact)

            if model.expanded {
                VStack(spacing: 0) {
                    Divider().overlay(Color.white.opacity(0.22)).padding(.bottom, 2)
                    if rowCores { DetailRow(symbol: "cpu", title: L("Núcleos \(Device.fastCoresName) / Eficiência", "\(Device.fastCoresName) / Efficiency cores"), value: "\(pct(s.superUsage)) · \(pct(s.efficiencyUsage))") }
                    if rowGPU { DetailRow(symbol: "square.stack.3d.up", title: "GPU", value: "\(pct(s.gpuUsage)) · \(deg(s.gpuTemp))") }
                    if rowCharge && Device.hasBattery { DetailRow(symbol: "powerplug", title: L("Carga", "Charge"), value: batteryText(s)) }
                    if rowHealth && Device.hasBattery { DetailRow(symbol: "waveform.path.ecg", title: L("Saúde · ciclos", "Health · cycles"), value: "\(s.batteryHealth.map { "\($0)%" } ?? "–") · \(s.cycles.map(String.init) ?? "–")") }
                    if rowNetwork { DetailRow(symbol: "arrow.up.arrow.down", title: L("Rede", "Network"), value: "\(rate(s.netDown)) ↓ · \(rate(s.netUp)) ↑") }
                    if rowDisk { DetailRow(symbol: "internaldrive", title: L("SSD livre", "Free SSD"), value: s.diskFreeGB.map { "\(Int($0.rounded())) GB" } ?? "–") }
                    if rowApps {
                        DetailRow(symbol: "square.grid.2x2", title: "Apps", value: topApp, chevron: true)
                            .background(GeometryReader { g in
                                Color.clear
                                    .onAppear { model.appsRowFrame = g.frame(in: .global) }
                                    .onChange(of: g.frame(in: .global)) { _, f in model.appsRowFrame = f }
                            })
                            .onDisappear { model.appsRowFrame = .zero }
                    }
                    Spacer(minLength: 0)
                    Divider().overlay(Color.white.opacity(0.22))
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(0.2))
                            .frame(width: 16, height: 16)
                            .overlay(NeoN().fill(Color.white, style: FillStyle(eoFill: true)).frame(width: 10, height: 10.5))
                        Text("Developed by ").foregroundStyle(Color.white.opacity(0.6))
                            + Text("Neo Co.").fontWeight(.medium).foregroundStyle(Color.white.opacity(0.85))
                    }
                    .font(.system(size: 11))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 7)
                    .padding(.bottom, 11)
                }
                .frame(height: WidgetSize.expanded - WidgetSize.compact)
                .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .opacity(model.dimmed ? 0.72 : 1)
        .animation(.easeInOut(duration: 0.35), value: model.dimmed)
        .padding(.horizontal, 16)
        .frame(width: WidgetSize.width, height: model.expanded ? WidgetSize.expanded : WidgetSize.compact, alignment: .top)
    }

    private var topApp: String {
        guard let a = model.apps.first else { return "–" }
        return "\(a.name) · \(cpuText(a.cpu))"
    }

    private func batteryText(_ s: Snapshot) -> String {
        guard let p = s.batteryPercent else { return "–" }
        let state = s.charging ? L("carregando", "charging") : (s.pluggedIn ? L("na tomada", "plugged in") : L("na bateria", "on battery"))
        return "\(p)% · \(state)"
    }
}

// MARK: - Popup dos apps

struct AppsView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "square.grid.2x2").font(.system(size: 12))
                    Text("Apps").font(.system(size: 13, weight: .medium))
                }
                Spacer()
                Text("CPU").frame(width: 42, alignment: .trailing)
                Text("RAM").frame(width: 58, alignment: .trailing)
            }
            .font(.system(size: 11))
            .foregroundStyle(Color.white.opacity(0.65))
            .padding(.bottom, 8)
            if model.apps.isEmpty {
                Text(L("Carregando…", "Loading…")).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.65)).padding(.vertical, 4)
            }
            ForEach(model.apps.prefix(8)) { a in
                HStack(spacing: 8) {
                    if let icon = a.icon { Image(nsImage: icon).resizable().frame(width: 18, height: 18) }
                    Text(a.name).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 6)
                    Text(cpuText(a.cpu)).fontWeight(.medium).frame(width: 42, alignment: .trailing)
                    Text(memText(a.memoryBytes)).foregroundStyle(Color.white.opacity(0.75)).frame(width: 58, alignment: .trailing)
                }
                .font(.system(size: 12))
                .monospacedDigit()
                .padding(.vertical, 3)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: 290, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
