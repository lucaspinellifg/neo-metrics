import AppKit
import Darwin

/// Consumo por app (não por processo): cada processo auxiliar (Chrome Helper,
/// renderizadores do Claude, WebContent do Safari...) conta pro app responsável.
struct AppStat: Identifiable {
    let id: pid_t
    let name: String
    let icon: NSImage?
    let cpu: Double        // fração da máquina inteira (0...1), igual ao anel de CPU
    let memoryBytes: UInt64
}

final class AppUsage {
    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private let responsible: ResponsibleFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFn.self)
    }()
    private let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
    private let tick: Double = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom)   // unidades mach -> ns
    }()
    private var lastCPU: [pid_t: UInt64] = [:]
    private var lastTime: UInt64 = 0

    /// Apps ordenados pelo uso de CPU (depois RAM). O primeiro chamado só tem RAM.
    func read() -> [AppStat] {
        let me = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != me }
        var byPid: [pid_t: NSRunningApplication] = [:]
        var byPath: [(String, NSRunningApplication)] = []
        for a in apps {
            byPid[a.processIdentifier] = a
            if let p = a.bundleURL?.path { byPath.append((p.hasSuffix("/") ? p : p + "/", a)) }
        }

        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))

        let now = mach_absolute_time()
        let elapsedNs = lastTime == 0 ? 0 : Double(now - lastTime) * tick
        var cpuNs: [pid_t: Double] = [:]
        var mem: [pid_t: UInt64] = [:]
        var newCPU: [pid_t: UInt64] = [:]
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)

        for pid in pids.prefix(n) where pid > 0 {
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard ok == 0 else { continue }
            // App dono deste processo.
            var owner: NSRunningApplication? = byPid[pid]
            if owner == nil, let r = responsible?(pid), r > 0 { owner = byPid[r] }
            if owner == nil, proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 {
                let path = String(cString: pathBuf)
                owner = byPath.first { path.hasPrefix($0.0) }?.1
            }
            guard let app = owner else { continue }
            let key = app.processIdentifier
            let total = info.ri_user_time + info.ri_system_time
            newCPU[pid] = total
            if let before = lastCPU[pid], total >= before { cpuNs[key, default: 0] += Double(total - before) * tick }
            mem[key, default: 0] += info.ri_phys_footprint
        }
        lastCPU = newCPU
        lastTime = now

        return mem.keys.compactMap { pid -> AppStat? in
            guard let app = byPid[pid] else { return nil }
            let cpu = elapsedNs > 0 ? min(1, (cpuNs[pid] ?? 0) / elapsedNs / cores) : 0
            return AppStat(id: pid, name: app.localizedName ?? "App", icon: app.icon, cpu: cpu, memoryBytes: mem[pid] ?? 0)
        }
        .sorted { $0.cpu != $1.cpu ? $0.cpu > $1.cpu : $0.memoryBytes > $1.memoryBytes }
    }
}
