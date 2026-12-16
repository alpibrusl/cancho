# vcs_fetch.sh -- `remote fetch NAME` (#1012, docs/vcs-cli.md section 23): the branches of a named remote recorded as `remotes/NAME/BRANCH`, with what is missing copied and nothing else moved.
# F1 a first fetch (every branch is new, the changes are copied); F2 the tracking ref reads like a branch (`log`) and the local branch, the working files and `verify` are as they were; F3 a second fetch
# copies nothing; F4 the remote moves, and the fetch says from where; F5 an unknown remote, a remote that is not a repository, no name, a bad `--time`.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_fetch"
mkdir -p "$2/vcs_fetch"
cd "$2/vcs_fetch" || exit 1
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

mkdir a b
for r in a b; do
  printf 'one\n' > $r/f.txt
  q $r init
  q $r record --all --time 100 --author "$AUTH" --intent-prompt base
done
printf 'two\n' > b/f.txt
q b record --all --time 200 --author "$AUTH" --intent-prompt two
q b branch create feature
printf 'three\n' > b/f.txt
q b record --all --time 300 --author "$AUTH" --intent-prompt three
q a remote add origin --path ../b

vin a "F1 first fetch" remote fetch origin --time 400
vin a "F2 the tracking ref is read like a branch" log remotes/origin/main --limit 5
echo "== F2 the local branch and the files are as they were"
cat a/f.txt
(cd a && "$cancho" vcs branch list --output json | grep -c '"name"')
(cd a && "$cancho" vcs verify --output json | grep -c '"ok": true')
vin a "F3 a second fetch copies nothing" remote fetch origin --time 500
printf 'four\n' > b/f.txt
q b record --all --time 600 --author "$AUTH" --intent-prompt four
vin a "F4 the remote moved" remote fetch origin --time 700
vin a "F5 an unknown remote" remote fetch nowhere
vin a "F5 no name" remote fetch
mkdir c
q a remote add empty --path ../c
vin a "F5 a remote that is not a repository" remote fetch empty
vin a "F5 a bad time" remote fetch origin --time soon
