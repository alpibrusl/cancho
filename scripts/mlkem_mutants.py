#!/usr/bin/env python3
"""Mutation check of `std/mlkem.cho` (docs/mlkem-results.md section 4).

    python3 scripts/mlkem_mutants.py <cancho binary>

Each mutant is the file with one deliberate bug, built as a local module (`mlkem`) beside copies of
`tests/programs/mlkem_driver.cho` and `tests/programs/mlkem_bare.cho`, and run through `tests/commands/mlkem.sh`
itself (with the three paths changed): NIST's samples, Wycheproof's files, CCTV's, the accumulated hash, every
length of every argument, bytes nobody chose. A mutant is killed when the transcript is not `tests/commands/mlkem.expected`. The unmutated
file is run first and must pass. Exit status 1 if a mutant survives or does not build.

A mutant that only changes how long an operation takes (a mask without its `value_barrier`, a `%` where the
multiplication is) gives every answer right and is not for this script: the audit of docs/mlkem.md section 6 is
what must catch those.
"""
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (name, the text replaced, its replacement). Each `old` must occur exactly once in the file.
MUTANTS = [
    ("the root of unity", "r = fmul(r, 17);", "r = fmul(r, 19);"),
    ("the powers not in bit-reversed order", "z[i] = power17(bitrev7(i));", "z[i] = power17(i);"),
    ("the base multiplication's constants are the transform's", "g[i] = power17(2 * bitrev7(i) + 1);", "g[i] = power17(bitrev7(i));"),
    ("the conditional subtraction always subtracts", "return wrapping_add(r, 3329 & value_barrier(r >> 63));", "return r;"),
    ("the reduction's estimate of the quotient", "return csub(wrapping_sub(a, wrapping_mul(wrapping_mul(a, 5039) >> 24, 3329)));", "return csub(wrapping_sub(a, wrapping_mul(wrapping_mul(a, 5038) >> 24, 3329)));"),
    ("the division rounds the other way at a multiple", "let r = wrapping_sub(wrapping_sub(a, wrapping_mul(t, 3329)), 3329);", "let r = wrapping_sub(wrapping_sub(a, wrapping_mul(t, 3329)), 3330);"),
    ("NTT: the constants from 0 and not from 1", "var k = 1;\n    var n = 128;", "var k = 0;\n    var n = 128;"),
    ("NTT: one layer short", "while n >= 2 {", "while n >= 4 {"),
    ("NTT: the two halves of a butterfly in each other's place", "w[f + j + n] = fsub(w[f + j], t);\n                w[f + j] = fadd(w[f + j], t);", "w[f + j + n] = fadd(w[f + j], t);\n                w[f + j] = fsub(w[f + j], t);"),
    ("NTT: a block one coefficient short", "while j < start + n {\n                let t = fmul(zeta, w[f + j + n]);", "while j < start + n - 1 {\n                let t = fmul(zeta, w[f + j + n]);"),
    ("inverse NTT: the constants from 126", "var k = 127;", "var k = 126;"),
    ("inverse NTT: one layer short", "while n <= 128 {", "while n <= 64 {"),
    ("inverse NTT: the difference the other way round", "fmul(zeta, fsub(w[f + j + n], t));", "fmul(zeta, fsub(t, w[f + j + n]));"),
    ("inverse NTT: the wrong inverse of 128", "w[f + i] = fmul(w[f + i], 3303);", "w[f + i] = fmul(w[f + i], 3302);"),
    ("inverse NTT: no division by 128", "        w[f + i] = fmul(w[f + i], 3303);\n", ""),
    ("base multiplication: the constant left out", "let c0 = fadd(fmul(a0, b0), fmul(fmul(a1, b1), gammas[i]));", "let c0 = fadd(fmul(a0, b0), fmul(a1, b1));"),
    ("base multiplication: the sign of the constant", "let c0 = fadd(fmul(a0, b0), fmul(fmul(a1, b1), gammas[i]));", "let c0 = fsub(fmul(a0, b0), fmul(fmul(a1, b1), gammas[i]));"),
    ("base multiplication: the cross terms not crossed", "let c1 = fadd(fmul(a0, b1), fmul(a1, b0));", "let c1 = fadd(fmul(a0, b0), fmul(a1, b1));"),
    ("base multiplication: the sum not kept", "w[h + 2 * i + 1] = fadd(c1, w[h + 2 * i + 1]);", "w[h + 2 * i + 1] = c1;"),
    ("matrix: a candidate of exactly the modulus taken", "if d1 < 3329 {", "if d1 <= 3329 {"),
    ("matrix: the second candidate's bits", "let d2 = (int_of(b[p + 1]) >> 4) + 16 * int_of(b[p + 2]);", "let d2 = (int_of(b[p + 1]) & 15) + 16 * int_of(b[p + 2]);"),
    ("matrix: the second candidate never taken", "if d2 < 3329 && n < 256 {", "if d2 < 0 && n < 256 {"),
    ("matrix: the stream begun again for each block", "    var n = 0;\n    while n < 256 {\n        keccak.squeeze(w[0..29], b[100..268]);", "    var n = 0;\n    while n < 256 {\n        keccak.start_shake128(w[0..29]);\n        keccak.absorb(w[0..29], rho);\n        keccak.absorb(w[0..29], b[64..66]);\n        keccak.squeeze(w[0..29], b[100..268]);"),
    ("matrix: the two indices in the other order", "b[64] = byte_of(j);\n    b[65] = byte_of(i);", "b[64] = byte_of(i);\n    b[65] = byte_of(j);"),
    ("matrix: transposed in key generation", "sample_ntt(w, poly(7), b[0..32], col, row, b);", "sample_ntt(w, poly(7), b[0..32], row, col, b);"),
    ("matrix: not transposed in encryption", "sample_ntt(w, poly(7), rho, row, col, b);", "sample_ntt(w, poly(7), rho, col, row, b);"),
    ("matrix: SHAKE256 for the stream", "keccak.start_shake128(w[0..29]);", "keccak.start_shake256(w[0..29]);"),
    ("noise: the bits subtracted are the ones added", "let lo = fsub(wrapping_add(v & 1, v >> 1 & 1), wrapping_add(v >> 2 & 1, v >> 3 & 1));", "let lo = fsub(wrapping_add(v >> 2 & 1, v >> 3 & 1), wrapping_add(v & 1, v >> 1 & 1));"),
    ("noise: the high half reads the low half's bits", "let hi = fsub(wrapping_add(v >> 4 & 1, v >> 5 & 1), wrapping_add(v >> 6 & 1, v >> 7 & 1));", "let hi = fsub(wrapping_add(v >> 4 & 1, v >> 5 & 1), wrapping_add(v >> 2 & 1, v >> 3 & 1));"),
    ("noise: the counter left out", "    keccak.absorb(w[0..29], b[64..65]);\n    keccak.squeeze(w[0..29], b[100..228]);", "    keccak.squeeze(w[0..29], b[100..228]);"),
    ("noise: the error of a key takes the secret's counters", "noise(w, poly(7), b, rank() + row);\n        ntt(w, poly(7));", "noise(w, poly(7), b, row);\n        ntt(w, poly(7));"),
    ("noise: the last polynomial of an encryption takes the first's counter", "noise(w, poly(7), b, 2 * rank());", "noise(w, poly(7), b, 0);"),
    ("key generation: the rank not hashed after d", "    keccak.absorb(w[0..29], d);\n    keccak.absorb(w[0..29], b[64..65]);", "    keccak.absorb(w[0..29], d);"),
    ("key generation: another rank hashed after d", "b[64] = byte_of(rank());", "b[64] = byte_of(4);"),
    ("key generation: the error not added", "        ntt(w, poly(7));\n        add_into(w, t, poly(7));", "        ntt(w, poly(7));"),
    ("key generation: the error not transformed", "noise(w, poly(7), b, rank() + row);\n        ntt(w, poly(7));", "noise(w, poly(7), b, rank() + row);"),
    ("key generation: rho not the key's last bytes", "copy_into(ek[384 * rank()..ek_len()], b[0..32]);", "copy_into(ek[384 * rank()..ek_len()], b[32..64]);"),
    ("encode: a byte's bits not dropped", "            acc = acc >> 8;\n            have = have - 8;", "            have = have - 8;"),
    ("decode: a coefficient's bits not dropped", "        acc = acc >> bits;\n        have = have - bits;", "        have = have - bits;"),
    ("compress: rounds down", "quo(wrapping_add(w[f + i] << bits, 1664))", "quo(w[f + i] << bits)"),
    ("compress: the wrap to zero left out", "w[f + i] = quo(wrapping_add(w[f + i] << bits, 1664)) & (1 << bits) - 1;", "w[f + i] = quo(wrapping_add(w[f + i] << bits, 1664));"),
    ("u compressed to 11 bits", "compress(w, u, 10);\n    return encode(w, u, 10, b, 100);", "compress(w, u, 11);\n    return encode(w, u, 10, b, 100);"),
    ("v compressed to 5 bits", "compress(w, v, 4);", "compress(w, v, 5);"),
    ("u decompressed from 11 bits", "decompress(work, one, 10);", "decompress(work, one, 11);"),
    ("v decompressed from 5 bits", "decompress(work, one, 4);", "decompress(work, one, 5);"),
    ("message: a set bit is the modulus halved down", "w[f + i] = 1665 & value_barrier(wrapping_sub(0, bit));", "w[f + i] = 1664 & value_barrier(wrapping_sub(0, bit));"),
    ("message: the bits of a byte from the top", "let bit = int_of(m[i >> 3]) >> (i & 7) & 1;", "let bit = int_of(m[i >> 3]) >> 7 - (i & 7) & 1;"),
    ("encryption: the first error not added", "    noise(w, poly(7), b, rank() + row);\n    add_into(w, u, poly(7));", "    noise(w, poly(7), b, rank() + row);"),
    ("encryption: the second error not added", "    noise(w, poly(7), b, 2 * rank());\n    add_into(w, v, poly(7));", "    noise(w, poly(7), b, 2 * rank());"),
    ("encryption: the message not added", "    message(w, poly(7), m);\n    add_into(w, v, poly(7));", "    message(w, poly(7), m);"),
    ("encryption: v from s and not from t", "mul_add(w, v, poly(3 + col), poly(col));", "mul_add(w, v, poly(col), poly(col));"),
    ("encapsulation: the key not hashed into the secret", "        keccak.absorb(work[0..29], ek);\n        keccak.squeeze(work[0..29], b[516..548]);", "        keccak.squeeze(work[0..29], b[516..548]);"),
    ("encapsulation: the secret is the seed of the noise", "copy_into(secret, b[0..32]);", "copy_into(secret, b[32..64]);"),
    ("the modulus check: 3329 itself allowed", "if w[i] >= 3329 {", "if w[i] > 3329 {"),
    ("the modulus check: the last polynomial not looked at", "while i < poly(3 + rank()) {\n        if w[i] >= 3329 {", "while i < poly(2 + rank()) {\n        if w[i] >= 3329 {"),
    ("the modulus check: its answer not asked", "if key_range(work) != 0 {", "if key_range(work) > 0 {"),
    ("a key one byte long is taken", "    if len(ek) != ek_len() {\n        return refuse(work, -80);\n    }\n", ""),
    ("coins of any length are taken", "    if len(coins) != coins_len() {\n        return refuse(work, -84);\n    }\n", "    if len(coins) < coins_len() {\n        return refuse(work, -84);\n    }\n"),
    ("a short ciphertext has another tag", "    if len(ct) != ct_len() {\n        return refuse(work, -82);\n    }", "    if len(ct) != ct_len() {\n        return refuse(work, -86);\n    }"),
    ("a long ciphertext is taken", "    if len(ct) != ct_len() {\n        return refuse(work, -82);", "    if len(ct) < ct_len() {\n        return refuse(work, -82);"),
    ("a short work area is taken by `decapsulate`", "    if len(work) < work_len() {\n        return refuse(work, -85);\n    }\n    if len(seed) != seed_len() {\n        return refuse(work, -83);\n    }\n    if len(ct)", "    if len(seed) != seed_len() {\n        return refuse(work, -83);\n    }\n    if len(ct)"),
    ("the work area not written over when a key is refused", "        return refuse(work, refused_key_range());", "        return refused_key_range();"),
    ("the work area not written over at a refusal", "    bignum.zero(w);\n    return code;", "    return code;"),
    ("the work area not written over after a decapsulation", "            i = i + 1;\n        }\n        bytes.zero(b);\n    }\n    bignum.zero(work);", "            i = i + 1;\n        }\n        bytes.zero(b);\n    }"),
    ("decapsulation: the hash of the key without rho", "        keccak.absorb(work[0..29], b[548..580]);\n        keccak.squeeze(work[0..29], b[516..548]);", "        keccak.squeeze(work[0..29], b[516..548]);"),
    ("decapsulation: v + s.u", "work[one + i] = fsub(work[one + i], work[sum + i]);", "work[one + i] = fadd(work[one + i], work[sum + i]);"),
    ("decapsulation: u not transformed", "            decompress(work, one, 10);\n            ntt(work, one);", "            decompress(work, one, 10);"),
    ("the comparison: the first row only", "encrypt_u(work, b[548..580], row, b);\n            i = 0;\n            while i < 320 {", "encrypt_u(work, b[548..580], row, b);\n            i = 320 * row;\n            while i < 320 {"),
    ("the comparison: a row's last byte not looked at", "            while i < 320 {\n                diff = diff | int_of(b[100 + i]) ^ int_of(ct[320 * row + i]);", "            while i < 319 {\n                diff = diff | int_of(b[100 + i]) ^ int_of(ct[320 * row + i]);"),
    ("the comparison: v not looked at", "        while i < 128 {\n            diff = diff | int_of(b[100 + i]) ^ int_of(ct[320 * rank() + i]);", "        while i < 0 {\n            diff = diff | int_of(b[100 + i]) ^ int_of(ct[320 * rank() + i]);"),
    ("the comparison: v's last byte not looked at", "        while i < 128 {\n            diff = diff | int_of(b[100 + i]) ^ int_of(ct[320 * rank() + i]);", "        while i < 127 {\n            diff = diff | int_of(b[100 + i]) ^ int_of(ct[320 * rank() + i]);"),
    ("the comparison: stops at a byte that is zero, as strcmp", "                diff = diff | int_of(b[100 + i]) ^ int_of(ct[320 * row + i]);\n                i = i + 1;", "                diff = diff | int_of(b[100 + i]) ^ int_of(ct[320 * row + i]);\n                if int_of(ct[320 * row + i]) == 0 {\n                    i = 4096;\n                }\n                i = i + 1;"),
    ("the selection: always the secret of the ciphertext", "let other = value_barrier(wrapping_sub(0, diff) >> 63) & 255;", "let other = value_barrier(wrapping_sub(0, diff) >> 63) & 0;"),
    ("the selection: always the secret of a wrong ciphertext", "let other = value_barrier(wrapping_sub(0, diff) >> 63) & 255;", "let other = 255;"),
    ("the selection: the other way round", "let other = value_barrier(wrapping_sub(0, diff) >> 63) & 255;", "let other = ~value_barrier(wrapping_sub(0, diff) >> 63) & 255;"),
    ("the selection: one bit of each byte", "let other = value_barrier(wrapping_sub(0, diff) >> 63) & 255;", "let other = value_barrier(wrapping_sub(0, diff) >> 63) & 127;"),
    ("the rejection: z left out", "        keccak.absorb(work[0..29], seed[32..64]);\n        keccak.absorb(work[0..29], ct);", "        keccak.absorb(work[0..29], ct);"),
    ("the rejection: d and not z", "keccak.absorb(work[0..29], seed[32..64]);", "keccak.absorb(work[0..29], seed[0..32]);"),
    ("the rejection: the ciphertext left out", "        keccak.absorb(work[0..29], ct);\n", ""),
    ("the rejection: SHAKE128", "        keccak.start_shake256(work[0..29]);\n        keccak.absorb(work[0..29], seed[32..64]);", "        keccak.start_shake128(work[0..29]);\n        keccak.absorb(work[0..29], seed[32..64]);"),
]


