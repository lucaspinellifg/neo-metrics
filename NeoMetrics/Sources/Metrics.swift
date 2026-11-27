import Foundation
import IOKit
import Darwin

struct Snapshot {
    var cpuTemp: Double?
    var cpuUsage: Double = 0          // 0...1
    var superUsage: Double = 0        // 0...1
    var efficiencyUsage: Double = 0   // 0...1
    var ramUsedGB: Double = 0
    var ramTotalGB: Double = 0
    var batteryTemp: Double?
    var gpuUsage: Double?             // 0...1
    var gpuTemp: Double?
    var batteryPercent: Int?
    var pluggedIn = false
    var charging = false
    var batteryHealth: Int?
    var cycles: Int?
    var netDown: Double = 0           // bytes/s
    var netUp: Double = 0
    var diskFreeGB: Double?
}

final class Metrics {
    private let smc = SMC()
    private var prevTicks: [[UInt32]] = []
    private var prevNet: (rx: UInt64, tx: UInt64, time: Date)?
    private let efficiencyCount: Int
    private var tick = 0
    private var cachedDisk: Double?
    private var cachedBattery: (health: Int?, cycles: Int?) = (nil, nil)

    init() {
        var n: Int32 = 0
        var size = MemoryLayout<Int32>.size
        // No Apple Silicon os núcleos de eficiência vêm primeiro na lista.
        if sysctlbyname("hw.perflevel1.logicalcpu", &n, &size, nil, 0) == 0 { efficiencyCount = Int(n) } else { efficiencyCount = 0 }
        _ = cpuTicks()
    }

    func read() -> Snapshot {
        var s = Snapshot()
        tick += 1

        if let smc {
            s.cpuTemp = smc.average(smc.cpuKeys)
            s.gpuTemp = smc.average(smc.gpuKeys)
            s.batteryTemp = smc.average(smc.batteryKeys)
        }

        let cpu = cpuUsage()
        s.cpuUsage = cpu.all; s.superUsage = cpu.superCores; s.efficiencyUsage = cpu.efficiency

        let mem = memory()
        s.ramUsedGB = mem.used; s.ramTotalGB = mem.total

        s.gpuUsage = gpuUsage()

        let bat = battery()
        s.batteryPercent = bat.percent; s.pluggedIn = bat.plugged; s.charging = bat.charging
        if tick % 30 == 1 { cachedBattery = (bat.health, bat.cycles) }
        s.batteryHealth = cachedBattery.health; s.cycles = cachedBattery.cycles

        let net = network()
        s.netDown = net.down; s.netUp = net.up

        if tick % 30 == 1 { cachedDisk = diskFree() }
        s.diskFreeGB = cachedDisk
        return s
    }

    // MARK: CPU

    private func cpuTicks() -> [[UInt32]] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        var out: [[UInt32]] = []
        for i in 0..<Int(count) {
            let base = i * Int(CPU_STATE_MAX)
            out.append((0..<Int(CPU_STATE_MAX)).map { UInt32(bitPattern: info[base + $0]) })
        }
        return out
    }

    private func cpuUsage() -> (all: Double, superCores: Double, efficiency: Double) {
        let now = cpuTicks()
        defer { prevTicks = now }
        guard prevTicks.count == now.count, !now.isEmpty else { return (0, 0, 0) }
        var busy = [Double](repeating: 0, count: now.count)
        var total = [Double](repeating: 0, count: now.count)
        for i in now.indices {
            let d = (0..<Int(CPU_STATE_MAX)).map { Double(now[i][$0] &- prevTicks[i][$0]) }
            let t = d.reduce(0, +)
            total[i] = t
            busy[i] = t - d[Int(CPU_STATE_IDLE)]
        }
        func ratio(_ r: Range<Int>) -> Double {
            let b = r.reduce(0.0) { $0 + busy[$1] }, t = r.reduce(0.0) { $0 + total[$1] }
            return t > 0 ? b / t : 0
        }
        let e = min(efficiencyCount, now.count)
        return (ratio(0..<now.count), ratio(e..<now.count), ratio(0..<e))
    }

    // MARK: Memória (mesma conta do Monitor de Atividade: app + wired + comprimida)

    private func memory() -> (used: Double, total: Double) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        guard r == KERN_SUCCESS else { return (0, total) }
        let page = Double(vm_kernel_page_size)
        let app = Double(stats.internal_page_count) - Double(stats.purgeable_count)
        let used = (app + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page / 1_073_741_824
        return (used, total)
    }

    // MARK: GPU

    private func gpuUsage() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }
        var result: Double?
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            if let stats = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let u = stats["Device Utilization %"] as? Int {
                result = max(result ?? 0, Double(u) / 100)
            }
        }
        return result
    }

    // MARK: Bateria

    private func battery() -> (percent: Int?, plugged: Bool, charging: Bool, health: Int?, cycles: Int?) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return (nil, false, false, nil, nil) }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess,
              let d = props?.takeRetainedValue() as? [String: Any] else { return (nil, false, false, nil, nil) }
        let percent = d["CurrentCapacity"] as? Int
        let plugged = (d["ExternalConnected"] as? Bool) ?? false
        let charging = (d["IsCharging"] as? Bool) ?? false
        let cycles = d["CycleCount"] as? Int
        var health: Int?
        if let data = d["BatteryData"] as? [String: Any],
           let design = data["DesignCapacity"] as? Int, design > 0,
           let nominal = (d["NominalChargeCapacity"] as? Int) ?? (data["NominalChargeCapacity"] as? Int) ?? (d["AppleRawMaxCapacity"] as? Int) {
            health = min(100, Int((Double(nominal) / Double(design) * 100).rounded()))
        }
        return (percent, plugged, charging, health, cycles)
    }

    // MARK: Rede

    private func network() -> (down: Double, up: Double) {
        var rx: UInt64 = 0, tx: UInt64 = 0
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let a = p {
            let name = String(cString: a.pointee.ifa_name)
            if a.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), name.hasPrefix("en"),
               let data = a.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                rx += UInt64(data.pointee.ifi_ibytes); tx += UInt64(data.pointee.ifi_obytes)
            }
            p = a.pointee.ifa_next
        }
        let now = Date()
        defer { prevNet = (rx, tx, now) }
        guard let prev = prevNet, rx >= prev.rx, tx >= prev.tx else { return (0, 0) }
        let dt = max(now.timeIntervalSince(prev.time), 0.1)
        return (Double(rx - prev.rx) / dt, Double(tx - prev.tx) / dt)
    }

    // MARK: Disco

    private func diskFree() -> Double? {
        let url = URL(fileURLWithPath: "/")
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let bytes = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return Double(bytes) / 1_000_000_000
    }
}
