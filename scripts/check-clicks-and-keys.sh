#!/bin/zsh
# M17: checks the sources grid's clicks and keys and the statistics shortcuts on
# the real window, for when UI tests cannot run (automation mode wants a
# password). Isolated: a throwaway store with the sample and invented photos.
#
#   scripts/check-clicks-and-keys.sh
#
# The Debug app posts real mouse and key events to its own window, which macOS
# allows only to a process with Accessibility access: started from a terminal
# that has it, the app inherits it. It cannot make itself active, so this script
# opens it once it is running; the app clicks nothing until it is in front.
# Then a relaunch on the same isolated settings checks the custom accent held.
# The pointer moves while it runs. Prints each check, then PASS or FAIL.
set -uo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project AlbumAster/AlbumAster.xcodeproj -scheme AlbumAster -configuration Debug -derivedDataPath build build \
  | grep -E " error:|BUILD (SUCCEEDED|FAILED)" | tee /dev/stderr | grep -q "BUILD SUCCEEDED" || { print "FAIL: the Debug build did not build"; exit 1; }
app="$PWD/build/Build/Products/Debug/Album Aster.app"
log=$(mktemp -t check-clicks)
"$app/Contents/MacOS/Album Aster" -isolated -checkClicksAndKeys >/dev/null 2>"$log" &
pid=$!
for _ in {1..40}; do grep -q "waiting to be made active" "$log" && break; sleep 0.25; done
open "$app"
# M19: when another app takes the front mid-run, the check says it is waiting again; open it again.
asked=1
for _ in {1..2400}; do
  kill -0 $pid 2>/dev/null || break
  waiting=$(grep -c "waiting to be made active" "$log")
  if (( waiting > asked )); then asked=$waiting; open "$app"; fi
  sleep 0.25
done
kill $pid 2>/dev/null
grep -E "^  |^checkClicksAndKeys: (PASS|FAIL)" "$log"
# The custom accent set by the run above, after a relaunch on the same isolated settings.
kept=$(mktemp -t check-accent)
"$app/Contents/MacOS/Album Aster" -isolated -keepIsolated -checkAccentKept >/dev/null 2>"$kept" &
pid=$!
for _ in {1..60}; do kill -0 $pid 2>/dev/null || break; sleep 0.5; done
kill $pid 2>/dev/null
grep -E "^  |^checkAccentKept" "$kept"
grep -q "^checkClicksAndKeys: PASS" "$log" && grep -q "^checkAccentKept: PASS" "$kept"
