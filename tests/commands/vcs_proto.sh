# vcs_proto.sh -- `serve --stdio`, the remote protocol over standard input and output (#893 slice S1, docs/vcs-http.md sections 3 and 4): HTTP requests piped into the command, the store
# answering. The client here is shell: it asks `fetch` of one store, posts the pack to `objects` of another, and moves the ref with `ref`.
# P1 refs and have; P2 a push (fetch, objects, ref) and what it leaves; P3 an incremental push; P4 refusals (every cut of a pack, a record whose parent is missing, a ref to an object that is not
# there, a stale expect, a branch that diverged, wrong paths and methods); P5 two pushers at once, one wins.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_proto"
mkdir -p "$2/vcs_proto"
cd "$2/vcs_proto" || exit 1
base=$(pwd)
set -f
AUTH='Ada <ada@example.com>'

q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > "$base/quiet.txt" 2>&1) || { echo "failed: $dir $*"; cat "$base/quiet.txt"; }; }
# ids of the log of a repository, newest first.
ids() { (cd "$1" && "$cancho" vcs log "${2:-main}" --output json 2>/dev/null | grep -oE '[0-9a-f]{64}' | awk '!seen[$0]++'); }
# req DIR METHOD TARGET [BODYFILE] -> $base/resp.head (the status line and the headers) and $base/resp.body.
req() {
  dir=$1; method=$2; target=$3; body=${4:-}
  n=0
  [ -n "$body" ] && n=$(wc -c < "$body" | tr -d ' ')
  { printf '%s %s HTTP/1.1\r\nHost: x\r\nContent-Length: %s\r\n\r\n' "$method" "$target" "$n"; [ -n "$body" ] && cat "$body"; } > "$base/req.bin"
  (cd "$dir" && "$cancho" vcs serve --stdio --time 1000 < "$base/req.bin" > "$base/resp.bin" 2>/dev/null; echo "exit $?" > "$base/resp.exit")
  len=$(grep -a -i '^Content-Length:' "$base/resp.bin" | head -1 | tr -d '\r' | sed -E 's/^[^:]*: *//')
  total=$(wc -c < "$base/resp.bin" | tr -d ' ')
  head -c $((total - len)) "$base/resp.bin" > "$base/resp.head"
  : > "$base/resp.body"
  [ "$len" -gt 0 ] && tail -c "$len" "$base/resp.bin" > "$base/resp.body"
  return 0
}
# say LABEL: the status line, the tag or the body, with ids hidden.
say() {
  echo "== $1"
  head -1 "$base/resp.head" | tr -d '\r'
  if grep -a -q 'application/json' "$base/resp.head"; then
    sed -E 's#[0-9a-f]{64}#<id>#g' "$base/resp.body" | tr -d '\n '
    echo
  elif grep -a -q 'octet-stream' "$base/resp.head"; then
    echo "pack: $(wc -c < "$base/resp.body" | tr -d ' ') bytes"
  else
    sed -E 's#[0-9a-f]{64}#<id>#g' "$base/resp.body"
  fi
}
objects() { find "$1/.cancho/vcs/objects" -type f | wc -l | tr -d ' '; }
lines() { printf '%s\n' "$@" > "$base/lines.txt"; }

mkdir a b c d
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
printf 'two\n' > a/f.txt
printf 'extra\n' > a/g.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt two
printf 'three\n' > a/f.txt
q a record --all --time 300 --author "$AUTH" --intent-prompt three
q b init
q c init
q d init
set -- $(ids a)
h3=$1; h2=$2; h1=$3

# P1: refs and have.
req a GET /vcs/v1/refs
say "P1 refs"
grep -a -i '^Cancho-' "$base/resp.head" | tr -d '\r'
lines "$h2" "$(printf '%064d' 7)" "$h3"
req a POST /vcs/v1/have "$base/lines.txt"
say "P1 have: two held, one not"
printf 'held lines: %s\n' "$(wc -l < "$base/resp.body" | tr -d ' ')"

