# vcs_attempts.sh -- the attempts of `cancho vcs` (#904, docs/vcs-cli.md section 20): `record --attempt TASK` keeps a change at `attempts/TASK/N` without moving the
# branch, and a gate refusal does not stop it: the attempt is kept, says `refused` and the rule, and the answer is the usual `gate-failed` refusal plus the attempt.
# `log --attempts TASK` lists them. A1 an attempt the gate passes (open); A2 one it refuses (kept, refused, exit 1); A3 a second passing one (number 3); A4 `log --attempts`;
# A5 the branch did not move (its log is the base alone); A6 another task has its own numbers; A7 an unknown task is an empty list; A8 the refusals: a bad task name, no
# intent, `--dry-run`, `--expect`; A9 nothing differs: nothing-to-record, nothing kept.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the commands print, ids as <id>.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_attempts"
mkdir -p "$2/vcs_attempts"
cd "$2/vcs_attempts" || exit 1
set -f

run() {
  label=$1
  shift
  echo "== $label"
  "$cancho" vcs "$@" --output json > ../vcs_attempts.out 2>&1
  code=$?
  sed -e 's/[0-9a-f]\{64\}/<id>/g' ../vcs_attempts.out
  echo "exit $code"
}
quiet() { "$cancho" vcs "$@" --output json > ../vcs_attempts.out 2>&1 || { echo "failed: $*"; cat ../vcs_attempts.out; }; }
try() { label=$1; shift; run "$label" record --all --author 'Ada <ada@example.com>' --intent-prompt "$label" --intent-session s1 "$@"; }

printf 'pub fn one() -> [] int {\n    return 1;\n}\n' > a.cho
quiet init
quiet record --all --time 100 --author 'Ada <ada@example.com>' --intent-prompt base

printf 'pub fn one() -> [] int {\n    return 2;\n}\n' > a.cho
try "A1 an attempt the gate passes" --attempt fix-one --time 200
printf 'pub fn one() -> [] int {\n    return missing;\n}\n' > a.cho
try "A2 an attempt the gate refuses" --attempt fix-one --time 300
printf 'pub fn one() -> [] int {\n    return 4;\n}\n' > a.cho
try "A3 a second passing attempt" --attempt fix-one --time 400 --usage-calls 2
run "A4 log --attempts" log --attempts fix-one
run "A5 the branch did not move" log --limit 5
printf 'pub fn one() -> [] int {\n    return 5;\n}\n' > a.cho
try "A6 another task" --attempt other --time 500
run "A7 an unknown task" log --attempts nothing-here
try "A8 a bad task name" --attempt .hidden --time 600
run "A8 no intent" record --all --attempt fix-one --time 600
try "A8 dry run" --attempt fix-one --time 600 --dry-run
try "A8 expect" --attempt fix-one --time 600 --expect main
quiet restore a.cho
try "A9 nothing differs" --attempt fix-one --time 700
run "A9 log --attempts again" log --attempts fix-one
