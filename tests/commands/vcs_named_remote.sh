# vcs_named_remote.sh -- named remotes (#1013, docs/vcs-cli.md section 23): `remote add|list|remove`, and `push` and `pull` taking a name in the place of a path.
# N1 add and list; N2 push and pull by name; N3 a name that is taken, a bad name, no `--path`, an unknown remote; N4 a path with a `/` is still a path, and so is a word that names no remote;
# N5 remove, and the name is a path again; N6 the remote's path is stored absolute, so another working directory finds it.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_named_remote"
mkdir -p "$2/vcs_named_remote"
cd "$2/vcs_named_remote" || exit 1
set -f
AUTH='Ada <ada@example.com>'

vin() {
  dir=$1
  label=$2
  shift 2
  echo "== $label"
  (cd "$dir" && "$cancho" vcs "$@" --output json > ../out.txt 2>&1; echo "exit $?" >> ../out.txt)
  sed -E -e 's#"(from|to|current)": "[0-9a-f]+"#"\1": "<id>"#' -e 's#"(path|remote)": ?"/[^"]*/b"#"\1": "<root>/b"#g' out.txt | grep -v -E '^    "[0-9a-f]{64}"'
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }

mkdir a b
for r in a b; do
  printf 'one\n' > $r/f.txt
  q $r init
  q $r record --all --time 100 --author "$AUTH" --intent-prompt base
done
printf 'two\n' > a/f.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt two

vin a "N1 list with none" remote list
vin a "N1 add" remote add origin --path ../b
vin a "N1 add another" remote add backup --path ../b
vin a "N1 list" remote list
vin a "N2 push by name" push origin main
printf 'three\n' > b/f.txt
q b record --all --time 300 --author "$AUTH" --intent-prompt three
vin a "N2 pull by name" pull origin main
vin a "N3 a name that is taken" remote add origin --path ../b
vin a "N3 a bad name" remote add .hidden --path ../b
vin a "N3 no --path" remote add other
vin a "N3 remove a remote that is not there" remote remove nothing
vin a "N4 a path with a slash is a path" push ../b main
vin a "N4 a word that names no remote is a path" push b main
mkdir c
mkdir a/sub
echo "== N6 the stored path is absolute: another working directory finds the remote"
(cd a/sub && "$cancho" vcs push origin main --output json | grep -c '"ok": true')
vin a "N5 remove" remote remove backup
vin a "N5 list after" remote list
vin a "N5 the name is a path again" push backup main
