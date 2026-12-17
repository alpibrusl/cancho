# vcs_via.sh -- `push --via COMMAND BRANCH` and `pull --via COMMAND BRANCH` (#893 slice S3a, docs/vcs-http.md section 7.2): the moves of `vcs_share`, with a store behind `vcs serve --stdio` and a
# command run for each request instead of a path.
# V1 push to an empty repository (and the requests it took); V2 push again; V3 a second change, with a wrong and then the right --expect; V4 a remote with a change of its own (remote-diverged);
# V5 pull into a new repository (the files follow the branch); V6 the refusals; V7 a pull that finds the working copy with edits; V8 a pull into a branch that has changes the remote lacks;
# V9 a push of a branch the remote does not have, whose history the remote holds up to a point (what is sent).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the commands print.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_via"
mkdir -p "$2/vcs_via"
cd "$2/vcs_via" || exit 1
base=$(pwd)
set -f
AUTH='Ada <ada@example.com>'

# A via for each remote: a script that counts the requests and serves the repository it names. The child's environment is PATH only, so the paths are written into it.
mkvia() {
  name=$1
  printf '#!/bin/sh\necho x >> %s/%s.count\nexec %s vcs serve --stdio --repo %s/%s --time 1000\n' "$base" "$name" "$cancho" "$base" "$name" > "$base/via_$name.sh"
  : > "$base/$name.count"
}
via() { echo "/bin/sh $base/via_$1.sh"; }
requests() { wc -l < "$base/$1.count" | tr -d ' '; : > "$base/$1.count"; }

vin() {
  dir=$1
  label=$2
  shift 2
  echo "== $label"
  (cd "$dir" && "$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  sed "s#$base#<scratch>#g" out.txt
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }
head_of() { (cd "$1" && "$cancho" vcs log --limit 1 --output json | sed -n 's/.*"change": "\([0-9a-f]\{64\}\)".*/\1/p' | head -1); }

mkdir a b d c e f g
for n in b d c e f g; do mkvia $n; done
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
for n in b d c e f g; do q $n init; done
BASE=$(head_of a)

vin a "V1 push to an empty repository" push --via "$(via b)" main --expect absent --time 110
echo "requests: $(requests b)"
vin b "V1 verify the remote" verify
vin a "V2 push again" push --via "$(via b)" main --time 120
echo "requests: $(requests b)"
printf 'two\n' > a/f.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt second
vin a "V3 push with a wrong --expect" push --via "$(via b)" main --expect 0000000000000000000000000000000000000000000000000000000000000000 --time 210
vin a "V3 push with the right --expect" push --via "$(via b)" main --expect "$BASE" --time 220
echo "requests: $(requests b)"
vin b "V3 log of the remote" log --limit 5
vin b "V3 verify the remote" verify

# V4: the remote has a change of its own on top of the base.
(cd a && "$cancho" vcs push --via "$(via d)" main --time 230 > /dev/null 2>&1)
printf 'theirs\n' > d/g.txt
q d record --all --time 300 --author "$AUTH" --intent-prompt theirs
printf 'three\n' > a/f.txt
q a record --all --time 310 --author "$AUTH" --intent-prompt third
vin a "V4 push to a remote that has diverged" push --via "$(via d)" main --time 320

# V5: pull into a new repository.
vin c "V5 pull into a new repository" pull --via "$(via b)" main --time 400
echo "requests: $(requests b)"
vin c "V5 status before restore" status
q c restore .
vin c "V5 status after restore" status
vin c "V5 pull again" pull --via "$(via b)" main --time 410
vin c "V5 verify" verify

# V6: refusals.
vin a "V6 a command that is not there" push --via "/nonexistent/serve" main
vin a "V6 no such local branch" push --via "$(via b)" feature
vin c "V6 no such remote branch" pull --via "$(via b)" feature
vin a "V6 bad branch name" push --via "$(via b)" 'bad name'
vin a "V6 missing branch" push --via "$(via b)"
vin c "V6 pull takes no --expect" pull --via "$(via b)" main --expect absent
vin a "V6 bad --expect" push --via "$(via b)" main --expect nonsense
vin a "V6 a path and a via" push ../b main --via "$(via b)"

# V7: a pull that finds edits in the working copy.
(cd a && "$cancho" vcs push --via "$(via b)" main --time 330 > /dev/null 2>&1)
printf 'four\n' > a/f.txt
q a record --all --time 340 --author "$AUTH" --intent-prompt fourth
(cd a && "$cancho" vcs push --via "$(via b)" main --time 350 > /dev/null 2>&1)
printf 'mine\n' > c/f.txt
vin c "V7 pull with edits in the working copy" pull --via "$(via b)" main --time 420
printf 'one\n' > c/f.txt
q c restore f.txt
vin c "V7 pull with a clean working copy" pull --via "$(via b)" main --time 430
vin c "V7 the file followed the branch" status

# V8: the local branch has a change the remote lacks.
printf 'local\n' > c/h.txt
q c record --all --time 500 --author "$AUTH" --intent-prompt local
vin c "V8 pull into a branch that has a change of its own" pull --via "$(via b)" main --time 510

# V9: a push of a new branch name when the remote holds the history up to a point.
(cd a && "$cancho" vcs push --via "$(via e)" main --time 600 > /dev/null 2>&1)
echo "setup requests: $(requests e)"
q a switch next --create
printf 'five\n' > a/f.txt
q a record --all --time 610 --author "$AUTH" --intent-prompt fifth
vin a "V9 push a new branch" push --via "$(via e)" next --time 620
echo "requests: $(requests e)"
vin e "V9 log of the remote branch" log next --limit 3
vin e "V9 verify" verify
