# vcs_proposal_review.sh -- reviews and reviewers of a proposal (#895, docs/vcs-cli.md section 25, slice 3): `proposal review`, `proposal require --reviewer`, `review-open` (a blocking item newer than the decision),
# `review-required` (a branch with reviewers wants a signed review of one of them, written since the last update), stale reviews after an update. Every time is given, so every id is the same on every machine.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the commands print.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_proposal_review"
mkdir -p "$2/vcs_proposal_review"
cd "$2/vcs_proposal_review" || exit 1
set -f
AUTH='Ada <ada@example.com>'
PUB=2152f8d19b791d24453242e15f2eab6cb7cffa7b6a5ed30097960e069881db12
printf '4242424242424242424242424242424242424242424242424242424242424242\n' > seed1.txt
printf '2323232323232323232323232323232323232323232323232323232323232323\n' > seed2.txt

# pv DIR LABEL ARGS...: `cancho vcs ARGS` run in DIR, printed with its exit status.
pv() {
  dir=$1
  label=$2
  shift 2
  echo "== $label"
  (cd "$dir" && "$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  cat out.txt
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }
tip() { (cd "$1" && "$cancho" vcs log "$2" --limit 1 --output json | sed -n 's/.*"change": "\([0-9a-f]\{64\}\)".*/\1/p' | head -1); }
opened() {
  dir=$1
  shift
  (cd "$dir" && "$cancho" vcs proposal open "$@" --output json | sed -n 's/.*"id": "\([0-9a-f]*\)".*/\1/p')
}
mkdir a
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
q a keys new agent --seed-file ../seed1.txt
q a keys new other --seed-file ../seed2.txt
OTHER=$(cd a && "$cancho" vcs keys list --output json | sed -n 's/.*"key": "\([0-9a-f]\{64\}\)".*/\1/p' | grep -v "$PUB" | head -1)
q a branch create t
q a switch work --create
printf 'two\n' > a/f.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt work
q a switch main --discard
q a switch x --create
printf 'x\n' > a/x.txt
q a record --all --time 210 --author "$AUTH" --intent-prompt x
q a switch main --discard
q a switch y --create
printf 'y\n' > a/y.txt
q a record --all --time 220 --author "$AUTH" --intent-prompt y
q a switch main --discard
q a proposal require main --approver "$PUB"
q a proposal require t --approver "$PUB"

P1=$(opened a --target main --head work --time 300)
# R1: reviews.
pv a "R1 no text" proposal review "$P1" --time 310
pv a "R1 a severity that is none" proposal review "$P1" --text 'looks odd' --severity maybe --time 310
pv a "R1 a note" proposal review "$P1" --text 'consider a shorter name' --time 311
pv a "R1 the sealed review of a key that is not there" proposal review "$P1" --text 'x' --key nobody --time 312
pv a "R1 a signed note" proposal review "$P1" --text 'reads well' --key agent --time 313
pv a "R1 show" proposal show "$P1"

# R2: a blocking item newer than the decision stops the merge.
pv a "R2 accepted" proposal decide "$P1" --decision accepted --key agent --time 320
pv a "R2 a blocking item, with a path and a declaration" proposal review "$P1" --text 'this drops a case' --severity blocking --path f.txt --decl main --time 330
pv a "R2 merge" proposal merge "$P1"
pv a "R2 next" proposal show "$P1"
pv a "R2 decide again after it" proposal decide "$P1" --decision accepted --key agent --time 340
echo "== R2 blocking now: $(cd a && "$cancho" vcs proposal show "$P1" --output json | sed -n 's/.*"blocking": \([0-9]*\).*/\1/p')"

# R3: a branch with reviewers.
pv a "R3 not a key" proposal require main --reviewer nothex
pv a "R3 a reviewer" proposal require main --reviewer "$OTHER"
pv a "R3 merge: no review of a reviewer yet" proposal merge "$P1"
pv a "R3 a review of a key that is not a reviewer" proposal review "$P1" --text 'fine' --key agent --time 350
pv a "R3 merge: still none" proposal merge "$P1"
pv a "R3 an unsigned review" proposal review "$P1" --text 'fine by me' --time 351
pv a "R3 merge: still none" proposal merge "$P1"
pv a "R3 a signed review of a reviewer" proposal review "$P1" --text 'fine' --key other --time 360
pv a "R3 merge" proposal merge "$P1"
pv a "R3 a review of a merged proposal" proposal review "$P1" --text 'late' --time 370
echo "== R3 main is at work: $([ "$(tip a main)" = "$(tip a work)" ] && echo yes || echo no)"

# R4: an update makes the reviews stale.
q a proposal require t --reviewer "$OTHER"
P2=$(opened a --target t --head x --time 400)
q a proposal review "$P2" --text 'fine' --key other --time 410
q a proposal decide "$P2" --decision accepted --key agent --time 420
q a proposal update "$P2" --head y --time 430
pv a "R4 show after the update" proposal show "$P2"
q a proposal decide "$P2" --decision accepted --key agent --time 440
pv a "R4 merge: the review was of the old head" proposal merge "$P2"
q a proposal review "$P2" --text 'fine again' --key other --time 450
pv a "R4 merge" proposal merge "$P2"
pv a "R4 the reviewers" proposal require t
pv a "R4 clear" proposal require t --clear
pv a "R4 verify" verify
