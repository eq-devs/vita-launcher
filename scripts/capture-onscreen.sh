#!/bin/zsh
# Short window-only recordings of paging, drag, edit mode and launch, as numbered PNG frames
# plus a GIF each. Captures only the launcher's own window (screencapture -l), so no other
# app's window is ever recorded, and only while it is shown.
# Usage: scripts/capture-onscreen.sh <App.app> <label>   (frames go to build/shots/engineering/<label>)
# Runs only after 30 s without input, stops the moment someone uses the Mac, and puts the
# installed launcher back afterwards.
set -u
cd "$(dirname "$0")/.."
APP=${1:?app}; LABEL=${2:?label}
V=$APP/Contents/MacOS/VitaLauncher
INSTALLED="/Applications/Vita Launcher.app"
LOG=~/Library/Logs/VitaLauncher.log
OUT=build/shots/engineering/$LABEL
mkdir -p $OUT
idle() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {printf "%d", $NF/1e9; exit}'; }
s() { $V --send "$@"; }
mark=$(wc -l < $LOG)
restore() {
  s hide 2>/dev/null; sleep 0.4; s quit 2>/dev/null
  for k in {1..30}; do pgrep -xq VitaLauncher || break; sleep 0.2; done
  pkill -x VitaLauncher 2>/dev/null; sleep 0.3
  open -g "$INSTALLED" --args --background
}
guard() {
  local i; i=$(idle)
  if (( i < SECONDS - start + 25 )); then echo "STOPPED: the Mac is in use (idle ${i}s)"; restore; exit 3; fi
}
# burst <name> <seconds>: window-only frames as fast as screencapture allows
burst() {
  local n=0 t0=$SECONDS
  mkdir -p $OUT/$1
  while (( SECONDS - t0 < $2 )); do
    screencapture -x -o -l $WIN -t png $OUT/$1/$(printf %03d $n).png 2>/dev/null; n=$((n+1))
  done
  echo "$1: $n frames"
}
(( $(idle) >= 30 )) || { echo "not idle (idle $(idle)s); not starting"; exit 2; }
start=$SECONDS
if pgrep -xq VitaLauncher; then
  "$INSTALLED/Contents/MacOS/VitaLauncher" --send state; sleep 0.4
  tail -n +$((mark + 1)) $LOG | grep "state:" | tail -1 | grep -q "shown=true" && { echo "launcher is open; not touching it"; exit 2; }
  pkill -x VitaLauncher; sleep 1
fi
open "$APP" --args --show --remote-test; sleep 2.5; guard
WIN=$(tail -n +$((mark + 1)) $LOG | grep -o "window [0-9]*" | tail -1 | awk '{print $2}')
[[ -n "$WIN" ]] || { echo "no window number"; restore; exit 4; }
screencapture -x -o -l $WIN $OUT/home.png
s next & burst paging 2; guard
s prev; sleep 1
s drag 5 Activity Monitor & burst drag 2; sleep 0.3; s drag 0 Activity Monitor; sleep 1.5; guard
s edit on & burst edit 1.5; s edit off; sleep 0.8; guard
started_calc=0; pgrep -xq Calculator || started_calc=1
s launchName Calculator; sleep 1.3; burst launch 1.2
(( started_calc )) && osascript -e 'tell application "Calculator" to quit' 2>/dev/null
restore
swift scripts/make-gif.swift $OUT/paging $OUT/drag $OUT/edit $OUT/launch 2>/dev/null
ls $OUT
