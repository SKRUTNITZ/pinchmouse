---
name: pinchmouse
description: Install, set up and troubleshoot PinchMouse, a free macOS menu bar app that turns the Mac's built-in camera into hands-free control (pinch = click, pinch and move = scroll with momentum, pinch and hold = drag; experimental and off by default - right-click, two-hand zoom, hand menu, fist pause). Everything runs on-device with Apple's Vision framework. Use when the user wants to "control my Mac with my hand", install or build PinchMouse, grant camera/Accessibility permission, learn the gestures, or fix "no hand detected", "wrong direction", "cursor jumps", "clicks don't work".
---

# PinchMouse – hand control for macOS

> Status: paused by the original author – looking for contributors. Core works
> (click, scroll, drag); gesture tuning needs help. See CONTRIBUTING.md in the repo.

PinchMouse reads the built-in camera, finds the hand with Apple's Vision framework
(`VNDetectHumanHandPoseRequest`) and sends normal mouse, scroll and key events.
No video leaves the Mac. No account, no network, no telemetry.

Repo: `https://github.com/SKRUTNITZ/pinchmouse`

## Rules for Claude

- Do every step yourself. The user only clicks the macOS permission switches
  and types their password if macOS asks.
- Never run the app's menu tiles or edit the user's tile commands without asking.
- Never send camera frames, screenshots or logs anywhere. Debug locally.
- Explain in short, plain steps. One action per line.

## 1. Check requirements

```bash
sw_vers -productVersion          # macOS version
uname -m                         # arm64 = Apple Silicon
xcode-select -p || xcode-select --install   # Swift compiler (Command Line Tools)
swiftc --version
```

- Built and tested on Apple Silicon with a recent macOS. Intel Macs and older
  macOS versions may work but are not tested.
- Full Xcode is not needed. Command Line Tools are enough.
- A built-in or external camera is needed. Good front light helps a lot.

## 2. Download and build

```bash
mkdir -p ~/src && cd ~/src
git clone https://github.com/SKRUTNITZ/pinchmouse.git
cd pinchmouse
./build.sh
```

`build.sh` compiles `Sources/*.swift` with `swiftc`, makes the `.app` bundle,
signs it (ad hoc, or with the local identity from `./make-cert.sh`) and installs it to
`~/Applications/PinchMouse.app`. `./build.sh --no-install` only builds into
`build/PinchMouse.app`.
No git? Download the release zip instead, unzip it, and run `./build.sh` in
that folder.

Start it:

```bash
open ~/Applications/PinchMouse.app
```

A hand icon appears in the menu bar.

## 3. Grant permissions (user clicks, Claude guides)

1. **Camera**: macOS asks on first start. Click **Allow**.
   If it was denied: System Settings > Privacy & Security > Camera > turn on PinchMouse.
   ```bash
   open "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
   ```
2. **Accessibility** (needed to move the cursor and click):
   System Settings > Privacy & Security > Accessibility > turn on PinchMouse.
   ```bash
   open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
   ```
3. Quit and start PinchMouse again after both are on.

Note: every rebuild changes the ad hoc signature. macOS may then silently stop
trusting the app. Fix: remove PinchMouse from the Accessibility list with the minus
button, add it again, restart the app. To avoid this, run `./make-cert.sh` once
(creates a local self-signed signing identity) and rebuild.

## 4. Teach the gestures

Sit 40-80 cm from the camera. Hold the hand in front of the chest, palm to the
screen. The cursor follows the knuckles, not the fingertip, so a pinch does not
move it.

| Gesture | Action |
|---|---|
| Hand visible | Cursor follows the hand |
| Short pinch (thumb + index) | Click |
| Two quick pinches | Double-click |
| Pinch and move | Scroll; content follows the hand. Let go while moving = momentum |
| Pinch and hold still 0.55 s, then move | Grab and drag (mouse down / up) |
| Use the real mouse or trackpad | Hand control pauses for 1 s, no fight over the cursor |

Experimental, off by default (enable in the settings file; help wanted, they
misfired in real use):

| Gesture | Action | Key |
|---|---|---|
| Pinch thumb + middle finger | Right-click | `rightClick` |
| Both hands pinched, move apart / together | Zoom in / out (Cmd + / Cmd -) | `twoHandZoom` |
| Open spread hand, still 1 s | Hand menu with tiles. Pinch on a tile to run it | `handMenu` |
| Fist for 1.2 s | Pause / resume | `fistPause` |

Suggest a 2-minute warm-up: move the cursor to each screen corner, click a
Finder icon, scroll a web page, drag a file.

## 5. Settings

