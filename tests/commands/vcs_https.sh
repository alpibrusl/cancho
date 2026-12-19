# vcs_https.sh -- the script of tests/commands/tls_scripts.cho for the TLS server of the remote protocol (#893 slice S2b, docs/vcs-http.md section 7.4): examples/vcs_httpd/tls, which is
# examples/https_hello's TLS front with a run of `vcs serve --stdio` where its routes were. The client is curl, given the test CA (a curl that cannot take one -- SecureTransport -- is
# not used: the checks say so and pass, as https_hello's python test does). T1 the authority report, pinned; T2 the transcripts of vcs_httpd over TLS, byte for byte against the pipe;
# T3 push, pull and clone through an https curl wrapper; T4 refusals (a client that does not trust the certificate, plain HTTP to the TLS port, garbage, a request over the cap) and the
# server serves after each.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. One backend (LLVM).
cancho=$1
work=$2
. tests/commands/script_lib.sh
. tests/commands/tls_lib.sh

example="examples/vcs_httpd/tls/vcs_https.cho examples/vcs_httpd/tls/loop.cho examples/vcs_httpd/tls/app.cho examples/vcs_httpd/child.cho examples/https_hello/loop.cho examples/tls_echo/front.cho examples/tls_echo/identity.cho packages/http-server/server.cho $tls_package"

begin "the server reports a bounded authority and no foreign code (labels pinned: https_hello's and exec)"
tls_authority tests/commands/vcs_https.labels $example
end

