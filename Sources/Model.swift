// PinchMouse – shared types.
import CoreGraphics
import Foundation

/// The 21 Vision hand joints, in VNHumanHandPoseObservation order.
enum J: Int, CaseIterable {
    case wrist
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

/// One detected hand.
/// Points are in "frame units": y in 0...1 with 0 at the TOP of the image,
/// x in 0...aspect (aspect = width/height) and MIRRORED, so a hand moving to
/// the user's right gives a growing x. nil = joint missing or confidence < 0.3.
struct Hand {
    var p: [CGPoint?]            // count 21, index = J.rawValue
    var confidence: Double
    subscript(j: J) -> CGPoint? { p[j.rawValue] }
    init(p: [CGPoint?], confidence: Double) { self.p = p; self.confidence = confidence }
}

struct HandFrame {
    var t: Double                // seconds, CACurrentMediaTime() clock
    var hands: [Hand]
    var aspect: Double           // image width / height
}

enum CursorStyle { case hidden, hover, pressed, scroll, drag, menu, paused }

/// Everything the gesture engine asks the outside world to do.
/// Screen points are CoreGraphics global coordinates (origin top-left of main display).
enum Action: Equatable {
    case move(CGPoint, Bool)               // point, isDragging (true = leftMouseDragged)
    case down(CGPoint)                     // left mouse down
    case up(CGPoint)                       // left mouse up
    case click(CGPoint, Int)               // left click, clickState (1 = single, 2 = double, 3 = triple)
    case rightClick(CGPoint)
    case scroll(Double, Double, Int)       // dx, dy in pixels, phase: 1 began, 2 changed, 4 ended.
                                           // Sign = CGEvent wheel convention: dy > 0 => content moves DOWN.
    case momentum(Double, Double, Int)     // dx, dy pixels, momentum phase: 1 begin, 2 continue, 3 end
    case zoom(Int)                         // +1 zoom in one step, -1 zoom out
    case pause(Bool)                       // true = soft-paused
    case menuShow(CGPoint)                 // show hand menu centred at point
    case menuSelect(Int)                   // tile index chosen (menu must hide)
    case menuHide
    case hud(String)                       // short toast
}

@inline(__always) func dist(_ a: CGPoint, _ b: CGPoint) -> Double {
    Double(hypot(a.x - b.x, a.y - b.y))
}
extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, k: Double) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }
    var len: Double { Double(hypot(x, y)) }
}
