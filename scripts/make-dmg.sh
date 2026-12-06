#!/bin/zsh
# Builds build/dist/VitaLauncher-<version>.dmg: the app and a link to Applications, to drag
# across on another Mac. Signed with this Mac's Apple Development certificate (or ad hoc), not
# notarized: on another Mac, open it the first time with right-click › Open. Distributing
# widely needs a Developer ID certificate and notarization (paid Apple Developer account).
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build-app.sh
VERSION=$(cat VERSION)
STAGE=build/dmg-stage
OUT=build/dist/VitaLauncher-$VERSION.dmg
rm -rf "$STAGE"; mkdir -p "$STAGE" build/dist
cp -R build/VitaLauncher.app "$STAGE/Vita Launcher.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$OUT"
hdiutil create -volname "Vita Launcher $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" >/dev/null
rm -rf "$STAGE"
echo "made $OUT ($(du -h "$OUT" | cut -f1))"
