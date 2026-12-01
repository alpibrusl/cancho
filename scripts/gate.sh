#!/bin/sh
# The gate without Rust (docs/gate.md section 2, step G2): the checks a change must pass, cheapest first, stopping at the first that fails and
# saying which stage it was.
#
#   scripts/gate.sh [--cancho PATH] [--only STAGE]... [--skip STAGE]... [--jobs N] [--shard I/N]
#
#   --cancho PATH  the `cancho` to run the checks with (also $CANCHO); with none, the one `scripts/build-standalone.sh --seed` builds from the committed seed
#   --only STAGE   run only this stage: fmt, files, links, seed, walk, tests, reject or native (more than once runs each named; the order is always the one below)
#   --skip STAGE   leave a stage out (more than once is allowed); the seed stage rebuilds the compiler three times and is the dear one
#   --jobs N       stage tests runs N of its tests at a time (default 1, the serial run); the tests tests/gate-serial.txt names run after them, one at a time
#   --keep-going   with --jobs or --shard, stage tests runs all its tests even after one failed, and then names every one that failed (it still fails)
#   --shard I/N    stage tests runs only the I-th of N parts of its tests (dealt by the times of tests/gate-times.txt, docs/gate.md section 6); needs --only tests.
#                  CI runs the N parts on N machines; every test is in exactly one part
#   --times FILE   with --jobs or --shard, write how many seconds each test of stage tests took to FILE (`SECONDS NAME`, the lines of tests/gate-times.txt)
#
# Stages: fmt (`cancho fmt --check`), files (scripts/files-budget.cho: no source file over 2,000
# lines), links (scripts/links-check.cho: every relative link and every `examples/` or `compiler/` path the documents name exists), seed (scripts/seed-build.sh against the committed seed: the hash matches and clang builds it), walk (tests/run.cho: every fixture of
# tests/accept and every example built and run, every fixture of tests/reject refused by its rule; `--selfhost`, since the compiler is the one in cancho), reject
# (scripts/reject-golden.cho check against tests/reject.golden), tests (every `cancho test` run listed in tests/cancho-tests.txt, with the number of tests it must pass; the scripts of
# tests/commands run through tests/commands/script_tests.cho, which are what the Rust conformance suite was, G4).
# Stage native (docs/native-backend.md sections 13 and 14, docs/native-x64.md section 12, docs/native-macho.md): the programs of stage walk, the `cancho test` runs and the command tests of stage tests again, built by the native backend
# (`--backend native`: no clang and no LLVM between the program and its object), each held to what its fixture says it prints. On Linux the programs are made
# executables by the compiler itself (`--link own`, docs/native-link.md) with no linker and no C compiler on the PATH. On a machine the native backend
# writes no code for (it has Linux on AArch64 and on x86-64, and macOS on AArch64) the stage says so and passes.
# Run from anywhere; it works from the root of the repository. Exit status: 0 if every stage ran and passed, 1 if one failed, 2 for a bad call.
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 2
cancho=${CANCHO:-}
only=" "
skip=" "
jobs=1
shard=
keep=
times=
usage="usage: gate.sh [--cancho PATH] [--only fmt|files|links|seed|walk|tests|reject|native]... [--skip STAGE]... [--jobs N] [--shard I/N] [--keep-going] [--times FILE]"
while [ $# -gt 0 ]; do
  case $1 in
    --cancho|--only|--skip|--jobs|--shard|--times) [ $# -ge 2 ] || { echo "gate: $1 needs a value" >&2; echo "$usage" >&2; exit 2; } ;;
  esac
  case $1 in
    --cancho) cancho=$2; shift 2 ;;
    --only) only="$only$2 "; shift 2 ;;
    --skip) skip="$skip$2 "; shift 2 ;;
    --jobs) jobs=$2; shift 2 ;;
    --shard) shard=$2; shift 2 ;;
    --keep-going) keep=1; shift ;;
    --times) times=$2; shift 2 ;;
    *) echo "gate: no option $1" >&2; echo "$usage" >&2; exit 2 ;;
  esac
done
for s in $only $skip; do
  case $s in fmt|files|links|seed|walk|tests|reject|native) ;; *) echo "gate: no stage called $s (fmt, files, links, seed, walk, tests, reject, native)" >&2; exit 2 ;; esac
done
case $jobs in
  ''|*[!0-9]*|0*) echo "gate: --jobs takes a whole number of at least 1, not '$jobs'" >&2; exit 2 ;;
