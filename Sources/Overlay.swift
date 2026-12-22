// PinchMouse – transparent overlay: halo cursor, progress ring, HUD toast, hand menu, skeleton box.
// Never takes focus: no makeKey, no activate.
import AppKit
import QuartzCore

/// Panel that can never become key or main, so the app never steals focus.
private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// One glass tile in the hand menu.
private final class TileView: NSView {
    let glass = NSVisualEffectView()
    let shine = NSView()
    let iconLabel = NSTextField(labelWithString: "")
    let titleLabel = NSTextField(labelWithString: "")
    var home: CGRect = .zero

    init(tile: Tile) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 22
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        layer?.borderWidth = 1

        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.maskImage = Overlay.roundedMask(radius: 22)
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)

        shine.wantsLayer = true
        shine.layer?.backgroundColor = NSColor.white.cgColor
        shine.alphaValue = 0
        shine.autoresizingMask = [.width, .height]
        addSubview(shine)

        iconLabel.stringValue = tile.icon
        iconLabel.font = .systemFont(ofSize: 34)
        iconLabel.textColor = .white
        iconLabel.alignment = .center
        titleLabel.stringValue = tile.title
        titleLabel.font = .systemFont(ofSize: 15, weight: .medium)
        titleLabel.textColor = .white
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(iconLabel)
        addSubview(titleLabel)
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let b = bounds
        glass.frame = b
        shine.frame = b
        let iconH: CGFloat = 44, titleH: CGFloat = 20, gap: CGFloat = 4
        let total = iconH + gap + titleH
        let y0 = (b.height - total) / 2
        titleLabel.frame = CGRect(x: 6, y: y0, width: b.width - 12, height: titleH)
        iconLabel.frame = CGRect(x: 0, y: y0 + titleH + gap, width: b.width, height: iconH)
    }

    func setHover(_ on: Bool) {
        let target = on ? home.insetBy(dx: -home.width * 0.03, dy: -home.height * 0.03) : home
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            ctx.allowsImplicitAnimation = true
            animator().frame = target
            shine.animator().alphaValue = on ? 0.18 : 0
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        layer?.borderWidth = on ? 2 : 1
        layer?.borderColor = NSColor.white.withAlphaComponent(on ? 1.0 : 0.25).cgColor
        CATransaction.commit()
    }
}

final class Overlay {
    private let panel: OverlayPanel
    private let root = NSView()

    // cursor
    private let halo = CALayer()
    private let ring = CAShapeLayer()
    private let ringTrack = CAShapeLayer()
    private var lastStyle: CursorStyle?
    private static let ringRadius: CGFloat = 26

    // hud
    private let hudView = NSVisualEffectView()
    private let hudLabel = NSTextField(labelWithString: "")
    private var hudHide: DispatchWorkItem?

    // menu
    private var menuView: NSView?
    private var tileViews: [TileView] = []
    private var hoverIndex = -1

    // skeleton
    private let skelView = NSView()
    private let bones = CAShapeLayer()
    private let joints = CAShapeLayer()
    private let skelText = CATextLayer()
    private let meterTrack = CALayer()
    private let meterFill = CALayer()
    private static let skelSize = CGSize(width: 220, height: 165)

    /// Camera image width/height, used to letterbox the skeleton. App sets it from HandFrame.aspect.
    var aspect: Double = 16.0 / 9.0
    /// false = camera off: halo, ring and skeleton hidden.
    var cameraOn = true { didSet { if !cameraOn { hideCursor() } } }

    init() {
        let frame = Overlay.mainFrame()
        panel = OverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none

        root.frame = CGRect(origin: .zero, size: frame.size)
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = root

        setupCursor()
        setupHud()
        setupSkeleton()
        setScreen()
        panel.orderFrontRegardless()
    }

    // MARK: geometry

    private static func mainFrame() -> CGRect {
        NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// CG global (top-left origin) -> view coordinates (bottom-left origin).
    private func toView(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: root.bounds.height - p.y)
    }

