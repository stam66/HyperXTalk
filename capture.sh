#!/usr/bin/env bash
# Run the probes, the benchmark and some of the engine's own tests with the
# server engine, and keep the output under out/<label>.
#
#   ./capture.sh before        (with the engine as it is)
#   ./capture.sh after         (once the changed engine has been built)
#
# Environment:
#   HXT_ROOT     the HyperXTalk checkout (required unless HXT_ENGINE is set
#                and the engine tests are skipped)
#   HXT_ENGINE   the server engine to run; if unset, the newest file called
#                server-community under HXT_ROOT is used
#   HXT_SCALE    benchmark iteration scale (default 1)
#   HXT_REPEATS  benchmark runs (default 3)
#   HXT_TESTS    engine test folders (default: array chunks control execution
#                logic math strings); set to "none" to skip them
set -u
LABEL=${1:?usage: capture.sh <label>}
HERE=$(cd "$(dirname "$0")" && pwd)
if [ -z "${HXT_ENGINE:-}" ]; then
  : "${HXT_ROOT:?set HXT_ROOT to the HyperXTalk checkout, or HXT_ENGINE to the server engine}"
  HXT_ENGINE=$(find "$HXT_ROOT" -type f -name server-community -not -path '*/.git/*' -print0 2>/dev/null | xargs -0 ls -t 2>/dev/null | head -1)
fi
[ -x "${HXT_ENGINE:-}" ] || { echo "server engine not found: ${HXT_ENGINE:-<none>}"; exit 1; }
OUT=$HERE/out/$LABEL
mkdir -p "$OUT"
echo "engine: $HXT_ENGINE"
echo "built:  $(date -r "$HXT_ENGINE" '+%Y-%m-%d %H:%M:%S')"

# Run a command, killing it if it has not finished in $1 seconds.
run_limited() {
  local limit=$1; shift
  "$@" &
  local pid=$! t=0
  while kill -0 $pid 2>/dev/null; do
    sleep 1; t=$((t + 1))
    if [ $t -gt "$limit" ]; then kill -9 $pid 2>/dev/null; echo "KILLED after ${limit}s"; break; fi
  done
  wait $pid 2>/dev/null
}

echo "== probes"
for p in numberformat comparisons words frames recursiondepth; do
  HXT_HANDLER=runProbe HXT_PROBE="$HERE/probes/$p.hyperxtalkscript" \
    run_limited 300 "$HXT_ENGINE" "$HERE/runprobe.lc" > "$OUT/probe-$p.txt" 2>&1
  echo "   $p"
done

REPEATS=${HXT_REPEATS:-3}
echo "== benchmark: $REPEATS runs at scale ${HXT_SCALE:-1}"
: > "$OUT/bench.txt"
for r in $(seq 1 "$REPEATS"); do
  HXT_HANDLER=runSuite HXT_PROBE="$HERE/hxtbench.hyperxtalkscript" SCALE=${HXT_SCALE:-1} \
    run_limited 1800 "$HXT_ENGINE" "$HERE/runprobe.lc" >> "$OUT/bench.txt" 2>&1
  echo "   run $r"
done

TESTS=${HXT_TESTS:-array chunks control execution logic math strings}
if [ "$TESTS" != "none" ]; then
  : "${HXT_ROOT:?set HXT_ROOT to run the engine tests, or HXT_TESTS=none to skip them}"
  echo "== engine tests"
  for f in $TESTS; do
    (cd "$HXT_ROOT/tests" && run_limited 1200 "$HXT_ENGINE" _testrunner.lc run "lcs/core/$f") > "$OUT/tests-$f.log" 2>&1
    grep -E '^(PASS|FAIL|XFAIL|XPASS|SKIP|ERROR)|tests passed|TESTS FAILED|KILLED' "$OUT/tests-$f.log" > "$OUT/tests-$f.txt"
    echo "   $f"
  done
fi
echo "done: $OUT"
