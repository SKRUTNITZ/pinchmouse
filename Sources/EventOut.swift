// PinchMouse – performs Actions with CGEvent (mouse, scroll, keys, zoom) and runs menu tiles.
// Call from the main thread (TIS keyboard layout lookups need it).
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

final class EventOut {
    /// Last cursor position we set (scroll events are placed here).
    var lastPos: CGPoint = .zero
    /// true = only log to stderr, post nothing, run nothing (tests).
    var dryRun = false

    private let source = CGEventSource(stateID: .hidSystemState)
    /// Fractional scroll pixels not sent yet, so slow movement still scrolls.
    private(set) var restX = 0.0
    private(set) var restY = 0.0
    /// Zoom keys for the current keyboard layout, keyed by input source id.
    private var zoomCache: (layoutID: String, plus: (CGKeyCode, CGEventFlags), minus: (CGKeyCode, CGEventFlags))?

    // MARK: - Actions

    func perform(_ a: Action) {
        switch a {
        case let .move(p, dragging):
            mouse(dragging ? .leftMouseDragged : .mouseMoved, p, button: .left)
        case let .down(p):
            mouse(.leftMouseDown, p, button: .left, clickState: 1)
        case let .up(p):
            mouse(.leftMouseUp, p, button: .left, clickState: 1)
        case let .click(p, n):
            let n = max(1, n)
            mouse(.leftMouseDown, p, button: .left, clickState: n)
            mouse(.leftMouseUp, p, button: .left, clickState: n)
        case let .rightClick(p):
            mouse(.rightMouseDown, p, button: .right, clickState: 1)
            mouse(.rightMouseUp, p, button: .right, clickState: 1)
        case let .scroll(dx, dy, phase):
            if phase == 1 { restX = 0; restY = 0 }
            wheel(dx, dy, scrollPhase: phase, momentumPhase: 0)
            if phase == 4 { restX = 0; restY = 0 }
        case let .momentum(dx, dy, phase):
            wheel(dx, dy, scrollPhase: 0, momentumPhase: phase)
            if phase == 3 { restX = 0; restY = 0 }
        case let .zoom(dir):
            zoom(dir)
        case .pause, .menuShow, .menuSelect, .menuHide, .hud:
            break   // handled by App
        }
    }

    private func mouse(_ type: CGEventType, _ p: CGPoint, button: CGMouseButton, clickState: Int? = nil) {
        lastPos = p
        if dryRun { log("mouse \(type.rawValue) \(p) click=\(clickState ?? 0)"); return }
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        if let n = clickState { e.setIntegerValueField(.mouseEventClickState, value: Int64(n)) }
        e.post(tap: .cghidEventTap)
    }

    // MARK: - Scroll

    /// Adds the fractional rest, returns whole pixels to send and keeps the new rest.
    func quantize(_ dx: Double, _ dy: Double) -> (Int32, Int32) {
        let tx = dx + restX, ty = dy + restY
        // Tiny epsilon so 0.3 * 10 gives 3 px, not 2 + 0.999… rest.
        let ix = (tx + (tx >= 0 ? 1e-9 : -1e-9)).rounded(.towardZero)
        let iy = (ty + (ty >= 0 ? 1e-9 : -1e-9)).rounded(.towardZero)
        restX = tx - ix; restY = ty - iy
        return (Int32(clamping: Int(ix)), Int32(clamping: Int(iy)))
    }

