#!/usr/bin/env python3
"""`packages/tls`'s client and X25519MLKEM768 against services on the internet (docs/tls-parity.md section 7.2).

    python3 scripts/tls_public_hybrid.py <tls_many> [<host> ...]

`tls_many` is `tests/programs/tls_many.cho` built with `packages/tls` and `packages/x509`. For each host (those of
HOSTS when none is given), on port 443, with the machine's own roots (`SSL_CERT_FILE`, else
/etc/ssl/certs/ca-certificates.crt) and the machine's clock: one connection with the setting `offer`, and one with
`require`. Each line says what the host did: the group `tls.group` answers (4588 is X25519MLKEM768, 29 X25519) and
how the connection ended. Under `offer` the group is the server's choice between two shares.

A row is ok when the handshake completes with the chain and the name verified, and the two settings agree with each
other: a host that took the hybrid under `offer` takes it under `require`, and a host that took a classical group is
refused by the client under `require`, `tls-pq-required`. A host that ends its answer without a close_notify
(`tls-peer-closed` after bytes were read; some do) is said so and is ok: the handshake was done and data came.

This is a measurement of the day it is run, not a test of the code: the hosts are other people's, and what they
answer can change. A host that does not resolve or does not accept a connection is `not reached` and fails nothing,
so a machine with no way out (or with a proxy that ends TLS itself, where the peer would be the proxy) prints that
for every row. Exit status 1 if a row was not ok; 2 if no host was reached.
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
        took = None
        for mode in ("offer", "require"):
            try:
                out = subprocess.run([exe, ip, "443", host, "1", "65536", "-", mode], input=roots, capture_output=True,
                                     timeout=60).stdout.decode(errors="replace").splitlines()
            except subprocess.TimeoutExpired:
                out = ["(no answer in 60 s)"]
            lines = [l for l in out if l and l[0].isdigit()]
            f = lines[0].split() if lines else ["", "", "nothing", "0", "", "group=0"]
            tag, read, group = f[2], int(f[3]), int(f[-1].split("=")[1])
            done = tag == "ok" or (tag == "tls-peer-closed" and read > 0)
            end = "" if tag == "ok" else ", ended without a close_notify" if done else ""
            if mode == "offer":
                took = group if done else None
                good = done
                said = f"group {group}{' (X25519MLKEM768)' if group == HYBRID else ''}, {read} bytes read{end}" if done else tag
            elif took == HYBRID:
                good = done and group == HYBRID
                said = f"group {group} (X25519MLKEM768), {read} bytes read{end}" if good else tag
            else:
                good = took is not None and tag == "tls-pq-required"
                said = "refused by the client, tls-pq-required: the host has no hybrid" if good else tag
            print(f"{host}, client {mode}: {said}: {'ok' if good else 'FAILED ' + ' | '.join(out)[-300:]}")
            ok += good
            failed += not good
    print(f"{ok + failed} rows, {ok} ok, {failed} failed, {len(hosts) - reached} hosts not reached")
    sys.exit(1 if failed else 2 if reached == 0 else 0)


if __name__ == "__main__":
    main()
