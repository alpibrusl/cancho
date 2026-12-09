# vcs_proposal_merge.sh -- the approvers of a branch and `proposal merge` (#895, docs/vcs-cli.md section 25, slice 2): a branch with approvers moves only through `proposal merge`.
# M1 `proposal require`; M2 every command that moves a branch is refused `proposal-required` (record, replay, branch delete, pull, push) and the branch stays; M3 `proposal merge`: no decision,
# a decision by a key that is not an approver, an acceptance; M4 a merged proposal is closed; M5 the base moved, a head that does not descend from the base; M6 the target's gate; M7 a second signer
# (`distinct`); M8 a race of two merges of one proposal, five rounds. Every time is given, so every id is the same on every machine.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the commands print.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_proposal_merge"
mkdir -p "$2/vcs_proposal_merge"
cd "$2/vcs_proposal_merge" || exit 1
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
BASE=$(tip a main)
q a switch work --create
printf 'two\n' > a/f.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt work
WORK=$(tip a work)
q a switch main --discard
q a switch x --create
printf 'x\n' > a/x.txt
q a record --all --time 210 --author "$AUTH" --intent-prompt x
q a switch main --discard
q a switch y --create
printf 'y\n' > a/y.txt
q a record --all --time 220 --author "$AUTH" --intent-prompt y
q a switch main --discard

pv a "M1 no approvers yet" proposal require main
pv a "M1 an approver" proposal require main --approver "$PUB"
pv a "M1 the same again" proposal require main --approver "$PUB"
pv a "M1 not a key" proposal require main --approver nothex
pv a "M1 not a plain branch name" proposal require 'a/b'
pv a "M1 no such branch" proposal require nobranch

# M2: every command that moves a branch.
printf 'three\n' > a/f.txt
pv a "M2 record" record --all --time 230 --author "$AUTH" --intent-prompt three
q a restore .
q a switch work --discard
pv a "M2 branch delete" branch delete main --expect "$BASE"
pv a "M2 replay onto it" replay x --onto main --time 240
echo "== M2 the branch did not move: $([ "$(tip a main)" = "$BASE" ] && echo yes || echo no)"
mkdir c
printf 'one\n' > c/f.txt
q c init
q c record --all --time 100 --author "$AUTH" --intent-prompt base
q c branch create work
q c proposal require work --approver "$PUB"
pv c "M2 pull onto it" pull ../a work --time 250
pv a "M2 push onto it" push ../c work --time 260
echo "== M2 the branch of c did not move: $([ "$(tip c work)" = "$BASE" ] && echo yes || echo no)"

# M3: a merge.
P1=$(opened a --target main --head work --time 300)
pv a "M3 no decision" proposal merge "$P1"
pv a "M3 a decision of a key that is not an approver" proposal decide "$P1" --decision accepted --key other --time 400
pv a "M3 still no approver has decided" proposal merge "$P1"
pv a "M3 an approver refuses to accept yet" proposal decide "$P1" --decision changes-requested --key agent --time 410
pv a "M3 merge" proposal merge "$P1"
pv a "M3 an acceptance" proposal decide "$P1" --decision accepted --key agent --time 420
pv a "M3 merge --expect of another change" proposal merge "$P1" --expect "$WORK"
pv a "M3 merge" proposal merge "$P1" --expect "$BASE"
echo "== M3 main is at the head: $([ "$(tip a main)" = "$WORK" ] && echo yes || echo no)"
pv a "M3 show" proposal show "$P1"

# M4: merged is closed.
pv a "M4 merge again" proposal merge "$P1"
pv a "M4 update" proposal update "$P1" --head x --time 430
pv a "M4 decide" proposal decide "$P1" --decision accepted --key agent --time 430
pv a "M4 list --open" proposal list --open

# M5: the base moved (main is at the work change now), and a head that does not descend from it.
P2=$(opened a --target main --head x --time 500)
pv a "M5 accepted" proposal decide "$P2" --decision accepted --key agent --time 510
pv a "M5 x does not descend from main" proposal merge "$P2"
newbranch() {
  q a switch main --discard
  q a switch "$1" --create --discard
  printf '%s\n' "$1" > "a/$1.txt"
  q a record --all --time "$2" --author "$AUTH" --intent-prompt "$1"
  q a switch main --discard
}
newbranch z1 600
newbranch z2 610
P3=$(opened a --target main --head z1 --time 620)
P4=$(opened a --target main --head z2 --time 630)
q a proposal decide "$P3" --decision accepted --key agent --time 640
q a proposal decide "$P4" --decision accepted --key agent --time 650
pv a "M5 the first of two merges" proposal merge "$P3"
pv a "M5 the second: the base moved" proposal merge "$P4"
echo "== M5 main is at z1: $([ "$(tip a main)" = "$(tip a z1)" ] && echo yes || echo no)"

# M6: the target's gate: the head needs a passing attestation of it.
newbranch z3 700
q a gate set main --exec /bin/sh --arg -c --arg true --name tests
P5=$(opened a --target main --head z3 --time 710)
q a proposal decide "$P5" --decision accepted --key agent --time 720
pv a "M6 the gate has not passed on the head" proposal merge "$P5"
q a gate run main --change "$(tip a z3)" --time 730
pv a "M6 after it did" proposal merge "$P5"
q a gate clear main

# M7: a second signer. The head is signed by `agent`, so `agent` may not approve it.
newbranch z4 800
q a keys sign "$(tip a z4)" --key agent --time 810
q a proposal require main --distinct
P6=$(opened a --target main --head z4 --time 820)
pv a "M7 the signer of the head approves" proposal decide "$P6" --decision accepted --key agent --time 830
q a proposal require main --approver "$OTHER"
# The decision names the attestation it saw (`seen`), whose id differs from one build of the compiler to another: the record id is not printed.
echo "== M7 another approver"
(cd a && "$cancho" vcs proposal decide "$P6" --decision accepted --key other --time 840 --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
grep -v '"record"' out.txt
pv a "M7 merge" proposal merge "$P6"
pv a "M7 the approvers" proposal require main

# M8: two merges of one proposal at once; five rounds. Exactly one moves the branch.
newbranch z5 900
r=1
while [ "$r" -le 5 ]; do
  q a branch create "t$r"
  q a proposal require "t$r" --approver "$PUB"
  PR=$(opened a --target "t$r" --head z5 --time $((910 + r)))
  q a proposal decide "$PR" --decision accepted --key agent --time $((920 + r))
  here=$(pwd)
  (cd a && "$cancho" vcs proposal merge "$PR" --output json > "$here/race1.txt" 2>&1 &
   "$cancho" vcs proposal merge "$PR" --output json > "$here/race2.txt" 2>&1; wait)
  ok=$(cat race1.txt race2.txt | grep -c '"ok": true')
  no=$(cat race1.txt race2.txt | grep -c '"ok": false')
  echo "== M8 round $r: merged $ok, refused $no, branch at the head: $([ "$(tip a "t$r")" = "$(tip a z5)" ] && echo yes || echo no)"
  r=$((r + 1))
done
echo "== M9 verify"
(cd a && "$cancho" vcs verify --output json | grep -E '"(ok|sound)"')
