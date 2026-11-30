#!/usr/bin/env python3
"""count_prims.py -- the instructions one call of an operation of tests/programs/tls_prims_bench.cho executes, and in which functions
(docs/native-wide.md section 2). Not a test of the gate: it counts, for the design of a change and its measurement.

    python3 scripts/count_prims.py x86 PROGRAM OP SIZE [ROUNDS]    the program built for linux (x86-64), run under valgrind's callgrind
    python3 scripts/count_prims.py a64 PROGRAM OP SIZE [ROUNDS]    built for linux-aarch64, run under qemu-aarch64 -d in_asm,exec,nochain

The bench is run twice, with ROUNDS (default 1) and twice as many calls (its fourth argument, `rounds`), and the difference is divided by
ROUNDS: what is printed is one call, without the setup, the startup and the printing. The first line is the total; then the functions, each
by the instructions executed in it (not in what it calls), the most first; `TOP` in the environment says how many (default 12).

On AArch64 every translated block qemu runs is logged (`nochain` stops it from jumping block to block unseen) with its address, and each
block's instructions once with their bytes; a block is found in the program's `.text` by its bytes to learn where the program was loaded,
and each instruction is given to the function whose symbol holds its address. Nothing is sampled: both counts are exact for the program's
own code. Needs valgrind, qemu-aarch64 with the cross C library in /usr/aarch64-linux-gnu, nm and objdump."""
import bisect
import collections
import os
import re
import subprocess
import sys
import tempfile


def functions(program):
    out = subprocess.run(["nm", "-S", "--defined-only", program], capture_output=True, text=True, check=True).stdout
    found = []
    for line in out.splitlines():
        p = line.split()
        if len(p) == 4 and p[2] in "tTwW":
            found.append((int(p[0], 16), int(p[1], 16), p[3]))
    found.sort()
    return found


def text_of(program):
    out = subprocess.run(["objdump", "-h", program], capture_output=True, text=True, check=True).stdout
    for line in out.splitlines():
        p = line.split()
        if len(p) >= 6 and p[1] == ".text":
            size, address, offset = int(p[2], 16), int(p[3], 16), int(p[5], 16)
            with open(program, "rb") as f:
                return address, f.read()[offset:offset + size]
    raise SystemExit("count_prims: %s has no .text" % program)


def x86(program, op, size, rounds):
    with tempfile.TemporaryDirectory() as d:
        log = os.path.join(d, "callgrind")
        subprocess.run(["valgrind", "--tool=callgrind", "--callgrind-out-file=" + log, program, "1", "1", str(op), str(rounds), str(size)],
                       capture_output=True, check=True)
        out = subprocess.run(["callgrind_annotate", "--threshold=100", log], capture_output=True, text=True, check=True).stdout
    per = collections.Counter()
    total = 0
    for line in out.splitlines():
        m = re.match(r"\s*([\d,]+)\s+\(\s*[\d.]+%\)\s+(.*)", line)
        if not m:
            continue
        n = int(m.group(1).replace(",", ""))
        what = m.group(2)
        if what.startswith("PROGRAM TOTALS"):
            total = n
        else:
            per[what.split(":", 1)[1].split(" ")[0] if ":" in what else what] += n
    return total, per


def a64(program, op, size, rounds):
    fs = functions(program)
    starts = [f[0] for f in fs]
    address, text = text_of(program)
    blocks = {}
    runs = collections.Counter()
    with tempfile.TemporaryDirectory() as d:
        log = os.path.join(d, "qemu.log")
        subprocess.run(["qemu-aarch64", "-L", "/usr/aarch64-linux-gnu", "-d", "in_asm,exec,nochain", "-D", log, program,
                        "1", "1", str(op), str(rounds), str(size)], capture_output=True, check=True)
        at = None
        words = []
        with open(log, errors="replace") as f:
            for line in f:
                if line.startswith("Trace "):
                    runs[int(re.search(r"/([0-9a-f]{16})/", line).group(1), 16)] += 1
                elif line.startswith("0x") and line.rstrip().endswith(":"):
                    if at is not None:
                        blocks[at] = bytes.fromhex("".join(words))
                    at = int(line.split(":")[0], 16)
                    words = []
                elif line.startswith("OBJD-T: "):
                    words.append(line[8:].strip())
        if at is not None:
            blocks[at] = bytes.fromhex("".join(words))
    base = None
    for a, b in blocks.items():
        if len(b) >= 24:
            i = text.find(b)
            if i >= 0 and text.find(b, i + 1) < 0 and (a - (address + i)) % 4096 == 0:
                base = a - (address + i)
                break
    per = collections.Counter()
    total = 0
    for a, n in runs.items():
        k = len(blocks.get(a, b"")) // 4
        total += k * n
        for j in range(k):
            x = a + 4 * j - (base or 0)
            i = bisect.bisect_right(starts, x) - 1
            if base is not None and i >= 0 and fs[i][0] <= x < fs[i][0] + max(fs[i][1], 4):
                per[fs[i][2]] += n
            else:
                per["(elsewhere)"] += n
    return total, per


def main():
    if len(sys.argv) < 5 or sys.argv[1] not in ("x86", "a64"):
        raise SystemExit(__doc__)
    run = x86 if sys.argv[1] == "x86" else a64
    program, op, size = os.path.abspath(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
    rounds = int(sys.argv[5]) if len(sys.argv) > 5 else 1
    t1, p1 = run(program, op, size, rounds)
    t2, p2 = run(program, op, size, 2 * rounds)
    print("total %d" % ((t2 - t1) // rounds))
    diff = collections.Counter({k: (p2[k] - p1[k]) // rounds for k in set(p1) | set(p2) if p2[k] != p1[k]})
    for k, v in diff.most_common(int(os.environ.get("TOP", "12"))):
        print("  %10d %s" % (v, k))


main()
