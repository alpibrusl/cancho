#!/usr/bin/env python3
"""A dudect-style timing test of `std.mlkem` (docs/mlkem-audit.md section 5).

    cancho build --std [--backend B] tests/programs/mlkem_timing.cho -l tick -L . -o timing
    python3 scripts/mlkem_timing.py ./timing [<samples per test>]

`tick` is the cycle counter `scripts/gcm_timing.py` describes. Each test times one operation many times over
one key, its input from one of two classes picked at random. Welch's t and dudect's crops are
`scripts/gcm_timing.py`'s; |t| below 4.5 is no evidence of a leak. Exit status 1 if any test reaches 4.5.

The tests:
- `encapsulate`: coins of zeros against random coins; one random value of coins, fixed, against random coins.
  The coins are the message, and the seed of every polynomial of noise.
- `decapsulate`: one ciphertext the key made, fixed, against random ones the key made; ciphertexts the key made
  against the same with one bit changed (the first are answered by their secret and the second by the hash that
  stands for a refusal: FIPS 203's implicit rejection, which must not show); ciphertexts the key made against
  1,088 random bytes.

The key is one, of the seed tests/programs/mlkem_timing.cho holds. Ciphertexts are made by pyca/cryptography.
"""
import os
import random
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gcm_timing import max_t  # noqa: E402

from cryptography.hazmat.primitives.asymmetric import mlkem  # noqa: E402

SEED = bytes((i * 37 + 11) & 255 for i in range(64))


def run(exe, op, records):
    data = op.encode() + b"\n" + b"".join(records).hex().encode()
    out = subprocess.run([exe], input=data, capture_output=True, check=True).stdout
    return [int(x) for x in out.decode().split()]


def main():
    exe = sys.argv[1]
    n = int(sys.argv[2]) if len(sys.argv) > 2 else 20000
    rng = random.Random(203)
    public = mlkem.MLKEM768PrivateKey.from_seed_bytes(SEED).public_key()

    def made():
        return public.encapsulate()[1]

    def changed():
        ct = bytearray(made())
        ct[rng.randrange(len(ct))] ^= 1 << rng.randrange(8)
        return bytes(ct)

    one_coins = rng.randbytes(32)
    one_made = made()
    tests = [
        ("E", "encapsulate, coins of zeros", lambda: bytes(32), lambda: rng.randbytes(32)),
        ("E", "encapsulate, fixed coins", lambda: one_coins, lambda: rng.randbytes(32)),
        ("D", "decapsulate, fixed ciphertext", lambda: one_made, made),
        ("D", "decapsulate, made against changed", made, changed),
        ("D", "decapsulate, made against random", made, lambda: rng.randbytes(1088)),
    ]
    leaked = False
    for op, name, first, second in tests:
        # Samples are taken in batches, each one run of the program, the classes interleaved within a batch.
        batch = 20000 if op == "E" else 4000
        samples = []
        while len(samples) < n:
            m = min(batch, n - len(samples) + 100)
            classes = [rng.randrange(2) for _ in range(m)]
            times = run(exe, op, [first() if c == 0 else second() for c in classes])
            assert len(times) == m
            # The first calls of each run warm the caches.
            samples += list(zip(classes, times))[100:]
        t = max_t(samples)
        med = sorted(x for _, x in samples)[len(samples) // 2]
        leaked |= t >= 4.5
        print(f"{name:36} {len(samples)} samples, median {med} cycles, max |t| = {t:.2f}", flush=True)
    sys.exit(1 if leaked else 0)


if __name__ == "__main__":
    main()
