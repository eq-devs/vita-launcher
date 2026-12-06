#!/bin/zsh
# On screen: types a search through the real key path, records the launcher's own window
# (screencapture -l, never other apps), Backspace, Esc, Esc; logs keystroke → frame times.
# Usage: scripts/search-onscreen.sh <App.app> <label>  (frames in build/shots/search/<label>)
# Same rules as perf-onscreen.sh: only after 30 s without input, stops the moment someone uses
# the Mac, never closes a launcher someone opened, puts the installed launcher back afterwards.
set -u
cd "$(dirname "$0")/.."
APP=${1:?app}; LABEL=${2:?label}
V=$APP/Contents/MacOS/VitaLauncher
INSTALLED="/Applications/Vita Launcher.app"
LOG=~/Library/Logs/VitaLauncher.log
OUT=build/shots/search/$LABEL
mkdir -p $OUT
idle() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {printf "%d", $NF/1e9; exit}'; }
s() { $V --send "$@"; }
mark=$(wc -l < $LOG)
restore() {
  s search 2>/dev/null; s hide 2>/dev/null; sleep 0.4; s quit 2>/dev/null
  for k in {1..30}; do pgrep -xq VitaLauncher || break; sleep 0.2; done
  pkill -x VitaLauncher 2>/dev/null; sleep 0.3
  open -g "$INSTALLED" --args --background
}
guard() {
  local i; i=$(idle)
  if (( i < SECONDS - start + 25 )); then echo "STOPPED: the Mac is in use (idle ${i}s)"; restore; exit 3; fi
}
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
s next; sleep 1.2
screencapture -x -o -l $WIN $OUT/before.png
s type calc & burst type 1.6; guard
screencapture -x -o -l $WIN $OUT/calc.png
s key 51; sleep 0.6; screencapture -x -o -l $WIN $OUT/cal.png
s type endar; sleep 0.8; screencapture -x -o -l $WIN $OUT/calendar.png
s key 53 & burst esc 1.0; guard
screencapture -x -o -l $WIN $OUT/cleared.png
s type zzqx; sleep 0.8; screencapture -x -o -l $WIN $OUT/nomatch.png
s key 53; sleep 0.5; s state; sleep 0.4
restore
swift scripts/make-gif.swift $OUT/type $OUT/esc 2>/dev/null
tail -n +$((mark + 1)) $LOG | grep -E "search:|state:" | sed -E 's/^\[vita [0-9.]+\] //' | tee build/perf/search-$LABEL.txt
