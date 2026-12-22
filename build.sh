#!/bin/zsh
# PinchMouse – build, sign and (by default) install to ~/Applications/PinchMouse.app.
# Signs with "PinchMouse Local Sign" (from make-cert.sh) for a stable TCC identity; otherwise ad hoc.
#
# Usage:
#   ./build.sh               build, sign and install to ~/Applications
#   ./build.sh --no-install  build and sign only (result in build/PinchMouse.app)
set -euo pipefail
cd "$(dirname "$0")"

INSTALL=1
for arg in "$@"; do
    case "$arg" in
        --no-install) INSTALL=0 ;;
        -h|--help) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $arg (try --help)" >&2; exit 2 ;;
    esac
done

APP=build/PinchMouse.app
DEST="$HOME/Applications/PinchMouse.app"
NAME="PinchMouse Local Sign"
BUNDLE_ID="io.github.skrutnitz.pinchmouse"
KC="$HOME/Library/Keychains/pinchmouse-sign.keychain-db"
KCPASS="pinchmouse-local-sign"   # only protects the local signing keychain made by make-cert.sh

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -swift-version 5 -O Sources/*.swift -o "$APP/Contents/MacOS/PinchMouse"
cp Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

SIGNED=""
if [[ -f "$KC" ]]; then
    security unlock-keychain -p "$KCPASS" "$KC" 2>/dev/null || true
    if codesign --force --timestamp=none --keychain "$KC" -s "$NAME" \
            --identifier "$BUNDLE_ID" "$APP" 2>/tmp/pinchmouse-sign.err; then
        SIGNED="$NAME"
    else
        echo "Signing with $NAME failed ($(head -1 /tmp/pinchmouse-sign.err)), using ad hoc." >&2
    fi
fi
if [[ -z "$SIGNED" ]]; then
    codesign --force -s - --identifier "$BUNDLE_ID" "$APP"
    SIGNED="ad hoc (run ./make-cert.sh for a stable identity)"
fi
codesign --verify --strict "$APP"
echo "Signed: $SIGNED"

if [[ "$INSTALL" -eq 0 ]]; then
    echo "Built: $APP (not installed)"
    exit 0
fi

mkdir -p "$HOME/Applications"
if pgrep -x PinchMouse >/dev/null; then echo "Note: PinchMouse is running – restart it to use the new version." >&2; fi
rm -rf "$DEST"
ditto "$APP" "$DEST"
echo "Installed: $DEST"
