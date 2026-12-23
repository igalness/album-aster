#!/bin/zsh
# M14-01: starts the built app twice and checks that one process is left,
# the first one, and that it is frontmost. Then starts two copies at the same
# moment and checks that exactly one stays.
#
#   scripts/test-single-instance.sh [path/to/Album Aster.app]
#
# Without a path it builds the Debug app into build/. M33-00b: every copy is
# started isolated, with `-singleInstanceCheck`, so it keeps to one copy as the
# app does but on a throwaway store and settings, never the real store; the
# lock it takes is in its own temporary folder. Nothing is scanned.
# Stops if any Album Aster is already running, since that copy would win.
set -euo pipefail
cd "$(dirname "$0")/.."

app=${1:-}
if [[ -z $app ]]; then
  xcodebuild -project AlbumAster/AlbumAster.xcodeproj -scheme AlbumAster -configuration Debug -derivedDataPath build build -quiet \
    2>&1 | sed '/^note: Removed stale/d'
  app="build/Build/Products/Debug/Album Aster.app"
fi
app=${app:A}
binary="$app/Contents/MacOS/Album Aster"

running() { pgrep -x "Album Aster" || true; }
ours() { pgrep -f -- "-singleInstanceCheck" || true; }
# M37: the pair comes first, so macOS never asks whether to reopen the windows of a copy stopped before.
start() { open -n "$app" --args -ApplePersistenceIgnoreState YES -isolated -singleInstanceCheck; }
front_pid() { lsappinfo info -only pid "$(lsappinfo front)" | sed -E 's/.*=//'; }
stop_all() { for pid in $(ours); do kill "$pid" 2>/dev/null || true; done; for _ in {1..50}; do [[ -z $(ours) ]] && return; sleep 0.1; done; }
fail() { print "FAIL: $1"; stop_all; exit 1; }

if [[ -n $(running) ]]; then
  print "SKIP: Album Aster is already running (process $(running | tr '\n' ' ')). Quit it and run again."
  exit 2
fi
trap stop_all EXIT

print "== One after the other"
start
for _ in {1..100}; do [[ -n $(ours) ]] && break; sleep 0.1; done
first=$(ours)
[[ $(print -l $first | wc -l) -eq 1 ]] || fail "the first launch did not leave one process ($first)"
sleep 3
start
sleep 5
left=$(ours)
print "first: $first, left: $(print -l $left | tr '\n' ' ')"
[[ $left == $first ]] || fail "expected only process $first, found: $(print -l $left | tr '\n' ' ')"
front=$(front_pid)
print "frontmost: $front"
[[ $front == $first ]] || fail "the first copy is not frontmost (front is process $front)"
print "PASS: one process left, the first one, frontmost"
stop_all

print "== Two at the same moment"
start & start & wait
sleep 6
left=$(ours)
print "left: $(print -l $left | tr '\n' ' ')"
[[ $(print -l $left | grep -c .) -eq 1 ]] || fail "expected exactly one process, found: $(print -l $left | tr '\n' ' ')"
print "PASS: exactly one stays"
stop_all
print "PASS: single instance"
