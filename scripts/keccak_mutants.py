#!/usr/bin/env python3
"""Mutation check of `std/keccak.cho` (docs/keccak.md section 4).

    python3 scripts/keccak_mutants.py <cancho binary>

Each mutant is the file with one deliberate bug, built as a local module (`keccak`) beside a copy of
`tests/programs/keccak_driver.cho`, and run against the evidence `tests/commands/keccak.sh` uses: the short-message,
variable-output and Monte Carlo files of NIST for the four functions, `tests/vectors/keccak_lengths.txt`, and the
refusal of `absorb` after `squeeze`. A mutant is killed when any answer differs or the driver stops. The unmutated
file is run first and must pass. Exit status 1 if a mutant survives or does not build.
"""
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (name, the text replaced, its replacement). Each `old` must occur exactly once in the file.
MUTANTS = [
    ("theta: a column sum without its last lane", "let c4 = a4 ^ a9 ^ a14 ^ a19 ^ a24;", "let c4 = a4 ^ a9 ^ a14 ^ a19;"),
    ("theta: the neighbour column not rotated", "let d0 = c4 ^ (c1 << 1 | c1 >> 63 & 0x1);", "let d0 = c4 ^ c1;"),
    ("theta: the wrong neighbour", "let d1 = c0 ^ (c2 << 1 | c2 >> 63 & 0x1);", "let d1 = c0 ^ (c3 << 1 | c3 >> 63 & 0x1);"),
    ("rho: a rotation one bit short", "let b16 = t16 << 36 | t16 >> 28 & 0xfffffffff;", "let b16 = t16 << 35 | t16 >> 29 & 0x7ffffffff;"),
    ("rho: the bits that come round not masked (an arithmetic shift)", "let b1 = t1 << 44 | t1 >> 20 & 0xfffffffffff;", "let b1 = t1 << 44 | t1 >> 20;"),
    ("pi: two lanes in each other's place", "let t16 = a5 ^ d0;", "let t16 = a10 ^ d0;"),
    ("chi: the complement left out", "a1 = b1 ^ ~b2 & b3;", "a1 = b1 ^ b2 & b3;"),
    ("chi: the last lane of a row takes the wrong neighbour", "a24 = b24 ^ ~b20 & b21;", "a24 = b24 ^ ~b21 & b20;"),
    ("iota: no round constant", "a0 = b0 ^ ~b1 & b2 ^ rc[round];", "a0 = b0 ^ ~b1 & b2;"),
    ("iota: a wrong constant in the last round", "k[23] = 0x80000000 << 32 | 0x80008008;", "k[23] = 0x80000000 << 32 | 0x80008009;"),
    ("iota: a constant's high half lost", "k[2] = 0x80000000 << 32 | 0x0000808a;", "k[2] = 0x0000808a;"),
    ("twenty-three rounds", "while round < 24 {", "while round < 23 {"),
    ("a lane not written back", "    st[24] = a24;\n", ""),
    ("SHA-3 ended with SHAKE's domain byte", "return start(st, 136, 0x06);", "return start(st, 136, 0x1f);"),
    ("SHAKE256 ended with SHA-3's domain byte", "return start(st, 136, 0x1f);", "return start(st, 136, 0x06);"),
    ("SHA3-512 at SHA3-256's rate", "return start(st, 72, 0x06);", "return start(st, 136, 0x06);"),
    ("SHAKE128 at SHAKE256's rate", "return start(st, 168, 0x1f);", "return start(st, 136, 0x1f);"),
    ("the padding's last bit one lane early", "st[rate - 1 >> 3] = st[rate - 1 >> 3] ^ 0x80 << 56;", "st[rate - 9 >> 3] = st[rate - 9 >> 3] ^ 0x80 << 56;"),
    ("the padding's last bit left out", "        st[rate - 1 >> 3] = st[rate - 1 >> 3] ^ 0x80 << 56;\n", ""),
    ("the domain byte always in the first byte of its lane", "st[at >> 3] = st[at >> 3] ^ st[27] << 8 * (at & 7);", "st[at >> 3] = st[at >> 3] ^ st[27];"),
    ("a state started with the position left as it was", "    while i < 26 {\n        st[i] = 0;", "    while i < 25 {\n        st[i] = 0;"),
    ("absorb: a whole lane taken one byte from the end of the data", "if pos & 7 == 0 && n - i >= 8 {\n            // A whole lane", "if pos & 7 == 0 && n - i >= 7 {\n            // A whole lane"),
    ("absorb: a lane's top byte in the wrong place", "| int_of(data[i + 7]) << 56;", "| int_of(data[i + 7]) << 48;"),
    ("absorb: a single byte always in the first byte of its lane", "st[pos >> 3] = st[pos >> 3] ^ int_of(data[i]) << 8 * (pos & 7);", "st[pos >> 3] = st[pos >> 3] ^ int_of(data[i]);"),
    ("absorb: a full block not permuted", "        if pos == rate {\n            permute(st[0..25]);\n            pos = 0;\n        }\n    }\n    st[25] = pos;\n    return 0;", "        if pos == rate {\n            pos = 0;\n        }\n    }\n    st[25] = pos;\n    return 0;"),
    ("absorb: the position not kept between calls", "    st[25] = pos;\n    return 0;\n}\n\n// Fills", "    return 0;\n}\n\n// Fills"),
    ("absorb: allowed after a squeeze", "    if st[28] != 0 {\n        return -1;\n    }\n", ""),
    ("squeeze: the message ended again at every call", "        st[28] = 1;\n", ""),
    ("squeeze: no permutation between blocks of output", "    while i < n {\n        if pos == rate {\n            permute(st[0..25]);\n            pos = 0;\n        }", "    while i < n {\n        if pos == rate {\n            pos = 0;\n        }"),
    ("squeeze: a lane's bytes in the other order", "out[i + 7] = byte_of(lane >> 56 & 255);", "out[i + 7] = byte_of(lane & 255);"),
    ("squeeze: a single byte always the first of its lane", "out[i] = byte_of(st[pos >> 3] >> 8 * (pos & 7) & 255);", "out[i] = byte_of(st[pos >> 3] & 255);"),
    ("squeeze: the position not kept between calls", "    st[25] = pos;\n    return 0;\n}\n\n// SHA3-256 of", "    return 0;\n}\n\n// SHA3-256 of"),
    ("SHA3-512 through SHA3-256's start", "        start_sha3_512(st);\n        absorb(st, message);", "        start_sha3_256(st);\n        absorb(st, message);"),
    ("SHAKE128 through SHAKE256's start", "        start_shake128(st);\n        absorb(st, message);", "        start_shake256(st);\n        absorb(st, message);"),
]


