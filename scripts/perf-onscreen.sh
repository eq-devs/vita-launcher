#!/bin/zsh
# On-screen measurements: CPU while shown (moving and still wallpaper), delivered frames while
# paging and dragging, show latency, cold start, launch latency and memory.
# Usage: scripts/perf-onscreen.sh <App.app> <label>
# It runs only when nobody has touched the Mac for 30 s, stops the moment someone does, never
# takes screenshots or recordings, and puts the installed launcher back afterwards. It drags one
# icon and drags it back, so the saved order ends as it began.
set -u
cd "$(dirname "$0")/.."
APP=${1:?app}; LABEL=${2:?label}
V=$APP/Contents/MacOS/VitaLauncher
INSTALLED="/Applications/Vita Launcher.app"
LOG=~/Library/Logs/VitaLauncher.log
OUT=build/perf/onscreen-$LABEL.txt
idle() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {printf "%d", $NF/1e9; exit}'; }
s() { $V --send "$@"; }
mark=$(wc -l < $LOG)
newlog() { tail -n +$((mark + 1)) $LOG; }
restore() {
  s hide 2>/dev/null; sleep 0.4; s quit 2>/dev/null
  for k in {1..30}; do pgrep -xq VitaLauncher || break; sleep 0.2; done
  pkill -x VitaLauncher 2>/dev/null; sleep 0.3
  open -g "$INSTALLED" --args --background                   # the user's launcher, back in the menu bar
}
guard() {   # stop if someone used the Mac since we started (nothing here makes HID events)
  local i; i=$(idle)
  if (( i < SECONDS - start + 25 )); then echo "STOPPED: the Mac is in use (idle ${i}s)"; restore; exit 3; fi
}
(( $(idle) >= 30 )) || { echo "not idle (idle $(idle)s); not starting"; exit 2; }
start=$SECONDS
# Never close a launcher someone has open.
if pgrep -xq VitaLauncher; then
  "$INSTALLED/Contents/MacOS/VitaLauncher" --send state; sleep 0.4
  newlog | grep "state:" | tail -1 | grep -q "shown=true" && { echo "launcher is open; not touching it"; exit 2; }
  pkill -x VitaLauncher; sleep 1
fi
WALL=$(defaults read com.eq.vitalauncher wallpaper 2>/dev/null || echo wave)

open "$APP" --args --show --remote-test; sleep 3; guard
s stats; sleep 10; s stats; sleep 0.3; guard                       # shown, the user's wallpaper ($WALL)
s wallpaper plainDark; sleep 2; s stats; sleep 10; s stats; sleep 0.3; guard
s wallpaper "$WALL"; sleep 1
for k in 1 2 3 4 5; do s hide; sleep 0.9; s show; sleep 1.2; done; guard
s stats reset; for k in 1 2 3; do s next; sleep 0.8; done; for k in 1 2 3; do s prev; sleep 0.8; done
s stats; sleep 0.3; guard
s stats reset; s drag 5 Activity Monitor; sleep 1.6; s stats; sleep 0.3; s drag 0 Activity Monitor; sleep 1.6; guard
started_calc=0
pgrep -xq Calculator || started_calc=1
s launchName Calculator; sleep 3.5
(( started_calc )) && osascript -e 'tell application "Calculator" to quit' 2>/dev/null
sleep 0.5; guard
s show; sleep 1.2; s edit on; sleep 0.3; s stats reset; sleep 3; s stats; s edit off; sleep 0.5
s stats; sleep 0.3
restore

newlog | grep -E "first frame|STATS|launch |in front|launched pid|order saved" > $OUT
echo "== $LABEL" ; cat $OUT
