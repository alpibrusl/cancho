#!/usr/bin/env python3
"""`packages/tls`'s client and X25519MLKEM768 against services on the internet (docs/tls-parity.md section 7.2).

    python3 scripts/tls_public_hybrid.py <tls_many> [<host> ...]

`tls_many` is `tests/programs/tls_many.cho` built with `packages/tls` and `packages/x509`. For each host (those of
HOSTS when none is given), on port 443, with the machine's own roots (`SSL_CERT_FILE`, else
/etc/ssl/certs/ca-certificates.crt) and the machine's clock: one connection with the setting `offer`, and one with
`require`. A row is ok when the handshake completes, the chain and the name verify, the server's answer is read to
its close, and `tls.group` says X25519MLKEM768. Under `offer` that is the server's choice between two shares; under
`require` there was no other share.

This is a measurement of the day it is run, not a test of the code: the hosts are other people's, and what they
answer can change. A host that does not resolve or does not accept a connection is `not reached` and fails nothing,
so a machine with no way out (or with a proxy that ends TLS itself, where the peer would be the proxy) prints that
for every row. Exit status 1 if a host that was reached gave anything else than the above; 2 if none was reached.
"""
import os
import socket
import subprocess
import sys

HOSTS = ["www.cloudflare.com", "www.google.com", "github.com", "www.wikipedia.org"]
HYBRID = 4588


def main():
    exe = os.path.abspath(sys.argv[1])
    hosts = sys.argv[2:] or HOSTS
    roots = open(os.environ.get("SSL_CERT_FILE") or "/etc/ssl/certs/ca-certificates.crt", "rb").read()
    ok = failed = reached = 0
    for host in hosts:
        try:
            ip = socket.getaddrinfo(host, 443, socket.AF_INET, socket.SOCK_STREAM)[0][4][0]
            socket.create_connection((ip, 443), timeout=10).close()
        except OSError as e:
            print(f"{host}: not reached ({e})")
            continue
        reached += 1
        for mode in ("offer", "require"):
            try:
                out = subprocess.run([exe, ip, "443", host, "1", "65536", "-", mode], input=roots, capture_output=True,
                                     timeout=60).stdout.decode(errors="replace").splitlines()
            except subprocess.TimeoutExpired:
                out = ["(no answer in 60 s)"]
            lines = [l for l in out if l and l[0].isdigit()]
            f = lines[0].split() if lines else []
            good = len(f) > 3 and f[2] == "ok" and f[-1] == f"group={HYBRID}"
            print(f"{host}, client {mode}: {'ok, X25519MLKEM768, ' + f[3] + ' bytes read' if good else 'FAILED ' + ' | '.join(out)[-300:]}")
            ok += good
            failed += not good
    print(f"{ok + failed} rows, {ok} ok, {failed} failed, {len(hosts) - reached} hosts not reached")
    sys.exit(1 if failed else 2 if reached == 0 else 0)


if __name__ == "__main__":
    main()