def rsp(name):
    return open(os.path.join(ROOT, f"tests/vectors/cavp/{name}.rsp")).read().replace("\r", "").split("\n")


def evidence():
    cases, wants = [], []
    for f, name in ((1, "SHA3_256ShortMsg"), (2, "SHA3_512ShortMsg"), (3, "SHAKE128ShortMsg"), (3, "SHAKE128VariableOut"), (4, "SHAKE256ShortMsg"), (4, "SHAKE256VariableOut")):
        bits, msg = -1, ""
        for line in rsp(name):
            if line.startswith("Len = "):
                bits = int(line[6:])
            elif line.startswith("Msg = "):
                msg = "-" if bits == 0 else line[6:]
            elif line.startswith(("MD = ", "Output = ")):
                want = line.split(" = ")[1]
                cases.append(f"H {f} {len(want) // 2} {msg}")
                wants.append(want)
                bits = -1
    for f, name in ((1, "SHA3_256Monte"), (2, "SHA3_512Monte"), (3, "SHAKE128Monte"), (4, "SHAKE256Monte")):
        text = rsp(name)
        outs = [l.split(" = ")[1] for l in text if l.startswith(("MD = ", "Output = "))]
        if f < 3:
            cases.append(f"C {f} " + [l for l in text if l.startswith("Seed = ")][0][7:])
        else:
            least = [int(l.split(" = ")[1].rstrip("]")) // 8 for l in text if "Minimum Output Length" in l][0]
            most = [int(l.split(" = ")[1].rstrip("]")) // 8 for l in text if "Maximum Output Length" in l][0]
            cases.append(f"D {f} {least} {most} " + [l for l in text if l.startswith("Msg = ")][0][6:])
        wants.append(",".join(outs))
    for line in open(os.path.join(ROOT, "tests/vectors/keccak_lengths.txt")):
        if not line.startswith("#"):
            case, want = line.rstrip("\n").split(" | ")
            cases.append(case)
            wants.append(want)
    cases.append("A 3 616263")
    wants.append("refused 5881092dd818bf5cf8a3ddb793fbcba74097d5c526a6d35f97b83351940f2cc844c50af32acd3f2c")
    return cases, wants


def passes(cancho, work, source, cases, wants):
    """None if it does not build, else whether every answer is the wanted one."""
    open(os.path.join(work, "keccak.cho"), "w").write(source.replace("module std.keccak;", "module keccak;", 1))
    exe = os.path.join(work, "driver")
    built = subprocess.run([cancho, "build", os.path.join(work, "driver.cho"), os.path.join(work, "keccak.cho"), "--std", "-o", exe], capture_output=True)
    if built.returncode != 0:
        return None
    try:
        run = subprocess.run([exe], input=("\n".join(cases) + "\n").encode(), capture_output=True, timeout=600)
    except subprocess.TimeoutExpired:
        return False
    return run.returncode == 0 and run.stdout.decode().split("\n")[:-1] == wants


def main():
    cancho = os.path.abspath(sys.argv[1])
    source = open(os.path.join(ROOT, "std/keccak.cho")).read()
    driver = open(os.path.join(ROOT, "tests/programs/keccak_driver.cho")).read()
    assert driver.count("import std.keccak;") == 1
    cases, wants = evidence()
    survived = 0
    with tempfile.TemporaryDirectory() as work:
        open(os.path.join(work, "driver.cho"), "w").write(driver.replace("import std.keccak;", "import keccak;"))
        if passes(cancho, work, source, cases, wants) is not True:
            sys.exit("the unmutated file does not pass its own evidence")
        for name, old, new in MUTANTS:
            if source.count(old) != 1:
                sys.exit(f"mutant `{name}`: its text occurs {source.count(old)} times, not once")
            verdict = passes(cancho, work, source.replace(old, new), cases, wants)
            if verdict is None:
                print(f"DOES NOT BUILD  {name}")
                survived += 1
            elif verdict:
                print(f"SURVIVED        {name}")
                survived += 1
            else:
                print(f"killed          {name}")
    print(f"{len(MUTANTS)} mutants, {len(MUTANTS) - survived} killed, over {len(cases)} cases")
    sys.exit(1 if survived else 0)


main()
