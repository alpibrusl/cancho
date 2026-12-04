#!/usr/bin/env python3
"""Differential test of `std.mlkem` against pyca/cryptography's ML-KEM-768 (docs/mlkem-results.md section 3).

    python3 scripts/mlkem_differential.py <driver> [<count>] [<seed>]

`driver` is `tests/programs/mlkem_driver.cho` built with `cancho build --std`. For each of `count` (default 10,000)
random seeds, five checks:

    the key              `public_key` of the seed is the other implementation's key
    a ciphertext         the other implementation's ciphertext opens, here, to its secret
    one bit changed      that ciphertext with a bit changed gets, here, the secret it gets there
    bytes nobody made    1,088 random bytes get, here, the secret they get there
    our ciphertext       a ciphertext made here opens, there, to the secret made here

The last is the only one of encapsulation: the other implementation takes no coins, so two ciphertexts cannot be
compared (the vector files of `tests/commands/mlkem.sh` do that). Exit status 1 on any difference.
"""
import random
import subprocess
import sys

from cryptography.hazmat.primitives.asymmetric import mlkem


def main():
    driver = sys.argv[1]
    count = int(sys.argv[2]) if len(sys.argv) > 2 else 10000
    rng = random.Random(int(sys.argv[3]) if len(sys.argv) > 3 else 203)
    checks = bad = 0
    for at in range(0, count, 500):
        lines, wants = [], []
        for _ in range(min(500, count - at)):
            seed = rng.randbytes(64)
            key = mlkem.MLKEM768PrivateKey.from_seed_bytes(seed)
            ek = key.public_key().public_bytes_raw()
            secret, ct = key.public_key().encapsulate()
            changed = bytearray(ct)
            changed[rng.randrange(1088)] ^= 1 << rng.randrange(8)
            nobody = rng.randbytes(1088)
            lines += [f"K {seed.hex()}", f"D {seed.hex()} {ct.hex()}", f"D {seed.hex()} {bytes(changed).hex()}", f"D {seed.hex()} {nobody.hex()}", f"E {ek.hex()} {rng.randbytes(32).hex()}"]
            wants += [ek.hex(), secret.hex(), key.decapsulate(bytes(changed)).hex(), key.decapsulate(nobody).hex(), key]
        run = subprocess.run([driver], input=("\n".join(lines) + "\n").encode(), capture_output=True)
        got = run.stdout.decode().split("\n")[:-1]
        if run.returncode != 0 or len(got) != len(lines):
            sys.exit(f"the driver stopped: status {run.returncode}, {len(got)} answers of {len(lines)}")
        for line, want, answer in zip(lines, wants, got):
            checks += 1
            if isinstance(want, str):
                same = answer == want
            else:
                parts = answer.split(" ")
                same = len(parts) == 2 and len(parts[0]) == 2176 and want.decapsulate(bytes.fromhex(parts[0])).hex() == parts[1]
            if not same:
                bad += 1
                if bad <= 5:
                    print(f"DIFFERENT: {line[:80]}...\n  here {answer[:80]}")
    print(f"{checks} checks, {bad} differences")
    sys.exit(1 if bad else 0)


main()
