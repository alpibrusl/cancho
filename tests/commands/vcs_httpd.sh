# vcs_httpd.sh -- the HTTP server of the remote protocol (#893 slice S2, docs/vcs-http.md section 7.3): `examples/vcs_httpd` in front of a store, a client that is `curl`.
# H1 the same requests through a socket and through `serve --stdio` give the same bytes; H2 push, pull and clone through the socket; H3 refusals (a body over the limit is 413 before
# it is sent, malformed requests, an unknown route) and the server keeps serving; H4 a thousand idle connections and a request served meanwhile; H5 the authority report.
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

mkdir srv a b c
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
q srv init
q b init

sk_start "$httpd" "$cancho" "$base/a" 64
mkcurl "$port"
echo "== H1 the same requests through a socket and through a pipe, byte for byte"
set -- $(ids a)
h2=$1
printf '%s\n%064d\n' "$h2" 7 > "$base/lines.txt"
: > "$base/none.txt"
same() { # LABEL METHOD TARGET [BODYFILE]
  request "$2" "$3" "${4:-}"
  (cd "$base/a" && "$cancho" vcs serve --stdio --repo "$base/a" < "$base/req.bin" > "$base/pipe.bin" 2>/dev/null)
  /bin/sh "$base/curl.sh" < "$base/req.bin" > "$base/sock.bin" 2>/dev/null
  # The server leaves out the one line that is about the pipe: `Connection: close` (the connection stays open for the next request).
  at=$(LC_ALL=C grep -a -b -o 'Connection: close' "$base/pipe.bin" | head -1 | cut -d: -f1)
  { head -c "$at" "$base/pipe.bin"; tail -c +$((at + 20)) "$base/pipe.bin"; } > "$base/pipe2.bin"
  if cmp -s "$base/pipe2.bin" "$base/sock.bin"; then echo "$1: same ($(head -1 "$base/sock.bin" | tr -d '\r'))"; else echo "$1: DIFFERENT ($(wc -c < "$base/pipe2.bin" | tr -d ' ') bytes against $(wc -c < "$base/sock.bin" | tr -d ' '))"; fi
}
same "refs" GET /vcs/v1/refs
same "have" POST /vcs/v1/have "$base/lines.txt"
same "fetch main" POST "/vcs/v1/fetch?branch=main" "$base/none.txt"
same "fetch dev" POST "/vcs/v1/fetch?branch=dev" "$base/none.txt"
same "fetch unknown branch" POST "/vcs/v1/fetch?branch=nope" "$base/none.txt"
same "unknown route" GET /vcs/v1/nothing
same "wrong method" POST /vcs/v1/refs
same "ref with no branch" POST /vcs/v1/ref
sk_stop

echo "== H2 push, pull and clone through the socket"
sk_start "$httpd" "$cancho" "$base/srv" 4096
mkcurl "$port"
via="/bin/sh $base/curl.sh"
(cd a && "$cancho" vcs push --via "$via" main --output json 2>&1 | tr -d '\n ' | grep -o '"changes":[0-9]*\|"ok":[a-z]*\|"tag":"[a-z-]*"' | tr '\n' ' '; echo)
(cd a && "$cancho" vcs push --via "$via" dev --output json 2>&1 | tr -d '\n ' | grep -o '"changes":[0-9]*\|"ok":[a-z]*\|"tag":"[a-z-]*"' | tr '\n' ' '; echo)
echo "server holds: main $(ids srv main | wc -l | tr -d ' ') changes, dev $(ids srv dev | wc -l | tr -d ' ')"
[ "$(ids a main)" = "$(ids srv main)" ] && echo "main equal" || echo "main DIFFERENT"
[ "$(ids a dev)" = "$(ids srv dev)" ] && echo "dev equal" || echo "dev DIFFERENT"
(cd srv && "$cancho" vcs verify --output json 2>&1 | grep -c '"ok": *true')
(cd b && "$cancho" vcs pull --via "$via" main --output json 2>&1 | tr -d '\n ' | grep -o '"changes":[0-9]*\|"ok":[a-z]*\|"tag":"[a-z-]*"' | tr '\n' ' '; echo)
files b
(cd . && "$cancho" vcs clone --via "$via" c2 --output json 2>&1 | tr -d '\n ' | grep -o '"ok":[a-z]*\|"tag":"[a-z-]*"' | tr '\n' ' '; echo)
files c2
echo "== H2 a second push of the same history moves nothing"
(cd a && "$cancho" vcs push --via "$via" main --output json 2>&1 | tr -d '\n ' | grep -o '"changes":[0-9]*\|"ok":[a-z]*\|"tag":"[a-z-]*"' | tr '\n' ' '; echo)
sk_stop

