#!/bin/zsh
# Builds VitaLauncher.app into ./build (release by default; pass "debug" for a debug build).
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
swift build -c "$CONFIG"
BIN=$(swift build -c "$CONFIG" --show-bin-path)/VitaLauncher
APP=build/VitaLauncher.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/VitaLauncher"
ICONSET=build/AppIcon.iconset
[[ -f build/AppIcon.icns && build/AppIcon.icns -nt scripts/make-icon.swift ]] || {
  swift scripts/make-icon.swift "$ICONSET" && iconutil -c icns "$ICONSET" -o build/AppIcon.icns
}
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.eq.vitalauncher</string>
  <key>CFBundleName</key><string>Vita Launcher</string>
  <key>CFBundleDisplayName</key><string>Vita Launcher</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>VitaLauncher</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>VERSION</string>
  <key>CFBundleVersion</key><string>BUILD</string>
  <key>NSHumanReadableCopyright</key><string>© 2026 Ekmadish</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
# Version from VERSION, build number from BUILD_NUMBER.
VERSION=$(cat VERSION 2>/dev/null || echo 0.0.1)
BUILD=$(cat BUILD_NUMBER 2>/dev/null || echo 1)
sed -i '' "s/VERSION/$VERSION/; s/<string>BUILD</<string>$BUILD</" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
# Signing: an Apple Development certificate when there is one (macOS then keeps the
# Accessibility permission across updates, since the signature's identity stays the same);
# otherwise ad hoc (each new build has to be allowed again). SIGN_ID overrides; SIGN_ID=- is ad hoc.
ID=${SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $0; exit}' | awk '{print $2}')}
codesign --force --sign "${ID:--}" "$APP" >/dev/null
echo "built $APP $VERSION ($BUILD), signed ${ID:-ad hoc}"
