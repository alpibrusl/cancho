#!/usr/bin/env python3
"""Writes tests/vectors/keccak_lengths.txt (docs/keccak.md section 4): Python's hashlib as the second implementation.

    python3 scripts/keccak_lengths.py > tests/vectors/keccak_lengths.txt

For each of the four functions, messages whose lengths sit on and beside the block boundaries (0, 1, and one less
than, exactly, and one more than one, two and three rates), each hashed in one call, hashed in a state that held another message, and absorbed and squeezed in
pieces of 1, 7, one less than the rate and one more than it. SHAKE outputs are one less than, exactly and one more
than one and two rates long. The message of n bytes is the bytes (i * 131 + n) % 256, so the file is the same
every time it is written. One case per line: a line of tests/programs/keccak_driver.cho, ` | `, what it must print.
"""
import hashlib

FUNCTIONS = {1: (hashlib.sha3_256, 136), 2: (hashlib.sha3_512, 72), 3: (hashlib.shake_128, 168), 4: (hashlib.shake_256, 136)}


def main():
    print("# Written by scripts/keccak_lengths.py from Python's hashlib; read by tests/commands/keccak.sh.")
    for f, (make, rate) in FUNCTIONS.items():
        lengths = [0, 1] + [k * rate + d for k in (1, 2, 3) for d in (-1, 0, 1)]
        sizes = [make().digest_size] if f < 3 else [k * rate + d for k in (1, 2) for d in (-1, 0, 1)]
        for at, n in enumerate(lengths):
            msg = bytes((i * 131 + n) % 256 for i in range(n))
            size = sizes[at % len(sizes)]
            want = make(msg).digest(size).hex() if f > 2 else make(msg).hexdigest()
            text = msg.hex() or "-"
            print(f"H {f} {size} {text} | {want}")
            print(f"R {f} {size} {text} | {want}")
            for piece in (1, 7, rate - 1, rate + 1):
                print(f"U {f} {size} {piece} {piece} {text} | {want}")


main()
