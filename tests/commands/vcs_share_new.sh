# vcs_share_new.sh -- what `push`, `pull` and `remote fetch` copy and how they find it (#1016, docs/vcs-cli.md section 23): the walk of the history stops at a change the receiver already has, so a move costs the changes
# that are new, not the history, and the answer says how many that was. A fast-forward is still decided (a branch that is behind is refused as before), and an interrupted copy leaves a store whose every change has its parents.
# N1 a first push copies all; N2 one more change copies one; N3 a new branch copies only its own changes; N4 a diverged branch is refused; N5 pull and fetch copy the new ones only; N6 verify and the whole log after.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_share_new"
mkdir -p "$2/vcs_share_new"
cd "$2/vcs_share_new" || exit 1
base=$(pwd)
set -f
AUTH='Ada <ada@example.com>'

vin() {
  dir=$1
  label=$2
  shift 2
  echo "== $label"
  (cd "$dir" && "$cancho" vcs "$@" --output json > "$base/out.txt" 2>&1; echo "exit $?" >> "$base/out.txt")
  sed -E -e 's#"(from|to|current|head|change)": ?"[0-9a-f]{64}"#"\1": "<id>"#' -e 's#"(path|remote)": ?"/[^"]*"#"\1": "<path>"#g' "$base/out.txt" | grep -v -E '^    "[0-9a-f]{64}"' | grep -E '"(changes|blobs|trees|ok|tag|branch|state|from|to)"|^exit|^==|clean'
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > "$base/quiet.txt" 2>&1) || { echo "failed: $dir $*"; cat "$base/quiet.txt"; }; }
rec() { printf '%s\n' "$2" > "$1/f.txt"; q "$1" record --all --time "$3" --author "$AUTH" --intent-prompt "c$3"; }

mkdir a b
q a init
q b init
i=1
while [ $i -le 30 ]; do rec a "v$i" $((100 + i)); i=$((i + 1)); done

vin a "N1 the first push copies the thirty changes" push ../b main --time 500
rec a one 600
rec a two 700
vin a "N2 two more changes: two are copied" push ../b main --time 800
vin a "N2 nothing more: nothing is copied" push ../b main --time 900

q a branch create dev
q a switch dev
rec a dev 1000
vin a "N3 a new branch: only its own change" push ../b dev --time 1100

q a switch main
rec a three 1200
printf 'b\n' > b/f.txt
q b record --all --time 1300 --author "$AUTH" --intent-prompt "b work"
vin a "N4 b has a change a lacks: refused, nothing moved" push ../b main --time 1400

mkdir c
q c init
vin c "N5 pull of the first thirty-three changes" pull ../a main --time 1500
rec a four 1600
vin c "N5 pull of one more" pull ../a main --time 1700
q c remote add up --path ../a
rec a five 1800
vin c "N5 remote fetch of one more" remote fetch up --time 1900

echo "== N6 the stores"
(cd b && "$cancho" vcs verify --output json | grep '"ok"')
(cd c && "$cancho" vcs verify --output json | grep '"ok"')
echo "a: $(cd a && "$cancho" vcs log --limit 1000 --output json | grep -c '"change"') changes"
echo "c: $(cd c && "$cancho" vcs log --limit 1000 --output json | grep -c '"change"') changes"