root=$(pwd)
ca=$root/tests/vectors/tls/echo/ca.pem
AUTH='Ada <ada@example.com>'
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" --output json > "$work/quiet.txt" 2>&1) || { echo "failed: $dir $*"; cat "$work/quiet.txt"; }; }
ids() { (cd "$1" && "$cancho" vcs log "${2:-main}" --output json 2>/dev/null | grep -oE '[0-9a-f]{64}' | awk '!seen[$0]++'); }
request() { # METHOD TARGET [BODYFILE] -> $work/req.bin
  n=0
  [ -n "${3:-}" ] && n=$(wc -c < "$3" | tr -d ' ')
  { printf '%s %s HTTP/1.1\r\nHost: cancho\r\nContent-Length: %s\r\n\r\n' "$1" "$2" "$n"; [ -n "${3:-}" ] && cat "$3"; } > "$work/req.bin"
}
mkcurl() { # PORT: the command `--via` runs, as vcs_httpd.sh's, over https
  cat > "$work/curl.sh" <<EOF
#!/bin/sh
read -r line
method=\${line%% *}
rest=\${line#* }
target=\${rest%% *}
while IFS= read -r l; do l=\${l%?}; [ -z "\$l" ] && break; done
exec curl -s -i --http1.1 --noproxy '*' --cacert $ca --resolve echo.cancho.test:$1:127.0.0.1 -H 'Expect:' -X "\$method" --data-binary @- "https://echo.cancho.test:$1\$target"
EOF
}

begin "the transcripts of the plain server, over TLS, are the pipe's bytes; push, pull and clone move a history; refusals leave the server serving"
if curl -V 2> /dev/null | grep -qi securetransport; then
    echo "# curl here is a SecureTransport build and cannot be given the test CA: skipped" > /dev/null
elif ! command -v curl > /dev/null 2>&1; then
    echo "# no curl: skipped" > /dev/null
elif tls_build vhttps examples/vcs_httpd/tls/vcs_https.cho examples/vcs_httpd/tls/loop.cho examples/vcs_httpd/tls/app.cho examples/vcs_httpd/child.cho examples/https_hello/loop.cho examples/tls_echo/front.cho examples/tls_echo/identity.cho packages/http-server/server.cho $tls_package; then
    certs=$work/certs
    mkdir -p "$certs" "$work/a" "$work/srv" "$work/b"
    cp tests/vectors/tls/echo/first/chain.pem tests/vectors/tls/echo/first/key.pem tests/vectors/tls/echo/first/names "$certs/"
    printf '%s\n%s\nopen\n' "$(cd "$(dirname "$cancho")" && pwd)/$(basename "$cancho")" "$work/srv" > "$certs/vcs-serve"
    printf 'one\n' > "$work/a/f.txt"
    q "$work/a" init
    q "$work/a" record --all --time 100 --author "$AUTH" --intent-prompt base
    printf 'two\n' > "$work/a/f.txt"
    printf 'extra\n' > "$work/a/g.txt"
    q "$work/a" record --all --time 200 --author "$AUTH" --intent-prompt two
    q "$work/a" branch create dev
    q "$work/a" switch dev
    printf 'dev\n' > "$work/a/f.txt"
    q "$work/a" record --all --time 300 --author "$AUTH" --intent-prompt dev
    q "$work/a" switch main
    q "$work/srv" init
    q "$work/b" init
    if tls_start "$work/vh.out" listening -- "$work/vhttps" --port @PORT@ --dir "$certs" --idle 5000 --handshakes 4 --connections 16; then
        mkcurl "$port"
        via="/bin/sh $work/curl.sh"
        # T3: push, pull and clone.
        (cd "$work/a" && "$cancho" vcs push --via "$via" main --output json > "$work/o1.txt" 2>&1)
        (cd "$work/a" && "$cancho" vcs push --via "$via" dev --output json > "$work/o2.txt" 2>&1)
        same "$(grep -c '"ok": *true' "$work/o1.txt" "$work/o2.txt" | tr '\n' ' ' | sed "s#$work/##g")" "o1.txt:1 o2.txt:1 " "both pushes over TLS"
        same "$(ids "$work/srv" main)" "$(ids "$work/a" main)" "the server holds main"
        same "$(ids "$work/srv" dev)" "$(ids "$work/a" dev)" "the server holds dev"
        (cd "$work/b" && "$cancho" vcs pull --via "$via" main --output json > "$work/o3.txt" 2>&1)
        same "$(cat "$work/b/f.txt" "$work/b/g.txt" | tr '\n' ' ')" "two extra " "the pulled files"
        (cd "$work" && "$cancho" vcs clone --via "$via" c2 --output json > "$work/o4.txt" 2>&1)
        same "$(cat "$work/c2/f.txt" "$work/c2/g.txt" | tr '\n' ' ')" "two extra " "the cloned files"
        same "$(cd "$work/srv" && "$cancho" vcs verify --output json 2>&1 | grep -c '"ok": *true')" 1 "the store verifies"
        # T2: the same requests through TLS and through the pipe. The server leaves out `Connection: close` (the connection is kept for the next request).
        printf '%s\n%064d\n' "$(ids "$work/a" main | head -1)" 7 > "$work/lines.txt"
        : > "$work/none.txt"
        for t in "GET /vcs/v1/refs" "POST /vcs/v1/have $work/lines.txt" "POST /vcs/v1/fetch?branch=main $work/none.txt" "POST /vcs/v1/fetch?branch=dev $work/none.txt" "POST /vcs/v1/fetch?branch=nope $work/none.txt" "GET /vcs/v1/nothing" "POST /vcs/v1/refs" "POST /vcs/v1/ref"; do
            # shellcheck disable=SC2086
            set -- $t
            request "$1" "$2" "${3:-}"
            (cd "$work/srv" && "$cancho" vcs serve --stdio --repo "$work/srv" < "$work/req.bin" > "$work/pipe.bin" 2> /dev/null)
            /bin/sh "$work/curl.sh" < "$work/req.bin" > "$work/sock.bin" 2> /dev/null
            at=$(LC_ALL=C grep -a -b -o 'Connection: close' "$work/pipe.bin" | head -1 | cut -d: -f1)
            { head -c "$at" "$work/pipe.bin"; tail -c +$((at + 20)) "$work/pipe.bin"; } > "$work/pipe2.bin"
            cmp -s "$work/pipe2.bin" "$work/sock.bin" || fail "over TLS, $1 $2 did not answer the pipe's bytes ($(wc -c < "$work/pipe2.bin" | tr -d ' ') against $(wc -c < "$work/sock.bin" | tr -d ' '))"
        done
        # T4: refusals, and the server serves after each. Each has a bounded time.
        curl -s -o /dev/null --noproxy '*' --max-time 5 --resolve echo.cancho.test:$port:127.0.0.1 "https://echo.cancho.test:$port/vcs/v1/refs"
        same "$?" 60 "a client that does not trust the certificate"
        curl -s -o /dev/null --noproxy '*' --max-time 5 "http://127.0.0.1:$port/vcs/v1/refs"
        [ "$?" != 0 ] || fail "plain HTTP to the TLS port was answered"
        printf 'GARBAGE GARBAGE GARBAGE\r\n\r\n' | curl -s -o /dev/null --noproxy '*' --max-time 5 -T - "http://127.0.0.1:$port/"
        head -c 5242880 /dev/zero > "$work/big.bin"
        request POST /vcs/v1/objects "$work/big.bin"
        /bin/sh "$work/curl.sh" < "$work/req.bin" 2> /dev/null | head -1 | tr -d '\r' > "$work/big.status"
        case "$(cat "$work/big.status")" in
            "HTTP/1.1 413"*) ;;
            "") ;;
            *) fail "a request over the cap was not refused: $(cat "$work/big.status")" ;;
        esac
        request GET /vcs/v1/refs
        same "$(/bin/sh "$work/curl.sh" < "$work/req.bin" 2> /dev/null | head -1 | tr -d '\r')" "HTTP/1.1 200 OK" "the server serves after the refusals"
        kill -TERM "$spid"
        tls_end
        same "$status" 0 "the server's status after SIGTERM"
    fi
fi
end
