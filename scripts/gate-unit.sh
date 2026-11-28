#!/bin/sh
# One test of the gate's stage tests (docs/gate.md section 6): what `scripts/gate.sh --jobs N` and `--shard I/N` run for each test, a few at a time.
#
#   GATE_CANCHO=PATH GATE_UNITS=DIR scripts/gate-unit.sh UNIT
#
# UNIT is one of the names scripts/gate.sh makes: `list/NAME` (the line NAME of tests/cancho-tests.txt: `cancho test` with its arguments, held to its number
# of tests passed), `command/NAME` (tests/commands/NAME.cho built with tests/support/harness.cho and run, as the serial gate runs it) or `RUNNER/NAME` (the
# script NAME of the runner tests/commands/RUNNER.cho, which gate.sh has built into DIR/runner/RUNNER, run with `--names NAME`). Each is what the serial
# stage does for that test, and nothing else. What the test says goes to DIR/logs/UNIT.log, how it ended to DIR/status/UNIT, and a failure to DIR/failed;
# one line to standard error says which test ended, how, and in how many seconds. Once DIR/failed is not empty a test not yet begun is not begun (the gate
# stops at the first failure, as the serial one does), unless DIR/keep-going is there (`gate.sh --keep-going`). Exit status: 0 whatever the test did (gate.sh reads DIR), 2 for a bad call.
set -u
unit=${1:-}
cancho=${GATE_CANCHO:-}
dir=${GATE_UNITS:-}
if [ -z "$unit" ] || [ -z "$cancho" ] || [ ! -d "$dir/status" ]; then
  echo "usage: GATE_CANCHO=PATH GATE_UNITS=DIR gate-unit.sh UNIT (scripts/gate.sh sets both for --jobs and --shard; DIR must hold status/)" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 2
key=$(echo "$unit" | tr / _)
log=$dir/logs/$key.log
if [ -s "$dir/failed" ] && [ ! -e "$dir/keep-going" ]; then
  echo skipped > "$dir/status/$key"
  exit 0
fi

one() {
  case $unit in
    list/*)
      name=${unit#list/}
      line=$(grep -v '^#' tests/cancho-tests.txt | awk -F'|' -v n="$name" '{ x = $1; gsub(/^[ \t]+|[ \t]+$/, "", x); if (x == n) { print; exit } }')
      [ -n "$line" ] || { echo "gate: tests/cancho-tests.txt has no line $name"; return 1; }
      passed=$(echo "$line" | cut -d'|' -f2)
      passed=$(echo $passed)
      arguments=$(echo "$line" | cut -d'|' -f3-)
      # shellcheck disable=SC2086
      result=$("$cancho" test $arguments 2>&1) || { echo "$result"; echo "gate: $name failed"; return 1; }
      echo "$result"
      echo "$result" | grep -q "test result: ok. $passed passed; 0 failed" || { echo "gate: $name: expected $passed passed"; return 1; }
      ;;
    command/*)
      name=${unit#command/}
      source=tests/commands/$name.cho
      [ -e "$source" ] || { echo "gate: there is no $source"; return 1; }
      mkdir -p "$dir/exe"
      "$cancho" build "$source" tests/support/harness.cho --std -o "$dir/exe/$name" || return 1
      "$dir/exe/$name" "$cancho" --cache "$dir/cache/$key" || return 1
      ;;
    */*)
      runner=${unit%%/*}
      name=${unit#*/}
      [ -x "$dir/runner/$runner" ] || { echo "gate: no runner $runner in $dir/runner"; return 1; }
      "$dir/runner/$runner" "$cancho" --cache "$dir/cache/$key" --names "$name" || return 1
      ;;
    *)
      echo "gate: $unit is not a test of stage tests (list/NAME, command/NAME or RUNNER/NAME)"
      return 1
      ;;
  esac
}

start=$(date +%s)
one > "$log" 2>&1 < /dev/null
status=$?
seconds=$(($(date +%s) - start))
echo "$seconds $unit" >> "$dir/times"
if [ "$status" -eq 0 ]; then
  echo ok > "$dir/status/$key"
  echo "gate:   $unit: ok ($seconds s)" >&2
else
  echo failed > "$dir/status/$key"
  echo "$unit" >> "$dir/failed"
  echo "gate:   $unit: FAILED ($seconds s)" >&2
fi
exit 0
