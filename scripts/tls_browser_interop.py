#!/usr/bin/env python3
"""`packages/tls`'s server answering a browser (docs/tls-server.md section 14.2; docs/mlkem.md, after slice 7).

    python3 scripts/tls_browser_interop.py <tls_serve> [<chrome>]

`tls_serve` is `tests/programs/tls_serve.cho` built with `packages/tls` and `packages/x509`. The browser is Chrome or
Chromium, headless: the second argument, or `CHROME`, or the first of `google-chrome`, `chromium`, `chromium-browser`
on the path. It is told that `srv.example` is 127.0.0.1 and to use no proxy, and the row's CA is put in a new NSS
database in a new HOME, so the browser checks the chain and the name as it would a site's: nothing is told to ignore
a certificate.

Three rows, each judged by the server's own line for the connection and by the page the browser printed:

    the page         the browser left to itself: the page comes back, and the group agreed is X25519MLKEM768
    again            the same a second time, from a new browser
    a wrong name     `https://127.0.0.1`, which the certificate does not name: the browser refuses, and no page comes

One line a row, then a count. Exit status 1 if a row failed; 2 with `not run` if there is no browser or no `certutil`.
"""
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tls_server_interop as base  # noqa: E402

HYBRID = base.GROUPS["X25519MLKEM768"]
PAGE = "hello from cancho, name srv.example, alpn http/1.1"


def judge(srv, since, want_group, sni, alpn):
    """None when a connection the server saw carried the page as the row asked, else what the server's lines say.

    Chrome opens connections it never uses (a speculative one for the page, closed unread), and the server's line for
    such a connection is `tls-peer-closed`: it is not the page's, so the row is judged by the lines that ended `ok`
    (those of the connection that carried the page) and, if there is none, by the first line there is."""
    lines = srv.conns_after(since)
    if not lines:
        return "no line from the server"
    ok = [l for l in lines if l.split()[2] == "ok"]
    first = None
    for line in ok or lines[:1]:
        bad = base.check(srv, since, None, want_group, False, sni, alpn, line=line)
        if bad is None:
            return None
        first = first or bad
    return first


def browse(chrome, home, url):
    env = dict(os.environ, HOME=home)
    for name in list(env):
        if name.lower() in ("http_proxy", "https_proxy", "all_proxy"):
            del env[name]
    argv = [chrome, "--headless", "--no-sandbox", "--disable-gpu", "--proxy-server=direct://",
            "--host-resolver-rules=MAP srv.example 127.0.0.1", f"--user-data-dir={home}/profile", "--dump-dom", url]
    try:
        r = subprocess.run(argv, capture_output=True, timeout=60, env=env)
    except subprocess.TimeoutExpired:
        return "(the browser did not end in 60 s)"
    return r.stdout.decode(errors="replace")


def main():
    exe = os.path.abspath(sys.argv[1])
    chrome = (sys.argv[2] if len(sys.argv) > 2 else os.environ.get("CHROME")) or next(
        (shutil.which(n) for n in ("google-chrome", "chromium", "chromium-browser") if shutil.which(n)), None)
    if not chrome or not shutil.which("certutil"):
        print("not run: " + ("no Chrome or Chromium was found" if not chrome else "`certutil` (libnss3-tools) is not installed"))
        sys.exit(2)
    version = subprocess.run([chrome, "--version"], capture_output=True, text=True).stdout.strip()
    work = tempfile.mkdtemp(prefix="tls-browser-")
    os.chdir(work)
    base.authority(work)
    db = f"{work}/home/.pki/nssdb"
    os.makedirs(db)
    subprocess.run(["certutil", "-d", f"sql:{db}", "-N", "--empty-password"], check=True, capture_output=True)
    subprocess.run(["certutil", "-d", f"sql:{db}", "-A", "-t", "C,,", "-n", "tls_browser_interop", "-i", "ca.pem"],
                   check=True, capture_output=True)
    srv = base.Server(exe, "http", work)
    rows = []

    def row(name, bad):
        rows.append(bad)
        print(f"{version}, {name}: {'ok' if bad is None else 'FAILED ' + bad}", flush=True)

    for name in ("the page, and the group is X25519MLKEM768", "again, from a new browser"):
        since = srv.mark()
        shutil.rmtree(f"{work}/home/profile", ignore_errors=True)
        out = browse(chrome, f"{work}/home", f"https://srv.example:{srv.port}/")
        bad = None if PAGE in out else f"the browser printed {out.strip()[-200:]!r}"
        row(name, bad or judge(srv, since, HYBRID, "srv.example", "http/1.1"))
    since = srv.mark()
    out = browse(chrome, f"{work}/home", f"https://127.0.0.1:{srv.port}/")
    line = srv.next_conn(since)
    row("a name the certificate does not have: refused by the browser",
        "the page came back" if PAGE in out else None if line and line.split()[2] != "ok" else f"the server's line: {line}")
    srv.stop()
    failed = sum(1 for bad in rows if bad is not None)
    print(f"{len(rows)} rows, {len(rows) - failed} ok, {failed} failed")
    shutil.rmtree(work, ignore_errors=True)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