Settings live in `~/Library/Application Support/PinchMouse/config.json`
(menu bar menu: *Open settings* / *Reload settings*; missing keys fall back to
defaults). Keys:

| Key | Default | Meaning |
|---|---|---|
| `naturalScroll` | `true` | Content follows the hand. `false` = reversed |
| `scrollScale` | `1.6` | Scroll speed |
| `momentum`, `momentumDecay` | `true`, `0.965` | Glide after release |
| `boxX0`,`boxX1`,`boxY0`,`boxY1` | `0.20`,`0.80`,`0.15`,`0.70` | Part of the camera image mapped to the whole screen. Smaller box = less arm movement |
| `minCutoff`, `beta` | `0.6`, `0.006` | One Euro smoothing. Lower `minCutoff` = calmer cursor, more lag |
| `pinchOn`, `pinchOff` | `0.35`, `0.50` | Pinch thresholds (relative to hand size) |
| `dragHoldSec` | `0.55` | Hold time before a pinch becomes a drag |
| `moveThresholdPx` | `70` | Pinch movement that turns a click into a scroll |
| `jumpPx` | `250` | Hand jump per frame above this = tracking glitch, frame skipped |
| `clickWindowSec` | `0.3` | First part of a pinch never scrolls |
| `palmHoldSec`, `fistHoldSec` | `1.0`, `1.2` | Menu and pause hold times |
| `palmSpread` | `0.75` | How spread the open hand must be for the menu |
| `zoomStepRatio` | `1.15` | Two-hand distance change per zoom step |
| `rightClick`, `handMenu`, `fistPause`, `twoHandZoom` | `false` | Experimental gestures (see step 4) |
| `showSkeleton` | `true` | Small hand skeleton in the corner |
| `debug` | `false` | Write features to `~/Library/Logs/pinchmouse-debug.log` |
| `tiles` | 8 tiles | Hand menu (needs `handMenu`). `cmd` is `@dictation`, `@return`, `@escape`, `@mission`, `@spotlight`, `@pause`, `@terminal <command>` or any zsh command |

After editing: choose *Reload settings* in the menu bar menu, or restart PinchMouse.

## 6. Troubleshooting

**No hand detected / cursor does not move**
- Turn on `showSkeleton`. No skeleton = the camera sees no hand.
- Check the camera permission (step 3). Check that no other app (Zoom, FaceTime,
  Photo Booth) holds the camera.
- More front light. Avoid a bright window behind the user.
- Distance 40-80 cm, whole hand in the picture, palm facing the screen.
- MacBook with the lid closed has no built-in camera. Use an external one.
- Skeleton is visible but nothing happens: Accessibility is off or stale
  (see the rebuild note in step 3).

**Wrong direction**
- Scroll goes the wrong way: set `naturalScroll` to `false` (or `true`).
- Cursor moves left when the hand moves right: the camera image is mirrored
  differently (external or Continuity camera). Test with the built-in camera.
  If it still happens, open an issue with the camera model. There is no
  mirror setting yet.

**Cursor jumps or shakes**
- Lower `minCutoff` (for example `0.4`) for a calmer cursor.
- Raise `beta` slightly if the cursor feels slow on fast moves.
- Jumps when the hand enters or leaves: keep the hand inside the box; make the
  box larger (`boxX0` down, `boxX1` up).
- Two hands or a face near the hand can confuse tracking. Keep the other hand
  down.

**Clicks fire by accident / pinch not detected**
- Accidental clicks: lower `pinchOn` (for example `0.30`).
- Pinch not detected: raise `pinchOn` (for example `0.40`). Keep
  `pinchOff` about `0.15` above `pinchOn`.
- Clicks turn into scrolls: raise `moveThresholdPx`.

**High CPU or battery**
- Pause from the menu bar menu when not in use (or with a fist if `fistPause`
  is on), or quit.

**Debug log**
- Set `"debug": true`, reproduce, then read the last lines locally:
  ```bash
  tail -n 50 ~/Library/Logs/pinchmouse-debug.log
  ```
  Never upload the log without asking the user.

## 7. Uninstall

```bash
osascript -e 'quit app "PinchMouse"'
rm -rf ~/Applications/PinchMouse.app
rm -rf ~/Library/Application\ Support/PinchMouse   # settings (optional)
```
Then remove PinchMouse from Camera and Accessibility in System Settings. If
`./make-cert.sh` was used, also delete `~/Library/Keychains/pinchmouse-sign.keychain-db`.

## 8. Run the tests (contributors)

```bash
Tests/run.sh
```
Headless engine tests with synthetic hands. All must print `PASS`.
