# vcs_proposal.sh -- the proposals of `cancho vcs` (#895, docs/vcs-cli.md section 25, slice 1): `proposal open|update|body|decide|show|list`, and what `verify` says of a chain.
# P1 open; P2 the refusals of `open`; P3 `show` and `list`; P4 `body`, the bytes a signer that is not here signs; P5 `decide` with a signature made elsewhere (OpenSSL made the one below
# over the bytes `body` prints), one that is wrong, one with a key of the store; P6 `update` makes the decisions before it stale; P7 a refusal closes the proposal; P8 the refusals of the others;
# P9 `verify` counts the records and finds a record that is not its id. Every time is given, so every id is the same on every machine.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the commands print.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_proposal"
mkdir -p "$2/vcs_proposal"
cd "$2/vcs_proposal" || exit 1
set -f
AUTH='Ada <ada@example.com>'
ID=dda1190f78376b9f7ff655de9ab9892a25c0adad59131eb646d433d1cac6468c
PUB=2152f8d19b791d24453242e15f2eab6cb7cffa7b6a5ed30097960e069881db12
SIG=39ff319688eb7be2173f86cbae36b2783054c2965d40cfbc72015f840c00eed3b2dbf5c4da67bf1680f8fdf2779a603de8f0220f926fc04377d804ab95d2640a
WRONG=39ff319688eb7be2173f86cbae36b2783054c2965d40cfbc72015f840c00eed3b2dbf5c4da67bf1680f8fdf2779a603de8f0220f926fc04377d804ab95d2640b

# pv LABEL ARGS...: `cancho vcs ARGS` run in a, printed with its exit status.
pv() {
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
q a switch work --create
printf 'two\n' > a/f.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt second
printf '4242424242424242424242424242424242424242424242424242424242424242\n' > seed.txt
q a keys new agent --seed-file ../seed.txt

pv "P1 open" proposal open --target main --head work --request "make f.txt say two" --time 300
pv "P2 no head" proposal open --target main
pv "P2 a target that is not a branch name" proposal open --target 'a b' --head work
pv "P2 a target that is not there" proposal open --target nothere --head work
pv "P2 a head that is not a change" proposal open --target main --head nowhere
pv "P2 open takes no id" proposal open "$ID" --target main --head work

pv "P3 show" proposal show "$ID"
pv "P3 list" proposal list
pv "P3 list of another target" proposal list --target nothere
pv "P3 list --open" proposal list --open

pv "P4 body" proposal body "$ID" --decision accepted --public "$PUB" --time 400
pv "P4 body without a key" proposal body "$ID" --decision accepted

pv "P5 a signature that is not the key's" proposal decide "$ID" --decision accepted --public "$PUB" --signature "$WRONG" --time 400
pv "P5 a signature made elsewhere" proposal decide "$ID" --decision accepted --public "$PUB" --signature "$SIG" --time 400
pv "P5 show after it" proposal show "$ID"
pv "P5 the key of the store" proposal decide "$ID" --decision changes-requested --key agent --reason "needs a test" --time 410
pv "P5 show after two" proposal show "$ID"

pv "P8 a decision that is none" proposal decide "$ID" --decision maybe --key agent
pv "P8 decide with no key" proposal decide "$ID" --decision accepted
pv "P8 a key that is not there" proposal decide "$ID" --decision accepted --key nobody

printf 'three\n' > a/f.txt
q a record --all --time 500 --author "$AUTH" --intent-prompt third
pv "P6 update" proposal update "$ID" --head work --time 510
pv "P6 update to the same head" proposal update "$ID" --head work --time 511
pv "P6 show: the decisions before an update are stale" proposal show "$ID"

pv "P7 refuse" proposal decide "$ID" --decision refused --key agent --time 520
pv "P7 show" proposal show "$ID"
pv "P7 update of a refused proposal" proposal update "$ID" --head work --time 530
pv "P7 decide on a refused proposal" proposal decide "$ID" --decision accepted --key agent --time 530
pv "P7 list" proposal list
pv "P7 list --open" proposal list --open

ZERO=0000000000000000000000000000000000000000000000000000000000000000
pv "P8 a proposal that is not there" proposal show "$ZERO"
pv "P8 an id that is not one" proposal show nothing
pv "P8 no action" proposal
pv "P8 an action that is none" proposal frob

echo "== P9 verify"
(cd a && "$cancho" vcs verify --output json | grep -E '"(proposal|ok|sound)"')
file=$(cd a && find .cancho/vcs -type f -path '*proposal*' ! -path '*refs*' | head -1)
chmod u+w "a/$file"
printf 'x' >> "a/$file"
echo "== P9 verify after a record is changed"
(cd a && "$cancho" vcs verify --output json | grep -E '"(tag|ok)"' | sort | uniq -c)
