# vcs_budget.sh -- `budget allow|set|show|list|clear` (#907 slice 1, docs/vcs-cli.md section 27): the signed record of what may be spent on an issue or a branch, and what is summed for it.
# S1 allow, set refused by a key that is not listed, set a branch budget in tokens and show it; S2 spent counts input and output, a change with no usage is `unrecorded`, replays count nothing; S3 calls, and a cost of one
# price table with the other `skipped`; S4 an issue budget over changes and attempts, counted once; S5 a raise (`set` again), `list`, `clear`; S6 the refusals; S7 decimal addition on its corner cases through `cost`.
# Every time is given, so every id is the same on every machine. $1 is the compiler, $2 a scratch directory; run from the root.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_budget"
mkdir -p "$2/vcs_budget"
cd "$2/vcs_budget" || exit 1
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

mkdir a
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
printf '4242424242424242424242424242424242424242424242424242424242424242\n' > seed.txt
printf '4343434343434343434343434343434343434343434343434343434343434343\n' > seed2.txt
q a keys new boss --seed-file ../seed.txt
q a keys new agent --seed-file ../seed2.txt
BOSS=$(cd a && "$cancho" vcs keys list --output json | sed -n 's/.*"key": "\([0-9a-f]*\)".*/\1/p' | sed -n 1p)
AGENT=$(cd a && "$cancho" vcs keys list --output json | sed -n 's/.*"key": "\([0-9a-f]*\)".*/\1/p' | sed -n 2p)

sv "S1 no budgeters" budget allow --list
sv "S1 the key is not listed" budget set branch main --unit tokens --limit 1000 --key boss --time 1000
sv "S1 allow" budget allow "$BOSS"
sv "S1 allow twice" budget allow "$BOSS"
sv "S1 the other key is not listed" budget set branch main --unit tokens --limit 1000 --key agent --time 1000
sv "S1 set" budget set branch main --unit tokens --limit 1000 --key boss --time 1000
sv "S1 show, nothing spent" budget show branch main

printf 'two\n' > a/f.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt second --usage-input 100 --usage-output 50
printf 'three\n' > a/f.txt
q a record --all --time 300 --author "$AUTH" --intent-prompt third --usage-input 10 --usage-output 5 --usage-calls 3
printf 'four\n' > a/f.txt
q a record --all --time 400 --author "$AUTH" --intent-prompt fourth
sv "S2 tokens over three changes" budget show branch main

sv "S3 calls" budget set branch main --unit calls --limit 10 --key boss --time 1000
sv "S3 calls spent" budget show branch main
printf 'five\n' > a/f.txt
q a record --all --time 500 --author "$AUTH" --intent-prompt fifth --usage-cost 0.50 --usage-prices eur
printf 'six\n' > a/f.txt
q a record --all --time 600 --author "$AUTH" --intent-prompt sixth --usage-cost 1.75 --usage-prices eur
printf 'seven\n' > a/f.txt
q a record --all --time 700 --author "$AUTH" --intent-prompt seventh --usage-cost 2.25 --usage-prices usd
sv "S3 cost in eur" budget set branch main --unit cost:eur --limit 2.25 --key boss --time 1000
sv "S3 cost in eur spent: the usd one is skipped, the others are unrecorded" budget show branch main
sv "S3 cost in usd" budget set branch main --unit cost:usd --limit 9.9 --key boss --time 1000
sv "S3 cost in usd spent" budget show branch main

sv "S6 no scope" budget set --unit tokens --limit 1 --key boss --time 1000
sv "S6 a unit that is none" budget set branch main --unit bananas --limit 1 --key boss --time 1000
sv "S6 a limit that is not a number" budget set branch main --unit tokens --limit 1.5 --key boss --time 1000
sv "S6 a limit that is too long" budget set branch main --unit tokens --limit 1234567890123456789 --key boss --time 1000
sv "S6 a table with a space" budget set branch main --unit 'cost:a b' --limit 1 --key boss --time 1000
sv "S6 no such key" budget set branch main --unit tokens --limit 1 --key ghost --time 1000
sv "S6 no such branch" budget set branch nope --unit tokens --limit 1 --key boss --time 1000
sv "S6 an issue that is not an id" budget set issue abc --unit tokens --limit 1 --key boss --time 1000
sv "S6 an issue that does not exist" budget set issue 0000000000000000000000000000000000000000000000000000000000000000 --unit tokens --limit 1 --key boss --time 1000
sv "S6 show with no budget" budget show branch other
sv "S6 an action that is none" budget frobnicate
sv "S6 a key that is not a key" budget allow nothex

