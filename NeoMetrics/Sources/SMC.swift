// Leitura do SMC (chip de controle do sistema) para as temperaturas.
// Técnica baseada no Stats (github.com/exelban/stats), licença MIT.
// Copyright (c) 2019 Serhiy Mytrovtsiy. Ver LICENSE-STATS.txt.

import Foundation
import IOKit

private struct SMCKeyData {
    struct Vers { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0; var release: UInt16 = 0 }
    struct LimitData { var version: UInt16 = 0, length: UInt16 = 0; var cpuPLimit: UInt32 = 0, gpuPLimit: UInt32 = 0, memPLimit: UInt32 = 0 }
    struct KeyInfo { var dataSize: UInt32 = 0, dataType: UInt32 = 0; var dataAttributes: UInt8 = 0 }
    var key: UInt32 = 0
    var vers = Vers()
    var pLimitData = LimitData()
    var keyInfo = KeyInfo()
    var padding: UInt16 = 0
    var result: UInt8 = 0, status: UInt8 = 0, data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
        (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
         0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}

final class SMC {
    private var conn: io_connect_t = 0
    private var sizes: [UInt32: UInt32] = [:]

    /// Chaves de temperatura encontradas nesta máquina, agrupadas.
    private(set) var cpuKeys: [UInt32] = []
    private(set) var gpuKeys: [UInt32] = []
    private(set) var batteryKeys: [UInt32] = []

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == kIOReturnSuccess else { return nil }
        discoverKeys()
    }

    deinit { IOServiceClose(conn) }

    private func call(_ input: inout SMCKeyData) -> SMCKeyData? {
        var output = SMCKeyData()
        var size = MemoryLayout<SMCKeyData>.stride
        let r = IOConnectCallStructMethod(conn, 2, &input, MemoryLayout<SMCKeyData>.stride, &output, &size)
        return (r == kIOReturnSuccess && output.result == 0) ? output : nil
    }

    private static func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static let fltType = fourCC("flt ")

    private func info(_ key: UInt32) -> (type: UInt32, size: UInt32)? {
        var i = SMCKeyData(); i.key = key; i.data8 = 9
        guard let o = call(&i) else { return nil }
        return (o.keyInfo.dataType, o.keyInfo.dataSize)
    }

    private func bytes(_ key: UInt32, size: UInt32) -> [UInt8]? {
        var r = SMCKeyData(); r.key = key; r.keyInfo.dataSize = size; r.data8 = 5
        guard let o = call(&r) else { return nil }
        return withUnsafeBytes(of: o.bytes) { Array($0.prefix(Int(size))) }
    }

    func float(_ key: UInt32) -> Double? {
        guard let b = bytes(key, size: 4), b.count == 4 else { return nil }
        let v = Double(b.withUnsafeBytes { $0.load(as: Float.self) })
        return (v > 1 && v < 130) ? v : nil
    }

    /// Percorre todas as chaves do SMC uma vez e guarda as de temperatura.
    /// Tp/Te = núcleos da CPU, Tg = GPU, TB = bateria (Apple Silicon).
    private func discoverKeys() {
        guard let cb = bytes(Self.fourCC("#KEY"), size: 4) else { return }
        let count = UInt32(cb[0]) << 24 | UInt32(cb[1]) << 16 | UInt32(cb[2]) << 8 | UInt32(cb[3])
        for idx in 0..<count {
            var i = SMCKeyData(); i.data8 = 8; i.data32 = idx
            guard let o = call(&i) else { continue }
            let k = o.key
            let c0 = UInt8(k >> 24 & 0xff), c1 = UInt8(k >> 16 & 0xff)
            guard c0 == UInt8(ascii: "T") else { continue }
            let isCPU = c1 == UInt8(ascii: "p") || c1 == UInt8(ascii: "e")
            let isGPU = c1 == UInt8(ascii: "g")
            let isBattery = c1 == UInt8(ascii: "B")
            guard isCPU || isGPU || isBattery,
                  let inf = info(k), inf.type == Self.fltType, inf.size == 4, float(k) != nil else { continue }
            if isCPU { cpuKeys.append(k) } else if isGPU { gpuKeys.append(k) } else { batteryKeys.append(k) }
        }
    }

    func average(_ keys: [UInt32]) -> Double? {
        let vals = keys.compactMap { float($0) }
        guard !vals.isEmpty else { return nil }
        return vals.reduce(0, +) / Double(vals.count)
    }
}
