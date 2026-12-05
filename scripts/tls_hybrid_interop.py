#!/usr/bin/env python3
"""`packages/tls`'s client and its post-quantum setting against servers that have the hybrid group, and servers
that do not (docs/mlkem.md sections 7.2, 7.4 and 7.5).

    python3 scripts/tls_hybrid_interop.py <tls_many>

`tls_many` is `tests/programs/tls_many.cho` built with `packages/tls` and `packages/x509`. Each row is one server
and one setting of the client (`off`, `offer`, `require`): four connections at once, and what every one of them
must end with, the group `tls.group` then answers (4588 is X25519MLKEM768, 29 X25519, 23 P-256) or the refusal's
tag. The servers:

    python   Python's `ssl`, which must be on OpenSSL 3.5 or later: left to its own groups (the hybrid first),
             held to X25519, and held to TLS 1.2
    go       Go's crypto/tls, 1.24 or later (scripts/interop/go_server.go): its own groups (the hybrid among them),
             the hybrid alone, X25519 alone, P-256 alone (so a HelloRetryRequest comes first), and TLS 1.2

    python3 scripts/tls_hybrid_interop.py <tls_many> --cost

prints instead the client's CPU a full handshake in each setting, against Python's `ssl` left to its own groups:
`tls_many` with 200 connections less `tls_many` with 1, over 199, the least of seven.

A server this machine cannot run is skipped, with the reason. One line a row, then a count. Exit status 1 if a row
failed or no server could run.
"""
import datetime
import os
import resource
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import threading

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOST = "hybrid.cancho.test"
HYBRID, X25519, P256 = 4588, 29, 23