sv "S5 list" budget list
sv "S5 clear by a key that is not listed" budget clear branch main --key agent --time 1000
sv "S5 clear" budget clear branch main --key boss --time 1000
sv "S5 list, none" budget list
sv "S5 clear again" budget clear branch main --key boss --time 1000

# S4 an issue's budget: the changes that name it by its id or a prefix of it, on any branch, and every attempt, once; one that names another issue is not counted.
(cd a && "$cancho" vcs issue open --title "spend" --time 800 --output json > ../open.txt)
ID=$(sed -n 's/.*"id": "\([0-9a-f]*\)".*/\1/p' open.txt | head -1)
SHORT=$(printf '%s' "$ID" | cut -c1-12)
printf 'eight\n' > a/f.txt
q a record --all --time 900 --author "$AUTH" --intent-prompt eighth --intent-issue "$ID" --usage-input 100 --usage-output 40
printf 'nine\n' > a/f.txt
q a record --all --time 1000 --author "$AUTH" --intent-prompt ninth --intent-issue "$SHORT" --usage-input 20
printf 'ten\n' > a/f.txt
q a record --all --time 1100 --author "$AUTH" --intent-prompt tenth --intent-issue other-work --usage-input 5000
printf 'eleven\n' > a/f.txt
q a record --all --time 1200 --author "$AUTH" --intent-prompt eleventh --intent-issue "$ID"
printf 'twelve\n' > a/f.txt
q a record --attempt fix-spend --all --time 1300 --author "$AUTH" --intent-prompt attempt --intent-issue "$ID" --usage-input 7 --usage-calls 2
sv "S4 an issue budget in tokens" budget set issue "$ID" --unit tokens --limit 500 --key boss --time 1400
sv "S4 spent: 140 and 20 and 7 are counted, 5000 is another issue's, the change without usage is unrecorded" budget show issue "$ID"
sv "S4 the same issue in calls" budget set issue "$ID" --unit calls --limit 5 --key boss --time 1500
sv "S4 calls: only the attempt says" budget show issue "$ID"
sv "S5 a raise keeps what was spent before it" budget set issue "$ID" --unit calls --limit 6 --key boss --time 1600
sv "S5 shown after the raise" budget show issue "$ID"
sv "S5 list: one record to a scope" budget list

# S7 decimal addition, exactly: a carry, 32 bytes, and past it.
(cd a && "$cancho" vcs issue open --title "decimals" --time 1700 --output json > ../open2.txt)
ID2=$(sed -n 's/.*"id": "\([0-9a-f]*\)".*/\1/p' open2.txt | head -1)
n=1800
for cost in 0.99 0.01 9999999999999999999999999999.99; do
  n=$((n + 100))
  printf 'cost %s\n' "$cost" > a/f.txt
  q a record --all --time $n --author "$AUTH" --intent-prompt "c$n" --intent-issue "$ID2" --usage-cost "$cost" --usage-prices eur
done
sv "S7 a limit in eur" budget set issue "$ID2" --unit cost:eur --limit 99999999999999999999999999999.99 --key boss --time 2200
sv "S7 a carry, and 32 bytes" budget show issue "$ID2"
q a budget clear issue "$ID2" --key boss --time 2300
n=$((n + 100))
printf 'cost big\n' > a/f.txt
q a record --all --time $n --author "$AUTH" --intent-prompt big --intent-issue "$ID2" --usage-cost 99999999999999999999999999999 --usage-prices eur
q a budget set issue "$ID2" --unit cost:eur --limit 5 --key boss --time 2400
sv "S7 past 32 bytes is refused, not rounded" budget show issue "$ID2"

# S8 verify reads every budget: sound while its key is a budgeter, a problem when the key is not.
sv "S8 verify with budgets" verify
mv a/.cancho/vcs/budgeters budgeters.saved
sv "S8 verify when the key is no budgeter" verify
mv budgeters.saved a/.cancho/vcs/budgeters
sv "S8 verify again" verify
