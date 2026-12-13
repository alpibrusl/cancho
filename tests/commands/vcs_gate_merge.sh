# vcs_gate_merge.sh -- a gate in `merge` mode (#899 slice 2b, docs/vcs-cli.md section 24.1 and 24.3): `record` does not run it, and a branch whose gate is in merge mode moves only to a change that gate passed.
# M1 `gate set --mode merge` and a bad mode; M2 `record` on the branch is refused `gate-not-attested` and no gate runs; M3 an attempt is not held; M4 `branch create` onto an unattested change is refused;
# M5 `gate run --change` passes and `branch create` then moves; M6 a failing gate leaves it refused; M7 another gate name does not stand in; M8 a record-mode branch is unchanged; M9 `verify`.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_gate_merge"
mkdir -p "$2/vcs_gate_merge"
cd "$2/vcs_gate_merge" || exit 1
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
  sed -e 's#"attestation": "[0-9a-f]*"#"attestation": "<id>"#' -e 's#"milliseconds": [0-9]*#"milliseconds": <n>#' -e 's#"output": "[0-9a-f]*"#"output": "<id>"#' -e 's#"change": "[0-9a-f]*"#"change": "<id>"#' -e 's#"id": "[0-9a-f]*"#"id": "<id>"#' -e 's#"args": .*#"args": <args>,#' out.txt | grep -v '^    "[0-9a-f]\{64\}"\|"tree"\|"touched"\|^    "f.txt"\|"decls"\|"edits"'
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }
runs() { echo "runs: $(wc -l < "$COUNT" | tr -d ' ')"; }

mkdir a
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
vin a "M1 a bad mode" gate set main --exec /bin/sh --arg -c --arg true --name tests --mode never
vin a "M1 a merge-mode gate" gate set main --exec /bin/sh --arg -c --arg "echo run >> $COUNT; test \"\$(cat f.txt)\" != bad" --name tests --mode merge --timeout 10

printf 'two\n' > a/f.txt
vin a "M2 record on the branch is refused and runs no gate" record --all --time 200 --author "$AUTH" --intent-prompt two
runs
vin a "M3 an attempt is not held" record --all --attempt t1 --time 210 --author "$AUTH" --intent-prompt attempt
runs
CH=$(sed -n 's/.*"change": *"\([0-9a-f]*\)".*/\1/p' out.txt | head -1)
echo "attempt change found: $([ -n "$CH" ] && echo yes || echo no)"

q a gate set rel --exec /bin/sh --arg -c --arg "echo run >> $COUNT; test \"\$(cat f.txt)\" != bad" --name tests --mode merge --timeout 10
vin a "M4 a branch is not created on an unattested change" branch create rel --from "$CH"
vin a "M5 the gate passes the change" gate run rel --change "$CH" --time 300
runs
vin a "M5 the branch is created on it" branch create rel --from "$CH"

printf 'bad\n' > a/f.txt
q a record --all --attempt t2 --time 310 --author "$AUTH" --intent-prompt bad
CB=$(sed -n 's/.*"change": *"\([0-9a-f]*\)".*/\1/p' quiet.txt | head -1)
q a gate set rel2 --exec /bin/sh --arg -c --arg "echo run >> $COUNT; test \"\$(cat f.txt)\" != bad" --name tests --mode merge --timeout 10
vin a "M6 a failing gate" gate run rel2 --change "$CB" --time 320
vin a "M6 the branch is still refused" branch create rel2 --from "$CB"
q a gate set rel3 --exec /bin/sh --arg -c --arg true --name other --mode merge
vin a "M7 a pass of another gate does not stand in" branch create rel3 --from "$CH"
q a gate set plain --exec /bin/sh --arg -c --arg true --name p
vin a "M8 a record-mode gate is not asked at a move" branch create plain --from "$CH"
vin a "M9 verify" verify
