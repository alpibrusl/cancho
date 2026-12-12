# vcs_budget_record.sh -- `record` and `record --attempt` refuse a change that would take a budget over its limit (#907 slice 2, docs/vcs-cli.md section 27.4).
# R1 a branch budget in tokens: equal is allowed, one over is refused with scope, unit, limit, spent, this, skipped, unrecorded, and nothing is stored; R2 a change with no usage is not refused even when over;
# R3 an issue budget by the whole id and by a prefix, and an attempt counted against the issue but not the branch; R4 `--dry-run` says the same; R5 a budget whose key is no longer a budgeter refuses (`budget-invalid`);
# R6 a cost in one price table, the other table adds nothing. Every time is given. $1 is the compiler, $2 a scratch directory; run from the root.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_budget_record"
mkdir -p "$2/vcs_budget_record"
cd "$2/vcs_budget_record" || exit 1
set -f
AUTH='Ada <ada@example.com>'

sv() {
  label=$1
  shift
  echo "== $label"
  (cd a && "$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  grep -v '"record"\|"cleared"\|"since"\|"key"\|"time"' out.txt
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }
count() { (cd a && "$cancho" vcs log --limit 100000 --output json | grep -c '^      "change"'); }

mkdir a
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
printf '4242424242424242424242424242424242424242424242424242424242424242\n' > seed.txt
q a keys new boss --seed-file ../seed.txt
BOSS=$(cd a && "$cancho" vcs keys list --output json | sed -n 's/.*"key": "\([0-9a-f]*\)".*/\1/p' | head -1)
q a budget allow "$BOSS"
q a budget set branch main --unit tokens --limit 100 --key boss --time 150

printf 'two\n' > a/f.txt
sv "R1 within the limit" record --all --time 200 --author "$AUTH" --intent-prompt two --usage-input 60 --usage-output 20
printf 'three\n' > a/f.txt
sv "R1 up to the limit is allowed" record --all --time 300 --author "$AUTH" --intent-prompt three --usage-output 20
echo "changes: $(count)"
printf 'four\n' > a/f.txt
sv "R1 one over is refused" record --all --time 400 --author "$AUTH" --intent-prompt four --usage-input 1
echo "changes: $(count)"
sv "R2 no usage is not refused" record --all --time 500 --author "$AUTH" --intent-prompt four-note
printf 'five\n' > a/f.txt
sv "R2 a usage of the calls the unit does not count adds nothing" record --all --time 600 --author "$AUTH" --intent-prompt five --usage-calls 9
printf 'six\n' > a/f.txt
sv "R4 dry run says the same" record --all --dry-run --time 700 --author "$AUTH" --intent-prompt six --usage-input 5

(cd a && "$cancho" vcs issue open --title "spend" --time 800 --output json > ../open.txt)
ID=$(sed -n 's/.*"id": "\([0-9a-f]*\)".*/\1/p' open.txt | head -1)
SHORT=$(printf '%s' "$ID" | cut -c1-10)
q a budget clear branch main --key boss --time 810
q a budget set issue "$ID" --unit tokens --limit 50 --key boss --time 820
sv "R3 an issue budget by its id" record --all --time 900 --author "$AUTH" --intent-prompt six --intent-issue "$ID" --usage-input 30
printf 'seven\n' > a/f.txt
sv "R3 by a prefix of the id: over" record --all --time 1000 --author "$AUTH" --intent-prompt seven --intent-issue "$SHORT" --usage-input 21
sv "R3 another issue is not asked" record --all --time 1100 --author "$AUTH" --intent-prompt seven --intent-issue other --usage-input 5000
printf 'eight\n' > a/f.txt
sv "R3 an attempt counts against the issue" record --attempt try-one --all --time 1200 --author "$AUTH" --intent-prompt eight --intent-issue "$ID" --usage-input 21
sv "R3 an attempt within it" record --attempt try-one --all --time 1300 --author "$AUTH" --intent-prompt eight --intent-issue "$ID" --usage-input 20
sv "R3 the issue spent" budget show issue "$ID"

q a budget set branch main --unit cost:eur --limit 1.00 --key boss --time 1400
printf 'nine\n' > a/f.txt
sv "R6 a cost in usd adds nothing to eur" record --all --time 1500 --author "$AUTH" --intent-prompt nine --usage-cost 50.00 --usage-prices usd
printf 'ten\n' > a/f.txt
sv "R6 eur up to the limit" record --all --time 1600 --author "$AUTH" --intent-prompt ten --usage-cost 1.00 --usage-prices eur
printf 'eleven\n' > a/f.txt
sv "R6 eur over" record --all --time 1700 --author "$AUTH" --intent-prompt eleven --usage-cost 0.01 --usage-prices eur

mv a/.cancho/vcs/budgeters budgeters.saved
sv "R5 a budget whose key is no budgeter refuses" record --all --time 1800 --author "$AUTH" --intent-prompt eleven --usage-input 1
mv budgeters.saved a/.cancho/vcs/budgeters
