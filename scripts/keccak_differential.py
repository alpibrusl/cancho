#!/usr/bin/env python3
"""Differential test of `std.keccak` against Python's `hashlib`, OpenSSL's SHA-3 underneath (docs/keccak.md section 4).

    python3 scripts/keccak_differential.py <driver> [<count>] [<seed>]

`driver` is `tests/programs/keccak_driver.cho` built with `cancho build --std`. For each of `count` (default 10,000)
rounds, for each of SHA3-256, SHA3-512, SHAKE128 and SHAKE256: a message of a random length (0 to 600 bytes; one round
in fifty 64 to 200 KiB) in one call, and the same absorbed and squeezed in pieces of random sizes; a SHAKE output is
1 to 700 bytes. Eight checks a round. Exit status 1 on any difference.
"""
import hashlib
import random
import subprocess
import sys

FUNCTIONS = {1: hashlib.sha3_256, 2: hashlib.sha3_512, 3: hashlib.shake_128, 4: hashlib.shake_256}


def cases(rng, count):
    for n in range(count):
        for f, make in FUNCTIONS.items():
            size = rng.randrange(64 << 10, 200 << 10) if rng.randrange(50) == 0 else rng.randrange(0, 601)
            msg = rng.randbytes(size)
            out = make().digest_size if f < 3 else rng.randrange(1, 701)
            want = make(msg).digest(out).hex() if f > 2 else make(msg).hexdigest()
            text = msg.hex() or "-"
            yield f"H {f} {out} {text}", want
            yield f"U {f} {out} {rng.randrange(1, 400)} {rng.randrange(1, 400)} {text}", want


def main():
    driver = sys.argv[1]
    count = int(sys.argv[2]) if len(sys.argv) > 2 else 10000
    rng = random.Random(int(sys.argv[3]) if len(sys.argv) > 3 else 202)
    checks = bad = 0
    batch = []
    todo = list(cases(rng, count))
    for at in range(0, len(todo), 2000):
        batch = todo[at:at + 2000]
        run = subprocess.run([driver], input=("\n".join(c for c, _ in batch) + "\n").encode(), capture_output=True)
        got = run.stdout.decode().split("\n")
        for (case, want), answer in zip(batch, got):
            checks += 1
            if answer != want:
                bad += 1
                if bad <= 5:
                    print("differs:", case[:80], "got", answer[:40], "wanted", want[:40])
        if run.returncode != 0 or len(got) != len(batch) + 1:
            print("the driver stopped:", run.stderr.decode()[:200])
            bad += 1
    print(f"{checks} checks, {bad} differences")
    sys.exit(1 if bad else 0)


main()
