# vcs_pull_files.sh -- `pull` brings the working files along (#1015, docs/vcs-cli.md section 23): when the branch pulled is the one checked out and its files have no edits, they become the new change's (a
# file changed, one added, one deleted); with edits the pull is refused before anything is copied or moved, naming the paths (`dirty-working-copy`); a branch that is not checked out leaves the files alone.
# P1 a pull that adds, changes and deletes; P2 edits refuse, the refusal moves nothing, and the pull goes through once they are recorded or restored; P3 another branch; P4 the answer when nothing moves.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_pull_files"
mkdir -p "$2/vcs_pull_files"
cd "$2/vcs_pull_files" || exit 1
set -f
AUTH='Ada <ada@example.com>'

vin() {
  dir=$1
  label=$2
  shift 2
  echo "== $label"
  (cd "$dir" && "$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  sed -E -e 's#"(from|to|current)": ?"[0-9a-f]+"#"\1": "<id>"#' -e 's#"(path|remote)": ?"/[^"]*"#"\1": "<path>"#g' out.txt | grep -v -E '^    "[0-9a-f]{64}"'
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }
files() { (cd "$1" && set +f && for f in *.txt; do echo "$f: $(cat "$f")"; done); }

mkdir a b
for r in a b; do
  printf 'one\n' > $r/f.txt
  printf 'gone\n' > $r/old.txt
  q $r init
  q $r record --all --time 100 --author "$AUTH" --intent-prompt base
done
printf 'two\n' > a/f.txt
printf 'new\n' > a/added.txt
rm a/old.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt two

vin b "P1 pull into a clean checked-out branch" pull ../a main --time 300
echo "== P1 the files are the new change's"
files b
vin b "P1 status" status

# P2: edits.
printf 'three\n' > a/f.txt
q a record --all --time 400 --author "$AUTH" --intent-prompt three
printf 'mine\n' > b/f.txt
printf 'loose\n' > b/loose.txt
vin b "P2 a pull over edits" pull ../a main --time 500
echo "== P2 nothing moved, the edits are there"
files b
vin b "P2 log shows the branch where it was" log --limit 1
rm b/loose.txt
q b restore .
vin b "P2 the pull goes through once the edits are gone" pull ../a main --time 600
files b

# P3: a branch that is not checked out.
q a branch create other
q a switch other
printf 'four\n' > a/f.txt
q a record --all --time 700 --author "$AUTH" --intent-prompt four
printf 'edit\n' > b/f.txt
vin b "P3 pull of a branch that is not checked out" pull ../a other --time 800
echo "== P3 the edited file is untouched"
files b

# P4: nothing to move.
q b restore .
vin b "P4 pull of the branch where it already is" pull ../a main --time 900
