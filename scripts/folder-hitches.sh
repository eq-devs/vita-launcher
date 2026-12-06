#!/bin/zsh
# On screen, with the user's own layout and wallpapers: opens and closes the user's folder on
# page 1 (cold, then warm), then a folder made on page 2 (the animated Wave wallpaper), under
# Instruments' Animation Hitches, and records the launcher window only. Puts the saved layout
# back exactly as it was.
# Results: build/perf/hitches-<label>.txt (the trace itself is summarised, then set aside), build/recordings/hitches-<label>.mov
# Usage: scripts/folder-hitches.sh <App.app> <label>
# Only after 45 s without input; stops the moment someone uses the Mac.
set -u
cd "$(dirname "$0")/.."
APP=${1:?app}; LABEL=${2:?label}
V=$APP/Contents/MacOS/VitaLauncher
INSTALLED="/Applications/Vita Launcher.app"
LOG=~/Library/Logs/VitaLauncher.log
OUT=build/perf/hitches-$LABEL.txt
TRACE=build/perf/hitches-$LABEL.trace
REC=build/recordings/hitches-$LABEL.mov; mkdir -p build/recordings build/perf
BACKUP=build/perf/defaults-hitches-$LABEL.plist
MARKS=build/perf/hitches-$LABEL.marks; : > $MARKS
zmodload zsh/datetime
idle() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {printf "%d", $NF/1e9; exit}'; }
s() { $V --send "$@"; }
mark=$(wc -l < $LOG)
RECPID=; XPID=
restore() {
  [[ -n "$RECPID" ]] && kill -INT $RECPID 2>/dev/null
  [[ -n "$XPID" ]] && kill -INT $XPID 2>/dev/null && wait $XPID 2>/dev/null
  s folder close 2>/dev/null; s hide 2>/dev/null; sleep 0.4; s quit 2>/dev/null
  for k in {1..30}; do pgrep -xq VitaLauncher || break; sleep 0.2; done
  pkill -x VitaLauncher 2>/dev/null; sleep 0.5
  defaults delete com.eq.vitalauncher 2>/dev/null; defaults import com.eq.vitalauncher $BACKUP
  open -g "$INSTALLED" --args --background
  [[ "${WASOPEN:-0}" == 1 ]] && { sleep 2.5; "$INSTALLED/Contents/MacOS/VitaLauncher" --send show; }
}
guard() {
  local i; i=$(idle)
  if (( i < SECONDS - start + 40 )); then echo "STOPPED: the Mac is in use (idle ${i}s)"; restore; mkdir -p build/discard; for f in $TRACE $REC; do [[ -e $f ]] && mv $f build/discard/${f:t:r}-$EPOCHSECONDS.${f:e}; done; exit 3; fi
}
(( $(idle) >= 45 )) || { echo "not idle (idle $(idle)s); not starting"; exit 2; }
start=$SECONDS
if pgrep -xq VitaLauncher; then
  "$INSTALLED/Contents/MacOS/VitaLauncher" --send state; sleep 0.4
  if tail -n +$((mark + 1)) $LOG | grep "state:" | tail -1 | grep -q "shown=true"; then
    # Left open and the Mac idle: allowed only when asked (REOPEN=1); it is shown again at the end.
    [[ "${REOPEN:-0}" == 1 ]] || { echo "launcher is open; not touching it"; exit 2; }
    WASOPEN=1
  fi
  pkill -x VitaLauncher; sleep 1
fi
defaults export com.eq.vitalauncher $BACKUP
mkdir -p build/discard; for f in $TRACE $REC; do [[ -e $f ]] && mv $f build/discard/${f:t:r}-$EPOCHSECONDS.${f:e}; done
open "$APP" --args --background --remote-test; sleep 2.5; guard
PID=$(pgrep -x VitaLauncher | head -1)
# xctrace leaves its kernel trace (several GB) in $TMPDIR: the ones it makes now go afterwards.
KT_BEFORE=($TMPDIR/instruments*.ktrace(N))
xcrun xctrace record --template 'Animation Hitches' --attach $PID --output $TRACE --time-limit 60s > build/perf/xctrace-$LABEL.log 2>&1 & XPID=$!
# Instruments says "Starting recording" at once but its kernel trace takes a few seconds.
sleep 6
s show; sleep 1.5; guard
WIN=$(tail -n +$((mark + 1)) $LOG | grep -o "window [0-9]*" | tail -1 | awk '{print $2}')
[[ -n "$WIN" ]] && { screencapture -x -v -V 14 -l $WIN $REC & RECPID=$!; }
s folder find; sleep 3.0   # the paging there settles first
for phase in "page 1 cold" "page 1 warm"; do
  s stats reset; echo "## open $phase" >> $LOG; echo "$EPOCHREALTIME open $phase" >> $MARKS; s folder open; sleep 1.0; s stats; sleep 0.2
  s stats reset; echo "## close $phase" >> $LOG; echo "$EPOCHREALTIME close $phase" >> $MARKS; s folder close; sleep 1.0; s stats; sleep 0.2; guard
done
s next; sleep 1.2; s folder make; sleep 1.0
for phase in "page 2 wave"; do
  s stats reset; echo "## open $phase" >> $LOG; echo "$EPOCHREALTIME open $phase" >> $MARKS; s folder open; sleep 1.0; s stats; sleep 0.2
  s stats reset; echo "## close $phase" >> $LOG; echo "$EPOCHREALTIME close $phase" >> $MARKS; s folder close; sleep 1.0; s stats; sleep 0.2; guard
done
[[ -n "$RECPID" ]] && wait $RECPID; RECPID=
kill -INT $XPID 2>/dev/null; wait $XPID; XPID=
restore
tail -n +$((mark + 1)) $LOG | grep -E "^## |STATS|WAVE|folder opened" | sed -E 's/^\[vita [0-9.]+\] //' > $OUT
# The trace is ~0.5 GB: keep only its numbers (the second after each step), then delete it.
scripts/hitch-summary.py $TRACE $MARKS >> $OUT && rm -r -- "build/perf/hitches-$LABEL.trace"
for k in $TMPDIR/instruments*.ktrace(N); do (( ${KT_BEFORE[(Ie)$k]} )) || rm -f -- "$k"; done
echo "== $LABEL"; cat $OUT; ls -d $REC 2>/dev/null