# P2: a push of three changes into an empty store: fetch from a, objects and ref on b.
: > "$base/none.txt"
req a POST "/vcs/v1/fetch?branch=main" "$base/none.txt"
say "P2 fetch with no haves"
cp "$base/resp.body" "$base/pack1.bin"
grep -a -i '^Cancho-Head:' "$base/resp.head" | tr -d '\r' | sed -E 's#[0-9a-f]{64}#<id>#'
req b POST /vcs/v1/objects "$base/pack1.bin"
say "P2 objects"
echo "objects now in b: $(objects b)"
req b GET /vcs/v1/refs
say "P2 refs of b (no ref moved yet)"
req b POST "/vcs/v1/ref?branch=main&expect=absent&to=$h3"
say "P2 ref"
req b POST "/vcs/v1/ref?branch=main&expect=absent&to=$h3"
say "P2 the same request again"
q b verify
(cd b && "$cancho" vcs verify --output json 2>&1 | grep -E '"ok"')
[ "$(ids a)" = "$(ids b)" ] && echo "log of b equals log of a"
echo "objects in a: $(objects a), in b: $(objects b)"

# P3: one more change in a; fetch with the head b has; the pack holds only what is new.
printf 'four\n' > a/f.txt
q a record --all --time 400 --author "$AUTH" --intent-prompt four
h4=$(ids a | head -1)
lines "$h3"
req a POST "/vcs/v1/fetch?branch=main" "$base/lines.txt"
say "P3 fetch with the head b has"
cp "$base/resp.body" "$base/pack2.bin"
req b POST /vcs/v1/objects "$base/pack2.bin"
say "P3 objects"
req b POST "/vcs/v1/ref?branch=main&expect=$h3&to=$h4"
say "P3 ref"
[ "$(ids a)" = "$(ids b)" ] && echo "log of b equals log of a"
lines "$h1"
req a POST "/vcs/v1/fetch?branch=main" "$base/lines.txt"
say "P3 fetch with only the first change held"

# P4: refusals.
before=$(objects c)
size=$(wc -c < "$base/pack2.bin" | tr -d ' ')
cuts=0
bad=0
k=0
while [ "$k" -lt "$size" ]; do
  head -c "$k" "$base/pack2.bin" > "$base/cut.bin"
  req c POST /vcs/v1/objects "$base/cut.bin"
  cuts=$((cuts + 1))
  head -1 "$base/resp.head" | grep -q ' 422 ' || bad=$((bad + 1))
  grep -a -q 'bad-pack' "$base/resp.body" || bad=$((bad + 1))
  k=$((k + 1))
done
echo "== P4 a pack cut at each of its $cuts lengths"
echo "refused as bad-pack: $((cuts - bad)) of $cuts; objects in c: $before -> $(objects c)"
{ cat "$base/pack2.bin"; printf 'x'; } > "$base/long.bin"
req c POST /vcs/v1/objects "$base/long.bin"
say "P4 bytes after the end record"
printf 'XXXX\000\000\000\000\000' > "$base/magic.bin"
req c POST /vcs/v1/objects "$base/magic.bin"
say "P4 not a pack"
req c POST /vcs/v1/objects "$base/pack2.bin"
say "P4 a change whose parent c lacks"
chg=a/.cancho/vcs/objects/change/$(echo "$h1" | cut -c1-2)/$(echo "$h1" | cut -c3-)
n=$(wc -c < "$chg" | tr -d ' ')
{ printf 'CVP1\003'; printf "\\$(printf %03o $((n / 16777216 % 256)))\\$(printf %03o $((n / 65536 % 256)))\\$(printf %03o $((n / 256 % 256)))\\$(printf %03o $((n % 256)))"; cat "$chg"; printf '\000\000\000\000\000'; } > "$base/lone.bin"
req d POST /vcs/v1/objects "$base/lone.bin"
say "P4 a change whose tree d lacks"
echo "objects in d: $(objects d)"
req c POST "/vcs/v1/ref?branch=main&expect=absent&to=$h4"
say "P4 a ref to a change c does not hold"
req c GET "/vcs/v1/refs"
say "P4 c has no refs"
req b POST "/vcs/v1/ref?branch=main&expect=$h1&to=$h4"
say "P4 a stale expect"
req b POST "/vcs/v1/ref?branch=main&expect=$h4&to=$h2"
say "P4 a move that is not a fast-forward"
req b POST "/vcs/v1/ref?branch=new&expect=absent&to=$h2"
say "P4 a new branch at an older change"
req b POST "/vcs/v1/ref?branch=..&expect=absent&to=$h2"
say "P4 a bad branch name"
req b POST "/vcs/v1/ref?branch=main&expect=nonsense&to=$h2"
say "P4 a bad expect"
req b POST "/vcs/v1/fetch?branch=nope" "$base/none.txt"
say "P4 fetch of a branch that is not there"
printf 'not an id\n' > "$base/junk.txt"
req b POST /vcs/v1/have "$base/junk.txt"
say "P4 have with junk"
req b GET /vcs/v1/other
say "P4 not found"
req b GET /vcs/v1/objects
say "P4 wrong method"
printf 'NOT HTTP\r\n\r\n' > "$base/req.bin"
(cd b && "$cancho" vcs serve --stdio < "$base/req.bin" 2>&1 | head -1 | tr -d '\r')
(cd b && "$cancho" vcs serve < "$base/req.bin" 2>&1 | head -3)
(cd b && "$cancho" vcs verify --output json 2>&1 | grep -E '"ok"')

