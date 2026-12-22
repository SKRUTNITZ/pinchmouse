# PinchMouse – architecture

Build: `swiftc -swift-version 5 -O Sources/*.swift` (one module, no packages).
Tested on Apple Silicon, recent macOS, Swift 6 Command Line Tools (no Xcode needed).

| File | Contents |
|---|---|
| Sources/Model.swift | J, Hand, HandFrame, CursorStyle, Action, dist(), CGPoint operators |
| Sources/Config.swift | Config (JSON), Tile |
| Sources/Filters.swift | OneEuro |
| Sources/Gestures.swift | GestureEngine (pure logic, no AppKit) |
| Sources/HandTracker.swift | AVCapture + Vision -> HandFrame |
| Sources/EventOut.swift | CGEvent mouse/scroll/keys/zoom, tile commands, dictation via Accessibility |
| Sources/Overlay.swift | transparent window: halo cursor, progress ring, HUD, menu tiles, skeleton |
| Sources/App.swift | main, NSStatusItem menu, wiring, permissions |
| build.sh, make-cert.sh, Info.plist | .app bundle, signing, install to ~/Applications/PinchMouse.app |
| Tests/EngineTests.swift, Tests/run.sh | synthetic hand sequences -> Action asserts |

Settings file: `~/Library/Application Support/PinchMouse/config.json`.
Debug log (when `debug` is true): `~/Library/Logs/pinchmouse-debug.log`.

## GestureEngine API (Gestures.swift)
```swift
final class GestureEngine {
    init(cfg: Config, screen: CGRect)            // screen = CGDisplayBounds(CGMainDisplayID())
    var cfg: Config; var screen: CGRect
    var realCursor: () -> CGPoint                // app: { CGEvent(source: nil)?.location ?? .zero }
    func process(_ f: HandFrame) -> [Action]     // call on main thread per camera frame
    func tick(_ t: Double) -> [Action]           // call ~60 Hz (momentum)
    func externalMouse(_ p: CGPoint, t: Double)  // user moved the real mouse/trackpad -> hand pauses 1 s
    func setPaused(_ p: Bool)
    // read-only state for the overlay:
    var mode: Mode            // .idle .pending .scrolling .dragging .zooming .menu
    var paused: Bool
    var controlling: Bool     // true when hand currently drives the cursor
    var cursor: CGPoint       // CG global coords
    var style: CursorStyle
    var progress: Double      // 0...1 hold ring (0 = hide)
    var progressKind: Int     // 1 palm (menu), 2 fist (pause)
    var menuHover: Int        // -1 none
    var menuCenter: CGPoint
    var lastHands: [Hand]     // for skeleton drawing
    var lastPinch: Double     // index pinch value for the skeleton meter
    static func menuRects(center: CGPoint, count: Int) -> [CGRect]   // CG coords, same as hit-test
}
```

## Gestures

Core (always on):
- Hand visible = cursor follows the knuckles (not the fingertip, so a pinch does not move it).
- Short thumb + index pinch = click. Two quick pinches = double-click.
- Pinch + move = scroll, content follows the hand (natural). Release while moving = momentum.
- Pinch + hold still 0.55 s = grab (mouse down), drag, release = mouse up.
- Real mouse/trackpad used = hand control pauses 1 s (no fight over the cursor).

Experimental (off by default, enable in config):
- `rightClick`: thumb + middle finger pinch = right-click.
- `twoHandZoom`: two hands pinched, move apart/together = zoom in/out (Cmd + / Cmd -).
- `handMenu`: open spread hand still 1 s = hand menu (tiles). Pinch a tile to run it.
- `fistPause`: fist for 1.2 s = pause/resume.
