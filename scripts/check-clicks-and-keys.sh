#!/bin/zsh
# M17: checks the sources grid's clicks and keys and the statistics shortcuts on
# the real window, for when UI tests cannot run (automation mode wants a
# password). Isolated: a throwaway store with the sample and invented photos.
#
#   scripts/check-clicks-and-keys.sh                 everything, then the accent relaunch
#   scripts/check-clicks-and-keys.sh -onlyControlWidths   one part (M33-00b): -onlyControlWidths,
#        -onlyLensesRow, -onlyPanelFit, -onlyStripSteps, -onlyPressChecks; no relaunch
#
# The Debug app posts real mouse and key events to its own window, which macOS
# allows only to a process with Accessibility access: started from a terminal
# that has it, the app inherits it. It cannot make itself active, so this script
# asks Launch Services to bring it to the front; the app clicks nothing until it is.
# The pointer moves while it runs. Prints each check, then PASS or FAIL.
#
# M33-00b: only ever the isolated copy. Every copy is started with -isolated, and
# every request to bring it forward carries the same isolated arguments, so even if
# Launch Services started a new copy instead, it could never open the real store. A
# second copy is stopped at once and the check fails, saying so. No AppleScript and
# no System Events: if the isolated window cannot be made active, the check fails.
set -uo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project AlbumAster/AlbumAster.xcodeproj -scheme AlbumAster -configuration Debug -derivedDataPath build build \
  | grep -E " error:|BUILD (SUCCEEDED|FAILED)" | tee /dev/stderr | grep -q "BUILD SUCCEEDED" || { print "FAIL: the Debug app did not build"; exit 1; }
app="$PWD/build/Build/Products/Debug/Album Aster.app"
binary="$app/Contents/MacOS/Album Aster"
parts=("$@")
# M37: the pair comes first, so macOS never asks whether to reopen the windows of a copy stopped before.
args=(-ApplePersistenceIgnoreState YES -isolated -checkClicksAndKeys "${parts[@]}")

if pgrep -f -- "-checkClicksAndKeys" >/dev/null; then print "FAIL: a check is already running"; exit 1; fi
log=$(mktemp -t check-clicks)
"$binary" "${args[@]}" >/dev/null 2>"$log" &
pid=$!
copies() { pgrep -f -- "-checkClicksAndKeys" || true; }
# Brings the isolated copy forward. Launch Services activates the running copy; were it to
# start another instead, that one is isolated too, and is stopped here.
bring_forward() {
  open -a "$app" --args "${args[@]}"
  sleep 1
  for other in $(copies); do
    if [[ $other != $pid ]]; then
      kill $other 2>/dev/null
      print "FAIL: bringing the check forward started a second (isolated) copy, process $other; it was stopped" >>"$log"
      kill $pid 2>/dev/null
    fi
  done
}
for _ in {1..40}; do grep -q "waiting to be made active" "$log" && break; sleep 0.25; done
bring_forward
# M19: when another app takes the front mid-run, the check says it is waiting again.
asked=1
for _ in {1..4800}; do
  kill -0 $pid 2>/dev/null || break
  waiting=$(grep -c "waiting to be made active" "$log")
  if (( waiting > asked )); then asked=$waiting; bring_forward; fi
  sleep 0.25
done
kill $pid 2>/dev/null
grep -E "^  |^FAIL|^checkClicksAndKeys: (PASS|FAIL)|^stripSteps" "$log"
grep -q "^FAIL" "$log" && exit 1
(( ${#parts[@]} > 0 )) && { grep -q "^checkClicksAndKeys: PASS" "$log"; exit $?; }

# The custom accent set by the run above, after a relaunch on the same isolated settings.
kept=$(mktemp -t check-accent)
"$binary" -ApplePersistenceIgnoreState YES -isolated -keepIsolated -checkAccentKept >/dev/null 2>"$kept" &
pid=$!
for _ in {1..60}; do kill -0 $pid 2>/dev/null || break; sleep 0.5; done
kill $pid 2>/dev/null
grep -E "^  |^checkAccentKept" "$kept"
grep -q "^checkClicksAndKeys: PASS" "$log" && grep -q "^checkAccentKept: PASS" "$kept"
