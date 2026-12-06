#!/bin/zsh
# On-screen frame timing of the wallpaper and the launcher in normal and edit mode, between two
# pages that show the same moving Wave wallpaper: paging, entering edit mode, paging in edit mode.
# The pages are found from the saved settings (two neighbouring pages with the default Wave).
# Usage: scripts/edit-onscreen-wavepages.sh <App.app> <label>   (results in build/perf/edit-wavepages-<label>.txt)
# Same rules as perf-onscreen.sh: only after 30 s without input, stops the moment someone uses
# the Mac, never records the screen, never closes a launcher someone opened, and puts the
# installed launcher back afterwards.
set -u
cd "$(dirname "$0")/.."
APP=${1:?app}; LABEL=${2:?label}
V=$APP/Contents/MacOS/VitaLauncher
INSTALLED="/Applications/Vita Launcher.app"
LOG=~/Library/Logs/VitaLauncher.log
OUT=build/perf/edit-wavepages-$LABEL.txt
idle() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {printf "%d", $NF/1e9; exit}'; }
s() { $V --send "$@"; }
mark=$(wc -l < $LOG)
restore() {
  s edit off 2>/dev/null; s hide 2>/dev/null; sleep 0.4; s quit 2>/dev/null
  for k in {1..30}; do pgrep -xq VitaLauncher || break; sleep 0.2; done
  pkill -x VitaLauncher 2>/dev/null; sleep 0.3
  open -g "$INSTALLED" --args --background
}
guard() {
  local i; i=$(idle)
  if (( i < SECONDS - start + 25 )); then echo "STOPPED: the Mac is in use (idle ${i}s)"; restore; exit 3; fi
}
measure() { s stats reset; echo "## $1" >> $LOG; eval "$2"; s stats; sleep 0.4; guard; }
(( $(idle) >= 30 )) || { echo "not idle (idle $(idle)s); not starting"; exit 2; }
start=$SECONDS
if pgrep -xq VitaLauncher; then
  "$INSTALLED/Contents/MacOS/VitaLauncher" --send state; sleep 0.4
  tail -n +$((mark + 1)) $LOG | grep "state:" | tail -1 | grep -q "shown=true" && { echo "launcher is open; not touching it"; exit 2; }
  pkill -x VitaLauncher; sleep 1
fi
# First page P (0-based) where pages P and P+1 both use the default wallpaper.
P=$(defaults read com.eq.vitalauncher pageWallpapers 2>/dev/null | python3 -c '
import sys,re
ids=[re.sub(r"[\s\",]","",l) for l in sys.stdin.read().strip().strip("()").split("\n") if l.strip()]
print(next((i for i in range(len(ids)-1) if ids[i]=="" and ids[i+1]==""), 0))')
open "$APP" --args --show --remote-test; sleep 3; guard
for ((k = 0; k < P; k++)); do s next; sleep 0.8; done
sleep 0.6; guard

measure "normal, paging $((P+1))<->$((P+2)) (both wave)" "for k in 1 2 3; do s next; sleep 0.8; s prev; sleep 0.8; done"
measure "entering edit mode" "s edit on; sleep 1"

measure "edit mode, paging $((P+1))<->$((P+2)) (both wave)" "for k in 1 2 3; do s next; sleep 0.8; s prev; sleep 0.8; done"
measure "leaving edit mode" "s edit off; sleep 1"
restore
tail -n +$((mark + 1)) $LOG | grep -E "^## |STATS|WAVE" | sed -E 's/^\[vita [0-9.]+\] //' > $OUT
echo "== $LABEL"; cat $OUT
