#!/bin/zsh
# Builds PoEPriceCheck.app into ~/Applications and signs it with your Apple Development identity
# (a stable signature keeps the Screen Recording permission across rebuilds).
#   scripts/build_app.sh                 build + install
#   scripts/build_app.sh --refresh-data  also re-download trade stats/items and regenerate base types
set -euo pipefail
cd "$(dirname "$0")/.."

SCRATCH="$HOME/Library/Caches/PoEPriceCheck/build"   # outside iCloud Desktop: Finder xattrs break codesign
APP="$HOME/Applications/PoEPriceCheck.app"
BUNDLE_ID="io.github.poepricecheck"
# Optional machine-specific overrides (git-ignored), e.g. BUNDLE_ID=... to keep existing permission grants.
[[ -f scripts/local.env ]] && source scripts/local.env

[[ "${1:-}" == "--refresh-data" ]] && scripts/refresh_data.sh

# UNIVERSAL=1 builds for Apple Silicon and Intel, whatever machine this runs on.
# Slow machines need longer than the compiler's default limit for type-checking an expression.
FLAGS=(-Xswiftc -Xfrontend -Xswiftc -solver-expression-time-threshold=120)
[[ "${UNIVERSAL:-}" == 1 ]] && FLAGS+=(--arch arm64 --arch x86_64)
swift build -c release --scratch-path "$SCRATCH" "${FLAGS[@]}" --product PoEPriceCheck
BIN="$(swift build -c release --scratch-path "$SCRATCH" "${FLAGS[@]}" --show-bin-path)/PoEPriceCheck"

# Quit a running copy so the new binary takes over.
pkill -x PoEPriceCheck 2>/dev/null || true

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/PoEPriceCheck"
for game in poe1 poe2; do
  mkdir -p "$APP/Contents/Resources/$game"
  cp Data/$game/base_items.json Data/$game/items.json Data/$game/stats.json "$APP/Contents/Resources/$game/"
done
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>PoEPriceCheck</string>
  <key>CFBundleDisplayName</key><string>PoE Price Check</string>
  <key>CFBundleExecutable</key><string>PoEPriceCheck</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.3</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSScreenCaptureUsageDescription</key><string>Reads the item tooltip under your cursor to price it.</string>
</dict>
</plist>
PLIST

IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')"
xattr -cr "$APP"
codesign --force --sign "${IDENTITY:--}" --identifier "$BUNDLE_ID" --timestamp=none "$APP"
codesign --verify --verbose=1 "$APP"
echo "Installed $APP (signed: ${IDENTITY:-ad-hoc})"
