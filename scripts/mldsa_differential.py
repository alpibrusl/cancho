#!/usr/bin/env python3
"""Differential test of `std.mldsa`'s verification against pyca/cryptography's ML-DSA (docs/mldsa-results.md section 3).

    python3 scripts/mldsa_differential.py <driver> [<count>] [<seed>]

`driver` is `tests/programs/mldsa_driver.cho` built with `cancho build --std`. For each of `count` (default 10,000)
random cases, at a level drawn from 44, 65 and 87, a key from a random seed signs a random message (0 to 300 bytes)
with a random context (0 to 255 bytes), there, and six verdicts are compared, here against there:

    the signature        as it was made
    a bit of it          one bit of the signature changed
    a bit of the message one bit of the message changed (a byte added when it is empty)
    another context      one bit of the context changed, or a byte added when it is empty
    a bit of the key     one bit of the public key changed
    bytes nobody made    random bytes of the signature's length

The verdict is `ok` or a refusal: there, whether `verify` raised. Exit status 1 on any difference.
"""
import random
import subprocess
import sys

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric import mldsa

KEYS = {44: mldsa.MLDSA44PrivateKey, 65: mldsa.MLDSA65PrivateKey, 87: mldsa.MLDSA87PrivateKey}
PUBLIC = {44: mldsa.MLDSA44PublicKey, 65: mldsa.MLDSA65PublicKey, 87: mldsa.MLDSA87PublicKey}


def flip(rng, data):
    if not data:
        return bytes([rng.randrange(256)])
    out = bytearray(data)
    out[rng.randrange(len(out))] ^= 1 << rng.randrange(8)
    return bytes(out)


def there(level, pk, msg, ctx, sig):
    try:
        PUBLIC[level].from_public_bytes(pk).verify(sig, msg, ctx)
        return "ok"
    except InvalidSignature:
        return "refused"


def hexa(data):
    return data.hex() if data else "-"


def main():
    driver = sys.argv[1]
    count = int(sys.argv[2]) if len(sys.argv) > 2 else 10000
    rng = random.Random(int(sys.argv[3]) if len(sys.argv) > 3 else 204)
    checks = bad = valid = 0
    for at in range(0, count, 200):
        lines, wants = [], []
        for _ in range(min(200, count - at)):
            level = rng.choice((44, 65, 87))
            key = KEYS[level].from_seed_bytes(rng.randbytes(32))
            pk = key.public_key().public_bytes_raw()
            msg = rng.randbytes(rng.randrange(301))
            ctx = rng.randbytes(rng.choice((0, rng.randrange(256))))
            sig = key.sign(msg, ctx)
            for p, m, c, s in (
                (pk, msg, ctx, sig),
                (pk, msg, ctx, flip(rng, sig)),
                (pk, flip(rng, msg), ctx, sig),
                (pk, msg, flip(rng, ctx), sig),
                (flip(rng, pk), msg, ctx, sig),
                (pk, msg, ctx, rng.randbytes(len(sig))),
            ):
                lines.append(f"V {level} {hexa(p)} {hexa(m)} {hexa(c)} {hexa(s)}")
                wants.append(there(level, p, m, c, s))
        run = subprocess.run([driver], input=("\n".join(lines) + "\n").encode(), capture_output=True)
        got = run.stdout.decode().split("\n")[:-1]
        if run.returncode != 0 or len(got) != len(lines):
            sys.exit(f"the driver stopped: status {run.returncode}, {len(got)} answers of {len(lines)}")
        for line, want, answer in zip(lines, wants, got):
            checks += 1
            here = "ok" if answer == "ok" else "refused"
            valid += want == "ok"
            if here != want or (answer != "ok" and answer != "mldsa-bad-signature"):
                bad += 1
                if bad <= 5:
                    print(f"DIFFERENT: {line[:80]}...\n  here {answer}, there {want}")
    print(f"{checks} checks ({valid} valid there), {bad} differences")
    sys.exit(1 if bad else 0)


main()
