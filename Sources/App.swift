// PinchMouse – app entry, menu bar item, wiring between tracker, engine, overlay and event output.
import AppKit
import QuartzCore
import ServiceManagement

@main
enum PinchMouseMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var engine: GestureEngine!
    private var overlay: Overlay!
    private var out: EventOut!
    private var tracker: HandTracker!
    private var timer: Timer?
    private var statusItem: NSStatusItem!
    private var lastHandSeen = CACurrentMediaTime()
    private var axOK = false

    // menu items whose state changes
    private let cameraItem = NSMenuItem(title: "Camera on/off", action: #selector(toggleCamera), keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
    private let naturalItem = NSMenuItem(title: "Natural scrolling", action: #selector(toggleNatural), keyEquivalent: "")
    private let skeletonItem = NSMenuItem(title: "Show camera skeleton", action: #selector(toggleSkeleton), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Start at login", action: #selector(toggleLogin), keyEquivalent: "")
    private var speedItems: [NSMenuItem] = []
    private static let speeds: [(String, Double)] = [("Low", 1.0), ("Normal", 1.6), ("High", 2.6)]
    private static let gestures = [
        "Hand visible = cursor follows the knuckles",
        "Short thumb+index pinch = click",
        "Two quick pinches = double-click",
        "Pinch + move = scroll (release while moving = momentum)",
        "Pinch + hold still 0.55 s = grab and drag",
        "Thumb+middle finger pinch = right-click (experimental)",
        "Two hands pinched, apart/together = zoom (experimental)",
        "Open spread hand still 1 s = hand menu (experimental)",
        "Fist 1.2 s = pause/resume (experimental)",
        "Real mouse/trackpad used = hand pauses 1 s",
    ]

    // MARK: start

    func applicationDidFinishLaunching(_ note: Notification) {
        let cfg = Config.load()
        engine = GestureEngine(cfg: cfg, screen: CGDisplayBounds(CGMainDisplayID()))
        engine.realCursor = { CGEvent(source: nil)?.location ?? .zero }
        overlay = Overlay()
        overlay.cameraOn = false
        out = EventOut()
        out.dryRun = ProcessInfo.processInfo.environment["PINCHMOUSE_DRYRUN"] == "1"
        tracker = HandTracker()

        buildStatusItem()

        axOK = EventOut.accessibilityOK(prompt: true)
        if !axOK { overlay.hud("Give PinchMouse access: System Settings > Privacy & Security > Accessibility") }

        tracker.onFrame = { [weak self] f in self?.onFrame(f) }
        startCamera()

        let t = Timer(timeInterval: 1.0 / 60.0, target: self, selector: #selector(onTick), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t

        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func applicationWillTerminate(_ note: Notification) {
        releaseDragIfNeeded()
        tracker?.stop()
    }

    private func startCamera() {
        tracker.start { [weak self] ok, err in
            DispatchQueue.main.async {
                guard let self else { return }
                self.overlay.cameraOn = ok
                self.updateIcon()
                if ok {
                    self.lastHandSeen = CACurrentMediaTime()
                    if self.axOK {
                        self.overlay.hud("PinchMouse on – raise your hand")
                    } else {
                        self.overlay.hud("Give PinchMouse access: System Settings > Privacy & Security > Accessibility")
                    }
                } else {
                    self.overlay.hud("Camera failed: \(err ?? "unknown reason")")
                }
            }
        }
    }

    // MARK: per frame

    private func onFrame(_ f: HandFrame) {
        // (a) real mouse/trackpad moved -> hand yields
        if engine.controlling, let real = CGEvent(source: nil)?.location, dist(real, out.lastPos) > 8 {
            engine.externalMouse(real, t: f.t)
            out.lastPos = real
        }
        // (b)+(c)
        perform(engine.process(f))
        // (d)
        overlay.aspect = f.aspect
        overlay.update(engine: engine)
        // (e) low power when no hand for 3 s
        if !f.hands.isEmpty { lastHandSeen = f.t }
        let low = f.t - lastHandSeen > 3
        if tracker.lowPower != low { tracker.lowPower = low }
    }

    @objc private func onTick() {
        let acts = engine.tick(CACurrentMediaTime())
        guard !acts.isEmpty else { return }
        perform(acts)
        overlay.update(engine: engine)
    }

    private func perform(_ acts: [Action]) {
        for a in acts {
            switch a {
            case .move, .down, .up, .click, .rightClick, .scroll, .momentum, .zoom:
                out.perform(a)
            case .pause(let p):
                updateIcon()
                overlay.hud(p ? "Paused – make a fist again to resume" : "PinchMouse on")
            case .menuShow(let c):
                overlay.showMenu(tiles: engine.cfg.tiles, center: c)
            case .menuSelect(let i):
                overlay.hideMenu()
                let tiles = engine.cfg.tiles
                guard tiles.indices.contains(i) else { break }
                out.runTile(tiles[i], pause: { [weak self] in
                    guard let self else { return }
                    self.engine.setPaused(true)
                    self.updateIcon()
                    self.overlay.hud("Paused – make a fist again to resume")
                }, hud: { [weak self] s in
                    self?.overlay.hud(s)
                })
            case .menuHide:
                overlay.hideMenu()
            case .hud(let s):
                overlay.hud(s)
            }
        }
    }

    /// If the engine holds the mouse button down, let it go (camera off / quit).
    private func releaseDragIfNeeded() {
        guard let engine, let out, engine.style == .drag else { return }
        out.perform(.up(engine.cursor))
    }

    @objc private func screenChanged() {
        engine.screen = CGDisplayBounds(CGMainDisplayID())
        overlay.setScreen()
    }

    // MARK: status item

    private func updateIcon() {
        let title: String
        if !(overlay?.cameraOn ?? false) { title = "⏻" }
        else if engine.paused { title = "✊" }
        else { title = "✋" }
        statusItem?.button?.title = title
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "⏻"
        statusItem.button?.toolTip = "PinchMouse – hand control"

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        let head = NSMenuItem(title: "PinchMouse – hand control", action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        menu.addItem(.separator())

        for it in [cameraItem, pauseItem] { it.target = self; menu.addItem(it) }
        menu.addItem(.separator())
        for it in [naturalItem, skeletonItem] { it.target = self; menu.addItem(it) }

        let speedMenu = NSMenu()
        speedMenu.autoenablesItems = false
        for (i, s) in AppDelegate.speeds.enumerated() {
            let it = NSMenuItem(title: "\(s.0) \(String(format: "%.1f", s.1))", action: #selector(setSpeed(_:)), keyEquivalent: "")
            it.target = self
            it.tag = i
            speedMenu.addItem(it)
            speedItems.append(it)
        }
        let speedRoot = NSMenuItem(title: "Scroll speed", action: nil, keyEquivalent: "")
        speedRoot.submenu = speedMenu
        menu.addItem(speedRoot)

        let gMenu = NSMenu()
        gMenu.autoenablesItems = false
        for g in AppDelegate.gestures {
            let it = NSMenuItem(title: g, action: nil, keyEquivalent: "")
            it.isEnabled = false
            gMenu.addItem(it)
        }
        let gRoot = NSMenuItem(title: "Gestures", action: nil, keyEquivalent: "")
        gRoot.submenu = gMenu
        menu.addItem(gRoot)
        menu.addItem(.separator())

        let open = NSMenuItem(title: "Open settings", action: #selector(openSettings), keyEquivalent: "")
        let reload = NSMenuItem(title: "Reload settings", action: #selector(reloadSettings), keyEquivalent: "")
        for it in [open, reload, loginItem] { it.target = self; menu.addItem(it) }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        refreshMenu()
    }

    func menuWillOpen(_ menu: NSMenu) { refreshMenu() }

    private func refreshMenu() {
        let on = overlay?.cameraOn ?? false
        cameraItem.state = on ? .on : .off
        pauseItem.state = engine.paused ? .on : .off
        pauseItem.isEnabled = on
        naturalItem.state = engine.cfg.naturalScroll ? .on : .off
        skeletonItem.state = engine.cfg.showSkeleton ? .on : .off
        for (i, it) in speedItems.enumerated() {
            it.state = abs(engine.cfg.scrollScale - AppDelegate.speeds[i].1) < 0.05 ? .on : .off
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    private func saveCfg() {
        engine.cfg.save()
        refreshMenu()
    }

    // MARK: menu actions

    @objc private func toggleCamera() {
        if overlay.cameraOn {
            releaseDragIfNeeded()
            tracker.stop()
            overlay.cameraOn = false
            overlay.hideMenu()
            updateIcon()
            overlay.hud("Camera off")
        } else {
            startCamera()
        }
        refreshMenu()
    }

    @objc private func togglePause() {
        let p = !engine.paused
        if p { releaseDragIfNeeded() }
        engine.setPaused(p)
        updateIcon()
        overlay.hud(p ? "Paused – make a fist again to resume" : "PinchMouse on")
        refreshMenu()
    }

    @objc private func toggleNatural() {
        engine.cfg.naturalScroll.toggle()
        saveCfg()
        overlay.hud(engine.cfg.naturalScroll ? "Natural scrolling on" : "Natural scrolling off")
    }

    @objc private func toggleSkeleton() {
        engine.cfg.showSkeleton.toggle()
        saveCfg()
        overlay.update(engine: engine)
    }

    @objc private func setSpeed(_ sender: NSMenuItem) {
        guard AppDelegate.speeds.indices.contains(sender.tag) else { return }
        let s = AppDelegate.speeds[sender.tag]
        engine.cfg.scrollScale = s.1
        saveCfg()
        overlay.hud("Scroll speed: \(s.0)")
    }

    @objc private func openSettings() {
        if !FileManager.default.fileExists(atPath: Config.url.path) { engine.cfg.save() }
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        NSWorkspace.shared.open([Config.url], withApplicationAt: textEdit,
                                configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    @objc private func reloadSettings() {
        engine.cfg = Config.load()
        refreshMenu()
        overlay.update(engine: engine)
        overlay.hud("Settings reloaded")
    }

    @objc private func toggleLogin() {
        let svc = SMAppService.mainApp
        do {
            if svc.status == .enabled {
                try svc.unregister()
                overlay.hud("Will not start at login")
            } else {
                try svc.register()
                overlay.hud("Will start at login")
            }
        } catch {
            overlay.hud("Login item: \(error.localizedDescription)")
        }
        refreshMenu()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
