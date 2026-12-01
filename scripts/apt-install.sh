#!/bin/sh
# apt-install.sh ARGUMENT...: `apt-get update` and `apt-get install -y ARGUMENT...`, the pair tried again after a pause when either fails,
# five times at most (CI's jobs, .github/workflows). A mirror of Ubuntu answering 503 failed tls-assurance twice on #914, and apt does not
# try a 503 again itself, `Acquire::Retries` or not (apt 2.8, measured against a server that answered 503 twice: one request, then failure).
# APT_GET is the command (`sudo apt-get` when not set), APT_TRIES the number of tries and APT_PAUSE the first pause in seconds (20), for the test.
set -u
get=${APT_GET:-sudo apt-get}
tries=${APT_TRIES:-5}
pause=${APT_PAUSE:-20}
n=1
while :; do
    if $get update && $get install -y "$@"; then
        exit 0
    fi
    if [ "$n" -ge "$tries" ]; then
        echo "apt-install: apt-get failed $n times, giving up" >&2
        exit 1
    fi
    echo "apt-install: apt-get failed (try $n of $tries), again in $((pause * n)) s" >&2
    sleep $((pause * n))
    n=$((n + 1))
done
