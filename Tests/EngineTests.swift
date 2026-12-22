// PinchMouse – engine tests. Synthetic hand sequences -> GestureEngine -> Action asserts.
// Run: Tests/run.sh. No AppKit, no camera, no events are posted.
import CoreGraphics
import Foundation

// MARK: - Synthetic hand

func lerp(_ a: CGPoint, _ b: CGPoint, _ k: Double) -> CGPoint {
    CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
}
func lerp(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }

/// Continuous hand pose, so transitions (open -> fist etc.) can be interpolated.
struct Pose {
    var pinch = 1.0      // 0 = pinched, 1 = open (thumb distance ~0.93 * scale)
    var middle = false   // thumb to middle finger instead of index (index lifted slightly out)
    var curl = 0.0       // 0 = straight fingers, 1 = fist
    var palm = 0.0       // 0 = fingers together, thumb relaxed; 1 = spread palm, thumb out
}

/// Seeded RNG (SplitMix64) for reproducible noise.
struct SplitMix64 {
    var s: UInt64
    mutating func next() -> UInt64 {
        s &+= 0x9E37_79B9_7F4A_7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func uniform(_ a: Double) -> Double { (Double(next() >> 11) / Double(1 << 53)) * 2 * a - a }
}

/// Points in "hand units" (1 = wrist -> middle knuckle), y down, (0,0) = mean of index and middle knuckles.
func handPose(at a: CGPoint, _ ps: Pose, scale s: Double = 0.12, noise: ((CGPoint) -> CGPoint)? = nil) -> Hand {
    let wrist = CGPoint(x: 0.13, y: 0.98)                     // middle knuckle + (0, 1)
    let mcps = [CGPoint(x: -0.13, y: 0.02), CGPoint(x: 0.13, y: -0.02), CGPoint(x: 0.37, y: 0.02), CGPoint(x: 0.58, y: 0.10)]
    let len = [0.80, 0.88, 0.80, 0.65]
    let tipX0 = [ps.middle ? -0.30 : -0.10, 0.13, 0.33, 0.48]  // fingers together
    let tipX1 = [-0.45, 0.05, 0.50, 0.95]                      // spread palm
    var fingers: [[CGPoint]] = []
    for i in 0..<4 {
        let m = mcps[i]
        let straight = CGPoint(x: lerp(tipX0[i], tipX1[i], ps.palm), y: Double(m.y) - len[i])
        let curled = CGPoint(x: m.x, y: m.y + 0.30)             // tip curled in toward the palm
        let tip = lerp(straight, curled, ps.curl)
        fingers.append([m, lerp(m, tip, 0.45), lerp(m, tip, 0.75), tip])
    }
    let target = ps.middle ? fingers[1][3] : fingers[0][3]
    let dir = ps.middle ? CGPoint(x: 0, y: 1) : CGPoint(x: -0.6, y: 0.8)
    let pinchThumb = target + dir * (0.03 + 0.9 * ps.pinch)
    let palmThumb = CGPoint(x: -0.90, y: 0.30)
    let fistThumb = CGPoint(x: 0.0, y: 0.35)
    let tTip = lerp(lerp(pinchThumb, palmThumb, ps.palm), fistThumb, ps.curl)
    let cmc = CGPoint(x: -0.15, y: 0.80)
    let thumb = [cmc, lerp(cmc, tTip, 0.35) + CGPoint(x: -0.12, y: 0), lerp(cmc, tTip, 0.7) + CGPoint(x: -0.06, y: 0), tTip]
    let local: [CGPoint] = [wrist] + thumb + fingers.flatMap { $0 }
    let pts: [CGPoint?] = local.map { u in
        let w = a + u * s
        return noise?(w) ?? w
    }
    return Hand(p: pts, confidence: 0.9)
}

func hand(at anchor: CGPoint, pinch: Double, middlePinch: Bool = false, fist: Bool = false, palm: Bool = false,
          scale: Double = 0.12) -> Hand {
    handPose(at: anchor, Pose(pinch: pinch, middle: middlePinch, curl: fist ? 1 : 0, palm: palm ? 1 : 0), scale: scale)
}

// MARK: - Simulator

let screenRect = CGRect(x: 0, y: 0, width: 1512, height: 982)
let realCursorPt = CGPoint(x: 756, y: 491)
let C = CGPoint(x: 0.6667, y: 0.425)   // camera point that maps to screen centre

final class Sim {
    let eng: GestureEngine
    var t = 100.0
    var log: [(t: Double, a: Action)] = []
    var cur: [(t: Double, p: CGPoint)] = []   // eng.cursor after each frame
    init(_ cfg: Config = Config()) {
        eng = GestureEngine(cfg: cfg, screen: screenRect)
        eng.realCursor = { realCursorPt }
    }
    @discardableResult func frame(_ hands: [Hand]) -> [Action] {
        t += 1.0 / 30
        let out = eng.process(HandFrame(t: t, hands: hands, aspect: 4.0 / 3.0))
        for x in out { log.append((t, x)) }
        cur.append((t, eng.cursor))
        return out
    }
    func frames(_ n: Int, _ f: (Int) -> [Hand]) { for i in 0..<n { frame(f(i)) } }
    var mark: Int { log.count }
    func since(_ m: Int) -> [Action] { log[m...].map(\.a) }
}

// MARK: - Action helpers

extension Action {
    var click: (CGPoint, Int)? { if case let .click(p, n) = self { return (p, n) }; return nil }
    var move: (CGPoint, Bool)? { if case let .move(p, d) = self { return (p, d) }; return nil }
    var scroll: (Double, Double, Int)? { if case let .scroll(x, y, ph) = self { return (x, y, ph) }; return nil }
    var mom: (Double, Double, Int)? { if case let .momentum(x, y, ph) = self { return (x, y, ph) }; return nil }
    var isDown: Bool { if case .down = self { return true }; return false }
    var isUp: Bool { if case .up = self { return true }; return false }
    var isRight: Bool { if case .rightClick = self { return true }; return false }
    var zoomStep: Int? { if case let .zoom(z) = self { return z }; return nil }
    var pauseVal: Bool? { if case let .pause(p) = self { return p }; return nil }
    var menuSel: Int? { if case let .menuSelect(i) = self { return i }; return nil }
    var isMenuShow: Bool { if case .menuShow = self { return true }; return false }
}

func allOn() -> Config { var c = Config(); c.rightClick = true; c.handMenu = true; c.fistPause = true; c.twoHandZoom = true; return c }

func fmt(_ p: CGPoint) -> String { String(format: "(%.1f, %.1f)", Double(p.x), Double(p.y)) }
func summary(_ a: [Action]) -> String {
    var s = a.prefix(14).map { "\($0)" }.joined(separator: ", ")
    if a.count > 14 { s += ", … (\(a.count) total)" }
    return s
}

final class Check {
    var errs: [String] = []
    func that(_ c: Bool, _ m: @autoclosure () -> String) { if !c { errs.append(m()) } }
}

var failed = 0, passed = 0
func test(_ name: String, _ body: (Check) -> Void) {
    let c = Check()
    body(c)
    if c.errs.isEmpty { passed += 1; print("PASS  \(name)") } else {
        failed += 1; print("FAIL  \(name)")
        for e in c.errs { print("        - \(e)") }
    }
}

// Standard sequences
func pinchClose(_ s: Sim, at a: CGPoint, middle: Bool = false) {
    for p in [0.66, 0.33, 0.0] { s.frame([handPose(at: a, Pose(pinch: p, middle: middle))]) }
}
func pinchOpen(_ s: Sim, at a: CGPoint, middle: Bool = false) {
    for p in [0.5, 1.0] { s.frame([handPose(at: a, Pose(pinch: p, middle: middle))]) }
}
func open(_ s: Sim, _ n: Int, at a: CGPoint) { s.frames(n) { _ in [hand(at: a, pinch: 1)] } }

@main
enum EngineTests {
static func main() {
    // MARK: - 0. The generator lands on the right side of the thresholds

    test("0  generator: features() for open/pinch/middle/fist/palm") { c in
        let cfg = Config()
        let a = C
        guard let o = features(hand(at: a, pinch: 1)), let k = features(hand(at: a, pinch: 0)),
              let m = features(hand(at: a, pinch: 0, middlePinch: true)), let f = features(hand(at: a, pinch: 1, fist: true)),
              let p = features(hand(at: a, pinch: 1, palm: true)) else { c.that(false, "features() = nil"); return }
        c.that(abs(o.scale - 0.12) < 1e-6, "scale \(o.scale) != 0.12")
        c.that(dist(o.anchor, a) < 1e-6, "anchor \(fmt(o.anchor)) != \(fmt(a))")
        c.that(o.pinch[0] > cfg.pinchOff * 1.5 && o.pinch[1] > cfg.pinchOff, "open: pinch \(o.pinch)")
        c.that(!o.isFist && !o.indexCurled, "open: ratio \(o.ratio)")
        c.that(o.spread < cfg.palmSpread || o.thumbOut < 0.6, "open must not be palm: spread \(o.spread) thumbOut \(o.thumbOut)")
        c.that(k.pinch[0] < cfg.pinchOn && k.pinch[0] <= k.pinch[1], "pinch: pinch \(k.pinch)")
        c.that(m.pinch[1] < cfg.pinchOn * 0.9 && m.pinch[0] > cfg.pinchOn && m.pinch[1] < m.pinch[0], "middle: pinch \(m.pinch)")
        c.that(f.isFist, "fist: ratio \(f.ratio)")
        c.that(p.ratio.allSatisfy { $0 > Features.straight } && p.spread > cfg.palmSpread && p.thumbOut > 0.6 && p.pinch[0] > cfg.pinchOff,
               "palm: ratio \(p.ratio) spread \(p.spread) thumbOut \(p.thumbOut) pinch \(p.pinch)")
        // Transition open -> fist must never look like an index pinch.
        for i in 0...10 {
            let k2 = Double(i) / 10
            if let g = features(handPose(at: a, Pose(pinch: 1, curl: k2))), g.pinch[0] < cfg.pinchOn {
                c.that(g.indexCurled || g.isFist, "fist transition curl \(k2): pinch without curled index (pinch \(g.pinch[0]), ratio \(g.ratio[0]))")
            }
        }
    }

    // MARK: - 1. Movement

    func moveRight(from x0: Double, _ c: Check) {
        let s = Sim()
        let a0 = CGPoint(x: x0, y: C.y)
        open(s, 6, at: a0)
        s.frames(30) { i in [hand(at: a0 + CGPoint(x: 0.006 * Double(i + 1), y: 0), pinch: 1)] }
        let acts = s.since(0)
        let moves = acts.compactMap(\.move)
        c.that(moves.count >= 10, "too few .move: \(moves.count)")
        var bad: [String] = []
        for i in 1..<max(1, moves.count) where Double(moves[i].0.x) < Double(moves[i - 1].0.x) - 0.01 {
            bad.append("\(fmt(moves[i - 1].0))->\(fmt(moves[i].0))")
        }
        c.that(bad.isEmpty, "x decreases while the hand moves right (\(bad.count) times), e.g. \(bad.prefix(3).joined(separator: " "))")
        if let f = moves.first, let l = moves.last { c.that(l.0.x - f.0.x > 100, "cursor moved only \(l.0.x - f.0.x) pt") }
        c.that(moves.allSatisfy { !$0.1 }, "move with isDragging=true")
        c.that(!acts.contains { $0.click != nil || $0.isDown || $0.isRight || $0.scroll != nil }, "unexpected: \(summary(acts.filter { $0.move == nil }))")
    }
    test("1a hand enters near centre, move right -> increasing x, no click") { c in moveRight(from: 0.55, c) }
    test("1b hand enters on the left (cursor in centre), move right -> increasing x") { c in moveRight(from: 0.40, c) }

    // MARK: - 2. Click / double-click

    test("2a short pinch 0.15 s -> exactly one .click(_,1)") { c in
        let s = Sim()
        open(s, 10, at: C)
        let before = s.eng.cursor
        pinchClose(s, at: C)
        s.frames(5) { _ in [hand(at: C, pinch: 0)] }
        pinchOpen(s, at: C)
        open(s, 30, at: C)
        let acts = s.since(0)
        let clicks = acts.compactMap(\.click)
        c.that(clicks.count == 1 && clicks.first?.1 == 1, "clicks = \(clicks.map { "\(fmt($0.0)) n=\($0.1)" })")
        if let k = clicks.first { c.that(dist(k.0, before) < 3, "click \(fmt(k.0)) far from cursor \(fmt(before))") }
        c.that(!acts.contains { $0.isDown || $0.isUp || $0.scroll != nil || $0.isRight }, "unexpected: \(summary(acts))")
    }

    test("2b two pinches within 0.4 s -> .click(_,1) then .click(_,2)") { c in
        let s = Sim()
        open(s, 10, at: C)
        pinchClose(s, at: C); s.frames(3) { _ in [hand(at: C, pinch: 0)] }; pinchOpen(s, at: C)
        let t1 = s.log.last { $0.a.click != nil }?.t
        open(s, 3, at: C)
        pinchClose(s, at: C); s.frames(3) { _ in [hand(at: C, pinch: 0)] }; pinchOpen(s, at: C)
        open(s, 10, at: C)
        let cl = s.log.filter { $0.a.click != nil }
        c.that(cl.count == 2, "click count \(cl.count): \(summary(s.since(0)))")
        if cl.count == 2, let t1 = t1 {
            c.that(cl[1].t - t1 < 0.4, "gap \(cl[1].t - t1) s")
            c.that(cl[0].a.click!.1 == 1 && cl[1].a.click!.1 == 2, "clickState \(cl[0].a.click!.1), \(cl[1].a.click!.1)")
        }
    }

    // MARK: - 3. Scrolling + momentum

    func scrollRun(natural: Bool, _ c: Check) {
        var cfg = Config(); cfg.naturalScroll = natural
        let s = Sim(cfg)
        let a0 = C + CGPoint(x: 0, y: 0.2)
        open(s, 10, at: a0)
        pinchClose(s, at: a0)
        var a = a0
        s.frames(25) { _ in a = a + CGPoint(x: 0, y: -0.008); return [hand(at: a, pinch: 0)] }
        a = a + CGPoint(x: 0, y: -0.008)
        s.frame([hand(at: a, pinch: 1)])               // quick release while the hand is still moving
        a = a + CGPoint(x: 0, y: -0.008)
        s.frame([hand(at: a, pinch: 1)])               // 2 open frames: the median filter releases on frame 2
        let tRel = s.t
        let acts = s.since(0)
        let sc = acts.compactMap(\.scroll)
        c.that(!acts.contains { $0.click != nil || $0.isDown || $0.isRight }, "unexpected click/down: \(summary(acts))")
        c.that(sc.count >= 5, "too few .scroll: \(sc.count)")
        guard sc.count >= 2 else { return }
        c.that(sc.first!.2 == 1, "first phase \(sc.first!.2), should be 1")
        c.that(sc.dropFirst().dropLast().allSatisfy { $0.2 == 2 }, "middle phases \(sc.map(\.2))")
        c.that(sc.last!.2 == 4 && sc.filter { $0.2 == 4 }.count == 1, "end: phases \(sc.map(\.2))")
        let body = sc.filter { $0.2 != 4 }
        let sumY = body.map(\.1).reduce(0, +)
        if natural {
            c.that(body.allSatisfy { $0.1 <= 0 } && sumY < -50, "natural: dy should be < 0, sum \(sumY), dy \(body.map { Int($0.1) })")
        } else {
            c.that(body.allSatisfy { $0.1 >= 0 } && sumY > 50, "naturalScroll=false: dy should be > 0, sum \(sumY), dy \(body.map { Int($0.1) })")
        }
        // Momentum from tick() at 60 Hz.
        var mom: [(Double, Double, Int)] = []
        for k in 1...900 {
            for x in s.eng.tick(tRel + Double(k) / 60) { if let m = x.mom { mom.append(m) } }
            if mom.last?.2 == 3 { break }
        }
        c.that(mom.count >= 3, "too little momentum: \(mom.count) events")
        guard mom.count >= 3 else { return }
        c.that(mom.first!.2 == 1, "momentum start phase \(mom.first!.2)")
        c.that(mom.dropFirst().dropLast().allSatisfy { $0.2 == 2 }, "momentum middle phases not 2")
        c.that(mom.last!.2 == 3, "momentum does not end with phase 3")
        let mags = mom.dropLast().map { hypot($0.0, $0.1) }
        var dec = true
        for i in 1..<mags.count where mags[i] >= mags[i - 1] { dec = false }
        c.that(dec, "momentum magnitude does not decrease: \(mags.prefix(6).map { String(format: "%.1f", $0) })")
        let my = mom.dropLast().map(\.1)
        c.that(natural ? my.allSatisfy { $0 < 0 } : my.allSatisfy { $0 > 0 }, "momentum dy wrong sign: \(my.prefix(4))")
    }
    test("3a pinch + drag up -> scroll 1,2..,4 dy<0, momentum 1,2..,3 decreasing") { c in scrollRun(natural: true, c) }
    test("3b same with naturalScroll=false -> opposite sign") { c in scrollRun(natural: false, c) }

    // MARK: - 4. Grab and drag

    test("4  pinch + hold 0.7 s -> .down, drag -> .move(_,true), release -> .up, no click") { c in
        let s = Sim()
        open(s, 10, at: C)
        let before = s.eng.cursor
        pinchClose(s, at: C)
        s.frames(21) { _ in [hand(at: C, pinch: 0)] }
        let acts0 = s.since(0)
        c.that(acts0.filter(\.isDown).count == 1, "none/several .down after 0.7 s: \(summary(acts0))")
        if let d = acts0.first(where: \.isDown), case let .down(p) = d { c.that(dist(p, before) < 3, ".down \(fmt(p)) far from \(fmt(before))") }
        let m = s.mark
        var a = C
        s.frames(12) { _ in a = a + CGPoint(x: 0.005, y: 0); return [hand(at: a, pinch: 0)] }
        pinchOpen(s, at: a)
        open(s, 5, at: a)
        let acts = s.since(m)
        let dm = acts.compactMap(\.move).filter(\.1)
        c.that(dm.count >= 3, "too few .move(_,true): \(dm.count)")
        c.that(zip(dm, dm.dropFirst()).allSatisfy { $1.0.x >= $0.0.x - 0.01 }, "drag x not increasing")
        c.that(acts.filter(\.isUp).count == 1, ".up count \(acts.filter(\.isUp).count)")
        if let iu = acts.firstIndex(where: \.isUp) { c.that(!acts[iu...].contains { $0.move?.1 == true }, ".move(_,true) after .up") }
        let all = s.since(0)
        c.that(!all.contains { $0.click != nil || $0.scroll != nil || $0.isRight }, "unexpected: \(summary(all.filter { $0.move == nil }))")
    }

    // MARK: - 5. Right-click

    test("5  short middle-finger pinch -> one .rightClick, no .click") { c in
        let s = Sim(allOn())
        s.frames(10) { _ in [hand(at: C, pinch: 1, middlePinch: true)] }
        pinchClose(s, at: C, middle: true)
        s.frames(4) { _ in [hand(at: C, pinch: 0, middlePinch: true)] }
        pinchOpen(s, at: C, middle: true)
        s.frames(10) { _ in [hand(at: C, pinch: 1, middlePinch: true)] }
        let acts = s.since(0)
        c.that(acts.filter(\.isRight).count == 1, "rightClick count \(acts.filter(\.isRight).count): \(summary(acts))")
        c.that(!acts.contains { $0.click != nil || $0.isDown || $0.scroll != nil }, "unexpected: \(summary(acts))")
    }

    // MARK: - 6. Fist = pause

    test("6  fist 1.3 s -> .pause(true), again -> .pause(false), never .down/.click") { c in
        let s = Sim(allOn())
        open(s, 10, at: C)
        func toFist() { for k in [0.25, 0.5, 0.75] { s.frame([handPose(at: C, Pose(pinch: 1, curl: k))]) } }
        func toOpen() { for k in [0.75, 0.5, 0.25] { s.frame([handPose(at: C, Pose(pinch: 1, curl: k))]) } }
        toFist()
        s.frames(39) { _ in [hand(at: C, pinch: 1, fist: true)] }
        let p1 = s.since(0).compactMap(\.pauseVal)
        c.that(p1 == [true], "first fist: pause = \(p1)")
        c.that(s.eng.paused, "eng.paused is false after first fist")
        toOpen()
        open(s, 15, at: C)
        let m = s.mark
        toFist()
        s.frames(39) { _ in [hand(at: C, pinch: 1, fist: true)] }
        toOpen()
        open(s, 10, at: C)
        let p2 = s.since(m).compactMap(\.pauseVal)
        c.that(p2 == [false], "second fist: pause = \(p2)")
        let all = s.since(0)
        c.that(!all.contains { $0.isDown || $0.click != nil || $0.isRight || $0.scroll != nil }, "fist gave: \(summary(all))")
    }

    // MARK: - 7. Hand menu

    test("7  open spread hand 1.1 s -> .menuShow; tile + pinch -> .menuSelect(i)") { c in
        let s = Sim(allOn())
        open(s, 10, at: C)
        let m0 = s.mark
        s.frames(33) { _ in [hand(at: C, pinch: 1, palm: true)] }
        let shows = s.log[m0...].filter { $0.a.isMenuShow }
        c.that(shows.count == 1, "menuShow count \(shows.count): \(summary(s.since(m0)))")
        guard shows.count == 1 else { return }
        let tStart = 100.0 + 11.0 / 30          // first palm frame
        c.that(shows[0].t - tStart > 0.95, "menu too early: \(shows[0].t - tStart) s")
        let rects = GestureEngine.menuRects(center: s.eng.menuCenter, count: Config().tiles.count)
        let target = 6
        let goal = CGPoint(x: rects[target].midX, y: rects[target].midY)
        // Steer the hand to the tile with feedback on eng.cursor (offset drift makes it non-linear).
        var a = C
        var reached = false
        for _ in 0..<120 {
            let e = goal - s.eng.cursor
            if e.len < 12 { reached = true; break }
            var step = CGPoint(x: Double(e.x) * 0.25 * 0.8 / 1512, y: Double(e.y) * 0.25 * 0.55 / 982)
            let mx = 0.004
            if step.len > mx { step = step * (mx / step.len) }
            a = a + step
            s.frame([hand(at: a, pinch: 1)])
        }
        c.that(reached, "did not reach tile \(target): cursor \(fmt(s.eng.cursor)) goal \(fmt(goal))")
        s.frames(8) { _ in [hand(at: a, pinch: 1)] }
        c.that(s.eng.menuHover == target, "menuHover \(s.eng.menuHover), expected \(target) (cursor \(fmt(s.eng.cursor)))")
        let hit = rects.firstIndex { $0.contains(s.eng.cursor) } ?? -1
        let m1 = s.mark
        pinchClose(s, at: a)
        s.frames(3) { _ in [hand(at: a, pinch: 0)] }
        pinchOpen(s, at: a)
        open(s, 10, at: a)
        let sel = s.since(m1).compactMap(\.menuSel)
        c.that(sel == [hit] && hit == target, "menuSelect \(sel), tile under cursor \(hit), goal \(target)")
        let all = s.since(0)
        c.that(!all.contains { $0.click != nil || $0.isDown || $0.isRight }, "unexpected click in menu: \(summary(all))")
        c.that(s.eng.mode == .idle, "mode after select: \(s.eng.mode)")
    }

    // MARK: - 8. Two-hand zoom

    test("8  two hands pinched: apart -> .zoom(1), together -> .zoom(-1)") { c in
        let s = Sim(allOn())
        var l = CGPoint(x: 0.45, y: C.y), r = CGPoint(x: 0.85, y: C.y)
        s.frames(10) { _ in [hand(at: l, pinch: 1), hand(at: r, pinch: 1)] }
        for p in [0.66, 0.33, 0.0] { s.frame([handPose(at: l, Pose(pinch: p)), handPose(at: r, Pose(pinch: p))]) }
        let m1 = s.mark
        s.frames(20) { _ in l.x -= 0.01; r.x += 0.01; return [hand(at: l, pinch: 0), hand(at: r, pinch: 0)] }
        let out1 = s.since(m1).compactMap(\.zoomStep)
        c.that(out1.contains(1) && !out1.contains(-1), "apart: zoom \(out1)")
        let m2 = s.mark
        s.frames(30) { _ in l.x += 0.01; r.x -= 0.01; return [hand(at: l, pinch: 0), hand(at: r, pinch: 0)] }
        let out2 = s.since(m2).compactMap(\.zoomStep)
        c.that(out2.contains(-1) && !out2.contains(1), "together: zoom \(out2)")
        for p in [0.5, 1.0] { s.frame([handPose(at: l, Pose(pinch: p)), handPose(at: r, Pose(pinch: p))]) }
        s.frames(10) { _ in [hand(at: l, pinch: 1), hand(at: r, pinch: 1)] }
        let all = s.since(0)
        c.that(!all.contains { $0.click != nil || $0.isDown || $0.isRight || $0.scroll != nil }, "unexpected: \(summary(all.filter { $0.move == nil }))")
    }

    // MARK: - 9. Hand disappears while scrolling

    test("9  hand gone mid-scroll -> .scroll(_,_,4), no click") { c in
        let s = Sim()
        var a = C + CGPoint(x: 0, y: 0.2)
        open(s, 10, at: a)
        pinchClose(s, at: a)
        s.frames(20) { _ in a = a + CGPoint(x: 0, y: -0.008); return [hand(at: a, pinch: 0)] }
        let hadScroll = s.since(0).contains { $0.scroll != nil }
        c.that(hadScroll, "never scrolled before the hand disappeared")
        let m = s.mark
        s.frames(15) { _ in [] }
        let acts = s.since(m)
        c.that(acts.compactMap(\.scroll).map(\.2) == [4], "after loss: \(summary(acts))")
        let all = s.since(0)
        c.that(!all.contains { $0.click != nil || $0.isDown || $0.isUp || $0.isRight }, "unexpected: \(summary(all.filter { $0.move == nil && $0.scroll == nil }))")
        // Hand back, open: must not click.
        open(s, 15, at: a)
        c.that(!s.since(m).contains { $0.click != nil }, "click after the hand came back")
    }

    // MARK: - 10. Cursor does not jump on pinch

    test("10 pinch with nudge: .click within 6 pt of the cursor 0.1 s before the pinch") { c in
        let s = Sim()
        var a = CGPoint(x: 0.60, y: C.y)
        open(s, 10, at: a)
        s.frames(12) { _ in a = a + CGPoint(x: 0.0005, y: 0); return [hand(at: a, pinch: 1)] }
        let tClose = s.t + 1.0 / 30                       // first frame where the thumb starts closing
        let ref = s.cur.last { $0.t <= tClose - 0.1 + 1e-6 }!.p
        for p in [0.66, 0.33, 0.0] {                       // the pinch nudges the knuckles down/left
            a = a + CGPoint(x: -0.0008, y: 0.002)
            s.frame([handPose(at: a, Pose(pinch: p))])
        }
        s.frames(3) { _ in [hand(at: a, pinch: 0)] }
        pinchOpen(s, at: a)
        open(s, 5, at: a)
        let clicks = s.since(0).compactMap(\.click)
        c.that(clicks.count == 1, "click count \(clicks.count): \(summary(s.since(0)))")
        if let k = clicks.first { print(String(format: "        (click %.2f pt from ref)", dist(k.0, ref))); c.that(dist(k.0, ref) < 6, "click \(fmt(k.0)) is \(String(format: "%.1f", dist(k.0, ref))) pt from \(fmt(ref))") }
    }

    // MARK: - 11. Real mouse

    test("11 externalMouse -> no .move for the next 0.9 s, then back") { c in
        let s = Sim()
        var a = C
        open(s, 10, at: a)
        s.eng.externalMouse(CGPoint(x: 200, y: 200), t: s.t)
        let m = s.mark
        s.frames(27) { _ in a = a + CGPoint(x: 0.004, y: 0); return [hand(at: a, pinch: 1)] }
        let acts = s.since(m)
        c.that(!acts.contains { $0.move != nil }, ".move during pause: \(acts.compactMap(\.move).count)")
        c.that(acts.isEmpty, "unexpected: \(summary(acts))")
        let m2 = s.mark
        s.frames(12) { _ in a = a + CGPoint(x: 0.004, y: 0); return [hand(at: a, pinch: 1)] }
        let back = s.since(m2).compactMap(\.move)
        c.that(!back.isEmpty, "no .move after 1.3 s")
        if let f = back.first { c.that(dist(f.0, realCursorPt) < 60, "first move after pause \(fmt(f.0)) jumps from real cursor \(fmt(realCursorPt))") }
    }

    // MARK: - 12. Noise

    test("12 noise ±0.002 on a still hand -> cursor moves < 3 pt") { c in
        let s = Sim()
        var rng = SplitMix64(s: 42)
        let nz: (CGPoint) -> CGPoint = { p in CGPoint(x: Double(p.x) + rng.uniform(0.002), y: Double(p.y) + rng.uniform(0.002)) }
        s.frames(15) { _ in [handPose(at: C, Pose(), noise: nz)] }
        let m = s.cur.count
        s.frames(90) { _ in [handPose(at: C, Pose(), noise: nz)] }
        let ps = s.cur[m...].map(\.p)
        var maxD = 0.0
        for p in ps { for q in ps { maxD = max(maxD, dist(p, q)) } }
        c.that(maxD < 3, String(format: "cursor moved %.2f pt", maxD))
        let all = s.since(0)
        c.that(!all.contains { $0.click != nil || $0.isDown || $0.isMenuShow || $0.pauseVal != nil }, "unexpected: \(summary(all.filter { $0.move == nil }))")
        print(String(format: "        (max deviation %.2f pt)", maxD))
    }

        // MARK: - 13-17. Real camera noise (from a debug log)

    test("13 pinch with tremor ±0.005 (about 9 px per frame) for 0.25 s -> click, not scroll") { c in
        let s = Sim()
        open(s, 10, at: C)
        pinchClose(s, at: C)
        for i in 0..<5 { let w = (i % 2 == 0 ? 0.005 : -0.005); s.frame([hand(at: C + CGPoint(x: w, y: -w), pinch: 0)]) }
        pinchOpen(s, at: C)
        open(s, 10, at: C)
        let acts = s.since(0)
        c.that(acts.compactMap(\.click).count == 1, "clicks: \(acts.compactMap(\.click).count)")
        c.that(!acts.contains { $0.scroll != nil }, "scrolled: \(summary(acts.filter { $0.scroll != nil }))")
    }

    test("14 thumb missing for one frame mid-scroll -> scrolling continues") { c in
        let s = Sim()
        var a = C + CGPoint(x: 0, y: 0.2)
        open(s, 10, at: a)
        pinchClose(s, at: a)
        s.frames(20) { _ in a = a + CGPoint(x: 0, y: -0.008); return [hand(at: a, pinch: 0)] }
        a = a + CGPoint(x: 0, y: -0.008)
        var h = hand(at: a, pinch: 0); h.p[J.thumbTip.rawValue] = nil
        s.frame([h])
        s.frames(5) { _ in a = a + CGPoint(x: 0, y: -0.008); return [hand(at: a, pinch: 0)] }
        let ph = s.since(0).compactMap(\.scroll).map(\.2)
        c.that(!ph.contains(4) && ph.count >= 8, "phases \(ph)")
    }

    test("15 pinch where the hand is nudged ~100 px while the fingers close, release after 0.27 s -> click, not scroll") { c in
        let s = Sim()
        open(s, 10, at: C)
        pinchClose(s, at: C)
        var a = C
        for _ in 0..<4 { a = a + CGPoint(x: 0.012, y: 0.012); s.frame([hand(at: a, pinch: 0)]) }
        for _ in 0..<4 { s.frame([hand(at: a, pinch: 0)]) }
        pinchOpen(s, at: a)
        open(s, 10, at: a)
        let acts = s.since(0)
        c.that(acts.compactMap(\.click).count == 1, "clicks: \(acts.compactMap(\.click).count)")
        c.that(!acts.contains { $0.scroll != nil }, "scrolled: \(summary(acts.filter { $0.scroll != nil }))")
    }

    test("16 tracking glitch: 2 frames 0.3 away -> cursor does not jump, no click/scroll") { c in
        let s = Sim()
        open(s, 10, at: C)
        let m = s.cur.count
        s.frames(2) { _ in [hand(at: C + CGPoint(x: 0.3, y: 0.2), pinch: 1)] }
        open(s, 10, at: C)
        let xs = s.cur[m...].map { Double($0.p.x) }
        c.that((xs.max()! - xs.min()!) < 20, "cursor jumped \(xs.max()! - xs.min()!) pt")
        c.that(!s.since(0).contains { $0.click != nil || $0.scroll != nil }, "unexpected click/scroll")
    }

    test("17 thumb missing + hand jumps after the click window, then release -> click, not scroll") { c in
        let s = Sim()
        open(s, 10, at: C)
        pinchClose(s, at: C)
        s.frames(9) { _ in [hand(at: C, pinch: 0)] }
        for k in 1...2 {
            var h = hand(at: C + CGPoint(x: 0, y: 0.03 * Double(k)), pinch: 0); h.p[J.thumbTip.rawValue] = nil
            s.frame([h])
        }
        pinchOpen(s, at: C + CGPoint(x: 0, y: 0.06))
        open(s, 10, at: C + CGPoint(x: 0, y: 0.06))
        let acts = s.since(0)
        c.that(acts.compactMap(\.click).count == 1, "clicks: \(acts.compactMap(\.click).count)")
        c.that(!acts.contains { $0.scroll != nil }, "scrolled: \(summary(acts.filter { $0.scroll != nil }))")
    }

    print("\n\(passed) PASS, \(failed) FAIL of \(passed + failed)")
    exit(failed == 0 ? 0 : 1)
}
}