    private func toView(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: root.bounds.height - r.maxY, width: r.width, height: r.height)
    }

    func setScreen() {
        let f = Overlay.mainFrame()
        panel.setFrame(f, display: true)
        root.frame = CGRect(origin: .zero, size: f.size)
        skelView.frame = CGRect(x: f.width - Overlay.skelSize.width - 20, y: 20,
                                width: Overlay.skelSize.width, height: Overlay.skelSize.height)
        layoutHud()
        panel.orderFrontRegardless()
    }

    static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        img.resizingMode = .stretch
        return img
    }

    // MARK: cursor

    private func setupCursor() {
        guard let rl = root.layer else { return }
        halo.bounds = CGRect(x: 0, y: 0, width: 30, height: 30)
        halo.cornerRadius = 15
        halo.backgroundColor = NSColor.white.withAlphaComponent(0.3).cgColor
        halo.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
        halo.borderWidth = 1.5
        halo.shadowColor = NSColor.black.cgColor
        halo.shadowOpacity = 0.35
        halo.shadowRadius = 6
        halo.shadowOffset = CGSize(width: 0, height: -1)
        halo.opacity = 0
        halo.contentsScale = NSScreen.main?.backingScaleFactor ?? 2

        let d = Overlay.ringRadius * 2 + 8
        for l in [ringTrack, ring] {
            l.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            let path = CGMutablePath()
            // start at 12 o'clock, go clockwise (y-up layer space)
            path.addArc(center: CGPoint(x: d / 2, y: d / 2), radius: Overlay.ringRadius,
                        startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
            l.path = path
            l.fillColor = nil
            l.lineWidth = 3.5
            l.lineCap = .round
            l.opacity = 0
            l.contentsScale = halo.contentsScale
        }
        ringTrack.strokeColor = NSColor.white.withAlphaComponent(0.25).cgColor
        ring.strokeEnd = 0
        ring.shadowColor = NSColor.black.cgColor
        ring.shadowOpacity = 0.3
        ring.shadowRadius = 3

        rl.addSublayer(ringTrack)
        rl.addSublayer(ring)
        rl.addSublayer(halo)
    }

    private func applyStyle(_ s: CursorStyle) {
        var size = CGSize(width: 30, height: 30)
        var scale: CGFloat = 1
        var fill = NSColor.white.withAlphaComponent(0.3)
        var border = NSColor.white.withAlphaComponent(0.85)
        var opacity: Float = 1
        switch s {
        case .hidden, .paused:
            opacity = 0
        case .hover, .menu:
            break
        case .pressed:
            scale = 0.7
            fill = NSColor.white.withAlphaComponent(0.7)
        case .scroll:
            size = CGSize(width: 24, height: 38)
        case .drag:
            fill = NSColor.systemBlue.withAlphaComponent(0.65)
            border = NSColor.white.withAlphaComponent(0.95)
        }
        halo.bounds = CGRect(origin: .zero, size: size)
        halo.cornerRadius = min(size.width, size.height) / 2
        halo.transform = CATransform3DMakeScale(scale, scale, 1)
        halo.backgroundColor = fill.cgColor
        halo.borderColor = border.cgColor
        halo.opacity = opacity
    }

    private func hideCursor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.opacity = 0
        ring.opacity = 0
        ringTrack.opacity = 0
        CATransaction.commit()
        lastStyle = nil
        skelView.isHidden = true
    }

    /// Called every frame.
    func update(engine: GestureEngine) {
        guard cameraOn else { hideCursor(); return }
        let style = engine.style
        let p = toView(engine.cursor)

        // position: never animated
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.position = p
        ring.position = p
        ringTrack.position = p
        CATransaction.commit()

        // style change: animated 0.12 s
        if style != lastStyle {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.12)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            applyStyle(style)
            CATransaction.commit()
            lastStyle = style
        }

        // progress ring
        let prog = max(0, min(1, engine.progress))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if prog > 0 {
            let c: NSColor = engine.progressKind == 2
                ? .systemOrange
                : NSColor(calibratedRed: 0.80, green: 0.90, blue: 1.0, alpha: 1)
            ring.strokeColor = c.cgColor
            ring.strokeEnd = CGFloat(prog)
            ring.opacity = 1
            ringTrack.opacity = 1
        } else {
            ring.opacity = 0
            ringTrack.opacity = 0
            ring.strokeEnd = 0
        }
        CATransaction.commit()

        // menu hover
        if menuView != nil, engine.menuHover != hoverIndex {
            if tileViews.indices.contains(hoverIndex) { tileViews[hoverIndex].setHover(false) }
            hoverIndex = engine.menuHover
            if tileViews.indices.contains(hoverIndex) { tileViews[hoverIndex].setHover(true) }
        }

        // skeleton
        if engine.cfg.showSkeleton {
            skelView.isHidden = false
            drawSkeleton(hands: engine.lastHands, pinch: engine.lastPinch, pinchOn: engine.cfg.pinchOn)
        } else {
            skelView.isHidden = true
        }
    }

    // MARK: HUD

    private func setupHud() {
        hudView.material = .hudWindow
        hudView.blendingMode = .behindWindow
        hudView.state = .active
        hudView.maskImage = Overlay.roundedMask(radius: 14)
        hudView.wantsLayer = true
        hudView.alphaValue = 0
        hudLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        hudLabel.textColor = .white
        hudLabel.alignment = .center
        hudLabel.lineBreakMode = .byTruncatingTail
        hudView.addSubview(hudLabel)
        root.addSubview(hudView)
    }

    private func layoutHud() {
        hudLabel.sizeToFit()
        let maxW = max(200, root.bounds.width - 80)
        let w = min(maxW, hudLabel.frame.width + 40)
        let h = hudLabel.frame.height + 22
        hudView.frame = CGRect(x: (root.bounds.width - w) / 2, y: 120, width: w, height: h)
        hudLabel.frame = CGRect(x: 20, y: (h - hudLabel.frame.height) / 2,
                                width: w - 40, height: hudLabel.frame.height)
    }

    func hud(_ text: String) {
        hudHide?.cancel()
        hudLabel.stringValue = text
        layoutHud()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            hudView.animator().alphaValue = 1
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.4
                self.hudView.animator().alphaValue = 0
            }
        }
        hudHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    // MARK: menu

    func showMenu(tiles: [Tile], center: CGPoint) {
        removeMenuNow()
        let rects = GestureEngine.menuRects(center: center, count: tiles.count)
        let container = NSView(frame: root.bounds)
        container.wantsLayer = true
        container.alphaValue = 0
        var views: [TileView] = []
        for (i, tile) in tiles.enumerated() where i < rects.count {
            let v = TileView(tile: tile)
            v.home = toView(rects[i])
            // start a bit smaller for the "pop in"
            v.frame = v.home.insetBy(dx: v.home.width * 0.08, dy: v.home.height * 0.08)
            container.addSubview(v)
            views.append(v)
        }
        root.addSubview(container, positioned: .below, relativeTo: hudView)
        menuView = container
        tileViews = views
        hoverIndex = -1
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            container.animator().alphaValue = 1
            for v in views { v.animator().frame = v.home }
        }
    }

    func hideMenu() {
        guard let container = menuView else { return }
        let views = tileViews
        menuView = nil
        tileViews = []
        hoverIndex = -1
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            ctx.allowsImplicitAnimation = true
            container.animator().alphaValue = 0
            for v in views {
                v.animator().frame = v.home.insetBy(dx: v.home.width * 0.06, dy: v.home.height * 0.06)
            }
        }, completionHandler: {
            container.removeFromSuperview()
        })
    }

    private func removeMenuNow() {
        menuView?.removeFromSuperview()
        menuView = nil
        tileViews = []
        hoverIndex = -1
    }

    // MARK: skeleton

    private func setupSkeleton() {
        skelView.wantsLayer = true
        skelView.isHidden = true
        guard let l = skelView.layer else { return }
        l.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        l.cornerRadius = 14
        l.cornerCurve = .continuous
        l.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        l.borderWidth = 1
        l.masksToBounds = true
        let scale = NSScreen.main?.backingScaleFactor ?? 2

        bones.strokeColor = NSColor.white.withAlphaComponent(0.75).cgColor
        bones.fillColor = nil
        bones.lineWidth = 1.5
        bones.lineJoin = .round
        bones.lineCap = .round
        joints.fillColor = NSColor.systemTeal.cgColor
        joints.strokeColor = nil
        for s in [bones, joints] {
            s.frame = CGRect(origin: .zero, size: Overlay.skelSize)
            s.contentsScale = scale
            s.actions = ["path": NSNull()]
            l.addSublayer(s)
        }

        skelText.frame = CGRect(x: 10, y: 6, width: 130, height: 16)
        skelText.fontSize = 12
        skelText.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        skelText.foregroundColor = NSColor.white.cgColor
        skelText.contentsScale = scale
        skelText.alignmentMode = .left
        l.addSublayer(skelText)

        meterTrack.frame = CGRect(x: 120, y: 10, width: 90, height: 6)
        meterTrack.cornerRadius = 3
        meterTrack.backgroundColor = NSColor.white.withAlphaComponent(0.2).cgColor
        l.addSublayer(meterTrack)
        meterFill.frame = CGRect(x: 120, y: 10, width: 0, height: 6)
        meterFill.cornerRadius = 3
        meterFill.backgroundColor = NSColor.white.cgColor
        l.addSublayer(meterFill)

        root.addSubview(skelView)
    }

    private static let chains: [[J]] = [
        [.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip],
        [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
        [.wrist, .middleMCP, .middlePIP, .middleDIP, .middleTip],
        [.wrist, .ringMCP, .ringPIP, .ringDIP, .ringTip],
        [.wrist, .littleMCP, .littlePIP, .littleDIP, .littleTip],
        [.indexMCP, .middleMCP, .ringMCP, .littleMCP],
    ]

    private func drawSkeleton(hands: [Hand], pinch: Double, pinchOn: Double) {
        let size = Overlay.skelSize
        let pad: CGFloat = 8, bottomBar: CGFloat = 24
        let area = CGRect(x: pad, y: bottomBar, width: size.width - 2 * pad, height: size.height - bottomBar - pad)
        let asp = CGFloat(aspect > 0.1 ? aspect : 16.0 / 9.0)
        // letterbox the camera image (asp : 1) into area
        let s = min(area.width / asp, area.height)
        let ox = area.minX + (area.width - asp * s) / 2
        let oy = area.minY + (area.height - s) / 2
        func map(_ p: CGPoint) -> CGPoint {
            // hand y: 0 = top -> layer y-up
            CGPoint(x: ox + p.x * s, y: oy + (1 - p.y) * s)
        }

        let bonePath = CGMutablePath()
        let jointPath = CGMutablePath()
        for h in hands {
            for chain in Overlay.chains {
                var prev: CGPoint?
                for j in chain {
                    guard let raw = h[j] else { prev = nil; continue }
                    let q = map(raw)
                    if let pr = prev { bonePath.move(to: pr); bonePath.addLine(to: q) }
                    prev = q
                }
            }
            for case let raw? in h.p {
                let q = map(raw)
                jointPath.addEllipse(in: CGRect(x: q.x - 2.2, y: q.y - 2.2, width: 4.4, height: 4.4))
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bones.path = bonePath
        joints.path = jointPath
        if hands.isEmpty {
            skelText.string = "No hand"
            skelText.foregroundColor = NSColor.white.withAlphaComponent(0.7).cgColor
            meterTrack.isHidden = true
            meterFill.isHidden = true
        } else {
            let on = pinch < pinchOn
            let col: NSColor = on ? .systemGreen : .white
            skelText.string = String(format: "pinch %.2f", pinch)
            skelText.foregroundColor = col.cgColor
            meterTrack.isHidden = false
            meterFill.isHidden = false
            // full bar = closed pinch (0), empty = 1.0 or more
            let frac = CGFloat(max(0, min(1, 1 - pinch)))
            meterFill.frame = CGRect(x: 120, y: 10, width: 90 * frac, height: 6)
            meterFill.backgroundColor = col.cgColor
        }
        CATransaction.commit()
    }
}
