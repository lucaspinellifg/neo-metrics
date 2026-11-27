import AppKit
import SwiftUI
import ServiceManagement
import Combine

// MARK: - Janela presa no desktop

final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Recebe os cliques: arrastar move o widget, clique simples expande/recolhe,
/// clique direito abre o menu.
final class WidgetHostingView: NSHostingView<WidgetView> {
    var onToggle: (() -> Void)?
    var onMoved: (() -> Void)?
    var makeMenu: (() -> NSMenu)?
    /// Ponto em coordenadas do widget (topo-esquerda) está na linha "Apps"?
    var inAppsRow: ((CGPoint) -> Bool)?
    var onAppsHover: ((Bool) -> Void)?
    var onAppsClick: (() -> Void)?
    private var downPoint: NSPoint = .zero
    private var downOrigin: NSPoint = .zero
    private var dragged = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.userInfo?["apps"] != nil { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self, userInfo: ["apps": true]))
    }

    private func topLeftPoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onAppsHover?(inAppsRow?(topLeftPoint(event)) ?? false)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onAppsHover?(false)
    }

    override func mouseDown(with event: NSEvent) {
        downPoint = NSEvent.mouseLocation
        downOrigin = window?.frame.origin ?? .zero
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        let p = NSEvent.mouseLocation
        let dx = p.x - downPoint.x, dy = p.y - downPoint.y
        if !dragged && hypot(dx, dy) < 3 { return }
        dragged = true
        window?.setFrameOrigin(NSPoint(x: downOrigin.x + dx, y: downOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        if dragged { onMoved?() }
        else if inAppsRow?(topLeftPoint(event)) == true { onAppsClick?() }
        else { onToggle?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = makeMenu?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
}

// MARK: - Grade dos widgets do macOS
//
// Medido no macOS 27: células de 180 pt (widget de 162 + 18 de espaço),
// a grade começa a 8 pt do canto superior direito da área útil da tela,
// e cada widget fica 9 pt pra dentro da célula.

enum Grid {
    static let cell: CGFloat = 180
    static let margin: CGFloat = 8
    static let inset: CGFloat = 9

    /// Posição de encaixe mais próxima para o topo-esquerdo do widget.
    static func snap(topLeft p: NSPoint, width: CGFloat, on screen: NSScreen) -> NSPoint {
        let v = screen.visibleFrame
        let right = screen.frame.maxX - margin
        let top = v.maxY - margin
        let widthCells = ceil((width + 2 * inset) / cell)
        // colunas: borda esquerda da célula = right - cell * n
        let nRaw = (right - (p.x - inset)) / cell
        let maxN = floor((right - v.minX) / cell)
        let n = min(max(widthCells, nRaw.rounded()), maxN)
        let mRaw = (top - (p.y + inset)) / cell
        let maxM = max(0, floor((top - v.minY) / cell) - 1)
        let m = min(max(0, mRaw.rounded()), maxM)
        return NSPoint(x: right - cell * n + inset, y: top - cell * m - inset)
    }
}

// MARK: - Log de foco (diagnóstico, desligado por padrão)

enum FocusLog {
    private static var last = ""
    private static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/NeoMetrics-foco.log")
    static func write(_ line: String) {
        // Desligado por padrão. Liga com: defaults write co.neo.neometrics debugFocus -bool true
        guard UserDefaults.standard.bool(forKey: "debugFocus") else { return }
        guard line != last else { return }
        last = line
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
        let text = "\(f.string(from: Date())) \(line)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(text.data(using: .utf8)!); try? h.close() }
        else { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: DesktopWindow!
    private var hosting: WidgetHostingView!
    private var tint: NSView!
    private let model = Model()
    private let defaults = UserDefaults.standard
    private let radius: CGFloat = 22
    private var activity: NSObjectProtocol?
    private var watchGeneration = 0
    private var lastInput = Date.distantPast
    private let settings = SettingsWindow()
    private var appsPanel: NSPanel?
    private var appsTint: NSView?
    private var appsPinned = false
    private var appsWatch: Timer?
    private var appsSizeSink: AnyCancellable?

    private static let gray = NSColor(srgbRed: 0x7B / 255, green: 0x80 / 255, blue: 0x89 / 255, alpha: 0.55)
    private static let dark = NSColor(white: 0, alpha: 0.6)

    func applicationDidFinishLaunching(_ notification: Notification) {
        hosting = WidgetHostingView(rootView: WidgetView(model: model))
        hosting.onToggle = { [weak self] in self?.toggle() }
        hosting.onMoved = { [weak self] in self?.snapAndSave() }
        hosting.makeMenu = { [weak self] in self?.menu() ?? NSMenu() }
        hosting.inAppsRow = { [weak self] p in
            guard let self, self.model.expanded else { return false }
            return self.model.appsRowFrame.insetBy(dx: -16, dy: 0).contains(p)
        }
        hosting.onAppsHover = { [weak self] inside in if inside { self?.showApps() } }
        hosting.onAppsClick = { [weak self] in
            guard let self else { return }
            if self.appsPinned { self.hideApps() } else { self.appsPinned = true; self.showApps() }
        }

        let size = NSSize(width: WidgetSize.width, height: WidgetSize.compact)
        window = DesktopWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.appearance = NSAppearance(named: .darkAqua)

        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.roundedMask(radius: radius)
        background.autoresizingMask = [.width, .height]

        tint = NSView()
        tint.wantsLayer = true
        tint.layer?.backgroundColor = Self.gray.cgColor
        tint.layer?.cornerRadius = radius
        tint.layer?.cornerCurve = .continuous
        tint.layer?.borderColor = NSColor(white: 1, alpha: 0.12).cgColor
        tint.layer?.borderWidth = 0
        tint.autoresizingMask = [.width, .height]

        let container = NSView(frame: NSRect(origin: .zero, size: size))
        background.frame = container.bounds
        tint.frame = container.bounds
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(background)
        container.addSubview(tint)
        container.addSubview(hosting)
        window.contentView = container

        restorePosition()
        window.orderFront(nil)
        if CommandLine.arguments.contains("--expanded") { toggle() }
        if CommandLine.arguments.contains("--apps") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.appsPinned = true; self?.showApps() }
        }

        if !defaults.bool(forKey: "loginConfigured") {
            defaults.set(true, forKey: "loginConfigured")
            try? SMAppService.mainApp.register()
        }

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // Cliques em qualquer lugar da tela (outros apps) e nas nossas janelas.
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.lastInput = Date()
            self?.hideApps()
            self?.handleClick()
        }
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .swipe]) { [weak self] _ in
            self?.lastInput = Date()
        }
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            // Clicar no nosso widget (expandir) não muda o escuro/colorido, igual aos da Apple.
            FocusLog.write("clique no Neo Metrics: sem mudança")
            return e
        }
        // Sem App Nap: o widget atualiza ao vivo.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "Widget de desktop ao vivo")
        setDimmed(true)
        // Sinal medido do sistema: os widgets da Apple ficam coloridos exatamente enquanto a
        // camada "mostrar mesa" do WindowManager está na tela, e escurecem quando ela sai.
        // Isso cobre também gestos, cantos ativos e cliques que o monitor não pega.
        // Pra gastar pouco: checa a cada 0,1 s só até 1,5 s depois de um clique ou gesto;
        // fora isso, a cada 1 s (cantos ativos, atalhos).
        var wasRevealed = desktopRevealed()
        var tick = 0
        let poll = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            tick += 1
            guard Date().timeIntervalSince(self.lastInput) < 1.5 || tick % 10 == 0 else { return }
            let revealed = self.desktopRevealed()
            if revealed != wasRevealed {
                FocusLog.write(revealed ? "mesa revelada (sinal do sistema) -> colorido" : "mesa fechada (sinal do sistema) -> escuro")
                self.setDimmed(!revealed)
                wasRevealed = revealed
            }
        }
        RunLoop.main.add(poll, forMode: .common)
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    // MARK: Desktop em foco ou não (igual aos widgets do macOS)
    //
    // Medido no macOS 27: os widgets da Apple ficam coloridos quando você clica
    // no papel de parede e escurecem quando você clica numa
    // janela ou troca de app. Trazer o Finder pra frente sozinho não muda nada.

    private func handleClick() {
        let m = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let point = CGPoint(x: m.x, y: primaryHeight - m.y)   // coordenadas do CGWindowList (topo-esquerda)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let me = ProcessInfo.processInfo.processIdentifier
        // Clicar num widget (nosso ou da Apple) não muda nada: os da Apple continuam
        // como estavam (medido).
        let onWidget = list.contains { w in
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard layer < 0, layer > Int(CGWindowLevelForKey(.desktopIconWindow)),
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            return CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0).insetBy(dx: 9, dy: 9).contains(point)
        }
        if onWidget {
            FocusLog.write("clique num widget: sem mudança")
            return
        }
        for w in list {
            guard let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0).contains(point),
                  ((w[kCGWindowAlpha as String] as? CGFloat) ?? 1) > 0 else { continue }
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            let owner = w[kCGWindowOwnerPID as String] as? pid_t
            let name = w[kCGWindowOwnerName as String] as? String ?? "?"
            // Camada do Notification Center sobre a tela (aparece ao mexer nos widgets): sem mudança.
            if name == "Notification Center" {
                FocusLog.write("clique na camada dos widgets (Notification Center): sem mudança")
                return
            }
            if layer >= 20 {
                FocusLog.write("clique em \(name) (barra/Dock) layer=\(layer): sem mudança")
                return
            }
            // WindowManager: camada que o macOS põe sobre o papel de parede quando
            // você clica nele pra mostrar a mesa. Clicar nela traz as janelas de volta
            // (e os widgets da Apple escurecem), mas se o clique chega no meio da
            // animação (ou por algum bug) o macOS ignora e as janelas não voltam.
            // Então não muda nada no clique: fica olhando a camada a cada 50 ms e só
            // escurece quando ela some de fato (janelas de volta).
            if name == "WindowManager" {
                FocusLog.write("clique na camada do mostrar mesa: aguardando as janelas voltarem")
                watchGeneration += 1
                let generation = watchGeneration
                let start = Date()
                // Medido: quando as janelas voltam, elas começam a se mexer ~20 ms
                // depois do clique; a camada só some no fim da animação (~250 ms).
                let before = visibleWindowArea()
                Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] t in
                    guard let self, generation == self.watchGeneration else { t.invalidate(); return }
                    let elapsed = Date().timeIntervalSince(start)
                    // Só conta se a área visível das janelas AUMENTOU (voltando), não se
                    // elas ainda estão saindo da tela (clique no meio da animação de saída).
                    if self.visibleWindowArea() > before + 2000 || !self.desktopRevealed() {
                        FocusLog.write(String(format: "janelas voltando após %.2fs -> escuro", elapsed))
                        self.setDimmed(true)
                        t.invalidate()
                    } else if elapsed > 1.0 {
                        FocusLog.write("clique ignorado pelo macOS, mesa continua -> colorido")
                        t.invalidate()
                    }
                }
                return
            }
            watchGeneration += 1
            let desktop = layer < 0 || owner == me
            FocusLog.write("clique em \(name) layer=\(layer) -> \(desktop ? "colorido" : "escuro")")
            setDimmed(!desktop)
            return
        }
        FocusLog.write("clique no vazio -> colorido")
        setDimmed(false)
    }

    /// Quanto das janelas dos apps está visível nas telas (cresce quando elas voltam).
    private func visibleWindowArea() -> CGFloat {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        // Telas em coordenadas do CGWindowList (topo-esquerda).
        let screens = NSScreen.screens.map { s in
            CGRect(x: s.frame.minX, y: primaryHeight - s.frame.maxY, width: s.frame.width, height: s.frame.height)
        }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var area: CGFloat = 0
        for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            for sc in screens { let i = r.intersection(sc); if !i.isNull { area += i.width * i.height } }
        }
        return area
    }

    /// A camada do "mostrar mesa" do macOS está na tela (janelas afastadas)?
    private func desktopRevealed() -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { w in
            (w[kCGWindowOwnerName as String] as? String) == "WindowManager"
                && (w[kCGWindowLayer as String] as? Int ?? 0) > 0
                && ((w[kCGWindowBounds as String] as? [String: CGFloat])?["Width"] ?? 0) > 200
        }
    }

    @objc private func appActivated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        // Trocar pra outro app (Cmd-Tab, Dock) escurece. Finder e o próprio widget dependem do clique.
        let ignored: Set<String> = ["com.apple.finder", "com.apple.notificationcenterui"]
        if app.processIdentifier != ProcessInfo.processInfo.processIdentifier && !ignored.contains(app.bundleIdentifier ?? "") {
            FocusLog.write("app ativado: \(app.localizedName ?? "?") -> escuro")
            setDimmed(true)
        }
    }

    private var dimmedSet = false
    private func setDimmed(_ dimmed: Bool) {
        guard !dimmedSet || model.dimmed != dimmed else { return }
        dimmedSet = true
        model.dimmed = dimmed
        guard let layer = tint.layer else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.35)
        layer.backgroundColor = (dimmed ? Self.dark : Self.gray).cgColor
        layer.borderWidth = dimmed ? 1 : 0
        CATransaction.commit()
    }

    // MARK: Expandir / recolher mantendo o topo no lugar

    private func toggle() {
        let top = window.frame.maxY
        model.expanded.toggle()
        if model.expanded {
            // Primeira leitura agora; a seguinte, logo depois, já tem a CPU de cada app.
            model.refreshApps()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.model.refreshApps() }
        } else {
            hideApps()
        }
        let height = model.expanded ? WidgetSize.expanded : WidgetSize.compact
        var frame = window.frame
        frame.size = NSSize(width: WidgetSize.width, height: height)
        frame.origin.y = top - height
        window.setFrame(frame, display: true)
    }

    // MARK: Popup dos apps

    private func appsRowOnScreen() -> NSRect {
        let r = model.appsRowFrame.insetBy(dx: -16, dy: 0)
        return NSRect(x: window.frame.minX + r.minX, y: window.frame.maxY - r.maxY, width: r.width, height: r.height)
    }

    private func showApps() {
        guard model.expanded, model.appsRowFrame != .zero else { return }
        if appsPanel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 290, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            p.appearance = NSAppearance(named: .darkAqua)
            p.hidesOnDeactivate = false

            let container = NSView(frame: p.contentView!.bounds)
            container.autoresizingMask = [.width, .height]
            let bg = NSVisualEffectView(frame: container.bounds)
            bg.material = .hudWindow
            bg.blendingMode = .behindWindow
            bg.state = .active
            bg.maskImage = Self.roundedMask(radius: 18)
            bg.autoresizingMask = [.width, .height]
            let t = NSView(frame: container.bounds)
            t.wantsLayer = true
            t.layer?.cornerRadius = 18
            t.layer?.cornerCurve = .continuous
            t.layer?.borderColor = NSColor(white: 1, alpha: 0.12).cgColor
            t.autoresizingMask = [.width, .height]
            let h = NSHostingView(rootView: AppsView(model: model))
            h.frame = container.bounds
            h.autoresizingMask = [.width, .height]
            container.addSubview(bg)
            container.addSubview(t)
            container.addSubview(h)
            p.contentView = container
            appsPanel = p
            appsTint = t
            // A lista muda de tamanho conforme os apps abertos.
            appsSizeSink = model.$apps.receive(on: RunLoop.main).sink { [weak self] _ in
                DispatchQueue.main.async { self?.positionApps() }
            }
        }
        appsTint?.layer?.backgroundColor = (model.dimmed ? Self.dark : Self.gray).cgColor
        appsTint?.layer?.borderWidth = model.dimmed ? 1 : 0
        if !model.appsPopupVisible {
            model.appsPopupVisible = true
            if model.apps.isEmpty { model.refreshApps() }
            positionApps()
            appsPanel?.alphaValue = 0
            appsPanel?.orderFront(nil)
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; appsPanel?.animator().alphaValue = 1 }
        }
        appsWatch?.invalidate()
        appsWatch = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            guard let self, let panel = self.appsPanel, !self.appsPinned else { return }
            let m = NSEvent.mouseLocation
            // Fecha quando o mouse sai da linha e do popup (com uma folga entre os dois).
            let bridge = self.appsRowOnScreen().union(panel.frame).insetBy(dx: 0, dy: -6)
            if !self.appsRowOnScreen().insetBy(dx: -4, dy: -4).contains(m) && !panel.frame.insetBy(dx: -8, dy: -8).contains(m) && !(bridge.contains(m) && self.betweenRowAndPanel(m)) {
                self.hideApps()
            }
        }
    }

    private func betweenRowAndPanel(_ m: NSPoint) -> Bool {
        guard let panel = appsPanel else { return false }
        let row = appsRowOnScreen()
        let gapMinX = min(row.maxX, panel.frame.maxX), gapMaxX = max(row.minX, panel.frame.minX)
        return m.x >= min(gapMinX, gapMaxX) && m.x <= max(gapMinX, gapMaxX) && m.y >= panel.frame.minY && m.y <= panel.frame.maxY
    }

    private func positionApps() {
        guard let panel = appsPanel, let content = panel.contentView?.subviews.last as? NSHostingView<AppsView> else { return }
        let size = content.fittingSize
        let screen = window.screen ?? NSScreen.screens.first!
        let v = screen.visibleFrame
        let gap: CGFloat = 12
        var x = window.frame.maxX + gap
        if x + size.width > v.maxX { x = window.frame.minX - gap - size.width }
        let row = appsRowOnScreen()
        var y = row.midY - size.height / 2
        y = min(max(y, v.minY + 8), v.maxY - 8 - size.height)
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    private func hideApps() {
        appsWatch?.invalidate()
        appsWatch = nil
        appsPinned = false
        guard model.appsPopupVisible, let panel = appsPanel else { return }
        model.appsPopupVisible = false
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; panel.animator().alphaValue = 0 }, completionHandler: { [weak self] in
            if self?.model.appsPopupVisible == false { panel.orderOut(nil) }
        })
    }

    // MARK: Posição na grade

    private func snapAndSave() {
        let screen = window.screen ?? NSScreen.main!
        let p = Grid.snap(topLeft: NSPoint(x: window.frame.minX, y: window.frame.maxY), width: WidgetSize.width, on: screen)
        var frame = window.frame
        frame.origin = NSPoint(x: p.x, y: p.y - frame.height)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            window.animator().setFrame(frame, display: true)
        }
        defaults.set(frame.minX, forKey: "x")
        defaults.set(frame.maxY, forKey: "top")
    }

    private func restorePosition() {
        // Tela principal (a da barra de menus), não a que estiver em foco.
        let screen = NSScreen.screens.first ?? NSScreen.main!
        let height = window.frame.height
        // Padrão: primeira posição da grade no canto superior esquerdo.
        var topLeft = Grid.snap(topLeft: NSPoint(x: screen.visibleFrame.minX, y: screen.visibleFrame.maxY), width: WidgetSize.width, on: screen)
        if defaults.object(forKey: "x") != nil {
            let saved = NSPoint(x: defaults.double(forKey: "x"), y: defaults.double(forKey: "top"))
            let target = NSScreen.screens.first { $0.frame.contains(NSPoint(x: saved.x + 1, y: saved.y - 1)) }
            if let target { topLeft = Grid.snap(topLeft: saved, width: WidgetSize.width, on: target) }
        }
        window.setFrame(NSRect(x: topLeft.x, y: topLeft.y - height, width: WidgetSize.width, height: height), display: false)
    }

    @objc private func screensChanged() { restorePosition() }

    // MARK: Configurações
    //
    // Abrir o app de novo (Finder, Launchpad, Spotlight) com ele já rodando
    // abre as configurações.

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    @objc private func openSettings() { settings.show() }

    // MARK: Menu

    private func menu() -> NSMenu {
        let m = NSMenu()
        let prefs = NSMenuItem(title: L("Configurações…", "Settings…"), action: #selector(openSettings), keyEquivalent: "")
        prefs.target = self
        m.addItem(prefs)
        m.addItem(.separator())
        let login = NSMenuItem(title: L("Abrir ao iniciar o Mac", "Open at login"), action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(login)
        let reset = NSMenuItem(title: L("Voltar pro canto da tela", "Move back to the corner"), action: #selector(resetPosition), keyEquivalent: "")
        reset.target = self
        m.addItem(reset)
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: L("Sair do Neo Metrics", "Quit Neo Metrics"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
        return m
    }

    @objc private func toggleLogin() {
        if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() } else { try? SMAppService.mainApp.register() }
    }

    @objc private func resetPosition() {
        defaults.removeObject(forKey: "x")
        defaults.removeObject(forKey: "top")
        restorePosition()
    }
}

@main
enum NeoMetricsApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
