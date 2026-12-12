# vcs_gate_cache.sh -- the cache of a gate that runs a command (#899 slice 2, docs/vcs-cli.md section 24.4): a pass on a tree is served again, as a new attestation of the new change, without starting the program.
# The gate appends a line to a file outside the store each time it is started, so `runs` says how many times the program ran. C1 a pass runs; C2 a revert to a tree already attested does not run it;
# C3 `gate run` on that change is served, `--force` runs it; C4 a failure is never cached; C5 another declaration is another key; C6 a stale or damaged cache line is not trusted; C7 `verify`.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_gate_cache"
mkdir -p "$2/vcs_gate_cache"
cd "$2/vcs_gate_cache" || exit 1
set -f
AUTH='Ada <ada@example.com>'
COUNT="$PWD/runs"
: > "$COUNT"

vin() {
  dir=$1
  label=$2
  shift 2
  echo "== $label"
  (cd "$dir" && "$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  sed -e 's#"attestation": "[0-9a-f]*"#"attestation": "<id>"#' -e 's#"milliseconds": [0-9]*#"milliseconds": <n>#' -e 's#"output": "[0-9a-f]*"#"output": "<id>"#' -e 's#"change": "[0-9a-f]*"#"change": "<id>"#' -e 's#"parents": \[#"parents": [#' out.txt | grep -v '^    "[0-9a-f]\{64\}"\|"tree"\|"touched"\|^    "f.txt"\|"decls"\|"edits"'
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }
runs() { echo "runs: $(wc -l < "$COUNT" | tr -d ' ')"; }

mkdir a
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
q a gate set main --exec /bin/sh --arg -c --arg "echo run >> $COUNT; test \"\$(cat f.txt)\" != bad" --name tests --timeout 10

printf 'two\n' > a/f.txt
vin a "C1 a pass runs the program" record --all --time 200 --author "$AUTH" --intent-prompt two
runs
printf 'three\n' > a/f.txt
vin a "C1 another tree runs it again" record --all --time 300 --author "$AUTH" --intent-prompt three
runs
vin a "C2 a revert to the tree of the second change is served" revert HEAD --time 400 --author "$AUTH" --intent-prompt undo
runs
echo "== C2 the reverted change has its own passing attestation"
(cd a && "$cancho" vcs attestations main --output json | grep -E '"(gate|status)"' | head -4)
vin a "C3 gate run on that change is served" gate run main --time 500
runs
vin a "C3 gate run --force starts the program" gate run main --force --time 600
runs

printf 'bad\n' > a/f.txt
vin a "C4 a failure is refused" record --all --time 700 --author "$AUTH" --intent-prompt bad
runs
vin a "C4 and run again, not served" record --all --time 800 --author "$AUTH" --intent-prompt bad
runs
printf 'two\n' > a/f.txt

q a gate set main --exec /bin/sh --arg -c --arg "echo run >> $COUNT; test \"\$(cat f.txt)\" != bad" --name tests --timeout 10 --env A=1
vin a "C5 another declaration is another key: the program runs" gate run main --time 900
runs
vin a "C5 and the same one again is served" gate run main --time 1000
runs

echo "== C6 a damaged cache line is not trusted"
set +f
for f in a/.cancho/vcs/gatecache/*; do printf 'not an id\n' > "$f"; done
set -f
vin a "C6 the program runs" gate run main --time 1100
runs
echo "== C6 the line is written again, and serves"
vin a "C6 served" gate run main --time 1200
runs
vin a "C7 verify" verify
