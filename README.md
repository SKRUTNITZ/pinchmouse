# PinchMouse

**Control your Mac with your hand. No headset, no extra hardware.**

> **Status: paused by the original author – looking for contributors.**
> Core works (click, scroll, drag); gesture tuning needs help.
> See [CONTRIBUTING.md](CONTRIBUTING.md).

PinchMouse turns the camera that is already in your Mac into hand control:
pinch to click, pinch and move to scroll with momentum, pinch and hold to drag.
It runs entirely on your Mac using Apple's on-device Vision framework.

Demo GIF wanted – see issues.

## Features

Core (on by default):

- Cursor follows your hand (your knuckles, so pinching does not move it)
- Pinch to click, double-pinch to double-click
- Pinch and move to scroll, with natural direction and momentum
- Pinch and hold to grab and drag windows and files
- Touch the real mouse or trackpad and hand control steps aside for a second
- Lives in the menu bar. Free and open source

Experimental (off by default – enable in the config file, help wanted):

- `rightClick`: right-click with thumb + middle finger
- `twoHandZoom`: two-hand pinch to zoom
- `handMenu`: open hand opens a menu of big tiles (dictation, Mission Control, Spotlight, your own shortcuts)
- `fistPause`: fist pauses and resumes

These four misfired too often in real use, so they are off until the
gesture detection gets better.

## Privacy

**The camera never leaves your Mac.** Frames are processed in memory by Apple's
Vision framework and thrown away. PinchMouse has no network code, no account, no
analytics and no telemetry. You can check: the whole app is a few Swift files.

## Requirements

- Mac with a built-in or external camera
- Built and tested on Apple Silicon with a recent macOS (older versions may work)
- Xcode Command Line Tools (`xcode-select --install`). Full Xcode is not needed

## Install

```bash
git clone https://github.com/SKRUTNITZ/pinchmouse.git
cd pinchmouse
./build.sh
open ~/Applications/PinchMouse.app
```

`./build.sh` builds, signs and installs to `~/Applications/PinchMouse.app`.
Use `./build.sh --no-install` to only build into `build/PinchMouse.app`.

Then allow:

1. **Camera** – macOS asks on first launch.
2. **Accessibility** – System Settings > Privacy & Security > Accessibility > enable PinchMouse.
   Needed to move the cursor and click.

Restart PinchMouse after both are on.

> After a rebuild, macOS may stop trusting the new build. Remove PinchMouse from the
> Accessibility list, add it again and restart. Optional: run `./make-cert.sh`
> once to create a local self-signed signing identity, so permissions survive rebuilds.

### Install with Claude Code

PinchMouse ships as a Claude Code skill. Copy `SKILL.md` to
`~/.claude/skills/pinchmouse/SKILL.md` and ask Claude: *"install PinchMouse"*. It
builds the app, walks you through permissions and teaches the gestures.

## Gestures

| Gesture | Action |
|---|---|
| Hand visible | Cursor follows your knuckles (so pinching does not move it) |
| Short pinch (thumb + index) | Click |
| Two quick pinches | Double-click |
| Pinch and move | Scroll – content follows your hand. Release while moving for momentum |
| Pinch, hold still 0.55 s, move | Drag (mouse down, move, mouse up) |
| Use mouse or trackpad | Hand control pauses for 1 s |
| Pinch thumb + middle finger | Right-click (experimental, `rightClick`) |
| Both hands pinched, apart / together | Zoom in / out (experimental, `twoHandZoom`) |
| Open spread hand, hold 1 s | Hand menu. Pinch a tile to run it (experimental, `handMenu`) |
| Fist, hold 1.2 s | Pause / resume (experimental, `fistPause`) |

Tip: sit 40-80 cm from the camera with light on your face, not behind you.

## Settings

Settings are a JSON file at
`~/Library/Application Support/PinchMouse/config.json` (also reachable from the
menu bar menu: *Open settings*, then *Reload settings*). Missing keys use defaults.

| Key | Default | Meaning |
|---|---|---|
| `naturalScroll` | `true` | Content follows the hand. `false` = reversed |
| `scrollScale` | `1.6` | Scroll pixels per cursor pixel of hand movement |
| `momentum` | `true` | Glide after release |
| `momentumDecay` | `0.965` | Velocity kept per 1/60 s after release |
| `boxX0`, `boxX1`, `boxY0`, `boxY1` | `0.20`, `0.80`, `0.15`, `0.70` | Part of the camera image mapped to the whole screen |
| `minCutoff`, `beta` | `0.6`, `0.006` | One Euro smoothing. Lower `minCutoff` = calmer cursor, more lag |
| `pinchOn`, `pinchOff` | `0.35`, `0.50` | Pinch thresholds (thumb-tip distance / hand size) |
| `dragHoldSec` | `0.55` | Pinch held still this long = grab and drag |
| `moveThresholdPx` | `70` | Pinch moved more than this = scroll instead of click |
| `jumpPx` | `250` | Hand jump per frame above this = tracking glitch, frame skipped |
| `clickWindowSec` | `0.3` | First part of a pinch never scrolls |
| `palmHoldSec` | `1.0` | Hold time for the hand menu |
| `fistHoldSec` | `1.2` | Hold time for fist pause |
| `palmSpread` | `0.75` | How spread the open hand must be for the menu |
| `zoomStepRatio` | `1.15` | Two-hand distance change per zoom step |
| `rightClick` | `false` | Experimental: thumb + middle finger = right-click |
| `handMenu` | `false` | Experimental: open hand = tile menu |
| `fistPause` | `false` | Experimental: fist = pause / resume |
| `twoHandZoom` | `false` | Experimental: two pinched hands = zoom |
| `showSkeleton` | `true` | Small camera skeleton in the corner |
| `debug` | `false` | Log features to `~/Library/Logs/pinchmouse-debug.log` |
| `tiles` | 8 tiles | Hand menu tiles (`title`, `icon`, `cmd`) |

Tile commands: `@dictation`, `@return`, `@escape`, `@mission`, `@spotlight`,
`@pause`, `@terminal <command>`, or any shell command.
Only add commands you trust – tiles run them as you.

## Troubleshooting

| Problem | Fix |
|---|---|
| No hand detected | Turn on `showSkeleton`. Check Camera permission, more front light, no other app using the camera |
| Skeleton shows but nothing happens | Accessibility is off or stale – remove and re-add PinchMouse |
| Scroll goes the wrong way | Toggle `naturalScroll` |
| Cursor shakes | Lower `minCutoff` (e.g. `0.4`) |
| Cursor lags on fast moves | Raise `beta` a little |
| Accidental clicks | Lower `pinchOn` (e.g. `0.30`) |
| Pinch not detected | Raise `pinchOn` (e.g. `0.40`) |
| Clicks turn into scrolls | Raise `moveThresholdPx` |

## Tests

The gesture engine has headless tests with synthetic hands (no camera, no
events posted):

```bash
Tests/run.sh
```

It prints `PASS`/`FAIL` per test and exits non-zero on any failure.

## How it works

`AVCaptureSession` > `VNDetectHumanHandPoseRequest` > One Euro filter >
gesture state machine > `CGEvent` mouse, scroll and key events. Plain Swift,
one module, built with `swiftc`. No third-party dependencies.
See [ARCHITECTURE.md](ARCHITECTURE.md).

## Not affiliated with Apple

PinchMouse is an independent project. It is not affiliated with, endorsed or
sponsored by Apple Inc. Mac and macOS are trademarks of Apple Inc.

## License

MIT – see [LICENSE](LICENSE).
