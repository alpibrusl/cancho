# vcs_via_remote.sh -- stored remotes and `clone` over a command (#893 slice S3b, docs/vcs-http.md section 7.2): `remote add NAME --via COMMAND`, `remote fetch`, `push` and `pull` by that name,
# `clone --via COMMAND DEST`. The commands of `vcs_named_remote`, `vcs_fetch` and `vcs_clone`, with a store behind `vcs serve --stdio` where a path was.
# R1 add and list; R2 fetch (new, same, updated, and the branch that is not main); R3 push and pull by name; R4 clone (HEAD, --branch, files, the origin it keeps); R5 refusals; R6 clone of an
# empty remote and a copy that pushes back to its origin.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_via_remote"
mkdir -p "$2/vcs_via_remote"
cd "$2/vcs_via_remote" || exit 1
base=$(pwd)
set -f
AUTH='Ada <ada@example.com>'

mkvia() {
  printf '#!/bin/sh\nexec %s vcs serve --stdio --repo %s/%s --time 1000\n' "$cancho" "$base" "$1" > "$base/via_$1.sh"
}
via() { echo "/bin/sh $base/via_$1.sh"; }
vin() {
  dir=$1
  label=$2
  shift 2
  echo "== $label"
  (cd "$dir" && "$cancho" vcs "$@" --output json > "$base/out.txt" 2>&1; echo "exit $?" >> "$base/out.txt")
  sed -E -e 's#"(path|to)": ?"/[^"]*"#"\1": "<path>"#' -e "s#$base#<scratch>#g" -e 's#"(from|to|current|head)": ?"[0-9a-f]{64}"#"\1": "<id>"#' "$base/out.txt" | grep -v -E '^    "[0-9a-f]{64}"'
}
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > "$base/quiet.txt" 2>&1) || { echo "failed: $dir $*"; cat "$base/quiet.txt"; }; }
files() { (cd "$1" && set +f && for f in *.txt; do echo "$f: $(cat "$f")"; done); }

mkdir a b empty
for n in a b empty; do mkvia $n; done
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
printf 'two\n' > a/f.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt two
q a branch create dev
q a switch dev
printf 'dev\n' > a/f.txt
q a record --all --time 300 --author "$AUTH" --intent-prompt dev
q a switch main
q b init
q empty init

# R1: add and list.
vin b "R1 add" remote add up --via "$(via a)"
vin b "R1 add again" remote add up --via "$(via a)"
vin b "R1 both a path and a via" remote add both --path ../a --via "$(via a)"
vin b "R1 neither" remote add none
vin b "R1 list" remote list
echo "== R1 the file is a line"
sed "s#$base#<scratch>#g" b/.cancho/vcs/remotes/up

# R2: fetch.
vin b "R2 fetch" remote fetch up --time 400
vin b "R2 fetch again" remote fetch up --time 410
printf 'three\n' > a/f.txt
q a record --all --time 500 --author "$AUTH" --intent-prompt three
vin b "R2 fetch after the remote moved" remote fetch up --time 510
vin b "R2 the tracking ref is readable" log remotes/up/main --limit 2
vin b "R2 verify" verify
vin b "R2 no such remote" remote fetch nobody --time 520

# R3: push and pull by the name.
vin b "R3 pull by name" pull up main --time 600
echo "== R3 the files followed"
files b
printf 'four\n' > b/f.txt
q b record --all --time 700 --author "$AUTH" --intent-prompt four
vin b "R3 push by name" push up main --time 710
vin a "R3 the remote's log" log --limit 1
vin b "R3 push by name with a wrong --expect" push up main --expect 0000000000000000000000000000000000000000000000000000000000000000 --time 720

# R4: clone.
vin . "R4 clone" clone --via "$(via a)" c --time 800
echo "== R4 the files are main's"
files c
vin c "R4 status" status
vin c "R4 branches" branch
vin c "R4 remotes" remote list
vin c "R4 the other branch is a tracking ref" log remotes/origin/dev --limit 1
vin . "R4 clone --branch dev" clone --via "$(via a)" d --branch dev --time 900
echo "== R4 the files are dev's"
files d
vin d "R4 branches" branch

# R5: refusals.
vin . "R5 a repository is there" clone --via "$(via a)" c --time 1000
vin . "R5 a command that is not there" clone --via /nonexistent/serve e --time 1000
vin . "R5 no such branch" clone --via "$(via a)" e --branch nope --time 1000
echo "== R5 nothing was made"
test -d e && echo "e exists" || echo "e does not exist"
vin . "R5 no directory" clone --via "$(via a)" --time 1000
vin . "R5 a path and a via" clone a e --via "$(via a)" --time 1000

# R6: an empty remote, and the copy pushes back.
vin . "R6 clone of an empty repository" clone --via "$(via empty)" f --time 1100
vin f "R6 status" status
printf 'five\n' > c/f.txt
q c record --all --time 1200 --author "$AUTH" --intent-prompt five
vin c "R6 push to origin" push origin main --time 1300
vin a "R6 the remote's log" log --limit 1
