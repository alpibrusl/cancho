# vcs_issue_status.sh -- `issue status` (#896 slice 2, docs/vcs-cli.md section 26.3): what an issue's proof says at the head, read from the attestations along the first parents; nothing is run.
# S1 open (nothing holds), one predicate holds, done; S2 a change after the proof makes it stale, and done again with `since` at the oldest change of the run; S3 `--change`, `--depth`; S4 a signed predicate;
# S5 amend (a proof that does not hold, none), withdrawn; S6 the refusals. Every time is given, so every id is the same on every machine. $1 is the compiler, $2 a scratch directory; run from the root.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_issue_status"
mkdir -p "$2/vcs_issue_status"
cd "$2/vcs_issue_status" || exit 1
set -f
AUTH='Ada <ada@example.com>'

sv() {
  label=$1
  shift
  echo "== $label"
  (cd a && "$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  grep -v '"record"\|"proof": "' out.txt
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }

mkdir a
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
printf '4242424242424242424242424242424242424242424242424242424242424242\n' > seed.txt
q a keys new agent --seed-file ../seed.txt
PUB=$(cd a && "$cancho" vcs keys list --output json | sed -n 's/.*"key": "\([0-9a-f]*\)".*/\1/p' | head -1)
printf 'two\n' > a/f.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt second
(cd a && "$cancho" vcs issue open --title "both pass" --proof "gate test-a" --proof "gate test-b" --time 300 --output json > ../open.txt)
ID=$(sed -n 's/.*"id": "\([0-9a-f]*\)".*/\1/p' open.txt | head -1)

sv "S1 nothing holds" issue status "$ID"
q a attest --gate test-a --status 0 --time 310
sv "S1 one holds" issue status "$ID"
q a attest --gate test-b --status 1 --time 320
sv "S1 one failed, one passed" issue status "$ID"
q a attest --gate test-b --status 0 --time 330
sv "S1 both" issue status "$ID"

printf 'three\n' > a/f.txt
q a record --all --time 400 --author "$AUTH" --intent-prompt third
sv "S2 a change after the proof" issue status "$ID"
q a attest --gate test-a --status 0 --time 410
q a attest --gate test-b --status 0 --time 420
sv "S2 proved again at the new head" issue status "$ID"

sv "S3 the earlier change" issue status "$ID" --change HEAD~1
sv "S3 the first change" issue status "$ID" --change HEAD~2
sv "S3 depth 1 at the head" issue status "$ID" --depth 1
sv "S3 the branch" issue status "$ID" --branch main --depth 1
printf 'four\n' > a/f.txt
q a record --all --time 500 --author "$AUTH" --intent-prompt fourth
sv "S3 stale, within depth" issue status "$ID" --depth 2
sv "S3 stale, past depth" issue status "$ID" --depth 1

(cd a && "$cancho" vcs issue open --title "signed" --proof "gate test-k $PUB" --time 600 --output json > ../open2.txt)
ID2=$(sed -n 's/.*"id": "\([0-9a-f]*\)".*/\1/p' open2.txt | head -1)
q a attest --gate test-k --status 0 --time 610
sv "S4 passed but not signed" issue status "$ID2"
q a attest --gate test-k --status 0 --key agent --time 620
sv "S4 signed" issue status "$ID2"

q a issue amend "$ID" --proof "gate test-c" --time 700
sv "S5 a proof that does not hold" issue status "$ID"
q a issue amend "$ID" --time 710
sv "S5 no proof" issue status "$ID"
q a issue withdraw "$ID" --reason "a duplicate" --time 720
sv "S5 withdrawn" issue status "$ID"

sv "S6 a depth that is none" issue status "$ID2" --depth 0
sv "S6 a revision that is none" issue status "$ID2" --change nothere
sv "S6 an id that is not there" issue status 0000000000000000000000000000000000000000000000000000000000000000

# S7: the list, each issue with its state at the head.
(cd a && "$cancho" vcs issue open --title "no proof yet" --time 800 --output json > ../open3.txt)
(cd a && "$cancho" vcs issue open --title "never proved" --proof "gate test-z" --time 810 --output json > ../open4.txt)
sv "S7 list" issue list
sv "S7 list --done" issue list --done
sv "S7 list --open" issue list --open
sv "S7 list at an earlier change" issue list --change HEAD~2 --done
sv "S7 list with a depth of 1" issue list --depth 1 --done
sv "S7 --open and --done" issue list --open --done
sv "S7 list on a branch" issue list --branch main --done
sv "S7 a revision that is none" issue list --branch nothere
