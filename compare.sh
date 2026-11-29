#!/usr/bin/env bash
# Compare two captures: probe and test output must be the same byte for
# byte; the benchmark is shown as best time per benchmark and speed-up.
#
#   ./compare.sh before after
#
# HXT_ENGINE / HXT_ROOT as for capture.sh (any server engine will do: it only
# runs the script that prints the table).
set -u
A=${1:?usage: compare.sh <before label> <after label>}
B=${2:?usage: compare.sh <before label> <after label>}
HERE=$(cd "$(dirname "$0")" && pwd)
if [ -z "${HXT_ENGINE:-}" ]; then
  : "${HXT_ROOT:?set HXT_ROOT to the HyperXTalk checkout, or HXT_ENGINE to the server engine}"
  HXT_ENGINE=$(find "$HXT_ROOT" -type f -name server-community -not -path '*/.git/*' -print0 2>/dev/null | xargs -0 ls -t 2>/dev/null | head -1)
fi
echo "== probes and tests"
for f in "$HERE/out/$A"/probe-*.txt "$HERE/out/$A"/tests-*.txt; do
  [ -e "$f" ] || continue
  n=$(basename "$f")
  if [ ! -e "$HERE/out/$B/$n" ]; then echo "$n: missing in $B"
  elif cmp -s "$f" "$HERE/out/$B/$n"; then echo "$n: identical"
  else echo "$n: DIFFERENT"; diff "$f" "$HERE/out/$B/$n" | head -12
  fi
done
echo "== probes that failed to run, if any, are listed here:"
grep -l 'UNCAUGHT\|KILLED' "$HERE/out/$A"/probe-*.txt "$HERE/out/$B"/probe-*.txt 2>/dev/null
echo "== test totals after"
grep -H 'tests passed\|TESTS FAILED' "$HERE/out/$B"/tests-*.txt 2>/dev/null | sed "s#$HERE/out/$B/##"
echo "== benchmark, nanoseconds per operation"
HXT_BEFORE="$HERE/out/$A/bench.txt" HXT_AFTER="$HERE/out/$B/bench.txt" "$HXT_ENGINE" "$HERE/benchcompare.lc"
