#!/bin/zsh
# Builds the test variant of Overhead and runs every check.
#
#   ./test.sh            offline checks: logic, notch UI, lock screen, pop-ups, sounds
#   ./test.sh --network  also looks up real lyrics on LRCLIB
#   ./test.sh --live     also locks with whatever is playing right now (needs music playing)
#
# The test build has its own bundle id (local.finch.desktop.tests), so its settings start empty
# and never touch the installed app's. Output files land in $OVERHEAD_TEST_OUT (default: a temp
# folder), which is printed at the end.
set -u
cd "$(dirname "$0")"
network=false; live=false
for arg in "$@"; do
  case $arg in
    --network) network=true ;;
    --live) live=true ;;
    *) echo "unknown option $arg"; exit 2 ;;
  esac
done
out="${OVERHEAD_TEST_OUT:-$(mktemp -d)}"
app="$out/Overhead Tests.app"
echo "Building test app…"
./build.sh --tests "$app" >"$out/build.log" 2>&1 || { tail -30 "$out/build.log"; exit 1; }
bin="$app/Contents/MacOS/Overhead"
# Start from empty settings every run.
defaults delete local.finch.desktop.tests >/dev/null 2>&1
rm -f "$out"/*.passed "$out"/*.result

failed=()
# run <name> <seconds> <args…>: runs one check with a time limit and reports pass or fail.
run() {
  local name=$1 limit=$2; shift 2
  "$bin" "$@" >"$out/$name.log" 2>&1 &
  local pid=$! waited=0
  while kill -0 $pid 2>/dev/null && (( waited < limit * 10 )); do sleep 0.1; (( waited++ )); done
  if kill -0 $pid 2>/dev/null; then
    kill $pid 2>/dev/null; wait $pid 2>/dev/null
    printf '  ✗ %-18s timed out after %ss\n' $name $limit; failed+=($name); return
  fi
  wait $pid; local code=$?
  if (( code == 0 )); then
    printf '  ✓ %-18s %s\n' $name "$(grep -v '^20[0-9][0-9]-' "$out/$name.log" | tail -1 | cut -c1-90)"
  else
    printf '  ✗ %-18s exit %s (see %s)\n' $name $code "$out/$name.log"; failed+=($name)
  fi
}

# later <name> <seconds> <args…>: like run, but alongside the other checks (for ones that only use
# the network and never the screen). `collect` waits for them and prints their results.
background=()
later() {
  local name=$1
  background+=($name)
  ( failed=(); run "$@" >"$out/$name.result"; (( ${#failed} == 0 )) && touch "$out/$name.passed" ) &
}
collect() {
  local name
  wait
  for name in $background; do
    cat "$out/$name.result"
    [[ -e "$out/$name.passed" ]] || failed+=($name)
  done
  background=()
}

echo "Running checks…"
$network && later lyrics-lookup 90 --lyrics-test
$network && later weather-location 30 --weather-location-test
$network && later album-cover 60 --album-cover-test
run self-test 60 --self-test
run lock-sounds 20 --lock-sound-test
run level-pop-ups 20 --level-hud-preview "$out/levels.png"
run changelog 20 --changelog-render "$out/changelog.png"
run saver 20 --saver-render "$out"
run saver-motion 30 --saver-motion-test
run uninstall-plan 20 --uninstall-plan-test
run cover-shapes 60 --cover-shapes "$out"
run notch-ui 90 --ui-test "$out/ui.png" --sample-track --side-volume-test
run notch-size 90 --ui-test "$out/ui-size.png" --sample-track --notch-size-test
run notch-slider 90 --ui-test "$out/ui-slider.png" --sample-track --notch-size-slider-test
run level-drag 60 --ui-test "$out/ui-drag.png" --sample-track --side-volume-test --level-drag-test
run notch-pages 60 --notch-pages-test "$out"
run lock-screen 60 --lock-screen-test "$out/lock.png"
run lock-input 60 --lock-input-test
run lyrics-flow 60 --lyrics-flow-test
run player-switch 30 --player-switch-test
run crossfade 30 --crossfade-test
collect
$live && run music-probe 20 --music-probe
$live && run live-lock 60 --live-lock-test

echo "Output: $out"
if (( ${#failed} )); then echo "Failed: ${failed[*]}"; exit 1; fi
echo "All checks passed."
