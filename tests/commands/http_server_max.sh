# http_server_max.sh -- `packages/http-server`'s `open_at_most` (docs/http-server.md section 15). The program tests/programs/server_max.cho is a
# socket server opened with at most two connections at once, answering every request with its own path. The server is built from the package's
# source (HTTP_SERVER_SOURCE names another file, for a mutant). The client is the cancho program tests/programs/sk_client.cho.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
. tests/support/sk.sh
sk_setup
sk_build server_max tests/programs/server_max.cho "${HTTP_SERVER_SOURCE:-packages/http-server/server.cho}"
max="$SK_SCRATCH/server_max"
# `GET path` kept alive on slot $2, its answer printed.
get() { # PATH SLOT
    printf 'send %s GET %s HTTP/1.1\\r\\nHost: t\\r\\n\\r\\n\nresp %s' "$2" "$1" "$2"
}

echo "== two connections are answered, a third is closed while they are open"
sk_start "$max"
sk_client "open 1
$(get /one 1)
open 2
$(get /two 2)
open 3
send 3 GET /three HTTP/1.1\\r\\nHost: t\\r\\n\\r\\n
ends 3 3000
$(get /one-again 1)
$(get /two-again 2)"
sk_stop

echo "== when one of the two goes, the next connection is answered"
sk_start "$max"
sk_client "open 1
$(get /one 1)
open 2
$(get /two 2)
close 1
sleep 500
open 3
$(get /three 3)
$(get /two-again 2)"
sk_stop

echo "== a max of 0 is taken as 1: one connection is answered, a second is closed"
sk_start "$max" 0
sk_client "open 1
$(get /one 1)
open 2
send 2 GET /two HTTP/1.1\\r\\nHost: t\\r\\n\\r\\n
ends 2 3000
$(get /one-again 1)"
sk_stop
