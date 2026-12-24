#!/bin/bash
# Runs the built app against the real Finder and checks what happens to its windows.
# Usage: scripts/check-with-finder.sh path/to/SteadyFinder.app
# It closes and moves Finder windows, so outside GitHub Actions it asks for --here.
set -u
APP="${1:?path to SteadyFinder.app}"
if [ "${GITHUB_ACTIONS:-}" != true ] && [ "${2:-}" != --here ]; then
  echo "This closes and moves your Finder windows. Add --here to run it on this Mac."; exit 2
fi
if pgrep -xq SteadyFinder; then echo "Quit SteadyFinder first."; exit 2; fi

DOMAIN=com.steadyfinder.app
WORK=$(mktemp -d); PROBE="$WORK/probe"; PID=; FAILED=0
swiftc -o "$PROBE" "$(dirname "$0")/FinderProbe.swift" || exit 1
if [ "$("$PROBE" trusted)" != true ]; then echo "The terminal needs Accessibility access."; exit 2; fi

defaults export $DOMAIN "$WORK/settings.plist"
finish() { stop; defaults delete $DOMAIN 2>/dev/null; defaults import $DOMAIN "$WORK/settings.plist"; rm -rf "$WORK"; }
trap finish EXIT

start() {
  "$APP/Contents/MacOS/SteadyFinder" >"$WORK/log" 2>&1 & PID=$!
  # The first launch of a new build can take a while.
  for _ in $(seq 40); do [ -n "$("$PROBE" windows SteadyFinder 2>/dev/null | grep '^main ')" ] && break; sleep 0.25; done
  sleep 1.5
}
stop() { [ -n "$PID" ] && kill "$PID" 2>/dev/null && wait "$PID" 2>/dev/null; PID=; }
fresh() { stop; defaults delete $DOMAIN 2>/dev/null; defaults write $DOMAIN showMenuBarIcon -bool true; defaults write $DOMAIN windowPosition -int 1; }
set_number() { defaults write $DOMAIN "$1" -int "$2"; }
saved() { defaults read $DOMAIN "$1"; }
files() { "$PROBE" windows Finder | grep '^FinderWindow ' | cut -d' ' -f2-; }
front() { files | head -1; }
is_running() { kill -0 "$PID" 2>/dev/null && echo yes || echo no; }
new_window() { "$PROBE" menu Finder File "New Finder Window"; sleep 1.2; }
one_window() { osascript -e 'tell app "Finder" to close every window' >/dev/null; sleep 0.5; new_window; }
# The Dock can still be moving when a window is placed, so a few points off is fine.
near() {
  local -a want=($2) got=($3); local i off=0
  [ ${#got[@]} -eq 4 ] || off=99
  for i in 0 1 2 3; do local d=$(( ${got[i]:-0} - want[i] )); [ ${d#-} -gt $off ] && off=${d#-}; done
  if [ $off -le 3 ]; then echo "ok    $1"; else echo "FAIL  $1: expected about '$2', got '$3'"; FAILED=1; fi
}
check() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected '$2', got '$3'"; FAILED=1; fi; }

# Only call this while the app runs. Its icon changes the height of a full Dock.
measure() {
  read -r LEFT TOP RIGHT BOTTOM <<<"$("$PROBE" area)"
  X1=$((LEFT + 20)); X2=$((RIGHT - W - 20)); Y1=$((TOP + 20)); Y2=$((BOTTOM - H - 20))
}
centered() { measure; echo "$(( (LEFT + RIGHT - $1) / 2 )) $(( (TOP + BOTTOM - $2) / 2 )) $1 $2"; }
W=700; H=450
use_size() { set_number windowWidth $W; set_number windowHeight $H; }

open ~; sleep 2; one_window

stop; defaults delete $DOMAIN 2>/dev/null
"$PROBE" move Finder 30 50 500 400; start
near "a new install centers windows" "$(centered 900 600)" "$(front)"

fresh; use_size; start
"$PROBE" close SteadyFinder; sleep 1
check "closing the settings window keeps the app running" yes "$(is_running)"
new_window
near "new windows are managed after that" "$(centered $W $H)" "$(front)"
"$PROBE" status-press SteadyFinder Settings...; sleep 1
check "the settings window opens again" main "$("$PROBE" windows SteadyFinder | cut -d' ' -f1)"

"$PROBE" status-press SteadyFinder Pause; sleep 0.5
check "the menu says paused" "○ Paused||Enable" "$("$PROBE" status SteadyFinder | cut -d'|' -f1-3)"
"$PROBE" status-press SteadyFinder Enable; sleep 0.5
check "the menu says active" "● Active||Pause" "$("$PROBE" status SteadyFinder | cut -d'|' -f1-3)"

"$PROBE" move Finder 30 50 500 400; sleep 0.7
BEFORE=$(front); "$PROBE" menu Finder File "New Tab"; sleep 1.2
check "a new tab doesn't move the window" "$BEFORE" "$(front)"

one_window
osascript -e 'tell app "Finder" to open information window of (home as alias)' >/dev/null
"$PROBE" menu Finder Go "Connect to Server…"; sleep 0.3
BEFORE=$("$PROBE" windows Finder | grep -v '^FinderWindow ')
sleep 1.2; "$PROBE" status-press SteadyFinder "Apply to All Windows"; sleep 0.7
check "Get Info and Connect to Server are left alone" "$BEFORE" "$("$PROBE" windows Finder | grep -v '^FinderWindow ')"
one_window

"$PROBE" move Finder 40 60 640 420; "$PROBE" press SteadyFinder "Use Current Finder Window Size and Position"; sleep 1
check "capture saves what is on screen" "40 60 640 420" "$(saved customX) $(saved customY) $(saved windowWidth) $(saved windowHeight)"
check "capture leaves the window where it is" "40 60 640 420" "$(front)"

"$PROBE" type SteadyFinder 0 800; sleep 1.2
check "a typed width is used" "800 40 60 800 420" "$(saved windowWidth) $(front)"
"$PROBE" type SteadyFinder 0 99999999999999999999; sleep 1.2
check "a number that is too big is ignored" "yes 800" "$(is_running) $(saved windowWidth)"

fresh; defaults write $DOMAIN windowWidth -float 1e30; set_number windowHeight 600; start
check "the app starts with a broken saved width" "yes 900" "$(is_running) $(front | cut -d' ' -f3)"

for spot in "2 top-left X1 Y1" "3 top-right X2 Y1" "4 bottom-left X1 Y2" "5 bottom-right X2 Y2"; do
  read -r number name x y <<<"$spot"
  fresh; use_size; set_number windowPosition "$number"; start; measure
  near "$name is clear of the menu bar and the Dock" "${!x} ${!y} $W $H" "$(front)"
done

fresh; use_size; defaults write $DOMAIN applyOnNewWindows -bool false; start
"$PROBE" move Finder 30 50 500 400; sleep 0.3; new_window
check "new windows are left alone when that is turned off" 0 "$(files | grep -c " $W $H$")"

one_window; new_window; new_window
fresh; use_size; set_number windowPosition 2; defaults write $DOMAIN cascadeWindows -bool true; start; measure
check "cascade shows every open window" "$((X1 + 56)) $((Y1 + 56)), $((X1 + 28)) $((Y1 + 28)), $X1 $Y1" "$(files | cut -d' ' -f1,2 | paste -sd, - | sed 's/,/, /g')"
new_window
check "cascade gives a new window its own place" "$((X1 + 84)) $((Y1 + 84)) $W $H" "$(front)"

fresh; use_size
osascript -e 'tell app "Finder" to quit' >/dev/null; sleep 2
start; open -a Finder; sleep 3; open ~; sleep 2
near "Finder may start after the app" "$(centered $W $H)" "$(front)"
"$PROBE" status-press SteadyFinder "Relaunch Finder"; sleep 5; open ~; sleep 1; one_window
near "windows are managed after Finder is relaunched" "$(centered $W $H)" "$(front)"

exit $FAILED
