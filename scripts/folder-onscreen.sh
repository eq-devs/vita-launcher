#!/bin/zsh
# On screen: makes a folder of the first page's first two apps, opens and closes it while
# recording only the launcher's own window and measuring frame times, then puts the saved
# layout back exactly as it was. Results: build/perf/folder-<label>.txt, build/recordings/folder-<label>.mov
# Usage: scripts/folder-onscreen.sh <App.app> <label>
# Same rules as the other on-screen scripts: only after 45 s without input, stops the moment
# someone uses the Mac, never closes a launcher someone opened, puts the installed launcher back.
set -u
cd "$(dirname "$0")/.."
APP=${1:?app}; LABEL=${2:?label}
V=$APP/Contents/MacOS/VitaLauncher
INSTALLED="/Applications/Vita Launcher.app"
LOG=~/Library/Logs/VitaLauncher.log
OUT=build/perf/folder-$LABEL.txt
REC=build/recordings/folder-$LABEL.mov; mkdir -p build/recordings build/perf
BACKUP=build/perf/defaults-folder-$LABEL.plist
idle() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {printf "%d", $NF/1e9; exit}'; }
s() { $V --send "$@"; }
mark=$(wc -l < $LOG)
RECPID=
restore() {
  [[ -n "$RECPID" ]] && kill -INT $RECPID 2>/dev/null
  s folder close 2>/dev/null; s hide 2>/dev/null; sleep 0.4; s quit 2>/dev/null
  for k in {1..30}; do pgrep -xq VitaLauncher || break; sleep 0.2; done
  pkill -x VitaLauncher 2>/dev/null; sleep 0.5
  # Exactly as before: keys the test added (folders) go too.
  defaults delete com.eq.vitalauncher 2>/dev/null; defaults import com.eq.vitalauncher $BACKUP
  open -g "$INSTALLED" --args --background
}
guard() {
  local i; i=$(idle)
  if (( i < SECONDS - start + 40 )); then echo "STOPPED: the Mac is in use (idle ${i}s)"; restore; rm -f $REC; exit 3; fi
}
(( $(idle) >= 45 )) || { echo "not idle (idle $(idle)s); not starting"; exit 2; }
start=$SECONDS
if pgrep -xq VitaLauncher; then
  "$INSTALLED/Contents/MacOS/VitaLauncher" --send state; sleep 0.4
  tail -n +$((mark + 1)) $LOG | grep "state:" | tail -1 | grep -q "shown=true" && { echo "launcher is open; not touching it"; exit 2; }
  pkill -x VitaLauncher; sleep 1
fi
defaults export com.eq.vitalauncher $BACKUP
open "$APP" --args --show --remote-test; sleep 3; guard
WIN=$(tail -n +$((mark + 1)) $LOG | grep -o "window [0-9]*" | tail -1 | awk '{print $2}')
s folder make; sleep 0.8; guard
rm -f $REC
[[ -n "$WIN" ]] && { screencapture -x -v -V 7 -l $WIN $REC & RECPID=$!; }
sleep 0.8
s stats reset; echo "## folder open" >> $LOG; s folder open; sleep 1.0; s stats; sleep 0.3; guard
s stats reset; echo "## folder close" >> $LOG; s folder close; sleep 1.0; s stats; sleep 0.3; guard
s stats reset; echo "## folder open again" >> $LOG; s folder open; sleep 1.0; s stats; sleep 0.3; guard
s folder close; sleep 1.0
[[ -n "$RECPID" ]] && wait $RECPID; RECPID=
restore
tail -n +$((mark + 1)) $LOG | grep -E "^## |STATS|WAVE|folder " | sed -E 's/^\[vita [0-9.]+\] //' > $OUT
echo "== $LABEL"; cat $OUT; ls -la $REC 2>/dev/null
