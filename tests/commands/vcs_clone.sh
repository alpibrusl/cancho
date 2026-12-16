# vcs_clone.sh -- `clone SOURCE DEST` (#1011, docs/vcs-cli.md section 23): a new repository from another on this machine. Its branches arrive as remotes/origin/BRANCH, one local branch is made
# (the source's HEAD, or --branch) and its files written; the source is the remote `origin`. A destination that is a repository is refused before anything is written.
# C1 a clone and what it holds; C2 --branch; C3 the refusals (a repository there, not a repository, no such branch, wrong words); C4 the copy is independent and pushes back; C5 a source with no change.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_clone"
mkdir -p "$2/vcs_clone"
cd "$2/vcs_clone" || exit 1
base=$(pwd)
set -f
AUTH='Ada <ada@example.com>'

vin() {
  dir=$1
  label=$2
  shift 2
  echo "== $label"
  (cd "$dir" && "$cancho" vcs "$@" --output json > "$base/out.txt" 2>&1; echo "exit $?" >> "$base/out.txt")
  sed -E -e 's#"(from|to|current|head)": ?"[0-9a-f]{64}"#"\1": "<id>"#' -e 's#"(path|remote|from|to)": ?"/[^"]*"#"\1": "<path>"#g' -e 's#"(path|remote|from|to)": ?"/[^"]*"#"\1": "<path>"#g' "$base/out.txt" | grep -v -E '^    "[0-9a-f]{64}"'
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > "$base/quiet.txt" 2>&1) || { echo "failed: $dir $*"; cat "$base/quiet.txt"; }; }
files() { (cd "$1" && set +f && for f in *.txt; do echo "$f: $(cat "$f")"; done); }

mkdir a
printf 'one\n' > a/f.txt
printf 'gone\n' > a/old.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
printf 'two\n' > a/f.txt
printf 'new\n' > a/added.txt
rm a/old.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt two
q a branch create dev
q a switch dev
printf 'dev\n' > a/f.txt
q a record --all --time 300 --author "$AUTH" --intent-prompt dev
q a switch main

# C1: HEAD of the source is main.
vin . "C1 clone" clone a c --time 400
echo "== C1 the files are main's"
files c
vin c "C1 status" status
vin c "C1 branches" branch
vin c "C1 remotes" remote list
vin c "C1 the other branch is a tracking ref" log remotes/origin/dev --limit 1
vin c "C1 log" log --limit 5

# C2: --branch.
vin . "C2 clone --branch dev" clone a d --branch dev --time 500
echo "== C2 the files are dev's"
files d
vin d "C2 branches" branch

# C3: refusals.
vin . "C3 a repository is there" clone a c --time 600
echo "== C3 untouched"
files c
vin . "C3 not a repository" clone nothing e --time 600
vin . "C3 no such branch" clone a e --branch nope --time 600
echo "== C3 nothing was made"
test -d e && echo "e exists" || echo "e does not exist"
vin . "C3 one word" clone a --time 600
vin . "C3 bad time" clone a e --time=-1

# C4: the copy is its own repository, and pushes to its origin.
printf 'three\n' > c/f.txt
q c record --all --time 700 --author "$AUTH" --intent-prompt three
echo "== C4 the source's file is as it was"
files a
vin c "C4 push to origin" push origin main --time 800
vin a "C4 the source's log" log --limit 1

# C5: a source with no change.
mkdir empty
q empty init
vin . "C5 clone of an empty repository" clone empty f --time 900
vin f "C5 status" status
