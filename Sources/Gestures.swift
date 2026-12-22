// PinchMouse – gesture engine. Pure logic: HandFrame in, [Action] out. No AppKit.
import CoreGraphics
import Foundation

/// Per-hand measurements, all distances divided by hand size so they work near and far from the camera.
struct Features {
    var anchor: CGPoint      // knuckles (index+middle MCP): stays still when you pinch
    var pinchPt: CGPoint     // between thumb tip and index tip
    var scale: Double        // wrist -> middle knuckle
    var pinch: [Double]      // thumb tip -> index / middle / ring tip, / scale (inf = unknown)
    var ratio: [Double]      // per finger (index, middle, ring, little): tip-wrist / knuckle-wrist. ~1 curled, ~2 straight
    var spread: Double       // index tip -> little tip / scale
    var thumbOut: Double     // thumb tip -> index knuckle / scale

    static let curled = 1.2
    static let straight = 1.55
    var isFist: Bool { ratio.allSatisfy { $0 < Features.curled } }
    var indexCurled: Bool { ratio[0] < Features.curled }
}

func features(_ h: Hand) -> Features? {
    guard let w = h[.wrist], let ref = h[.middleMCP] ?? h[.indexMCP] else { return nil }
    var scale = dist(w, ref)
    // Palm width (index -> little knuckle, ~0.6-0.75 x palm length) keeps the scale right when the hand tilts.
    if let a = h[.indexMCP], let b = h[.littleMCP] { scale = max(scale, dist(a, b) / 0.75) }
    guard scale > 0.02 else { return nil }
    let kn = [h[.indexMCP], h[.middleMCP]].compactMap { $0 }
    let anchor = kn.isEmpty ? w : CGPoint(x: kn.map(\.x).reduce(0, +) / CGFloat(kn.count),
                                          y: kn.map(\.y).reduce(0, +) / CGFloat(kn.count))
    let th = h[.thumbTip]
    func pd(_ j: J) -> Double {
        guard let a = th, let b = h[j] else { return .infinity }
        return dist(a, b) / scale
    }
    let fingers: [(J, J)] = [(.indexTip, .indexMCP), (.middleTip, .middleMCP), (.ringTip, .ringMCP), (.littleTip, .littleMCP)]
    let ratio: [Double] = fingers.map { tip, mcp in
        guard let tp = h[tip], let mp = h[mcp] else { return 1.4 } // unknown = neither curled nor straight
        return dist(tp, w) / max(dist(mp, w), 1e-6)
    }
    var spread = 0.0
    if let a = h[.indexTip], let b = h[.littleTip] { spread = dist(a, b) / scale }
    var thumbOut = 0.0
    if let a = th, let b = h[.indexMCP] { thumbOut = dist(a, b) / scale }
    var pinchPt = anchor
    if let a = th, let b = h[.indexTip] { pinchPt = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
    return Features(anchor: anchor, pinchPt: pinchPt, scale: scale,
                    pinch: [pd(.indexTip), pd(.middleTip), pd(.ringTip)],
                    ratio: ratio, spread: spread, thumbOut: thumbOut)
}

final class GestureEngine {
    enum Mode { case idle, pending, scrolling, dragging, zooming, menu }

    var cfg: Config { didSet { applyFilterCfg() } }
    var screen: CGRect
    var realCursor: () -> CGPoint = { .zero }

    // Read-only state for the overlay.
    private(set) var mode = Mode.idle
    private(set) var paused = false
    private(set) var cursor = CGPoint.zero
    private(set) var style = CursorStyle.hidden
    private(set) var progress = 0.0
    private(set) var progressKind = 0
    private(set) var menuHover = -1
    private(set) var menuCenter = CGPoint.zero
    private(set) var lastHands: [Hand] = []
    private(set) var lastPinch = Double.infinity
    var controlling: Bool { present >= 3 && !paused && mode == .idle && lastT >= suspendUntil && lostSince == nil }

    private var aspect = 4.0 / 3.0
    private var fx: OneEuro
    private var fy: OneEuro
    private var fp = CGPoint.zero           // filtered, unclamped hand position in screen points
    private var prevFp = CGPoint.zero
    private var offset = CGPoint.zero       // cursor = fp + offset (lets the cursor stay put after pinch/sync)
    private var curHist: [(Double, CGPoint)] = []
    private var lastAnchor: CGPoint?
    private var present = 0
    private var lostSince: Double?
    private var lastRaw: CGPoint?
    private var lastRawT = 0.0
    private var skipped = 0
    private var lastT = 0.0

    private var finger = -1                 // -1 none, 0 index, 1 middle
    private var solid = true                // this frame: thumb seen and fingers clearly closed (raw, no median)
    private var pinchHist: [[Double]] = []  // last 3 raw pinch values (index, middle); median kills one-frame glitches
    private var lastGoodPinch: [Double] = [.infinity, .infinity]
    private var lastGoodT = 0.0
    private var openCount = 0
    private var needRelease = false
    private var pinchT = 0.0
    private var pinchFp = CGPoint.zero
    private var lockPos = CGPoint.zero
    private var rail = 0                    // 0 free, 1 vertical only, 2 horizontal only
    private var vel = CGPoint.zero          // scroll velocity, px/s

    private var lastClickT = -10.0
    private var lastClickPos = CGPoint.zero
    private var clickCount = 0

    private var holdKind = 0
    private var holdStart = 0.0
    private var holdFp = CGPoint.zero
    private var holdFired = false
    private var cooldown = 0.0

    private var suspendUntil = 0.0
    private var syncPending = false

    private var zoomBase = 0.0
    private var zoomStep = 0

    private var momV: CGPoint?
    private var momT = 0.0
    private var momBegun = false
    private var menuT = 0.0

    init(cfg: Config, screen: CGRect) {
        self.cfg = cfg
        self.screen = screen
        fx = OneEuro(minCutoff: cfg.minCutoff, beta: cfg.beta)
        fy = OneEuro(minCutoff: cfg.minCutoff, beta: cfg.beta)
        cursor = CGPoint(x: screen.midX, y: screen.midY)
    }

    private func applyFilterCfg() {
        fx.minCutoff = cfg.minCutoff; fx.beta = cfg.beta
        fy.minCutoff = cfg.minCutoff; fy.beta = cfg.beta
    }

    // MARK: geometry

    static func menuRects(center: CGPoint, count: Int) -> [CGRect] {
        let w = 170.0, h = 120.0, g = 20.0
        let cols = min(4, max(1, count))
        let rows = (count + cols - 1) / cols
        let tw = Double(cols) * w + Double(cols - 1) * g
        let th = Double(rows) * h + Double(max(rows - 1, 0)) * g
        return (0..<count).map { i in
            let r = Double(i / cols), c = Double(i % cols)
            return CGRect(x: center.x - tw / 2 + c * (w + g), y: center.y - th / 2 + r * (h + g), width: w, height: h)
        }
    }

    private func map(_ a: CGPoint) -> CGPoint {
        let nx = Double(a.x) / aspect, ny = Double(a.y)
        return CGPoint(x: screen.minX + (nx - cfg.boxX0) / (cfg.boxX1 - cfg.boxX0) * screen.width,
                       y: screen.minY + (ny - cfg.boxY0) / (cfg.boxY1 - cfg.boxY0) * screen.height)
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, screen.minX), screen.maxX - 1), y: min(max(p.y, screen.minY), screen.maxY - 1))
    }

    // MARK: public

    func externalMouse(_ p: CGPoint, t: Double) {
        suspendUntil = t + 1.0
        cursor = p
        syncPending = true
    }

    func setPaused(_ p: Bool) {
        paused = p
        if p {
            if mode == .menu { mode = .idle }
            momV = nil
        } else {
            syncPending = true
        }
    }

    func tick(_ t: Double) -> [Action] {
        guard var v = momV else { return [] }
        let dt = min(0.05, max(0, t - momT))
        momT = t
        guard dt > 0 else { return [] }
        v = v * pow(cfg.momentumDecay, dt * 60)
        if v.len < 15 {
            momV = nil
            let was = momBegun; momBegun = false
            return was ? [.momentum(0, 0, 3)] : []
        }
        momV = v
        let ph = momBegun ? 2 : 1
        momBegun = true
        return [.momentum(Double(v.x) * dt, Double(v.y) * dt, ph)]
    }

    func process(_ fr: HandFrame) -> [Action] {
        var out: [Action] = []
        let t = fr.t
        aspect = fr.aspect
        lastHands = fr.hands
        let cands: [(Hand, Features)] = fr.hands.compactMap { h in features(h).map { (h, $0) } }
        guard !cands.isEmpty else { lost(t, &out); lastT = t; return out }
        lostSince = nil

        // Two-hand zoom.
        if cfg.twoHandZoom, !paused, mode != .menu, cands.count >= 2 {
            let thr = mode == .zooming ? cfg.pinchOff : cfg.pinchOn
            let pinched = cands.filter { $0.1.pinch[0] < thr && !$0.1.indexCurled }
            if pinched.count >= 2 {
                zoom(pinched[0].1, pinched[1].1, t, &out)
                lastT = t
                return out
            }
        }
        if mode == .zooming {
            mode = .idle; finger = -1; needRelease = true; style = .hover
            offset = cursor - fp
        }

        // Primary hand: the one nearest the hand we followed last frame.
        let prim: Features
        if let la = lastAnchor {
            prim = cands.min { dist($0.1.anchor, la) < dist($1.1.anchor, la) }!.1
        } else {
            prim = cands.max { $0.0.confidence < $1.0.confidence }!.1
        }
        lastAnchor = prim.anchor
        lastPinch = prim.pinch[0]

        let raw = map(prim.anchor)
        // Glitch guard: Vision sometimes puts the knuckles 300-1400 px off for a frame or two
        // (log 2026-12-22: 62 jumps > 150 px/frame). Skip such frames instead of scrolling/moving on them.
        if present >= 3, let lr = lastRaw {
            let per30 = Double(dist(raw, lr)) / (max(t - lastRawT, 1.0 / 30) * 30)
            if per30 > cfg.jumpPx && skipped < 2 { skipped += 1; lastT = t; return out }
        }
        skipped = 0; lastRaw = raw; lastRawT = t
        present += 1
        prevFp = fp
        fp = CGPoint(x: fx.filter(Double(raw.x), t: t), y: fy.filter(Double(raw.y), t: t))
        if present == 1 { prevFp = fp }
        if present < 3 { style = paused ? .paused : .hidden; lastT = t; return out }
        if present == 3 { offset = clamp(realCursor()) - fp; cursor = fp + offset; out.append(.move(cursor, false)) } // engage without a jump; tells EventOut where we are

        if cfg.debug { debugLog(t, prim) }

        hold(prim, t, &out)
        if paused { style = .paused; lastT = t; return out }
        if t < suspendUntil { style = .hidden; lastT = t; return out }
        if syncPending { offset = clamp(realCursor()) - fp; cursor = fp + offset; syncPending = false; out.append(.move(cursor, false)) }

        // Pinch state with hysteresis, on a 3-frame median. A missing thumb/finger tip keeps the last
        // good value for 0.3 s instead of releasing the pinch (that ended scrolls by itself).
        var rawP = [prim.pinch[0], prim.pinch[1]]
        for i in 0..<2 {
            if rawP[i].isFinite { lastGoodPinch[i] = rawP[i] } else if t - lastGoodT < 0.3 { rawP[i] = lastGoodPinch[i] }
        }
        if prim.pinch[0].isFinite || prim.pinch[1].isFinite { lastGoodT = t }
        pinchHist.append(rawP)
        if pinchHist.count > 3 { pinchHist.removeFirst() }
        let pz: [Double] = (0..<2).map { i in
            let v = pinchHist.map { $0[i] }.sorted()
            return v[v.count / 2]
        }
        // Only solid frames may move anything while pinched. Log 2026-12-22: scrolls started on frames
        // where the thumb was missing (inf) or the fingers were already opening, and the hand position jumped.
        let fi = max(finger, 0)
        solid = prim.pinch[fi].isFinite && prim.pinch[fi] < cfg.pinchOff
        let prevFinger = finger
        var now = finger
        if finger >= 0 {
            if pz[finger] > cfg.pinchOff { now = -1 }
        } else if needRelease {
            if pz[0] > cfg.pinchOff && pz[1] > cfg.pinchOff { needRelease = false }
        } else if holdKind != 2 && !prim.indexCurled && !(cfg.fistPause && prim.isFist) {
            if pz[0] < cfg.pinchOn && pz[0] <= pz[1] { now = 0 }
            else if cfg.rightClick && pz[1] < cfg.pinchOn * 0.9 && pz[1] < pz[0] { now = 1 }
        }

        if now != prevFinger {
            if prevFinger >= 0 { pinchEnd(prevFinger, t, &out) }
            finger = -1
            if now >= 0 && pinchBegin(now, t, &out) { finger = now }
            openCount = 0
        } else if finger >= 0 {
            pinchUpdate(prim, t, &out)
        } else {
            idle(t, &out)
        }
        lastT = t
        return out
    }

    // MARK: states

    private func idle(_ t: Double, _ out: inout [Action]) {
        // Drift back to absolute pointing as you move. Shrink the offset by at most half the
        // hand step per axis, so the cursor always moves the same way as the hand (0.5x-1.5x speed).
        let d = fp - prevFp
        func shrink(_ o: CGFloat, _ step: CGFloat) -> CGFloat {
            let r = min(abs(o), abs(step) * 0.5)
            return o > 0 ? o - r : o + r
        }
        offset = CGPoint(x: shrink(offset.x, d.x), y: shrink(offset.y, d.y))
        let c = clamp(fp + offset)
        offset = c - fp                                // hitting the screen edge behaves like a mouse
        if mode == .menu {
            let rects = GestureEngine.menuRects(center: menuCenter, count: cfg.tiles.count)
            menuHover = rects.firstIndex { $0.insetBy(dx: -8, dy: -8).contains(c) } ?? -1
            style = .menu
            if t - menuT > 8 { mode = .idle; menuHover = -1; out.append(.menuHide) }
        } else {
            style = .hover
        }
        if dist(c, cursor) > 0.5 { cursor = c; out.append(.move(c, false)) }
        curHist.append((t, cursor))
        curHist.removeAll { t - $0.0 > 0.5 }
    }

    private func pinchBegin(_ f: Int, _ t: Double, _ out: inout [Action]) -> Bool {
        stopMomentum(&out)
        // Where the cursor was 0.1 s ago: closing the fingers nudges the hand, ignore that nudge.
        let target = t - 0.1
        lockPos = curHist.last(where: { $0.0 <= target })?.1 ?? curHist.first?.1 ?? cursor
        if mode == .menu {
            guard f == 0 else { return false }
            out.append(menuHover >= 0 ? .menuSelect(menuHover) : .menuHide)
            mode = .idle; menuHover = -1; needRelease = true
            return false
        }
        pinchT = t
        pinchFp = fp
        if dist(lockPos, cursor) > 0.5 { cursor = lockPos; out.append(.move(lockPos, false)) }
        if f == 0 { mode = .pending }
        style = .pressed
        return true
    }

    private func pinchUpdate(_ prim: Features, _ t: Double, _ out: inout [Action]) {
        if cfg.fistPause && prim.isFist { cancelPinch(t, &out); return }
        if finger == 1 { return }                       // right-click pinch: cursor frozen
        switch mode {
        case .pending where !solid:
            pinchFp = pinchFp + (fp - prevFp)         // unreliable frame: its movement does not count
        case .scrolling where !solid:
            break                                     // freeze scroll, keep velocity
        case .dragging where !solid:
            offset = cursor - fp                      // freeze the dragged item, no jump afterwards
        case .pending:
            // Click window: the hand settles after the fingers close. Move the baseline with it,
            // so only movement after the window counts toward a scroll (log: 15/45 scrolls were clicks).
            if t - pinchT < cfg.clickWindowSec { pinchFp = fp; return }
            let d = fp - pinchFp
            if d.len > cfg.moveThresholdPx {
                mode = .scrolling; style = .scroll
                let ax = abs(d.x), ay = abs(d.y)
                rail = ay > ax * 1.7 ? 1 : (ax > ay * 1.7 ? 2 : 0)
                vel = .zero
                let k = (d.len - cfg.moveThresholdPx) / d.len   // no jump at the threshold
                emitScroll(d * k, phase: 1, dt: t - pinchT, &out)
            } else if t - pinchT > cfg.dragHoldSec {
                mode = .dragging; style = .drag
                offset = lockPos - fp
                out.append(.down(lockPos))
            }
        case .scrolling:
            emitScroll(fp - prevFp, phase: 2, dt: t - lastT, &out)
        case .dragging:
            let c = clamp(fp + offset)
            if dist(c, cursor) > 0.5 { cursor = c; out.append(.move(c, true)) }
        default:
            break
        }
    }

    private func emitScroll(_ d: CGPoint, phase: Int, dt: Double, _ out: inout [Action]) {
        var dx = Double(d.x) * cfg.scrollScale, dy = Double(d.y) * cfg.scrollScale
        if rail == 1 { dx = 0 } else if rail == 2 { dy = 0 }
        if !cfg.naturalScroll { dx = -dx; dy = -dy }
        // Natural: hand moves down -> content moves down -> wheel dy > 0.
        if dt > 0.001 {
            let iv = CGPoint(x: dx / dt, y: dy / dt)
            vel = vel * 0.5 + iv * 0.5
        }
        out.append(.scroll(dx, dy, phase))
    }

    private func pinchEnd(_ f: Int, _ t: Double, _ out: inout [Action]) {
        defer { mode = .idle; style = .hover; offset = cursor - fp }
        if f == 1 {
            if t - pinchT < 1.0 { out.append(.rightClick(lockPos)) }
            return
        }
        switch mode {
        case .pending:
            if t - lastClickT < 0.45 && dist(lockPos, lastClickPos) < 14 { clickCount = min(clickCount + 1, 3) } else { clickCount = 1 }
            lastClickT = t; lastClickPos = lockPos
            out.append(.click(lockPos, clickCount))
        case .scrolling:
            out.append(.scroll(0, 0, 4))
            if cfg.momentum && vel.len > 250 {
                let cap = 8000.0
                momV = vel.len > cap ? vel * (cap / vel.len) : vel
                momT = t; momBegun = false
            }
        case .dragging:
            out.append(.up(cursor))
        default:
            break
        }
    }

    /// Pinch ended without its normal result (hand lost, fist, second hand took over).
    private func cancelPinch(_ t: Double, _ out: inout [Action]) {
        if finger == 0 {
            if mode == .scrolling { out.append(.scroll(0, 0, 4)) }
            if mode == .dragging { out.append(.up(cursor)) }
        }
        finger = -1
        if mode != .menu { mode = .idle }
        needRelease = true
        style = .hover
        offset = cursor - fp
    }

    private func stopMomentum(_ out: inout [Action]) {
        if momV != nil && momBegun { out.append(.momentum(0, 0, 3)) }
        momV = nil; momBegun = false
    }

    private func zoom(_ a: Features, _ b: Features, _ t: Double, _ out: inout [Action]) {
        let d = dist(a.pinchPt, b.pinchPt)
        if mode != .zooming {
            if finger >= 0 { cancelPinch(t, &out) }
            stopMomentum(&out)
            if mode == .menu { out.append(.menuHide) }
            mode = .zooming; zoomBase = max(d, 1e-3); zoomStep = 0
            style = .pressed
            out.append(.hud("Zoom"))
            return
        }
        let target = Int((log(d / zoomBase) / log(cfg.zoomStepRatio)).rounded(.towardZero))
        while zoomStep < target { zoomStep += 1; out.append(.zoom(1)) }
        while zoomStep > target { zoomStep -= 1; out.append(.zoom(-1)) }
    }

    private func hold(_ prim: Features, _ t: Double, _ out: inout [Action]) {
        progress = 0; progressKind = 0
        guard finger < 0, mode == .idle || mode == .menu else { holdKind = 0; return }
        let fist = cfg.fistPause && prim.isFist
        let palm = cfg.handMenu && !paused && prim.ratio.allSatisfy { $0 > Features.straight }
            && prim.spread > cfg.palmSpread && prim.thumbOut > 0.6 && prim.pinch[0] > cfg.pinchOff
        let kind = fist ? 2 : (palm ? 1 : 0)
        if kind != holdKind || dist(fp, holdFp) > 60 {
            holdKind = kind; holdStart = t; holdFp = fp; holdFired = false
        }
        guard kind != 0, !holdFired, t >= cooldown else { return }
        let p = (t - holdStart) / (kind == 2 ? cfg.fistHoldSec : cfg.palmHoldSec)
        if p > 0.25 { progress = min(1, p); progressKind = kind }
        guard p >= 1 else { return }
        holdFired = true; cooldown = t + 1.0; progress = 0; progressKind = 0
        if kind == 2 {
            setPaused(!paused)
            if paused && mode == .menu { out.append(.menuHide) }
            out.append(.pause(paused))
            out.append(.hud(paused ? "Paused – make a fist again to resume" : "Hand control on"))
        } else if mode == .menu {
            mode = .idle; menuHover = -1
            out.append(.menuHide)
        } else {
            mode = .menu; menuT = t
            menuCenter = CGPoint(x: screen.midX, y: screen.midY)
            offset = menuCenter - fp; cursor = menuCenter
            out.append(.menuShow(menuCenter))
            out.append(.move(menuCenter, false))
        }
    }

    private func lost(_ t: Double, _ out: inout [Action]) {
        if lostSince == nil { lostSince = t }
        guard let ls = lostSince, t - ls > (finger >= 0 ? 0.4 : 0.25) else { return }
        if finger >= 0 { cancelPinch(t, &out); needRelease = false }
        if mode == .zooming { mode = .idle }
        present = 0
        lastAnchor = nil
        lastRaw = nil; skipped = 0
        holdKind = 0; progress = 0; progressKind = 0
        style = paused ? .paused : .hidden
        lastPinch = .infinity
        pinchHist.removeAll()
        if t - ls > 0.6 { fx.reset(); fy.reset() }
    }

    // MARK: debug

    private func debugLog(_ t: Double, _ f: Features) {
        let line = String(format: "%.3f mode=%@ pinch=%.2f/%.2f ratio=%.2f,%.2f,%.2f,%.2f spread=%.2f thumb=%.2f fp=%.0f,%.0f\n",
                          t, "\(mode)", f.pinch[0], f.pinch[1], f.ratio[0], f.ratio[1], f.ratio[2], f.ratio[3],
                          f.spread, f.thumbOut, fp.x, fp.y)
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/pinchmouse-debug.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.data(using: .utf8)!.write(to: url)
        }
    }
}
