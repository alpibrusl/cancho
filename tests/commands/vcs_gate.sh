# vcs_gate.sh -- the gate of a branch that runs a command (#899, docs/vcs-cli.md section 24, slices 1a and 1b): `gate set|show|clear|run`.
# G1 declare and show; G2 the refusals of `set`; G3 a run that passes, on the committed tree and not on the working copy; G4 a run that fails (its status, its tail, its attestation);
# G5 the deadline; G6 the output bound; G7 a program that cannot be started; G8 the environment is exactly the declared one and the directory is the tree's; G9 a run of an older change;
# G10 the scratch directory is gone after every run; G11 `clear`, and the other refusals.
# Slice 1b: G12 a record that fails the gate leaves the branch; G13 `--no-gate` is refused on a gated branch; G14 a pass moves it; G15 attempts and G17 other branches are not gated; G16 revert; G18 a gate that kills the recorder.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the commands print.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_gate"
mkdir -p "$2/vcs_gate"
cd "$2/vcs_gate" || exit 1
set -f
AUTH='Ada <ada@example.com>'

# vin DIR LABEL ARGS...: `cancho vcs ARGS` run in DIR, printed with its exit status; the ids of attestations and the milliseconds, which change from one run to the next, are masked.
vin() {
  dir=$1
  label=$2
  shift 2
  echo "== $label"
  (cd "$dir" && "$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  sed -e 's#"attestation": "[0-9a-f]*"#"attestation": "<id>"#' -e 's#"milliseconds": [0-9]*#"milliseconds": <n>#' -e 's#"age_seconds": [0-9]*#"age_seconds": <n>#' -e 's#"lock": "[^"]*/\.cancho#"lock": "<root>/.cancho#' out.txt
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }
head_of() { (cd "$1" && "$cancho" vcs log --limit 1 --output json | sed -n 's/.*"change": "\([0-9a-f]\{64\}\)".*/\1/p' | head -1); }

mkdir a
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
BASE=$(head_of a)
printf 'two\n' > a/f.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt second

vin a "G1 declare" gate set main --exec /bin/sh --arg -c --arg 'test "$(cat f.txt)" = two' --name tests --timeout 10
vin a "G1 show" gate show main
vin a "G1 declare again replaces" gate set main --exec /bin/sh --arg -c --arg 'test "$(cat f.txt)" = two' --name tests --timeout 10 --env A=1

vin a "G2 relative program" gate set main --exec sh
vin a "G2 no program" gate set main --timeout 5
vin a "G2 loader variable" gate set main --exec /bin/sh --env LD_PRELOAD=/x
vin a "G2 timeout out of range" gate set main --exec /bin/sh --timeout 0
vin a "G2 gate name" gate set main --exec /bin/sh --name 'a b'

vin a "G3 passes" gate run main
printf 'three\n' > a/f.txt
vin a "G3 passes on the committed tree, not the working copy" gate run main
printf 'two\n' > a/f.txt

vin a "G4 declare a failing program" gate set main --exec /bin/sh --arg -c --arg 'echo out; echo nope >&2; exit 3' --name tests
vin a "G4 fails" gate run main
echo "== G4 the attestations are facts: the gate and the status of each, the last first"
(cd a && "$cancho" vcs attestations main --output json | grep -E '"(gate|status)"')

vin a "G5 declare a slow program" gate set main --exec /bin/sleep --arg 30 --name slow --timeout 1
start=$(date +%s)
vin a "G5 deadline" gate run main
end=$(date +%s)
if [ $((end - start)) -le 5 ]; then echo "deadline held: yes"; else echo "deadline held: no ($((end - start)) s)"; fi

vin a "G6 declare a noisy program" gate set main --exec /bin/sh --arg -c --arg 'yes line | head -n 100000' --name noisy --output-limit 1000
vin a "G6 output bound" gate run main

vin a "G7 declare a program that is not there" gate set main --exec /nonexistent/program --name missing
vin a "G7 unavailable" gate run main

vin a "G8 declare" gate set main --exec /bin/sh --arg -c --arg 'echo "A=$A HOME=${HOME-unset} LEAK=${CANCHO_TEST_LEAK-unset} dir=$(basename "$(pwd)" | cut -c1-5) files=$(ls | tr "\n" " ")"; exit 1' --name env --env A=1
CANCHO_TEST_LEAK=1 vin a "G8 environment and directory" gate run main

vin a "G9 run of the first change" gate run main --change "$BASE"
if [ -d a/.cancho/vcs/scratch ] && [ -n "$(ls a/.cancho/vcs/scratch)" ]; then echo "G10 scratch: left over"; else echo "G10 scratch: empty"; fi
vin a "G10 verify" verify

vin a "G11 unknown change" gate run main --change 0000
vin a "G11 clear" gate clear main
vin a "G11 clear again" gate clear main
vin a "G11 show without a gate" gate show main
vin a "G11 run without a gate" gate run main
vin a "G11 branch with a slash" gate show a/b
vin a "G11 unknown verb" gate frob main

# Slice 1b: the gate runs before the branch moves (`record`, `revert`, `replay`).
mkdir b
printf 'one\n' > b/f.txt
q b init
q b record --all --time 100 --author "$AUTH" --intent-prompt base
BEFORE=$(head_of b)
q b gate set main --exec /bin/sh --arg -c --arg 'test "$(cat f.txt)" = good' --name tests --timeout 10

printf 'bad\n' > b/f.txt
vin b "G12 record that fails the gate" record --all --time 200 --author "$AUTH" --intent-prompt bad
if [ "$(head_of b)" = "$BEFORE" ]; then echo "G12 branch unmoved: yes"; else echo "G12 branch unmoved: no"; fi
vin b "G12 verify" verify

vin b "G13 --no-gate on a gated branch" record --all --no-gate --time 210 --author "$AUTH" --intent-prompt skip
if [ "$(head_of b)" = "$BEFORE" ]; then echo "G13 branch unmoved: yes"; else echo "G13 branch unmoved: no"; fi

printf 'good\n' > b/f.txt
vin b "G14 record that passes the gate" record --all --time 220 --author "$AUTH" --intent-prompt good
if [ "$(head_of b)" != "$BEFORE" ]; then echo "G14 branch moved: yes"; else echo "G14 branch moved: no"; fi
GOOD=$(head_of b)
echo "== G14 the attestation of the change is a fact"
(cd b && "$cancho" vcs attestations main --output json | grep -E '"(gate|status)"' | head -2)

printf 'bad\n' > b/f.txt
vin b "G15 an attempt is not gated" record --all --attempt t1 --time 230 --author "$AUTH" --intent-prompt attempt

printf 'good\n' > b/f.txt
vin b "G16 revert that fails the gate" revert "$GOOD" --time 240 --author "$AUTH" --intent-prompt undo
if [ "$(head_of b)" = "$GOOD" ]; then echo "G16 branch unmoved: yes"; else echo "G16 branch unmoved: no"; fi

q b switch side --create --discard
printf 'side\n' > b/h.txt
vin b "G17 another branch is not gated" record --all --time 250 --author "$AUTH" --intent-prompt side

# A gate that kills the process that runs it: the branch must not move, and the store must be recoverable.
q b switch main --discard
q b gate set main --exec /bin/sh --arg -c --arg 'kill -9 $PPID' --name killer --timeout 10
printf 'good\n' > b/g.txt
echo "== G18 record under a gate that kills the recorder"
(cd b && "$cancho" vcs record --all --time 260 --author "$AUTH" --intent-prompt killed --output json > ../killed.txt 2>&1; echo "killed: $([ $? -ne 0 ] && echo yes || echo no)")
if [ "$(head_of b)" = "$GOOD" ]; then echo "G18 branch unmoved: yes"; else echo "G18 branch unmoved: no"; fi
vin b "G18 verify reports the lock" verify
vin b "G18 unlock" unlock
vin b "G18 verify" verify
q b gate clear main
vin b "G18 record works again" record --all --time 270 --author "$AUTH" --intent-prompt again
