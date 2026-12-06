#!/bin/zsh
# Records an Instruments "Animation Hitches" trace of the launcher (that process only; no screen
# content) through: resting, entering edit mode, resting in edit mode, paging through every page
# in edit mode (each page's own wallpaper), resting on the last page, leaving edit mode.
# Usage: scripts/edit-trace.sh <App.app> <label>   (trace in build/perf/hitches-<label>.trace)
# Same rules as perf-onscreen.sh: only after 30 s without input, stops the moment someone uses
# the Mac, never closes a launcher someone opened, puts the installed launcher back afterwards.
set -u
cd "$(dirname "$0")/.."
APP=${1:?app}; LABEL=${2:?label}
V=$APP/Contents/MacOS/VitaLauncher
INSTALLED="/Applications/Vita Launcher.app"
LOG=~/Library/Logs/VitaLauncher.log
TRACE=build/perf/hitches-$LABEL.trace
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
  if (( i < SECONDS - start + 25 )); then echo "STOPPED: the Mac is in use (idle ${i}s)"; kill $XT 2>/dev/null; restore; exit 3; fi
}
(( $(idle) >= 30 )) || { echo "not idle (idle $(idle)s); not starting"; exit 2; }
start=$SECONDS
if pgrep -xq VitaLauncher; then
  "$INSTALLED/Contents/MacOS/VitaLauncher" --send state; sleep 0.4
  tail -n +$((mark + 1)) $LOG | grep "state:" | tail -1 | grep -q "shown=true" && { echo "launcher is open; not touching it"; exit 2; }
  pkill -x VitaLauncher; sleep 1
fi
open "$APP" --args --show --remote-test; sleep 3; guard
PID=$(pgrep -nx VitaLauncher)
[[ -d $TRACE ]] && mv $TRACE $TRACE.old.$(date +%s)
xcrun xctrace record --template "Animation Hitches" --attach $PID --time-limit 30s --output $TRACE --no-prompt > build/perf/hitches-$LABEL.log 2>&1 &
XT=$!
sleep 4; guard
echo "## $(date +%s.%N) resting" >> $LOG; sleep 3
echo "## edit on" >> $LOG; s edit on; sleep 4; guard
for k in 1 2 3; do s next; sleep 1.5; done; guard
sleep 3
for k in 1 2 3; do s prev; sleep 1.5; done; guard
s edit off; sleep 1.5
wait $XT
restore
echo "== $LABEL: $TRACE"; tail -3 build/perf/hitches-$LABEL.log
