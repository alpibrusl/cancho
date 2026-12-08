# vcs_share.sh -- the path remote of `cancho vcs` (#893, docs/vcs-cli.md section 23): `push PATH BRANCH [--expect ID]` and `pull PATH BRANCH` between two stores.
# S1 push to an empty repository (copies, then `verify` on both ends); S2 push again (nothing to copy); S3 a second change, pushed with the right `--expect` and with a wrong one
# (ref-moved); S4 a remote that has its own change (remote-diverged); S5 pull into a new repository (the branch is stale until `restore .`); S6 the refusals; S7 an interrupted
# push (the ref's lock held: ref-moved, the objects already there, `verify` ok, then the push goes through); S8 the race: two pushers to one ref at the same time, five rounds,
# exactly one wins each time and the other is refused with ref-moved.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the commands print.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_share"
mkdir -p "$2/vcs_share"
cd "$2/vcs_share" || exit 1
set -f
AUTH='Ada <ada@example.com>'

# in DIR LABEL ARGS...: `cancho vcs ARGS` run in DIR, printed with its exit status.
vin() {
  dir=$1
  label=$2
  shift 2
  echo "== $label"
  (cd "$dir" && "$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  sed 's#"lock": ".*/vcs_share/#"lock": "<scratch>/#' out.txt
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }
head_of() { (cd "$1" && "$cancho" vcs log --limit 1 --output json | sed -n 's/.*"change": "\([0-9a-f]\{64\}\)".*/\1/p' | head -1); }

mkdir a b
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
q b init
BASE=$(head_of a)

vin a "S1 push to an empty repository" push ../b main --expect absent --time 110
vin b "S1 verify the remote" verify
vin a "S2 push again" push ../b main --time 120
printf 'two\n' > a/f.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt second
vin a "S3 push with a wrong --expect" push ../b main --expect 0000000000000000000000000000000000000000000000000000000000000000 --time 210
vin a "S3 push with the right --expect" push ../b main --expect "$BASE" --time 220
vin b "S3 log of the remote" log --limit 5
vin b "S3 verify the remote" verify

# S4: the remote has a change of its own on top of the base.
mkdir d
q d init
(cd a && "$cancho" vcs push ../d main --time 230 > /dev/null 2>&1)
printf 'theirs\n' > d/g.txt
q d record --all --time 300 --author "$AUTH" --intent-prompt theirs
printf 'three\n' > a/f.txt
q a record --all --time 310 --author "$AUTH" --intent-prompt third
vin a "S4 push to a remote that has diverged" push ../d main --time 320

# S5: pull into a new repository.
mkdir c
q c init
vin c "S5 pull into a new repository" pull ../a main --time 400
vin c "S5 status before restore" status
q c restore .
vin c "S5 status after restore" status
vin c "S5 pull again" pull ../a main --time 410
vin c "S5 verify" verify

# S6: refusals.
vin a "S6 no such repository" push ../nowhere main
mkdir plain
vin a "S6 not a cancho repository" push ../plain main
vin a "S6 no such local branch" push ../b feature
vin c "S6 no such remote branch" pull ../a feature
vin a "S6 bad branch name" push ../b 'bad name'
vin a "S6 missing branch" push ../b
vin c "S6 pull takes no --expect" pull ../a main --expect absent
vin a "S6 bad --expect" push ../b main --expect nonsense

# S7: an interrupted push: the ref is locked, the objects are copied, the ref does not move.
mkdir e
q e init
printf 'x\n' > a/h.txt
q a record --all --time 500 --author "$AUTH" --intent-prompt fourth
: > e/.cancho/vcs/refs/heads/main.lock
vin a "S7 push while the remote ref is locked" push ../e main --time 510
vin e "S7 verify (objects copied, ref not moved)" verify
rm -f e/.cancho/vcs/refs/heads/main.lock
vin a "S7 the push goes through" push ../e main --time 520
vin e "S7 verify" verify

# S8: the race. Two pushers, each one change on top of the same base, to one ref at the same time.
for round in 1 2 3 4 5; do
  mkdir r$round p$round q$round
  q r$round init
  (cd a && "$cancho" vcs push ../r$round main --time 600 > /dev/null 2>&1)
  X=$(head_of r$round)
  for who in p q; do
    q $who$round init
    (cd $who$round && "$cancho" vcs pull ../r$round main --time 610 > /dev/null 2>&1 && "$cancho" vcs restore . > /dev/null 2>&1)
    printf '%s %s\n' "$who" "$round" > $who$round/mine.txt
    q $who$round record --all --time 700 --author "$AUTH" --intent-prompt "$who"
  done
  (cd p$round && "$cancho" vcs push ../r$round main --expect "$X" --time 710 > ../pout$round.txt 2>&1; echo $? > ../pcode$round.txt) &
  (cd q$round && "$cancho" vcs push ../r$round main --expect "$X" --time 710 > ../qout$round.txt 2>&1; echo $? > ../qcode$round.txt) &
  wait
  wins=0
  refused=0
  for who in p q; do
    code=$(cat ${who}code$round.txt)
    if [ "$code" = 0 ]; then wins=$((wins + 1)); fi
    if [ "$code" = 1 ] && grep -q '"tag": "ref-moved"' ${who}out$round.txt; then refused=$((refused + 1)); fi
  done
  winner=$(head_of r$round)
  ok=no
  [ "$winner" = "$(head_of p$round)" ] && ok=p
  [ "$winner" = "$(head_of q$round)" ] && ok=q
  echo "round $round: winners=$wins refused=$refused remote_is_a_pusher=$([ $ok = no ] && echo no || echo yes)"
  (cd r$round && "$cancho" vcs verify --output json | grep -c '"sound": true' | sed 's/^/round '$round' verify sound=/')
done