esac
if [ -n "$keep$times" ] && [ "$jobs" = 1 ] && [ -z "$shard" ]; then
  echo "gate: --keep-going and --times are for the tests of stage tests run as units: give them with --jobs N or --shard I/N" >&2; exit 2
fi
case $times in
  ''|/*) ;;
  *) times=$(pwd)/$times ;;
esac
shard_i=1
shard_n=1
if [ -n "$shard" ]; then
  shard_i=${shard%%/*}
  shard_n=${shard#*/}
  case "$shard_i/$shard_n" in
    */*/*|/*|*/) shard_n=x ;;
  esac
  case "$shard_i$shard_n" in
    ''|*[!0-9]*) echo "gate: --shard takes I/N, two whole numbers with 1 <= I <= N, not '$shard'" >&2; exit 2 ;;
  esac
  if [ "$shard_i" -lt 1 ] || [ "$shard_n" -lt 1 ] || [ "$shard_i" -gt "$shard_n" ]; then
    echo "gate: --shard takes I/N, two whole numbers with 1 <= I <= N, not '$shard'" >&2; exit 2
  fi
  # A part of stage tests is not a gate: the other stages would run whole in every part.
  [ "$only" = " tests " ] || { echo "gate: --shard splits stage tests alone: give it with --only tests (and no other --only)" >&2; exit 2; }
fi

wanted() {
  case "$skip" in *" $1 "*) return 1 ;; esac
  [ "$only" = " " ] && return 0
  case "$only" in *" $1 "*) return 0 ;; esac
  return 1
}

# The stage that is running, said when one fails.
fail() { echo "gate: FAILED at stage $1" >&2; exit 1; }
stage() { echo "gate: $1" >&2; }

if [ -z "$cancho" ]; then
  # Nothing given: build the compiler from the seed, once, into a directory that is the same each time so a second run is cheap to read.
  work=${GATE_WORK:-$here/target/gate}
  stage "no --cancho: building one from the seed (scripts/build-standalone.sh --seed)"
  sh scripts/build-standalone.sh --seed --out "$work" --rev "$(git rev-parse HEAD 2>/dev/null || echo unknown)" >/dev/null || { echo "gate: the seed did not build a compiler" >&2; exit 1; }
  cancho=$work/cancho