echo "== H3 refusals, and the server serves after each"
sk_start "$httpd" "$cancho" "$base/srv" 1
mkcurl "$port"
refuse() { # NAME STATUS REQUEST
    sk_client "open 1
send 1 $3
line 1
ends 1 5000" | sed "s/^/$1: /"
}
refuse 'body over the limit' 413 'POST /vcs/v1/objects HTTP/1.1\r\nHost: t\r\nContent-Length: 100000\r\n\r\n'
refuse 'chunked body over the limit' 413 'POST /vcs/v1/objects HTTP/1.1\r\nHost: t\r\nTransfer-Encoding: chunked\r\n\r\n186a0\r\n'
refuse 'no host' 400 'GET /vcs/v1/refs HTTP/1.1\r\n\r\n'
refuse 'version' 400 'GET /vcs/v1/refs HTTP/2.0\r\nHost: t\r\n\r\n'
sk_client "open 1
send 1 GET /vcs/v1/refs HTTP/1.1\r\nHost: t\r\n\r\n
line 1"
request GET /vcs/v1/refs
echo "server still answers: $(/bin/sh "$base/curl.sh" < "$base/req.bin" | head -1 | tr -d '\r')"
echo "a pack of 20 KB is 413 through curl, the store unchanged"
head -c 20000 /dev/zero > "$base/big.bin"
request POST /vcs/v1/objects "$base/big.bin"
/bin/sh "$base/curl.sh" < "$base/req.bin" | head -1 | tr -d '\r'
sk_stop

echo "== H4 a thousand idle connections do not stop a request being served"
ulimit -n 4096 2>/dev/null
sk_start "$httpd" "$cancho" "$base/srv" 16
mkcurl "$port"
idle=
for i in $(seq 1 63); do
    sk_client "open 0
open 1
open 2
open 3
open 4
open 5
open 6
open 7
open 8
open 9
open 10
open 11
open 12
open 13
open 14
open 15
sleep 8000" > /dev/null 2>&1 &
    idle="$idle $!"
done
sleep 3
request GET /vcs/v1/refs
bad=0
for i in $(seq 1 20); do
    /bin/sh "$base/curl.sh" < "$base/req.bin" 2>/dev/null | head -1 | tr -d '\r' | grep -q '200' || bad=$((bad + 1))
done
echo "requests refused or lost while 1,008 connections are open: $bad of 20"
kill $idle 2>/dev/null
wait $idle 2>/dev/null
sk_stop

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
echo "push main, signed:"; (cd a && "$cancho" vcs push --via "$signed" main --output json 2>&1 | sed -n 's/.*"ok": \(true\|false\).*/ok \1/p;s/.*"tag": "\(.*\)".*/\1/p')
echo "push dev, which the token may not move:"; (cd a && "$cancho" vcs push --via "$signed" dev --output json 2>&1 | sed -n 's/.*"ok": \(true\|false\).*/ok \1/p;s/.*"tag": "\(.*\)".*/\1/p')
rsigned="$cancho vcs keys sign-via --key agent --token $base/read.tok -- /bin/sh $base/curl_sig.sh"
echo "pull main with the read-only token:"; (cd b && "$cancho" vcs pull --via "$rsigned" main --output json 2>&1 | sed -n 's/.*"ok": \(true\|false\).*/ok \1/p;s/.*"tag": "\(.*\)".*/\1/p'); files b
printf 'three\n' > a/f.txt
q a record --all --time 400 --author "$AUTH" --intent-prompt three
echo "push a new change with the read-only token:"; (cd a && "$cancho" vcs push --via "$rsigned" main --output json 2>&1 | sed -n 's/.*"ok": \(true\|false\).*/ok \1/p;s/.*"tag": "\(.*\)".*/\1/p')
sk_stop

echo "== H5 the authority report"
(cd "$root" && "$cancho" authority examples/vcs_httpd/vcs_httpd.cho examples/vcs_httpd/child.cho "$SK_SCRATCH"/httpd-fetch/*.cho --std --output json) > "$base/authority.json"
if grep -q '"ffi"' "$base/authority.json"; then echo "foreign code: yes"; else echo "foreign code: no"; fi
for label in net_in exec conn_accept conn_read conn_write poll clock heap fs_read fs_write file_read file_write dir_read dir_write; do
    if grep -q "\"name\": \"$label" "$base/authority.json"; then echo "reports $label: yes"; else echo "reports $label: no"; fi
done