# P5: two pushers move main from the head b has, each to a different change that b holds; exactly one wins.
req b POST "/vcs/v1/ref?branch=main&expect=$h4&to=$h4"
say "P5 the ref where it is"
req a POST /vcs/v1/objects "$base/pack1.bin"
req c POST /vcs/v1/objects "$base/pack1.bin"
say "P5 c takes the first pack"
req c POST "/vcs/v1/ref?branch=main&expect=absent&to=$h1"
say "P5 c main at the first change"
req c POST /vcs/v1/objects "$base/pack2.bin"
say "P5 c takes the second pack"
for to in "$h2" "$h4"; do
  (
    printf 'POST /vcs/v1/ref?branch=main&expect=%s&to=%s HTTP/1.1\r\nHost: x\r\nContent-Length: 0\r\n\r\n' "$h1" "$to" > "$base/r_$to.bin"
    cd c && "$cancho" vcs serve --stdio --time 1001 < "$base/r_$to.bin" > "$base/o_$to.bin" 2>/dev/null
  ) &
done
wait
won=0
lost=0
for to in "$h2" "$h4"; do
  if head -1 "$base/o_$to.bin" | grep -q ' 200 '; then won=$((won + 1)); fi
  if head -1 "$base/o_$to.bin" | grep -q ' 409 '; then lost=$((lost + 1)); fi
done
echo "== P5 two pushers at once"
echo "won: $won, ref-moved: $lost"
(cd c && "$cancho" vcs verify --output json 2>&1 | grep -E '"ok"')

# P6: a history with merges, all at one time, so that the order of `history` (the greatest time and id first) is not an order of parents before children. Imported from git with fixed dates.
export GIT_AUTHOR_DATE='2020-01-01T00:00:00Z' GIT_COMMITTER_DATE='2020-01-01T00:00:00Z' GIT_AUTHOR_NAME=A GIT_AUTHOR_EMAIL=a@e.com GIT_COMMITTER_NAME=A GIT_COMMITTER_EMAIL=a@e.com
mkdir g m n
(
  cd g || exit 1
  git init -q . && git checkout -q -b main
  echo base > f.txt; git add -A; git commit -q -m base
  i=0
  while [ $i -lt 30 ]; do
    git checkout -q -b "t$i"
    echo "side$i" > "s$i.txt"; git add -A; git commit -q -m "side $i"
    git checkout -q main
    echo "main$i" > "m$i.txt"; git add -A; git commit -q -m "main $i"
    git merge -q --no-ff -m "merge $i" "t$i"
    i=$((i + 1))
  done
) > /dev/null 2>&1
q m init
q m import-git ../g
q n init
req m POST "/vcs/v1/fetch?branch=main" "$base/none.txt"
echo "== P6 fetch of a history with 30 merges"
head -1 "$base/resp.head" | tr -d '\r'
cp "$base/resp.body" "$base/pack3.bin"
req n POST /vcs/v1/objects "$base/pack3.bin"
head -1 "$base/resp.head" | tr -d '\r'
hm=$(ids m | head -1)
req n POST "/vcs/v1/ref?branch=main&expect=absent&to=$hm"
head -1 "$base/resp.head" | tr -d '\r'
(cd n && "$cancho" vcs verify --output json 2>&1 | grep -E '"ok"')
[ "$(ids m)" = "$(ids n)" ] && echo "log of n equals log of m: $(ids n | wc -l | tr -d ' ') changes"
