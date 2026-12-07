#!/usr/bin/env python3
"""Mutation check of `std/mldsa.cho` (docs/mldsa-results.md section 4).

    python3 scripts/mldsa_mutants.py <cancho binary>

Each mutant is the file with one deliberate bug, built as a local module (`mldsa`) beside copies of
`tests/programs/mldsa_driver.cho` and `tests/programs/mldsa_bare.cho`, and run through `tests/commands/mldsa.sh`
itself (with the three paths changed): NIST's sigVer samples, Wycheproof's three files, every length of every
argument, bytes nobody chose. A mutant is killed when the transcript is not `tests/commands/mldsa.expected`. The
unmutated file is run first and must pass. Exit status 1 if a mutant survives or does not build.
"""
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (name, the text replaced, its replacement). Each `old` must occur exactly once in the file.
MUTANTS = [
    ("the root of unity", "r = fmul(r, 1753);", "r = fmul(r, 1754);"),
    ("the powers not in bit-reversed order", "z[m] = power1753(bitrev8(m));", "z[m] = power1753(m);"),
    ("the conditional subtraction always subtracts", "return wrapping_add(r, q() & value_barrier(r >> 63));", "return r;"),
    ("the reduction folds 2^23 as 2^13", "var r = wrapping_add(wrapping_mul(a >> 23, 8191), a & 8388607);", "var r = wrapping_add(wrapping_mul(a >> 23, 8192), a & 8388607);"),
    ("the reduction one fold short", "    r = wrapping_add(wrapping_mul(r >> 23, 8191), r & 8388607);\n    return csub(r);", "    return csub(r);"),
    ("NTT: the constants from 0", "var m = 0;\n    var n = 128;", "var m = 1;\n    var n = 128;"),
    ("NTT: one layer short", "while n >= 1 {", "while n >= 2 {"),
    ("NTT: the two halves of a butterfly in each other's place", "w[f + j + n] = fsub(w[f + j], t);\n                w[f + j] = fadd(w[f + j], t);", "w[f + j + n] = fadd(w[f + j], t);\n                w[f + j] = fsub(w[f + j], t);"),
    ("inverse NTT: the constants not negated", "let z = q() - zetas[m];", "let z = zetas[m];"),
    ("inverse NTT: the difference the other way round", "w[f + j + n] = fmul(z, fsub(t, w[f + j + n]));", "w[f + j + n] = fmul(z, fsub(w[f + j + n], t));"),
    ("inverse NTT: one layer short", "while n < 256 {\n        var start = 0;", "while n < 128 {\n        var start = 0;"),
    ("inverse NTT: the wrong inverse of 256", "w[f + i] = fmul(w[f + i], 8347681);", "w[f + i] = fmul(w[f + i], 8347682);"),
    ("inverse NTT: no division by 256", "        w[f + i] = fmul(w[f + i], 8347681);\n", ""),
    ("c t1 added, not subtracted", "mul_sub(w, sum, c, one);", "mul_add(w, sum, c, one);"),
    ("t1 shifted by 12, not d = 13", "unpack(w, one, 10, 13, pk, 32 + 320 * row);", "unpack(w, one, 10, 12, pk, 32 + 320 * row);"),
    ("t1 read at the wrong offset", "unpack(w, one, 10, 13, pk, 32 + 320 * row);", "unpack(w, one, 10, 13, pk, 31 + 320 * row);"),
    ("w1: two coefficients a byte in the other order", "out[p] = byte_of(w[f + i] | (w[f + i + 1] << 4));", "out[p] = byte_of(w[f + i + 1] | (w[f + i] << 4));"),
    ("w1: six bits packed as five", "(w[f + i + 1] << 6) | (w[f + i + 2] << 12) | (w[f + i + 3] << 18)", "(w[f + i + 1] << 5) | (w[f + i + 2] << 10) | (w[f + i + 3] << 15)"),
    ("rho one byte off", "copy_into(b[360..392], pk[0..32]);", "copy_into(b[360..392], pk[1..33]);"),
    ("matrix: the row and the column in the other order", "sample_entry(w, one, col, row, b);", "sample_entry(w, one, row, col, b);"),
    ("matrix: the top bit of a candidate kept", "((int_of(b[p + 2]) & 127) << 16)", "((int_of(b[p + 2]) & 255) << 16)"),
    ("matrix: SHAKE256 for the stream", "keccak.start_shake128(w[0..29]);", "keccak.start_shake256(w[0..29]);"),
    ("matrix: the stream begun again for each block", "    var n = 0;\n    while n < 256 {\n        keccak.squeeze(w[0..29], b[192..360]);", "    var n = 0;\n    while n < 256 {\n        keccak.start_shake128(w[0..29]);\n        keccak.absorb(w[0..29], b[360..394]);\n        keccak.squeeze(w[0..29], b[192..360]);"),
    ("challenge: the signs read one place on", "let k = i + t - 256;", "let k = i + t - 255;"),
    ("challenge: a position equal to i drawn again", "while j > i {", "while j >= i {"),
    ("challenge: every sign +1", "w[f + j] = q() - 1;", "w[f + j] = 1;"),
    ("challenge: one 1 short", "sample_in_ball(w, c, sig[0..ct], tau(level), b);", "sample_in_ball(w, c, sig[0..ct], tau(level) - 1, b);"),
    ("challenge: from the first 32 bytes of c~ only", "keccak.absorb(w[0..29], ct);", "keccak.absorb(w[0..29], ct[0..32]);"),
    ("z: a coefficient at gamma1 - beta taken", "if z >= bound || z <= 0 - bound {", "if z > bound || z < 0 - bound {"),
    ("z: the norm not checked", "if z >= bound || z <= 0 - bound {", "if false {"),
    ("z: the sign of the unpacking", "let z = g1 - w[f + i];", "let z = w[f + i] - g1;"),
    ("hint: a row's end before the last one's taken", "if end < index || end > om {", "if end > om {"),
    ("hint: a row's end past omega taken", "if end < index || end > om {", "if end < index || end > om + 1 {"),
    ("hint: a position repeated taken", "int_of(sig[at + index - 1]) >= int_of(sig[at + index])", "int_of(sig[at + index - 1]) > int_of(sig[at + index])"),
    ("hint: the unused places not checked", "if int_of(sig[at + index]) != 0 {", "if int_of(sig[at + index]) > 255 {"),
    ("hint: not applied", "h = 1;", "h = 0;"),
    ("hint: applied one place on", "if p < end && int_of(sig[at + p]) == i {", "if p < end && int_of(sig[at + p]) == i + 1 {"),
    ("decompose: the estimate for gamma2 = (q - 1) / 32", "a1 = (wrapping_add(wrapping_mul(a1, 1025), 1 << 21) >> 22) & 15;", "a1 = (wrapping_add(wrapping_mul(a1, 1024), 1 << 21) >> 22) & 15;"),
    ("decompose: 44 not wrapped to 0 at 44", "        a1 = a1 ^ (((43 - a1) >> 63) & a1);\n", ""),
    ("decompose: a0 not moved into (-gamma2, gamma2]", "    a0 = wrapping_sub(a0, ((4190208 - a0) >> 63) & q());\n", ""),
    ("use hint: a low part of 0 moves up", "if low[0] > 0 {\n            return (a1 + 1) & 15;", "if low[0] >= 0 {\n            return (a1 + 1) & 15;"),
    ("use hint: 43 moves up to 44, not 0", "if a1 == 43 {\n            return 0;", "if a1 == 43 {\n            return 44;"),
    ("use hint: 0 moves down to 42", "if a1 == 0 {\n        return 43;", "if a1 == 0 {\n        return 42;"),
    ("mu: the domain byte 1", "b[64] = byte_of(0);", "b[64] = byte_of(1);"),
    ("mu: the context's length left out", "b[65] = byte_of(len(ctx));", "b[65] = byte_of(0);"),
    ("mu: the message not hashed", "        keccak.absorb(work[0..29], msg);\n", ""),
    ("tr: 32 bytes of H(pk), not 64", "keccak.squeeze(w[0..29], b[0..64]);", "keccak.squeeze(w[0..29], b[0..32]);"),
    ("c~: only its first byte compared", "while i < ct {", "while i < 1 {"),
    ("a context of 255 bytes refused", "if len(ctx) > max_context() {", "if len(ctx) >= max_context() {"),
    ("the signature's length without the hint's rows", "return ctilde_len(level) + cols(level) * z_bytes(level) + omega(level) + rows(level);", "return ctilde_len(level) + cols(level) * z_bytes(level) + omega(level);"),
    ("level 66 taken as 65", "return level == 44 || level == 65 || level == 87;", "return level == 44 || level == 65 || level == 66 || level == 87;"),
    ("work not cleared after a verification", "        answer = verify_mu_bytes(level, pk, sig, work, b);\n        bytes.zero(b);\n    }\n    bignum.zero(work);\n    return answer;\n}\n\n// ML-DSA.Verify_internal", "        answer = verify_mu_bytes(level, pk, sig, work, b);\n        bytes.zero(b);\n    }\n    return answer;\n}\n\n// ML-DSA.Verify_internal"),
]


