// PinchMouse – settings, stored as JSON in ~/Library/Application Support/PinchMouse/config.json.
import Foundation

struct Tile: Codable, Equatable {
    var title: String
    var icon: String
    /// "@dictation" "@return" "@escape" "@mission" "@spotlight" "@pause"
    /// "@terminal <command>" (runs in a new Terminal window) or any zsh command.
    var cmd: String
}

struct Config: Codable {
    var naturalScroll = true      // content follows the hand (like a touch screen)
    var scrollScale = 1.6         // scroll pixels per cursor pixel of hand movement
    var momentum = true
    var momentumDecay = 0.965     // velocity kept per 1/60 s after release
    var boxX0 = 0.20, boxX1 = 0.80, boxY0 = 0.15, boxY1 = 0.70   // camera area mapped to full screen
    var minCutoff = 0.6, beta = 0.006                             // One Euro smoothing
    var pinchOn = 0.35, pinchOff = 0.50   // thumb-tip distance / hand size
    var dragHoldSec = 0.55        // pinch held still this long = grab (mouse down) and drag
    var moveThresholdPx = 70.0    // pinch moved more than this = scroll instead of click (hand jitter is ~8 px/frame)
    var jumpPx = 250.0            // raw hand jump per 1/30 s above this = tracking glitch, frame skipped (max 2 in a row)
    var clickWindowSec = 0.3      // first part of a pinch never scrolls: closing the fingers nudges the hand ~100 px
    var palmHoldSec = 1.0         // open spread hand held still = hand menu
    var fistHoldSec = 1.2         // fist held = pause / resume
    var palmSpread = 0.75
    var zoomStepRatio = 1.15      // two-hand distance change per zoom step
    // Extra gestures. Off by default: they misfired in real use. Core = move, pinch click, pinch scroll, hold drag.
    var rightClick = false        // thumb + middle finger pinch = right click
    var handMenu = false          // open spread hand held = hand menu
    var fistPause = false         // fist held = pause / resume
    var twoHandZoom = false       // two pinched hands = zoom
    var showSkeleton = true       // small camera skeleton in the corner
    var debug = false             // log features to ~/Library/Logs/pinchmouse-debug.log
    var tiles: [Tile] = Config.defaultTiles

    static let defaultTiles: [Tile] = [
        Tile(title: "Dictation", icon: "🎙", cmd: "@dictation"),
        Tile(title: "Return", icon: "⏎", cmd: "@return"),
        Tile(title: "Escape", icon: "⎋", cmd: "@escape"),
        Tile(title: "Mission Control", icon: "▦", cmd: "@mission"),
        Tile(title: "Spotlight", icon: "🔍", cmd: "@spotlight"),
        Tile(title: "Screenshot", icon: "📷", cmd: "open -a Screenshot"),
        Tile(title: "Terminal", icon: ">_", cmd: "open -a Terminal"),
        Tile(title: "Pause", icon: "✊", cmd: "@pause"),
    ]

    static var url: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/PinchMouse/config.json")
    }

    /// Missing keys fall back to defaults, so old config files keep working.
    static func load() -> Config {
        let def = Config()
        guard let data = try? Data(contentsOf: url),
              let user = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            def.save(); return def
        }
        var base = ((try? JSONSerialization.jsonObject(with: JSONEncoder().encode(def))) as? [String: Any]) ?? [:]
        for (k, v) in user { base[k] = v }
        if let merged = try? JSONSerialization.data(withJSONObject: base),
           let c = try? JSONDecoder().decode(Config.self, from: merged) { return c }
        return def
    }

    func save() {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(self) {
            try? FileManager.default.createDirectory(at: Config.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: Config.url)
        }
    }
}