# Mutants no answer can show, each with its argument. They are run, and must survive: one that is killed means the
# argument is wrong, and is as much a failure as a survivor above.
ARGUED = [
    (
        "decompress: rounds down",
        "w[f + i] = wrapping_add(wrapping_mul(w[f + i], 3329), 1 << bits - 1) >> bits;",
        "w[f + i] = wrapping_mul(w[f + i], 3329) >> bits;",
        "Only `decapsulate` decompresses. Rounding down moves each coefficient of u and v by at most one, which adds at "
        "most a few tens to a noise that must reach 832 to change a bit of the message, and a ciphertext is answered "
        "by its message only when re-encrypting that message gives the same ciphertext. So an answer changes only for "
        "an honest ciphertext whose noise is within that margin of 832: FIPS 203 puts all such at 2^-164.",
    ),
]


def transcript(cancho, work, source, script):
    """None if the module does not build, else what the gate's script prints for it."""
    open(os.path.join(work, "mlkem.cho"), "w").write(source.replace("module std.mlkem;", "module mlkem;", 1))
    probe = subprocess.run([cancho, "check", os.path.join(work, "driver.cho"), os.path.join(work, "mlkem.cho"), "--std"], capture_output=True)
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
    source = open(os.path.join(ROOT, "std/mlkem.cho")).read()
    want = open(os.path.join(ROOT, "tests/commands/mlkem.expected")).read()
    survived = 0
    with tempfile.TemporaryDirectory() as work:
        local = os.path.join(work, "mlkem.cho")
        for name in ("driver", "bare"):
            text = open(os.path.join(ROOT, f"tests/programs/mlkem_{name}.cho")).read()
            assert text.count("import std.mlkem;") == 1
            open(os.path.join(work, f"{name}.cho"), "w").write(text.replace("import std.mlkem;", "import mlkem;"))
        script = open(os.path.join(ROOT, "tests/commands/mlkem.sh")).read()
        for name in ("driver", "bare"):
            assert f"tests/programs/mlkem_{name}.cho --std" in script
            script = script.replace(f"tests/programs/mlkem_{name}.cho --std", f"{work}/{name}.cho {local} --std")
        open(os.path.join(work, "mlkem.sh"), "w").write(script)
        if transcript(cancho, work, source, os.path.join(work, "mlkem.sh")) != want:
            sys.exit("the unmutated file does not pass its own evidence")
        for name, old, new in MUTANTS:
            if source.count(old) != 1:
                sys.exit(f"mutant `{name}`: its text occurs {source.count(old)} times, not once")
            got = transcript(cancho, work, source.replace(old, new), os.path.join(work, "mlkem.sh"))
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
            got = transcript(cancho, work, source.replace(old, new), os.path.join(work, "mlkem.sh"))
            if got == want:
                print(f"survives        {name}: {why}", flush=True)
            else:
                print(f"NOT AS ARGUED   {name}", flush=True)
                wrong += 1
    print(f"{len(MUTANTS)} mutants, {len(MUTANTS) - survived} killed; {len(ARGUED)} argued, {len(ARGUED) - wrong} as argued")
    sys.exit(1 if survived or wrong else 0)


main()
