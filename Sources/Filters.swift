// PinchMouse – One Euro filter (Casiez et al. 2012): smooth when still, fast when moving.
import Foundation

struct OneEuro {
    var minCutoff: Double
    var beta: Double
    var dCutoff: Double = 1.0
    private var x: Double?
    private var dx: Double = 0
    private var lastT: Double?

    init(minCutoff: Double, beta: Double) { self.minCutoff = minCutoff; self.beta = beta }

    private static func alpha(_ cutoff: Double, _ dt: Double) -> Double {
        let tau = 1.0 / (2.0 * Double.pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    mutating func filter(_ v: Double, t: Double) -> Double {
        guard let prev = x, let lt = lastT else { x = v; dx = 0; lastT = t; return v }
        let dt = t - lt
        guard dt > 1e-4 else { return prev }
        lastT = t
        let d = (v - prev) / dt
        dx += OneEuro.alpha(dCutoff, dt) * (d - dx)
        let cutoff = minCutoff + beta * abs(dx)
        let r = prev + OneEuro.alpha(cutoff, dt) * (v - prev)
        x = r
        return r
    }

    mutating func reset() { x = nil; dx = 0; lastT = nil }
}
