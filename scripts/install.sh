#!/bin/zsh
# Builds the app and installs it as /Applications/Vita Launcher.app, so it opens from Finder,
# Launchpad/Apps, Spotlight or the Dock like any other app. A copy left in ~/Applications by
# earlier versions goes to the Trash.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build-app.sh
DEST="/Applications/Vita Launcher.app"
OLD="$HOME/Applications/Vita Launcher.app"
pkill -x VitaLauncher 2>/dev/null && sleep 0.5 || true
[[ -d "$DEST" ]] && rm -rf "$DEST"
cp -R build/VitaLauncher.app "$DEST"
if [[ -d "$OLD" ]]; then
  osascript -e "tell application \"Finder\" to delete POSIX file \"$OLD\"" >/dev/null 2>&1 || rm -rf "$OLD"
fi
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
$LSREG -u "$OLD" >/dev/null 2>&1 || true
$LSREG -f "$DEST"
echo "installed $DEST"