# Mutants no answer can show, each with its argument. They are run, and must survive.
ARGUED = []


def transcript(cancho, work, source, script):
    """None if the module does not build, else what the gate's script prints for it."""
    open(os.path.join(work, "mldsa.cho"), "w").write(source.replace("module std.mldsa;", "module mldsa;", 1))
    probe = subprocess.run([cancho, "check", os.path.join(work, "driver.cho"), os.path.join(work, "mldsa.cho"), "--std"], capture_output=True)
    if probe.returncode != 0:
        return None
    scratch = os.path.join(work, "scratch")
    subprocess.run(["rm", "-rf", scratch])
    os.mkdir(scratch)
    try:
        run = subprocess.run(["sh", script, cancho, scratch], cwd=ROOT, capture_output=True, timeout=900)
    except subprocess.TimeoutExpired:
        return "(did not end)"
    return run.stdout.decode()


def main():
    cancho = os.path.abspath(sys.argv[1])
    source = open(os.path.join(ROOT, "std/mldsa.cho")).read()
    want = open(os.path.join(ROOT, "tests/commands/mldsa.expected")).read()
    survived = 0
    with tempfile.TemporaryDirectory() as work:
        local = os.path.join(work, "mldsa.cho")
        for name in ("driver", "bare"):
            text = open(os.path.join(ROOT, f"tests/programs/mldsa_{name}.cho")).read()
            assert text.count("import std.mldsa;") == 1
            open(os.path.join(work, f"{name}.cho"), "w").write(text.replace("import std.mldsa;", "import mldsa;"))
        script = open(os.path.join(ROOT, "tests/commands/mldsa.sh")).read()
        for name in ("driver", "bare"):
            assert f"tests/programs/mldsa_{name}.cho --std" in script
            script = script.replace(f"tests/programs/mldsa_{name}.cho --std", f"{work}/{name}.cho {local} --std")
        open(os.path.join(work, "mldsa.sh"), "w").write(script)
        if transcript(cancho, work, source, os.path.join(work, "mldsa.sh")) != want:
            sys.exit("the unmutated file does not pass its own evidence")
        for name, old, new in MUTANTS:
            if source.count(old) != 1:
                sys.exit(f"mutant `{name}`: its text occurs {source.count(old)} times, not once")
            got = transcript(cancho, work, source.replace(old, new), os.path.join(work, "mldsa.sh"))
            if got is None:
                print(f"DOES NOT BUILD  {name}", flush=True)
                survived += 1
            elif got == want:
                print(f"SURVIVED        {name}", flush=True)
                survived += 1
            else:
                print(f"killed          {name}", flush=True)
        wrong = 0
        for name, old, new, why in ARGUED:
            if source.count(old) != 1:
                sys.exit(f"mutant `{name}`: its text occurs {source.count(old)} times, not once")
            got = transcript(cancho, work, source.replace(old, new), os.path.join(work, "mldsa.sh"))
            if got == want:
                print(f"survives        {name}: {why}", flush=True)
            else:
                print(f"NOT AS ARGUED   {name}", flush=True)
                wrong += 1
    print(f"{len(MUTANTS)} mutants, {len(MUTANTS) - survived} killed; {len(ARGUED)} argued, {len(ARGUED) - wrong} as argued")
    sys.exit(1 if survived or wrong else 0)


main()