def identity(work):
    """A P-256 CA and a leaf for HOST: c.pem (the leaf), k.pem, ca.pem."""
    now = datetime.datetime.now(datetime.timezone.utc)
    ca_key, key = ec.generate_private_key(ec.SECP256R1()), ec.generate_private_key(ec.SECP256R1())
    ca_name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "hybrid interop CA")])
    ca = (x509.CertificateBuilder().subject_name(ca_name).issuer_name(ca_name).public_key(ca_key.public_key())
          .serial_number(1).not_valid_before(now - datetime.timedelta(days=1)).not_valid_after(now + datetime.timedelta(days=2))
          .add_extension(x509.BasicConstraints(True, None), True).sign(ca_key, hashes.SHA256()))
    leaf = (x509.CertificateBuilder().subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, HOST)]))
            .issuer_name(ca_name).public_key(key.public_key()).serial_number(2)
            .not_valid_before(now - datetime.timedelta(days=1)).not_valid_after(now + datetime.timedelta(days=2))
            .add_extension(x509.SubjectAlternativeName([x509.DNSName(HOST)]), False).sign(ca_key, hashes.SHA256()))
    pem = serialization.Encoding.PEM
    open(f"{work}/c.pem", "wb").write(leaf.public_bytes(pem))
    open(f"{work}/k.pem", "wb").write(key.private_bytes(pem, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    open(f"{work}/ca.pem", "wb").write(ca.public_bytes(pem))
    return ca.public_bytes(pem)


class PythonServer:
    """A threaded `ssl` server: each request answered, then close_notify."""

    def __init__(self, work, groups=None, tls12=False):
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(f"{work}/c.pem", f"{work}/k.pem")
        if groups:
            ctx.set_ecdh_curve(groups)
        if tls12:
            ctx.maximum_version = ssl.TLSVersion.TLSv1_2
        self.listener = socket.socket()
        self.listener.bind(("127.0.0.1", 0))
        self.listener.listen(16)
        self.port = self.listener.getsockname()[1]
        self.ctx = ctx
        threading.Thread(target=self.accept, daemon=True).start()

    def accept(self):
        while True:
            try:
                conn, _ = self.listener.accept()
            except OSError:
                return
            threading.Thread(target=self.serve, args=(conn,), daemon=True).start()

    def serve(self, conn):
        try:
            t = self.ctx.wrap_socket(conn, server_side=True)
            got = b""
            while b"\r\n\r\n" not in got:
                chunk = t.recv(65536)
                if not chunk:
                    return
                got += chunk
            t.sendall(b"HTTP/1.0 200 OK\r\n\r\nhello, cancho")
            t.unwrap()
        except (OSError, ssl.SSLError):
            pass
        finally:
            conn.close()

    def stop(self):
        self.listener.close()


class GoServer:
    def __init__(self, exe, work, version, groups):
        s = socket.socket()
        s.bind(("127.0.0.1", 0))
        self.port = s.getsockname()[1]
        s.close()
        env = dict(os.environ)
        env.pop("GROUPS", None)
        if groups:
            env["GROUPS"] = groups
        self.proc = subprocess.Popen([exe, str(self.port), "c.pem", "k.pem", version], cwd=work, env=env,
                                     stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        assert self.proc.stdout.readline().strip() == b"ready"

    def stop(self):
        self.proc.kill()
        self.proc.wait()


def connect(exe, port, roots, mode, resume=False):
    """Each connection's (tag, group), and for `resume` whether the second round's resumed."""
    argv = [exe, "127.0.0.1", str(port), HOST, "4", "65536", "resume" if resume else "-", mode]
    out = subprocess.run(argv, input=roots, capture_output=True, timeout=120).stdout.decode().splitlines()
    rows = [l.split() for l in out if l and l[0].isdigit()]
    return [(f[2], int(f[-1].split("=")[1]), "resumed" in f) for f in rows]


def judge(got, want_tag, want_group, count=4):
    if len(got) != count:
        return f"{len(got)} connections reported, wanted {count}"
    for tag, group, _ in got:
        if tag != want_tag:
            return f"ended {tag}, wanted {want_tag}"
        if want_tag == "ok" and group != want_group:
            return f"agreed on group {group}, wanted {want_group}"
    return "ok"


def cost(exe, work, roots):
    server = PythonServer(work)

    def cpu(n, mode):
        before = resource.getrusage(resource.RUSAGE_CHILDREN)
        out = subprocess.run([exe, "127.0.0.1", str(server.port), HOST, str(n), "64", "-", mode], input=roots,
                             capture_output=True).stdout.decode()
        assert f"done ok={n} failed=0" in out, out[-200:]
        after = resource.getrusage(resource.RUSAGE_CHILDREN)
        return (after.ru_utime + after.ru_stime) - (before.ru_utime + before.ru_stime)

    for mode in ("off", "offer", "require"):
        best = min((cpu(200, mode) - cpu(1, mode)) / 199 for _ in range(7))
        print(f"client {mode}: {best * 1000:.2f} ms of CPU a handshake")
    server.stop()


def main():
    exe = os.path.abspath(sys.argv[1])
    work = tempfile.mkdtemp(prefix="tls-hybrid-")
    roots = identity(work)
    if sys.argv[2:3] == ["--cost"]:
        if ssl.OPENSSL_VERSION_INFO < (3, 5):
            sys.exit(f"not run: {ssl.OPENSSL_VERSION} has no X25519MLKEM768")
        cost(exe, work, roots)
        shutil.rmtree(work, ignore_errors=True)
        return
    ok = failed = ran = 0

    def row(name, server, mode, tag, group, resume=False):
        nonlocal ok, failed
        got = connect(exe, server.port, roots, mode, resume)
        verdict = judge(got, tag, group, 8 if resume else 4)
        if verdict == "ok" and resume and sum(1 for g in got[4:] if g[2]) != 4:
            verdict = f"{sum(1 for g in got[4:] if g[2])} of 4 resumed"
        want = f"group {group}" if tag == "ok" else tag
        print(f"{name}, client {mode}{' (and resumed)' if resume else ''}: {want}: {verdict}")
        ok += verdict == "ok"
        failed += verdict != "ok"

    # ---- Python's ssl ----
    if ssl.OPENSSL_VERSION_INFO < (3, 5):
        print(f"python: not run, its {ssl.OPENSSL_VERSION} has no X25519MLKEM768 (3.5 or later has)")
    else:
        ran += 1
        name = f"python ({ssl.OPENSSL_VERSION.split(' 2')[0]})"
        for label, kw, wants in [
                ("its own groups", {}, [("off", "ok", X25519), ("offer", "ok", HYBRID), ("require", "ok", HYBRID)]),
                ("X25519 only", {"groups": "X25519"},
                 [("off", "ok", X25519), ("offer", "ok", X25519), ("require", "tls-pq-required", 0)]),
                ("P-256 only", {"groups": "prime256v1"}, [("offer", "ok", P256), ("require", "tls-pq-required", 0)]),
                ("TLS 1.2 only", {"tls12": True}, [("offer", "ok", X25519), ("require", "tls-pq-required", 0)])]:
            server = PythonServer(work, **kw)
            for mode, tag, group in wants:
                row(f"{name}, {label}", server, mode, tag, group)
            if not kw:
                row(f"{name}, {label}", server, "offer", "ok", HYBRID, resume=True)
            server.stop()

    # ---- Go ----
    go = shutil.which("go")
    version = subprocess.run(["go", "version"], capture_output=True, text=True).stdout.split()[2] if go else ""
    if not go:
        print("go: not run, `go` is not installed")
    elif tuple(int(x) for x in version[2:].split(".")[:2]) < (1, 24):
        print(f"go: not run, {version} has no X25519MLKEM768 (1.24 or later has)")
    else:
        built = subprocess.run(["go", "build", "-o", f"{work}/go_server", f"{ROOT}/scripts/interop/go_server.go"],
                               cwd=work, capture_output=True, text=True, env=dict(os.environ, GOFLAGS="-mod=mod"))
        if built.returncode != 0:
            print(f"go: not run, {built.stderr.strip()[-200:]}")
        else:
            ran += 1
            for label, v, groups, wants in [
                    ("its own groups", "1.3", None, [("off", "ok", X25519), ("offer", "ok", HYBRID), ("require", "ok", HYBRID)]),
                    ("the hybrid only", "1.3", "hybrid",
                     [("off", "tls-alert", 0), ("offer", "ok", HYBRID), ("require", "ok", HYBRID)]),
                    ("X25519 only", "1.3", "x25519", [("offer", "ok", X25519), ("require", "tls-pq-required", 0)]),
                    ("P-256 only", "1.3", "p256", [("offer", "ok", P256), ("require", "tls-pq-required", 0)]),
                    ("TLS 1.2 only", "1.2", None, [("offer", "ok", X25519), ("require", "tls-pq-required", 0)])]:
                server = GoServer(f"{work}/go_server", work, v, groups)
                for mode, tag, group in wants:
                    row(f"go ({version}), {label}", server, mode, tag, group)
                if label in ("its own groups", "the hybrid only"):
                    row(f"go ({version}), {label}", server, "offer", "ok", HYBRID, resume=True)
                server.stop()
    shutil.rmtree(work, ignore_errors=True)
    print(f"{ok + failed} rows, {ok} ok, {failed} failed")
    sys.exit(1 if failed or ran == 0 else 0)


if __name__ == "__main__":
    main()