    private func wheel(_ dx: Double, _ dy: Double, scrollPhase: Int, momentumPhase: Int) {
        let (ix, iy) = quantize(dx, dy)
        // Nothing to send mid-gesture: skip. Began/ended/momentum begin/end are always sent.
        let midGesture = scrollPhase == 2 || momentumPhase == 2
        if midGesture && ix == 0 && iy == 0 { return }
        if dryRun { log("scroll dx=\(ix) dy=\(iy) phase=\(scrollPhase) momentum=\(momentumPhase)"); return }
        guard let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                              wheel1: iy, wheel2: ix, wheel3: 0) else { return }
        e.location = lastPos
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(scrollPhase))
        e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentumPhase))
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(iy))
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(ix))
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(iy))
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(ix))
        e.post(tap: .cghidEventTap)
    }

    // MARK: - Keys

    func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
        if dryRun { log("key \(code) flags=\(flags.rawValue)"); return }
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func zoom(_ dir: Int) {
        guard dir != 0 else { return }
        let k = zoomKeys()
        let (code, extra) = dir > 0 ? k.plus : k.minus
        key(code, flags: extra.union(.maskCommand))
    }

    /// Key codes for "+" (fallback "=") and "-" in the CURRENT keyboard layout. Cached per layout.
    func zoomKeys() -> (plus: (CGKeyCode, CGEventFlags), minus: (CGKeyCode, CGEventFlags)) {
        let id = EventOut.currentLayoutID()
        if let c = zoomCache, c.layoutID == id { return (c.plus, c.minus) }
        let plus = EventOut.findKey("+", allowShift: false)
            ?? EventOut.findKey("=", allowShift: false)
            ?? EventOut.findKey("+", allowShift: true)
            ?? (CGKeyCode(kVK_ANSI_Equal), [])
        let minus = EventOut.findKey("-", allowShift: false)
            ?? EventOut.findKey("-", allowShift: true)
            ?? (CGKeyCode(kVK_ANSI_Minus), [])
        zoomCache = (id, plus, minus)
        return (plus, minus)
    }

    private static func currentLayoutID() -> String {
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return "" }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    /// Finds the key code that types `char` in the current layout (no modifier, or shift if allowed).
    static func findKey(_ char: String, allowShift: Bool) -> (CGKeyCode, CGEventFlags)? {
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let modStates: [(UInt32, CGEventFlags)] = allowShift
            ? [(UInt32((shiftKey >> 8) & 0xFF), .maskShift)]
            : [(0, [])]
        return bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            for (mod, flags) in modStates {
                for code in 0..<128 {
                    var dead: UInt32 = 0
                    var len = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    let err = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), mod,
                                             UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                             &dead, chars.count, &len, &chars)
                    if err == noErr, len > 0, String(utf16CodeUnits: chars, count: len) == char {
                        return (CGKeyCode(code), flags)
                    }
                }
            }
            return nil
        }
    }

    // MARK: - Tiles

    func runTile(_ tile: Tile, pause: () -> Void, hud: (String) -> Void) {
        let cmd = tile.cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        switch cmd {
        case "@pause":
            pause(); return
        case "@return":
            key(CGKeyCode(kVK_Return)); return
        case "@escape":
            key(CGKeyCode(kVK_Escape)); return
        case "@spotlight":
            key(CGKeyCode(kVK_Space), flags: .maskCommand); return
        case "@mission":
            launch("/usr/bin/open", ["-a", "Mission Control"]); return
        case "@dictation":
            if dryRun { log("dictation"); return }
            if !EventOut.pressDictationMenu() { hud("Dictation not found here") }
            return
        default:
            break
        }
        if cmd.hasPrefix("@terminal") {
            let script = String(cmd.dropFirst("@terminal".count)).trimmingCharacters(in: .whitespaces)
            let esc = script.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            launch("/usr/bin/osascript", [
                "-e", "tell application \"Terminal\" to do script \"\(esc)\"",
                "-e", "tell application \"Terminal\" to activate",
            ])
            return
        }
        guard !cmd.isEmpty else { return }
        launch("/bin/zsh", ["-lc", cmd])
    }

    /// Starts a process in the background, does not wait.
    private func launch(_ path: String, _ args: [String]) {
        if dryRun { log("run \(path) \(args)"); return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { log("launch failed: \(path) \(error)") }
    }

    // MARK: - Dictation via Accessibility

    /// Presses the menu item whose title contains "dictation" (or Norwegian "dikter") in the frontmost app.
    static func pressDictationMenu() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.5)
        guard let bar = element(axApp, kAXMenuBarAttribute) else { return false }
        for barItem in children(bar) {
            for menu in children(barItem) where role(menu) == kAXMenuRole {
                if let item = findDictation(in: menu, depth: 0) {
                    return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                }
            }
        }
        return false
    }

    private static func findDictation(in menu: AXUIElement, depth: Int) -> AXUIElement? {
        for item in children(menu) {
            let title = (string(item, kAXTitleAttribute) ?? "").lowercased()
            if title.contains("dictation") || title.contains("dikter") { return item }
            if depth < 2 {
                for sub in children(item) where role(sub) == kAXMenuRole {
                    if let hit = findDictation(in: sub, depth: depth + 1) { return hit }
                }
            }
        }
        return nil
    }

    private static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    private static func element(_ el: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = attr(el, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        (attr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func string(_ el: AXUIElement, _ name: String) -> String? {
        attr(el, name) as? String
    }

    private static func role(_ el: AXUIElement) -> String {
        string(el, kAXRoleAttribute) ?? ""
    }

    // MARK: - Permissions / log

    static func accessibilityOK(prompt: Bool) -> Bool {
        // "AXTrustedCheckOptionPrompt" = kAXTrustedCheckOptionPrompt (literal avoids a global var).
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": prompt] as CFDictionary)
    }

    private func log(_ s: String) {
        FileHandle.standardError.write(("[EventOut] " + s + "\n").data(using: .utf8)!)
    }
}
