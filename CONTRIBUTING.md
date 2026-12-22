# Contributing to PinchMouse

PinchMouse is paused by its original author and **looking for people to make it
better**. Bug reports, logs, tuning ideas and pull requests are all welcome.
You do not need to be a Swift expert – many open problems are about gesture
tuning and testing on different Macs and cameras.

## Quick start

```bash
git clone https://github.com/SKRUTNITZ/pinchmouse.git
cd pinchmouse
Tests/run.sh               # gesture engine tests, no camera needed
./build.sh --no-install    # build only, to build/PinchMouse.app
./build.sh                 # build and install to ~/Applications/PinchMouse.app
```

Needs only the Xcode Command Line Tools (`xcode-select --install`). No Xcode
project, no packages, no third-party dependencies.

## Where things live

See [ARCHITECTURE.md](ARCHITECTURE.md). Short version:

- `Sources/Gestures.swift` – `GestureEngine`, pure logic, no AppKit. **Most
  bugs and improvements are here.**
- `Sources/HandTracker.swift` – camera + Apple Vision hand pose to `HandFrame`.
- `Sources/EventOut.swift` – mouse, scroll and key events.
- `Sources/Overlay.swift`, `Sources/App.swift` – cursor halo, HUD, menu bar.
- `Tests/EngineTests.swift` – synthetic hand sequences in, expected actions out.

## How to report a gesture bug (most useful thing you can do)

1. Set `"debug": true` in the config file (path is in the menu bar menu).
2. Restart PinchMouse and repeat the gesture that goes wrong a few times.
3. Open an issue with the **Gesture bug** template and attach
   `~/Library/Logs/pinchmouse-debug.log` (it holds numbers only – no images).
4. Say what you did, what you expected and what happened, plus your Mac model,
   camera (built-in / external) and distance to the camera.

## Pull requests

- One fix per PR. Keep it small.
- If you change `GestureEngine`, add a test in `Tests/EngineTests.swift` that
  **fails without your fix** and passes with it. Run `Tests/run.sh`.
- No network code, no analytics, no telemetry. Camera frames must never be
  stored or sent anywhere. PRs that break this will not be merged.
- No new dependencies unless there is a very strong reason.
- Plain English in code comments and UI text.

## Good first areas

Look for issues labelled `good first issue` and `help wanted`. Big open areas:

- Fewer false scrolls when the hand forms a loose fist.
- Steadier cursor without adding lag.
- Making the experimental gestures (right-click, hand menu, fist pause,
  two-hand zoom) reliable enough to turn on by default.
- A short demo GIF for the README.
- Testing on Intel Macs, older macOS versions and external webcams.

## Code of conduct

Be kind and assume good intent. Harassment is not tolerated.
