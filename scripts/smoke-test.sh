#!/bin/zsh
# End-to-end smoke test. Starts the built app, drives it with synthetic input through the
# real event handlers, checks the page after each step, takes screenshots, launches an app.
# Usage: VITA_SHOTS=1 scripts/smoke-test.sh [screenshot-dir] [app-to-launch]
# It shows the launcher full screen for ~40 s: run it only when nobody is using the Mac.
# Screenshots are taken only with VITA_SHOTS=1. For a check that never touches the screen,
# use scripts/headless-check.sh.
set -u
cd "$(dirname "$0")/.."
APP=build/VitaLauncher.app
V=$APP/Contents/MacOS/VitaLauncher
LOG=~/Library/Logs/VitaLauncher.log
SHOTS=${1:-build/shots}
LAUNCH=${2:-Calculator}
mkdir -p "$SHOTS"
pass=0; fail=0
shot() { [[ "${VITA_SHOTS:-0}" == 1 ]] && screencapture -x "$SHOTS/$1.png"; }

s() { $V --send "$@"; }
page() { s state; sleep 0.25; grep "state:" $LOG | tail -1 | sed -E 's/.* page ([0-9]+)\/.*/\1/'; }
check() {  # check <description> <expected page>
  local got; got=$(page)
  if [[ "$got" == "$2" ]]; then echo "PASS  $1 (page $got)"; pass=$((pass+1));
  else echo "FAIL  $1 (expected page $2, got $got)"; fail=$((fail+1)); fi
}

$V --send quit 2>/dev/null; sleep 0.5
rm -f $LOG
open $APP --args --meter --remote-test
sleep 1.5
s show; sleep 1.0
check "opens on first page" 1
shot 01-home

s wheel -1; sleep 0.8;                   check "mouse wheel: one notch down" 2
s wheel -1; sleep 0.05; s wheel -1; sleep 0.8; check "mouse wheel: two quick events from one notch count once" 3
s wheel 1; sleep 0.8; s wheel 1; sleep 0.8; check "mouse wheel: notches up" 1
s key 125; sleep 0.8;                    check "down arrow" 2
s key 126; sleep 0.8;                    check "up arrow" 1
s key 121; sleep 0.8;                    check "page down" 2
s key 19 cmd 3; sleep 0.8;               check "cmd-3" 3
s key 115; sleep 0.8;                    check "home key" 1
s key 126; sleep 0.8;                    check "up arrow at first page stays" 1
s trackpad 600 0.35 0.15; sleep 1.1;     check "trackpad: slow drag past half a page" 2
s trackpad 250 0.35 0.2; sleep 1.1;      check "trackpad: slow short drag snaps back" 2
s trackpad 160 0.05 0; sleep 1.1;        check "trackpad: quick flick advances" 3
s trackpad -4000 0.15 0; sleep 1.1;      check "trackpad: huge flick moves one page only (momentum ignored)" 2
s trackpad -3000 0.3 0; sleep 1.1;       check "trackpad: rubber band past the first page" 1
s trackpad -2000 0.3 0; sleep 0.15
shot 02-rubber-band; sleep 1

# Wobble mid-flight, hover label, keyboard focus
s key 125; sleep 0.16; shot 03-page-wobble; sleep 0.8
s hover 321 126; sleep 0.6; shot 04-hover
s state; sleep 0.2; grep "state:" $LOG | tail -1 | grep -q "hovered=[^-]" && { echo "PASS  hover finds the bubble"; pass=$((pass+1)); } || { echo "FAIL  hover found no bubble"; fail=$((fail+1)); }
s key 124 x; sleep 0.5
s state; sleep 0.2; grep "state:" $LOG | tail -1 | grep -q "focus=[^-]" && { echo "PASS  right arrow sets keyboard focus"; pass=$((pass+1)); } || { echo "FAIL  no keyboard focus"; fail=$((fail+1)); }
shot 05-keyboard-focus

s density large; sleep 1.2; shot 06-large
s state; sleep 0.2; grep "state:" $LOG | tail -1 | grep -q "perPage=13" && { echo "PASS  large layout 4-5-4"; pass=$((pass+1)); } || { echo "FAIL  large layout"; fail=$((fail+1)); }
s density classic; sleep 0.8
s state; sleep 0.2; grep "state:" $LOG | tail -1 | grep -q "perPage=22" && { echo "PASS  back to the reference's 4-5-4-5-4"; pass=$((pass+1)); } || { echo "FAIL  classic layout"; fail=$((fail+1)); }
s key 115; sleep 0.8

# Esc hides, show again
s key 53; sleep 0.6
s state; sleep 0.2; grep "state:" $LOG | tail -1 | grep -q "shown=false" && { echo "PASS  Esc hides"; pass=$((pass+1)); } || { echo "FAIL  Esc did not hide"; fail=$((fail+1)); }
s show; sleep 1.0

# Launch an app by clicking its bubble
osascript -e "tell application \"$LAUNCH\" to quit" 2>/dev/null; sleep 0.5
s launchName $LAUNCH; sleep 2.2
shot 07-launch-anim
sleep 1.5
if pgrep -xq "$LAUNCH"; then echo "PASS  click launched $LAUNCH"; pass=$((pass+1)); else echo "FAIL  $LAUNCH not running"; fail=$((fail+1)); fi
s state; sleep 0.2; grep "state:" $LOG | tail -1 | grep -q "shown=false" && { echo "PASS  launcher hid after launch"; pass=$((pass+1)); } || { echo "FAIL  launcher still shown after launch"; fail=$((fail+1)); }
shot 08-after-launch
s show; sleep 1.2; s hover 30 30; sleep 0.5
shot 09-running-dot
s hide

echo "---"
echo "$pass passed, $fail failed"
grep -E "launch|launched" $LOG
