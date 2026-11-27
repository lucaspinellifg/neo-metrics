import AppKit
import SwiftUI
import ServiceManagement

/// O que aparece no widget. Tudo ligado por padrão.
enum Pref {
    static let ringTemp = "ring.temp"
    static let ringCPU = "ring.cpu"
    static let ringRAM = "ring.ram"
    static let ringBattery = "ring.battery"
    static let rowCores = "row.cores"
    static let rowGPU = "row.gpu"
    static let rowCharge = "row.charge"
    static let rowHealth = "row.health"
    static let rowNetwork = "row.network"
    static let rowDisk = "row.disk"
    static let rowApps = "row.apps"
}

struct SettingsView: View {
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
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    private var ringsOn: Int { [ringTemp, ringCPU, ringRAM, ringBattery && Device.hasBattery].filter { $0 }.count }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(L("Sempre visível", "Always visible")) {
                    ring(L("Temperatura da CPU", "CPU temperature"), "thermometer.medium", $ringTemp)
                    ring(L("Uso da CPU", "CPU usage"), "cpu", $ringCPU)
                    ring(L("Memória RAM", "Memory"), "memorychip", $ringRAM)
                    if Device.hasBattery { ring(L("Temperatura da bateria", "Battery temperature"), "battery.75percent", $ringBattery) }
                }
                Section(L("Ao expandir", "When expanded")) {
                    row(L("Núcleos \(Device.fastCoresName) / Eficiência", "\(Device.fastCoresName) / Efficiency cores"), "cpu", $rowCores)
                    row("GPU", "square.stack.3d.up", $rowGPU)
                    if Device.hasBattery {
                        row(L("Carga da bateria", "Battery charge"), "powerplug", $rowCharge)
                        row(L("Saúde e ciclos", "Health and cycles"), "waveform.path.ecg", $rowHealth)
                    }
                    row(L("Rede", "Network"), "arrow.up.arrow.down", $rowNetwork)
                    row(L("SSD livre", "Free SSD"), "internaldrive", $rowDisk)
                    row(L("Apps que mais consomem", "Top apps"), "square.grid.2x2", $rowApps)
                }
                Section {
                    Toggle(isOn: $openAtLogin) {
                        item(L("Abrir ao iniciar o Mac", "Open at login"), "power")
                    }
                    .onChange(of: openAtLogin) { _, on in
                        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                        openAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(red: 0x12 / 255, green: 0x10 / 255, blue: 0x4A / 255))
                    .frame(width: 16, height: 16)
                    .overlay(NeoN().fill(Color.white, style: FillStyle(eoFill: true)).frame(width: 10, height: 10.5))
                Text("Developed by ").foregroundStyle(.secondary) + Text("Neo Co.").fontWeight(.medium)
            }
            .font(.system(size: 11))
            .padding(.bottom, 14)
        }
        .frame(width: 340)
        .fixedSize()
    }

    private func item(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(.secondary)
            Text(title)
        }
    }

    private func ring(_ title: String, _ symbol: String, _ value: Binding<Bool>) -> some View {
        // Pelo menos um anel fica sempre ligado.
        Toggle(isOn: value) { item(title, symbol) }
            .disabled(value.wrappedValue && ringsOn == 1)
    }

    private func row(_ title: String, _ symbol: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) { item(title, symbol) }
    }
}

final class SettingsWindow {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "Neo Metrics"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
