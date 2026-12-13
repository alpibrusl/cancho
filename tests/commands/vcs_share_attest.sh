# vcs_share_attest.sh -- `push` and `pull` carry attestations (#1014, docs/vcs-cli.md sections 23 and 24.3): the chains of the changes moved are copied when the receiving store has none, and a branch whose
# gate is in `merge` mode takes the pass of its head from them. A1 a push of attested changes copies their chains and the branch moves onto a merge-gated branch; A2 the same push again copies nothing;
# A3 a push of unattested changes is refused `gate-not-attested`; A4 a pass of another gate does not stand in; A5 `pull` carries them the other way; A6 `verify` on both.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_share_attest"
mkdir -p "$2/vcs_share_attest"
cd "$2/vcs_share_attest" || exit 1
set -f
AUTH='Ada <ada@example.com>'

vin() {
  dir=$1
  label=$2
  shift 2
  echo "== $label"
  (cd "$dir" && "$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  sed -e 's#"remote": "[^"]*"#"remote": "<path>"#' -e 's#"\(from\|to\|change\|current\)": "[0-9a-f]*"#"\1": "<id>"#' -e 's#"args": .*#"args": <args>,#' -e 's#"\(attestation\|output\)": "[0-9a-f]*"#"\1": "<id>"#' out.txt | grep -v '^    "[0-9a-f]\{64\}"\|"tree"\|"touched"\|"decls"\|"edits"\|"milliseconds"'
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }

mkdir a b c d e
for r in a b c d e; do
  printf 'one\n' > $r/f.txt
  q $r init
  q $r record --all --time 100 --author "$AUTH" --intent-prompt base
done
# The stores record the same base (same author, time and content), so they start from one change.
q a gate set main --exec /bin/sh --arg -c --arg true --name tests --timeout 10
printf 'two\n' > a/f.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt two
printf 'three\n' > a/f.txt
q a record --all --time 300 --author "$AUTH" --intent-prompt three
q b gate set main --exec /bin/sh --arg -c --arg true --name tests --mode merge
vin a "A1 push onto a merge-gated branch" push ../b main
echo "== A1 the receiving store holds the pass and the chain"
ls b/.cancho/vcs/gatepass | wc -l | tr -d ' '
(cd b && "$cancho" vcs attestations main --output json | grep -c '"status": 0')
vin a "A2 the same push again" push ../b main
q c gate set main --exec /bin/sh --arg -c --arg true --name other
printf 'two\n' > c/f.txt
q c record --all --time 200 --author "$AUTH" --intent-prompt c-two
q d gate set main --exec /bin/sh --arg -c --arg true --name tests --mode merge
vin c "A3 changes with no attestation are refused" push ../d main
q d gate set main --exec /bin/sh --arg -c --arg true --name other2 --mode merge
vin a "A4 a pass of another gate does not stand in" push ../d main
q e gate set main --exec /bin/sh --arg -c --arg true --name tests --mode merge
vin e "A5 pull carries them the other way" pull ../a main
echo "== A5 the pass is noted in the puller"
ls e/.cancho/vcs/gatepass | wc -l | tr -d ' '
vin a "A6 verify" verify
vin b "A6 verify the receiver" verify
vin e "A6 verify the puller" verify
