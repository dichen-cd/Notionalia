#!/usr/bin/env bash
# Builds a local .app bundle. Signing is ad-hoc; replace "-" with a Developer ID
# and notarize for distribution.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN=".build/release/notionalia"
PROBE_BIN=".build/release/notionalia-probe"
APP="dist/Notionalia.app"
RES="$APP/Contents/Resources"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$RES"
cp "$BIN" "$APP/Contents/MacOS/notionalia"
if [ -x "$PROBE_BIN" ]; then
  cp "$PROBE_BIN" "$APP/Contents/MacOS/notionalia-probe"
fi

VERSION=$(sed -n 's/.*static let version = "\([^"]*\)".*/\1/p' Sources/SidecarCore/SidecarCore.swift)
BUILD=$(sed -n 's/.*static let build = "\([^"]*\)".*/\1/p' Sources/SidecarCore/SidecarCore.swift)
if [ -z "$VERSION" ] || [ -z "$BUILD" ]; then
  echo "error: could not read version/build from Sources/SidecarCore/SidecarCore.swift" >&2
  exit 1
fi

BUNDLE=".build/release/notionalia_SidecarApp.bundle"
[ -d "$BUNDLE" ] || BUNDLE=$(ls -d .build/release/*_SidecarApp.bundle 2>/dev/null | head -1)
if [ -n "${BUNDLE:-}" ]; then
  # Bundle.module searches Bundle.main.resourceURL (Contents/Resources) first,
  # so the bundle belongs there. Copying it to the bundle root as well would
  # leave "unsealed contents" and make codesign fail.
  cp -R "$BUNDLE" "$RES/"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>notionalia</string>
  <key>CFBundleIdentifier</key><string>app.notionalia</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>Notionalia</string>
  <key>CFBundleDisplayName</key><string>Notionalia</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Di Chen. MITNC-1.0 (MIT + NO CLAUDE) licensed.</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

ICON=/tmp/AppIcon-1024.png
swift scripts/make-icon.swift "$ICON" >/dev/null
ICONSET=/tmp/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$ICON" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$ICON" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$RES/AppIcon.icns"

codesign --force --deep --sign - "$APP" >/dev/null

echo "Built: $APP"
echo "Run:   open \"$APP\""
echo "Check: \"$APP/Contents/MacOS/notionalia\" --self-check"
