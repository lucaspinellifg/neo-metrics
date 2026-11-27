import Foundation
import IOKit

/// Texto em português se o Mac estiver em português; senão, em inglês.
let isPortuguese = (Locale.preferredLanguages.first ?? "en").hasPrefix("pt")
func L(_ pt: String, _ en: String) -> String { isPortuguese ? pt : en }

/// Informações do Mac em que o app está rodando.
enum Device {
    /// Nome comercial, ex. "MacBook Air" (de "MacBook Air (13-inch, M5)").
    static let name: String = {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        defer { IOObjectRelease(entry) }
        if entry != 0,
           let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data,
           let full = String(data: data, encoding: .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")),
           !full.isEmpty {
            return full.components(separatedBy: " (").first ?? full
        }
        return "Mac"
    }()

    static let hasBattery: Bool = {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        defer { if s != 0 { IOObjectRelease(s) } }
        return s != 0
    }()

    static var symbol: String {
        if name.hasPrefix("MacBook") { return "laptopcomputer" }
        if name.hasPrefix("Mac mini") { return "macmini" }
        if name.hasPrefix("Mac Studio") { return "macstudio" }
        if name.hasPrefix("Mac Pro") { return "macpro.gen3" }
        return "desktopcomputer"
    }

    /// Nome dos núcleos rápidos: "Super" no M5, "Performance" do M1 ao M4.
    static let fastCoresName: String = {
        var buf = [CChar](repeating: 0, count: 64)
        var size = buf.count
        let raw = sysctlbyname("hw.perflevel0.name", &buf, &size, nil, 0) == 0 ? String(cString: buf) : "Performance"
        return raw == "Performance" ? L("Desempenho", "Performance") : raw
    }()
}
