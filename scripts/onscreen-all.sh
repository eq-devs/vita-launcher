#!/bin/zsh
# Waits for the Mac to be left alone, then runs the on-screen steps one by one: measurements of
# the baseline and the new build, window-only recordings of both, then installs the new build.
# A step interrupted by someone using the Mac is retried at the next quiet moment.
# Usage: scripts/onscreen-all.sh [hours]
cd "$(dirname "$0")/.."
D=build/perf/onscreen-done; mkdir -p $D
idle() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {printf "%d", $NF/1e9; exit}'; }
steps=(perf-before perf-after capture-before capture-after install)
run() {
  case $1 in
    perf-before) scripts/perf-onscreen.sh build/perf/Before.app before ;;
    perf-after) scripts/perf-onscreen.sh build/perf/After.app after ;;
    capture-before) scripts/capture-onscreen.sh build/perf/Before.app before ;;
    capture-after) scripts/capture-onscreen.sh build/perf/After.app after ;;
    install)
      (( $(idle) >= 30 )) || return 2
      # Never close a launcher someone left open.
      local m=$(wc -l < ~/Library/Logs/VitaLauncher.log)
      "/Applications/Vita Launcher.app/Contents/MacOS/VitaLauncher" --send state; sleep 0.4
      tail -n +$((m + 1)) ~/Library/Logs/VitaLauncher.log | grep "state:" | tail -1 | grep -q "shown=true" && return 2
      rm -rf "/Applications/Vita Launcher.app.new"
      pkill -x VitaLauncher; sleep 0.8
      cp -R build/perf/After.app "/Applications/Vita Launcher.app.new" &&
      rm -rf "/Applications/Vita Launcher.app" &&
      mv "/Applications/Vita Launcher.app.new" "/Applications/Vita Launcher.app" &&
      /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Vita Launcher.app" &&
      open -g "/Applications/Vita Launcher.app" --args --background && echo "installed" ;;
  esac
}
end=$((SECONDS + ${1:-3} * 3600))
for st in $steps; do
  while [[ ! -f $D/$st ]]; do
    (( SECONDS < end )) || { echo "gave up at $st"; exit 1; }
    if (( $(idle) >= 35 )); then
      echo "== $st"; run $st && touch $D/$st || echo "$st not finished ($?)"
    fi
    [[ -f $D/$st ]] || sleep 10
  done
done
echo "all on-screen steps done"
