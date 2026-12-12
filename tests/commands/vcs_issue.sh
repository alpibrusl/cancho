# vcs_issue.sh -- the issues of `cancho vcs` (#896, docs/vcs-cli.md section 26, slice 1): `issue open|amend|withdraw|show|list`, the proof's predicates, and what `verify` says of a chain.
# I1 open; I2 the refusals of `open` (no title, a proof line that is no predicate, too many, a source that cannot be written, an unknown key); I3 `show` and `list`; I4 `amend` replaces the whole proof and the earlier
# one stays in the chain; I5 a signed record; I6 `withdraw` closes the issue and a record after it is refused; I7 the other refusals; I8 `verify` counts the records and finds a record that is not its id.
# Every time is given, so every id is the same on every machine. $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_issue"
mkdir -p "$2/vcs_issue"
cd "$2/vcs_issue" || exit 1
set -f
AUTH='Ada <ada@example.com>'
KEY=2152f8d19b791d24453242e15f2eab6cb7cffa7b6a5ed30097960e069881db12

# iv LABEL ARGS...: `cancho vcs ARGS` run in a, printed with its exit status.
iv() {
  label=$1
  shift
  echo "== $label"
  (cd a && "$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  cat out.txt
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }

mkdir a
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
printf '4242424242424242424242424242424242424242424242424242424242424242\n' > seed.txt
q a keys new agent --seed-file ../seed.txt

iv "I1 open" issue open --title "f.txt says two" --body "the file must say two" --proof "gate test-f" --proof "gate check $KEY" --source gh:alpibrusl/cancho#1 --time 300
ID=$(sed -n 's/.*"id": "\([0-9a-f]*\)".*/\1/p' a/../out.txt | head -1)
iv "I1 open without a proof" issue open --title "later" --time 301
iv "I2 no title" issue open --time 302
iv "I2 a line that is no predicate" issue open --title t --proof "run make" --time 303
iv "I2 a predicate with a name that cannot be" issue open --title t --proof "gate a b c" --time 304
iv "I2 a key that is not 64 digits" issue open --title t --proof "gate check abc" --time 305
iv "I2 a source that cannot be written" issue open --title t --source 'a b' --time 306
iv "I2 a key that is not there" issue open --title t --key nobody --time 307

iv "I3 show" issue show "$ID"
iv "I3 list" issue list
iv "I4 amend" issue amend "$ID" --proof "gate test-g" --time 400
iv "I4 show after amend" issue show "$ID"
iv "I4 amend to nothing" issue amend "$ID" --time 401
iv "I4 amend with a bad line" issue amend "$ID" --proof "gate" --time 402
iv "I5 amend signed" issue amend "$ID" --proof "gate check" --key agent --time 500
iv "I6 withdraw without a reason" issue withdraw "$ID" --time 601
iv "I6 withdraw" issue withdraw "$ID" --reason "a duplicate" --time 600
iv "I6 amend after withdraw" issue amend "$ID" --proof "gate check" --time 602
iv "I6 show a withdrawn issue" issue show "$ID"
iv "I6 list --open" issue list --open
iv "I7 an id that is not an id" issue show nothing
iv "I7 an id that is not there" issue show 0000000000000000000000000000000000000000000000000000000000000000
iv "I7 no action" issue
iv "I7 an action that is none" issue close "$ID"
printf 'two\n' > a/f.txt
q a record --all --time 700 --author "$AUTH" --intent-prompt "for the issue" --intent-issue "$ID"
printf 'three\n' > a/f.txt
q a record --all --time 701 --author "$AUTH" --intent-prompt "for an outside one" --intent-issue 7
short=$(printf '%s' "$ID" | cut -c1-8)
echo "== I9 log --issue by the whole id, by a prefix, by free text, by a prefix that is too short"
for want in "$ID" "$short" 7 "$(printf '%s' "$ID" | cut -c1-3)"; do
  (cd a && "$cancho" vcs log --issue "$want" --output json | grep -E '"prompt"' | sort -u; echo "-- $(printf '%s' "$want" | cut -c1-8)")
done
echo "== I8 verify"
(cd a && "$cancho" vcs verify --output json | grep -E '"(issue|ok|sound)"')
file=$(cd a && find .cancho/vcs -type f -path '*issue*' ! -path '*refs*' | head -1)
chmod u+w "a/$file"
printf 'x' >> "a/$file"
echo "== I8 verify after a record is changed"
(cd a && "$cancho" vcs verify --output json | grep -E '"(tag|ok)"' | sort -u)
