# vcs_log_sum.sh -- `log --sum` (#998, docs/vcs-cli.md section 19): the usage of the changes `log` selects, summed. L1 a branch with a change that has no usage and two price tables; L2 filtered by session;
# L3 by issue; L4 by author; L5 a selection that matches nothing; L7 a cost sum that would pass 32 bytes is left out and counted in `over`;
# L8 17 price tables: the 17th is `unreadable`; L9 `log` without `--sum` is unchanged; L10 `--sum` in a repository with no change.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_log_sum"
mkdir -p "$2/vcs_log_sum"
cd "$2/vcs_log_sum" || exit 1
set -f
AUTH='Ada <ada@example.com>'
OTHER='Bo <bo@example.com>'

vin() {
  label=$1
  shift
  echo "== $label"
  ("$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  grep -v '^    "[0-9a-f]\{64\}"' ../out.txt
}
q() { ("$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $*"; cat ../quiet.txt; }; }

mkdir r
cd r || exit 1
printf '0\n' > f.txt
q init
vin "L10 no change yet" log --sum
q record --all --time 100 --author "$AUTH" --intent-prompt base
n=1
rec() {
  n=$((n + 1))
  printf '%s\n' "$n" > f.txt
  who=$1
  shift
  q record --all --time $((100 + n)) --author "$who" "$@"
}
rec "$AUTH" --intent-prompt a1 --intent-session s1 --intent-issue 1234abcd --usage-input 100 --usage-output 50 --usage-calls 2 --usage-cost 0.10 --usage-prices t1
rec "$AUTH" --intent-prompt a2 --intent-session s1 --intent-issue 1234abcd --usage-input 200 --usage-output 25 --usage-calls 3 --usage-cost 0.95 --usage-prices t1
rec "$OTHER" --intent-prompt b1 --intent-session s2 --intent-issue 99990000 --usage-input 7 --usage-calls 1 --usage-cost 5 --usage-prices t2
rec "$OTHER" --intent-prompt b2 --intent-session s2
rec "$OTHER" --intent-prompt b3 --intent-session s2 --usage-calls 4
vin "L1 the branch" log --sum
vin "L2 one session" log --sum --session s1
vin "L3 an issue" log --sum --issue 1234abcd
vin "L4 one author" log --sum --author Bo
vin "L5 nothing matches" log --sum --session none
vin "L9 log without --sum" log --limit 1

echo "== L11 --sum as the last word, no --output"
"$cancho" vcs log --sum | head -3
cd ..
mkdir r2
cd r2 || exit 1
printf '0\n' > f.txt
q init
q record --all --time 100 --author "$AUTH" --intent-prompt base
n=1
rec "$AUTH" --intent-prompt big1 --usage-cost 99999999999999999999999999999.99 --usage-prices t3
rec "$AUTH" --intent-prompt big2 --usage-cost 99999999999999999999999999999.99 --usage-prices t3
rec "$AUTH" --intent-prompt other --usage-cost 1 --usage-prices t4
vin "L7 a cost sum that would pass 32 bytes is left out and counted in over" log --sum
cd ..
mkdir r3
cd r3 || exit 1
printf '0\n' > f.txt
q init
q record --all --time 100 --author "$AUTH" --intent-prompt base
n=1
i=1
while [ $i -le 17 ]; do
  rec "$AUTH" --intent-prompt "t$i" --usage-cost 1 --usage-prices "p$(printf %02d $i)"
  i=$((i + 1))
done
vin "L8 17 price tables: the 17th is unreadable" log --sum