fi
[ -x "$cancho" ] || { echo "gate: $cancho is not an executable" >&2; exit 2; }
case $cancho in /*) ;; *) cancho=$(pwd)/$cancho ;; esac

if wanted fmt; then
  stage "fmt: cancho fmt --check"
  "$cancho" fmt --check std examples compiler packages tests/accept tests/programs tests/run.cho tests/support tests/commands scripts benches || fail fmt
fi

if wanted files; then
  stage "files: no source file over the budget"
  "$cancho" run scripts/files-budget.cho --std || fail files
fi

if wanted links; then
  stage "links: every link and repository path the documents name exists"
  "$cancho" run scripts/links-check.cho --std || fail links
fi

if wanted seed; then
  stage "seed: the committed seed matches its hash and builds"
  out=$(mktemp -d "${TMPDIR:-/tmp}/gate-seed.XXXXXX") || exit 2
  sh scripts/seed-build.sh --out "$out" >/dev/null || { rm -rf "$out"; fail seed; }
  rm -rf "$out"
fi

if wanted walk; then
  stage "walk: tests/run.cho over tests/accept, tests/reject and examples"
  scratch=$(mktemp -d "${TMPDIR:-/tmp}/gate-walk.XXXXXX") || exit 2
  "$cancho" build tests/run.cho tests/support/harness.cho --std -o "$scratch/fixtures-run" || { rm -rf "$scratch"; fail walk; }
  for kind in reject accept examples; do
    "$scratch/fixtures-run" "$cancho" "$kind" --selfhost --cache "$scratch/cache" || { rm -rf "$scratch"; fail walk; }
  done
  rm -rf "$scratch"
fi

# Stage tests as units (docs/gate.md section 6), for --jobs and --shard: each line of tests/cancho-tests.txt, each program of tests/commands, and each
# script of the runners below (programs of tests/commands that run many scripts; each says its names with --list and runs those of --names) is one test,
# run by scripts/gate-unit.sh. The run with neither option is the serial one above it, unchanged.
runners="script_tests tls_scripts"
units() {
  dir=$(mktemp -d "${TMPDIR:-/tmp}/gate-units.XXXXXX") || exit 2
  mkdir -p "$dir/runner" "$dir/logs" "$dir/status" "$dir/cache"
  : > "$dir/all"
  grep -v '^#' tests/cancho-tests.txt | grep . | while IFS='|' read -r name rest; do echo "list/$(echo $name)"; done >> "$dir/all"
  for source in tests/commands/*.cho; do
    [ -e "$source" ] || continue
    name=$(basename "$source" .cho)
    case " $runners " in
      *" $name "*)
        "$cancho" build "$source" tests/support/harness.cho --std -o "$dir/runner/$name" || { rm -rf "$dir"; fail tests; }
        "$dir/runner/$name" --list > "$dir/names" || { echo "gate: $source --list failed" >&2; rm -rf "$dir"; fail tests; }
        [ -s "$dir/names" ] || { echo "gate: $source --list names no script" >&2; rm -rf "$dir"; fail tests; }
        sed "s|^|$name/|" "$dir/names" >> "$dir/all" ;;
      *) echo "command/$name" >> "$dir/all" ;;
    esac
  done
  for name in $runners; do
    [ -x "$dir/runner/$name" ] || { echo "gate: the runner tests/commands/$name.cho is not there (scripts/gate.sh names it in runners)" >&2; rm -rf "$dir"; fail tests; }
  done
  LC_ALL=C sort "$dir/all" > "$dir/sorted"
  twice=$(uniq -d "$dir/sorted")
  [ -z "$twice" ] || { echo "gate: these tests have the same name twice: $twice" >&2; rm -rf "$dir"; fail tests; }
  # The tests that are run alone, after the others (tests/gate-serial.txt says why each is there). A name there that is no test is refused: a typo would run it in parallel.
  grep -v '^#' tests/gate-serial.txt | awk 'NF { print $1 }' > "$dir/serial-all"
  bad=$(awk 'FILENAME == ARGV[1] { known[$0] = 1; next } !($0 in known)' "$dir/sorted" "$dir/serial-all")
  [ -z "$bad" ] || { echo "gate: tests/gate-serial.txt names what is no test of stage tests: $bad" >&2; rm -rf "$dir"; fail tests; }
  # The part of this shard: every test dealt to one of N parts, the longest first (by tests/gate-times.txt; 10 seconds for a test not there; of two as long,
  # the name first), each to the part with the least time so far (of two, the lower). The deal depends on the files and N only, not on --jobs or the
  # machine: every part computes the same one, so each test is in exactly one part.
  [ -f tests/gate-times.txt ] || { echo "gate: there is no tests/gate-times.txt, which --shard deals the tests by" >&2; rm -rf "$dir"; fail tests; }
  deal() {
    awk '
      FILENAME == ARGV[1] { if ($0 !~ /^#/ && NF >= 2) took[$2] = $1; next }
      { print (($0 in took) ? took[$0] : 10), $0 }
    ' tests/gate-times.txt "$dir/sorted" | LC_ALL=C sort -k1,1nr -k2,2 | awk -v i="$1" -v n="$shard_n" '
      { best = 1; for (k = 2; k <= n; k++) if (load[k] + 0 < load[best] + 0) best = k; load[best] += $1; if (best == i) print $2 }
    '
  }
  deal "$shard_i" > "$dir/mine"
  # Checked, not assumed: the N parts together hold every test once.
  k=1
  : > "$dir/dealt"
  while [ "$k" -le "$shard_n" ]; do deal "$k" >> "$dir/dealt"; k=$((k + 1)); done
  LC_ALL=C sort "$dir/dealt" | cmp -s - "$dir/sorted" || { echo "gate: the $shard_n parts of stage tests do not hold every test exactly once (scripts/gate.sh, deal)" >&2; rm -rf "$dir"; fail tests; }
  awk 'FILENAME == ARGV[1] { alone[$0] = 1; next } !($0 in alone)' "$dir/serial-all" "$dir/mine" > "$dir/parallel"
  awk 'FILENAME == ARGV[1] { alone[$0] = 1; next } ($0 in alone)' "$dir/serial-all" "$dir/mine" > "$dir/serial"
  : > "$dir/failed"
  : > "$dir/times"
  [ -z "$keep" ] || : > "$dir/keep-going"
  stage "  $(wc -l < "$dir/mine" | tr -d ' ') of $(wc -l < "$dir/sorted" | tr -d ' ') tests (part $shard_i of $shard_n): $(wc -l < "$dir/parallel" | tr -d ' ') of them $jobs at a time, then $(wc -l < "$dir/serial" | tr -d ' ') alone"
  export GATE_CANCHO="$cancho" GATE_UNITS="$dir"
  if [ -s "$dir/parallel" ]; then
    xargs -n 1 -P "$jobs" sh scripts/gate-unit.sh < "$dir/parallel"
  fi
  while read -r unit; do
    sh scripts/gate-unit.sh "$unit" < /dev/null
  done < "$dir/serial"
  # Every test said how it ended, or the run is a failure: a test whose worker died is not a test that passed.
  lost=
  while read -r unit; do
    [ -f "$dir/status/$(echo "$unit" | tr / _)" ] || lost="$lost $unit"
  done < "$dir/mine"
  # The times are written whatever happened: a part that failed still says how long its tests took.
  [ -z "$times" ] || LC_ALL=C sort -k2 "$dir/times" > "$times"
  if [ -s "$dir/failed" ]; then
    while read -r unit; do
      echo "gate: $unit failed; what it said:" >&2
      cat "$dir/logs/$(echo "$unit" | tr / _).log" >&2
    done < "$dir/failed"
    echo "gate: failed: $(tr '\n' ' ' < "$dir/failed")" >&2
    rm -rf "$dir"; fail tests
  fi
  [ -z "$lost" ] || { echo "gate: these tests did not say how they ended:$lost" >&2; rm -rf "$dir"; fail tests; }
  stage "  the slowest: $(sort -rn "$dir/times" | head -n 5 | awk '{ printf "%s%s %s s", (NR > 1 ? ", " : ""), $2, $1 }')"
  stage "  $(wc -l < "$dir/mine" | tr -d ' ') tests passed"
  rm -rf "$dir"
}

if wanted tests; then
  if [ "$jobs" = 1 ] && [ -z "$shard" ]; then
    stage "tests: the cancho test runs of tests/cancho-tests.txt"
    list="${TMPDIR:-/tmp}/gate-tests.$$"
    grep -v '^#' tests/cancho-tests.txt | grep . > "$list" || true
    while IFS='|' read -r name passed arguments; do
      name=$(echo $name); passed=$(echo $passed)
      # shellcheck disable=SC2086
      result=$("$cancho" test $arguments 2>&1) || { echo "$result" >&2; echo "gate: $name failed" >&2; rm -f "$list"; fail tests; }
      echo "$result" | grep -q "test result: ok. $passed passed; 0 failed" || { echo "$result" >&2; echo "gate: $name: expected $passed passed" >&2; rm -f "$list"; fail tests; }
      stage "  $name: $passed passed"
    done < "$list"
    rm -f "$list"
    # The command tests: each program of tests/commands is built with tests/support/harness.cho and run with the compiler under test (docs/gate.md G4).
    scratch=$(mktemp -d "${TMPDIR:-/tmp}/gate-commands.XXXXXX") || exit 2
    count=0
    for source in tests/commands/*.cho; do
      [ -e "$source" ] || continue
      name=$(basename "$source" .cho)
      "$cancho" build "$source" tests/support/harness.cho --std -o "$scratch/$name" || { rm -rf "$scratch"; fail tests; }
      "$scratch/$name" "$cancho" --cache "$scratch/cache" || { rm -rf "$scratch"; fail tests; }
      count=$((count + 1))
    done
    rm -rf "$scratch"
    stage "  $count command tests"
  else
    stage "tests: the tests of stage tests, as units (--jobs $jobs${shard:+, --shard $shard})"
    units
  fi
fi

if wanted reject; then
  stage "reject: the rules each program of tests/reject is refused by"
  scratch=$(mktemp -d "${TMPDIR:-/tmp}/gate-reject.XXXXXX") || exit 2
  "$cancho" build scripts/reject-golden.cho tests/support/harness.cho --std -o "$scratch/reject-golden" || { rm -rf "$scratch"; fail reject; }
  "$scratch/reject-golden" check "$cancho" || { rm -rf "$scratch"; fail reject; }
  rm -rf "$scratch"
fi

if wanted native; then
  if [ "$(uname -sm)" = "Linux aarch64" ] || [ "$(uname -sm)" = "Linux x86_64" ] || [ "$(uname -sm)" = "Darwin arm64" ]; then
    stage "native: the fixtures and the cancho test runs, built by the native backend"
    scratch=$(mktemp -d "${TMPDIR:-/tmp}/gate-native.XXXXXX") || exit 2
    # The compiler under test, asked for the native backend whenever it builds: the walker and the list know nothing of backends.
    # On Linux every program of the stage, the walker and the command tests' own included, is made an executable by the compiler (`--link own`,
    # docs/native-link.md), with a PATH that has no linker and no C compiler (scripts/no-linker.sh shows that it has none). The compiler starts its linker by
    # an absolute path, so it is also given, as `--clang`, a program that leaves a mark and fails: the stage fails if one was started.
    own=
    helper=$cancho
    if [ "$(uname -s)" = Linux ]; then
      helper=$scratch/cancho
      sh scripts/no-linker.sh "$scratch/path" > /dev/null || { rm -rf "$scratch"; fail native; }
      printf '#!/bin/sh\necho "$0 $*" >> "%s/linker-started"\nexit 1\n' "$scratch" > "$scratch/no-linker"
      chmod +x "$scratch/no-linker"
      own="--link own --clang $scratch/no-linker"
      stage "  every program made by --link own, with no ld, ld.lld, gcc, cc or clang on the PATH (scripts/no-linker.sh $scratch/path)"
      before=$PATH
      PATH=$scratch/path
      export PATH
    fi
    printf '#!/bin/sh\ncase "$1" in build|run|test) exec "%s" "$@" --backend native %s ;; *) exec "%s" "$@" ;; esac\n' "$cancho" "$own" "$cancho" > "$scratch/cancho"
    chmod +x "$scratch/cancho"
    "$helper" build tests/run.cho tests/support/harness.cho --std -o "$scratch/fixtures-run" || { rm -rf "$scratch"; fail native; }
    for kind in accept examples; do
      "$scratch/fixtures-run" "$scratch/cancho" "$kind" --selfhost --cache "$scratch/cache" || { rm -rf "$scratch"; fail native; }
    done
    grep -v '^#' tests/cancho-tests.txt | grep . > "$scratch/list" || true
    while IFS='|' read -r name passed arguments; do
      name=$(echo $name); passed=$(echo $passed)
      # shellcheck disable=SC2086
      result=$("$scratch/cancho" test $arguments 2>&1) || { echo "$result" >&2; echo "gate: $name failed, built by the native backend" >&2; rm -rf "$scratch"; fail native; }
      echo "$result" | grep -q "test result: ok. $passed passed; 0 failed" || { echo "$result" >&2; echo "gate: $name: expected $passed passed" >&2; rm -rf "$scratch"; fail native; }
      stage "  $name: $passed passed"
    done < "$scratch/list"
    # The command tests that use the runtime hardest (tests/native/commands.txt says which, and why not all): each test's own program is built as always (on
    # Linux by the wrapper, with no linker), and is given the wrapper, so every program it builds and runs is the native backend's. Each is named before it runs and has twenty minutes: a test that
    # takes the machine down, or never ends, is then known by its name.
    # macOS has no `timeout`: there each test runs with no limit but the job's (CI's `timeout-minutes`).
    limit() { if command -v timeout > /dev/null 2>&1; then timeout "$@"; else shift; "$@"; fi; }
    count=0
    for name in $(grep -v '^#' tests/native/commands.txt); do
      source=tests/commands/$name.cho
      [ -e "$source" ] || { echo "gate: tests/native/commands.txt names $name, and there is no $source" >&2; rm -rf "$scratch"; fail native; }
      stage "  $name ($(date -u +%H:%M:%S))"
      "$helper" build "$source" tests/support/harness.cho --std -o "$scratch/$name" || { rm -rf "$scratch"; fail native; }
      limit 1200 "$scratch/$name" "$scratch/cancho" --cache "$scratch/command-cache" || { echo "gate: $name failed or did not end in twenty minutes, its programs built by the native backend" >&2; rm -rf "$scratch"; fail native; }
      count=$((count + 1))
    done
    stage "  $count command tests"
    [ -z "$own" ] || PATH=$before
    [ ! -e "$scratch/linker-started" ] || { cat "$scratch/linker-started" >&2; echo "gate: a linker was started with --link own" >&2; rm -rf "$scratch"; fail native; }
    rm -rf "$scratch"
  else
    stage "native: the native backend writes no code for $(uname -sm): not run here (it runs on Linux on AArch64 and on x86-64, and on macOS on AArch64)"
  fi
fi

stage "ok"
