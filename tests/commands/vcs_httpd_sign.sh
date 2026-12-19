# vcs_httpd_sign.sh -- signed requests through the HTTP server (#893 slice S4, docs/vcs-http.md section 7.5): H6 of what was vcs_httpd.sh, a script of its own so that a difference is short enough to be read in a log.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
. tests/support/sk.sh
sk_setup
cancho=$(cd "$(dirname "$SK_CANCHO")" && pwd)/$(basename "$SK_CANCHO")
rm -rf "$SK_SCRATCH/vcs_httpd.d" "$SK_SCRATCH/httpd-fetch"
mkdir -p "$SK_SCRATCH/vcs_httpd.d" "$SK_SCRATCH/httpd-fetch"
"$cancho" vcs fetch --lock examples/vcs_httpd/server.lock --store packages/http-server/.cancho-vcs -o "$SK_SCRATCH/httpd-fetch" > /dev/null 2>&1 || echo "vcs fetch failed"
sk_build httpd_bin examples/vcs_httpd/vcs_httpd.cho examples/vcs_httpd/child.cho "$SK_SCRATCH"/httpd-fetch/*.cho
httpd="$SK_SCRATCH/httpd_bin"
root=$(pwd)
cd "$SK_SCRATCH/vcs_httpd.d" || exit 1
base=$(pwd)
AUTH='Ada <ada@example.com>'

q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > "$base/quiet.txt" 2>&1) || { echo "failed: $dir $*"; cat "$base/quiet.txt"; }; }
ids() { (cd "$1" && "$cancho" vcs log "${2:-main}" --output json 2>/dev/null | grep -oE '[0-9a-f]{64}' | awk '!seen[$0]++'); }
# The command `--via` runs: one request on standard input (its head, then its body), one response on standard output, both through curl.
mkcurl() { # PORT
  cat > "$base/curl.sh" <<EOF
#!/bin/sh
read -r line
method=\${line%% *}
rest=\${line#* }
target=\${rest%% *}
while IFS= read -r l; do l=\${l%?}; [ -z "\$l" ] && break; done
exec curl -s -i --http1.1 -H 'Expect:' -X "\$method" --data-binary @- "http://127.0.0.1:$1\$target"
EOF
}
# A request, as bytes: METHOD TARGET [BODYFILE] -> $base/req.bin
request() {
  n=0
  [ -n "${3:-}" ] && n=$(wc -c < "$3" | tr -d ' ')
  { printf '%s %s HTTP/1.1\r\nHost: cancho\r\nContent-Length: %s\r\n\r\n' "$1" "$2" "$n"; [ -n "${3:-}" ] && cat "$3"; } > "$base/req.bin"
}
files() { (cd "$1" && set +f && for f in *.txt; do echo "$f: $(cat "$f")"; done); }

mkdir a b
printf 'one\n' > a/f.txt
q a init
q a record --all --time 100 --author "$AUTH" --intent-prompt base
printf 'two\n' > a/f.txt
printf 'extra\n' > a/g.txt
q a record --all --time 200 --author "$AUTH" --intent-prompt two
q a branch create dev
q a switch dev
printf 'dev\n' > a/f.txt
q a record --all --time 300 --author "$AUTH" --intent-prompt dev
q a switch main
q b init

echo "== H6 signed requests through the socket (docs/vcs-http.md section 7.5)"
printf '%064d' 11 > "$base/seed_root"
printf '%064d' 12 > "$base/seed_agent"
mkdir sig
q sig init
rootpk=$(cd a && "$cancho" vcs keys new root --seed-file "$base/seed_root" | sed -n 's/.*"key": "\(.*\)".*/\1/p')
(cd a && "$cancho" vcs keys new agent --seed-file "$base/seed_agent" > /dev/null)
(cd b && "$cancho" vcs keys new agent --seed-file "$base/seed_agent" > /dev/null)
(cd sig && "$cancho" vcs keys token-root "$rootpk" > /dev/null)
(cd a && "$cancho" vcs keys mint --key root --to agent --allow 'read:*,write:*,move-branch:main' > "$base/agent.tok")
(cd a && "$cancho" vcs keys mint --key agent --from "$base/agent.tok" --to agent --allow 'read:*' > "$base/read.tok")
sk_start "$httpd" "$cancho" "$base/sig" 4096
cat > "$base/curl_sig.sh" <<EOF
#!/bin/sh
read -r line
method=\${line%% *}
rest=\${line#* }
target=\${rest%% *}
while IFS= read -r l; do l=\${l%?}; [ -z "\$l" ] && break; case "\$l" in Cancho-*) set -- "\$@" -H "\$l";; esac; done
exec curl -s -i --http1.1 -H 'Expect:' "\$@" -X "\$method" --data-binary @- "http://127.0.0.1:$port\$target"
EOF
mkcurl "$port"
request GET /vcs/v1/refs
echo "unsigned refs:"; /bin/sh "$base/curl.sh" < "$base/req.bin" 2>/dev/null | sed -n '1p;/"tag"/p' | tr -d '\r'
signed="$cancho vcs keys sign-via --key agent --token $base/agent.tok -- /bin/sh $base/curl_sig.sh"
echo "signed refs:"; (cd a && $signed < "$base/req.bin" 2>/dev/null | sed -n '1p' | tr -d '\r')
echo "push main, signed:"; (cd a && "$cancho" vcs push --via "$signed" main --output json 2>&1 | sed -nE 's/.*"ok": (true|false).*/ok \1/p;s/.*"tag": "(.*)".*/\1/p')
echo "push dev, which the token may not move:"; (cd a && "$cancho" vcs push --via "$signed" dev --output json 2>&1 | sed -nE 's/.*"ok": (true|false).*/ok \1/p;s/.*"tag": "(.*)".*/\1/p')
rsigned="$cancho vcs keys sign-via --key agent --token $base/read.tok -- /bin/sh $base/curl_sig.sh"
echo "pull main with the read-only token:"; (cd b && "$cancho" vcs pull --via "$rsigned" main --output json 2>&1 | sed -nE 's/.*"ok": (true|false).*/ok \1/p;s/.*"tag": "(.*)".*/\1/p'); files b
printf 'three\n' > a/f.txt
q a record --all --time 400 --author "$AUTH" --intent-prompt three
echo "push a new change with the read-only token:"; (cd a && "$cancho" vcs push --via "$rsigned" main --output json 2>&1 | sed -nE 's/.*"ok": (true|false).*/ok \1/p;s/.*"tag": "(.*)".*/\1/p')
sk_stop

echo "== H7 a server refuses to start on a store that takes unsigned requests (docs/vcs-http.md section 7.6)"
mkdir open
q open init
"$httpd" 39999 "$cancho" "$base/open" 64 2>&1 | head -1
"$httpd" 39999 "$cancho" "$base/open" 64 > /dev/null 2>&1
echo "exit without open: $?"
sk_start "$httpd" "$cancho" "$base/open" 64 open
mkcurl "$port"
request GET /vcs/v1/refs
echo "with open: $(/bin/sh "$base/curl.sh" < "$base/req.bin" 2>/dev/null | head -1 | tr -d '\r')"
sk_stop
sk_start "$httpd" "$cancho" "$base/sig" 64
mkcurl "$port"
echo "a store with a root, no open: $(/bin/sh "$base/curl.sh" < "$base/req.bin" 2>/dev/null | head -1 | tr -d '\r')"
sk_stop
