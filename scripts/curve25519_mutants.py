#!/usr/bin/env python3
"""Mutation check of `std/field25519.cho`, `std/field25519_51.cho`, `std/x25519.cho` and the ported `std/ed25519.cho`
(docs/x25519.md §5, docs/wide-multiply.md §10, docs/ed25519.md §8).

    python3 scripts/curve25519_mutants.py <cancho binary>

Each mutant is one of the four files with one deliberate bug. All four are built as local modules (`field25519`,
`field25519_51`, `x25519`, `ed25519`) beside a copy of `tests/programs/curve25519_driver.cho`, and run against: the RFC 7748 table, every
Wycheproof X25519 and Ed25519 case, the two fields' unit tests (`tests/lex/field25519*_test.cho`), `tests/accept/ed25519.cho`'s three OpenSSL keypairs (public key, signature, verify, a tampered
signature refused), and 300 rounds of `scripts/curve25519_differential.py`. A mutant is killed when any of them
disagrees or the driver traps. The unmutated files are run first and must pass. Exit status 1 if a mutant survives or
fails to build.
"""
import json
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

MUTANTS = [
    ("field25519", "the carry's 2^256 = 38 fold as 37", "o[0] = wrapping_add(o[0], wrapping_mul(38, wrapping_sub(c, 1)));", "o[0] = wrapping_add(o[0], wrapping_mul(37, wrapping_sub(c, 1)));"),
    ("field25519", "the product's fold of the top limbs as 19", "        t[i] = wrapping_add(t[i], wrapping_mul(38, t[i + 16]));\n        i = i + 1;\n    }\n    i = 0;\n    while i < 16 {\n        o[i] = t[i];", "        t[i] = wrapping_add(t[i], wrapping_mul(19, t[i + 16]));\n        i = i + 1;\n    }\n    i = 0;\n    while i < 16 {\n        o[i] = t[i];"),
    ("field25519", "one carry after a product, not two", "        o[i] = t[i];\n        i = i + 1;\n    }\n    carry(o);\n    carry(o);", "        o[i] = t[i];\n        i = i + 1;\n    }\n    carry(o);"),
    ("field25519", "cswap that swaps only fifteen limbs", "    let mask = value_barrier(wrapping_sub(0, bit));\n    var i = 0;\n    while i < 16 {\n        let x = mask", "    let mask = value_barrier(wrapping_sub(0, bit));\n    var i = 0;\n    while i < 15 {\n        let x = mask"),
    ("field25519", "the inversion's exponent off (bit 3 skipped, not 4)", "        if bit != 2 && bit != 4 {", "        if bit != 2 && bit != 3 {"),
    ("field25519", "pack keeps h when h - p was the answer", "        cswap_at(t, 0, 16, 1 - under);", "        cswap_at(t, 0, 16, under);"),
    ("field25519", "pack does one trial subtraction, not two", "    while pass < 2 {", "    while pass < 1 {"),
    ("field25519", "unpack keeps the top bit", "    o[15] = o[15] & 0x7fff;", "    o[15] = o[15] & 0xffff;"),
    ("field25519", "pow2523's exponent off", "        if bit != 1 {", "        if bit != 0 {"),
    ("field25519_51", "limb 1's fold factor 18, not 19", "    let a1x = wrapping_mul(a1, 19);", "    let a1x = wrapping_mul(a1, 18);"),
    ("field25519_51", "a product missing from column 2", "    let (h2, l2) = mac(h2, l2, a2, b0);\n", ""),
    ("field25519_51", "the carry of the low-word addition lost", "    return (wrapping_add(wrapping_add(hi, h), c), s);", "    return (wrapping_add(hi, h), s);"),
    ("field25519_51", "the carry into the next column loses the high word", "    return (wrapping_add(hi, c), s);", "    return (hi, s);"),
    ("field25519_51", "the column carry shifted by 12, not 13", "| hi << 13;", "| hi << 12;"),
    ("field25519_51", "the column carry's low part masked to 12 bits", "return lo >> 51 & 0x1fff |", "return lo >> 51 & 0xfff |"),
    ("field25519_51", "the top carry folded in as 1, not 19", "r0 = wrapping_add(r0, wrapping_mul(c, 19));", "r0 = wrapping_add(r0, c);"),
    ("field25519_51", "the top carry's shift not masked", "c = r0 >> 51 & 0x1fff;", "c = r0 >> 51;"),
    ("field25519_51", "limb 0's carry never reaches limb 1", "    r1 = wrapping_add(r1, c);\n    c = r1 >> 51;", "    c = r1 >> 51;"),
    ("field25519_51", "sub's bias for limb 0 off by one", "wrapping_add(a[0], 0xfffffffffffda)", "wrapping_add(a[0], 0xfffffffffffdb)"),
    ("field25519_51", "sub's bias for limb 3 too small", "wrapping_add(a[3], 0xffffffffffffe)", "wrapping_add(a[3], 0xffffffffffffc)"),
    ("field25519_51", "cswap leaves the top limb", "    p[4] = p[4] ^ x4;\n    q[4] = q[4] ^ x4;\n", ""),
    ("field25519_51", "mul_small reads limb 0 for limb 1", "let (h1, l1) = mul_wide(a[1], k);", "let (h1, l1) = mul_wide(a[0], k);"),
    ("field25519_51", "the inversion's 2^100 step squares 99 times", "square_n(v, 100);", "square_n(v, 99);"),
    ("field25519_51", "pack never subtracts p", "wrapping_add(t[0], wrapping_mul(q, 19))", "wrapping_add(t[0], 0)"),
    ("field25519_51", "pack does one weak carry pass, not two", "        weak(t);\n        weak(t);\n", "        weak(t);\n"),
    ("field25519_51", "unpack keeps bit 255", "o[4] = w3 >> 12 & m51();", "o[4] = w3 >> 12 & 0xfffffffffffff;"),
    ("field25519_51", "the byte order of pack's third word", "out[16 + i] = byte_of(w2 >> 8 * i & 255);", "out[16 + i] = byte_of(w3 >> 8 * i & 255);"),
    ("x25519", "a24 as 121666", "field25519_51.mul_small(z2, c, 121665);", "field25519_51.mul_small(z2, c, 121666);"),
    ("x25519", "bit 254 not set by the clamp", "    if i == 254 {\n        return 1;\n    }", "    if i == 254 {\n        return int_of(k[31]) >> 6 & 1;\n    }"),
    ("x25519", "the low three bits not cleared", "    if i < 3 || i == 255 {", "    if i == 255 {"),
    ("x25519", "the final swap left out", "        field25519_51.cswap(x2, x3, swap);\n        field25519_51.cswap(z2, z3, swap);\n\n        field25519_51.invert", "        field25519_51.cswap(z2, z3, swap);\n\n        field25519_51.invert"),
    ("x25519", "the zero secret accepted", "    if diff == 0 {\n        return refused_zero_secret();", "    if diff == 256 {\n        return refused_zero_secret();"),
    ("x25519", "z3 not multiplied by x1", "            field25519_51.mul(z3, z3, x1);\n", ""),
    ("ed25519", "the ladder's swap back left out", "            point_copy(sum, acc);\n            point_cswap(acc, other, b);", "            point_copy(sum, acc);"),
    ("ed25519", "the square root's second candidate never tried", "                field25519_51.mul(cand, cand, sqrt_m1_limbs);", "                field25519_51.mul(cand, cand, d_limbs);"),
    ("ed25519", "the sign bit ignored on decompression", "                if fe_parity(cand) != sign {", "                if fe_parity(cand) != 0 {"),
    ("ed25519", "point_equal compares x only", "        same = xs & fe_equal(a, b);", "        same = xs;"),
    ("ed25519", "x = 0 with the sign bit set accepted", "            if have_root == 1 && sign == 1 && fe_equal(cand, zero) == 1 {", "            if have_root == 1 && sign == 2 && fe_equal(cand, zero) == 1 {"),
    # What Ed25519 needs of the field beyond X25519 (docs/ed25519.md section 8.1), in std/ed25519.cho.
    ("ed25519", "pow2523 squares three times at the end, not two", "fe_square_n(v, 2);\n        field25519_51.mul(o, v, a);", "fe_square_n(v, 3);\n        field25519_51.mul(o, v, a);"),
    ("ed25519", "pow2523 leaves out its last multiplication by a", "field25519_51.mul(o, v, a);", "field25519_51.copy(o, v);"),
    ("ed25519", "pow2523's 2^100 step squares 99 times", "fe_square_n(v, 100);", "fe_square_n(v, 99);"),
    ("ed25519", "equal compares 31 bytes", "        while i < 32 {\n            diff = diff | int_of(pa[i]) ^ int_of(pb[i]);", "        while i < 31 {\n            diff = diff | int_of(pa[i]) ^ int_of(pb[i]);"),
    ("ed25519", "parity reads the second bit", "bit = int_of(pa[0]) & 1;", "bit = int_of(pa[0]) >> 1 & 1;"),
    # The addition, the doubling and verify's double-scalar multiplication (docs/ed25519.md section 8).
    ("ed25519", "the addition's c is d T1 T2, not 2d T1 T2", "        field25519_51.mul(c, ta, d2_limbs);", "        field25519_51.mul(c, ta, d_limbs);"),
    ("ed25519", "the doubling's B is Z^2, not 2 Z^2", "        field25519_51.add(bb, bb, bb);", ""),
    ("ed25519", "the doubling's Z' is XX - YY", "        field25519_51.sub(z1, yy, xx);", "        field25519_51.sub(z1, xx, yy);"),
    ("ed25519", "the doubling's X' is Y' - AA", "        field25519_51.sub(x1, aa, y1);", "        field25519_51.sub(x1, y1, aa);"),
    ("ed25519", "the doubling's T' is Z' - B", "        field25519_51.sub(t1, bb, z1);", "        field25519_51.sub(t1, z1, bb);"),
    ("ed25519", "the doubling's Y' not reduced before it is subtracted", "        field25519_51.add(y1, yy, xx);\n        field25519_51.mul_small(y1, y1, 1);", "        field25519_51.add(y1, yy, xx);"),
    ("ed25519", "the doubling's Z' not reduced before it is subtracted", "        field25519_51.sub(z1, yy, xx);\n        field25519_51.mul_small(z1, z1, 1);", "        field25519_51.sub(z1, yy, xx);"),
    ("ed25519", "the table's entry 1 is 2P, every entry one off", "    point_copy(p, t[20..40]);", "    point_double(p, t[20..40]);"),
    ("ed25519", "a window of three doublings, not four", "                while k < 4 {", "                while k < 3 {"),
    ("ed25519", "the second table read by the first scalar's window", "            let y = 20 * nibble_of(b, i);", "            let y = 20 * nibble_of(a, i);"),
    ("ed25519", "a byte's two windows read high first", "    return int_of(s[i >> 1]) >> 4 * (i & 1) & 15;", "    return int_of(s[i >> 1]) >> 4 * (1 - (i & 1)) & 15;"),
    ("ed25519", "verify adds k A, not -k A", "                point_negate(point_a, neg_a);", "                point_copy(point_a, neg_a);"),
    ("ed25519", "negation leaves T", "        field25519_51.sub(o[15..20], zero, p[15..20]);\n        field25519_51.mul_small(o[15..20], o[15..20], 1);", ""),
    ("ed25519", "verify's two scalars swapped", "                point_straus(lhs, point_b, s, neg_a, kscalar);", "                point_straus(lhs, point_b, kscalar, neg_a, s);"),
    ("ed25519", "an R that does not decode is compared anyway", "                if r_ok == 1 && point_equal(lhs, point_r) == 1 {", "                if point_equal(lhs, point_r) == 1 {"),
    ("ed25519", "a signature of any length passed on", "    if len(pk) != 32 || len(sig) != 64 {", "    if len(pk) != 32 || len(sig) < 64 {"),
]


def evidence():
    cases, checks = [], []
    for line in open(os.path.join(ROOT, "tests/vectors/rfc7748.txt")):
        if line.startswith("#") or not line.strip():
            continue
        _, case, want = line.rstrip("\n").split(" | ")
        cases.append(case)
        checks.append(lambda a, w=want: a == f"0 ok {w}")
    wp = json.load(open(os.path.join(ROOT, "tests/vectors/wycheproof/x25519_test.json")))
    for g in wp["testGroups"]:
        for t in g["tests"]:
            cases.append(f"S {t['private']} {t['public']}")
            if set(t["shared"]) == {"0"}:
                checks.append(lambda a, w=t["shared"]: a == f"-2 x25519-zero-secret {w}")
            else:
                checks.append(lambda a, w=t["shared"]: a == f"0 ok {w}")
    ed = json.load(open(os.path.join(ROOT, "tests/vectors/wycheproof/ed25519_test.json")))
    for g in ed["testGroups"]:
        for t in g["tests"]:
            cases.append(f"V {g['publicKey']['pk']} {t['msg'] or '-'} {t['sig'] or '-'}")
            checks.append(lambda a, v=t["result"] == "valid": (a.split(" ")[0] == "1") == v)
    # tests/accept/ed25519.cho: three OpenSSL keypairs, their signatures, verify and a tampered signature.
    src = open(os.path.join(ROOT, "tests/accept/ed25519.cho")).read()
    sigs = re.findall(r"//~ STDOUT ([0-9a-f]{128})", src)
    calls = re.findall(r'check_one\(i, "([0-9a-f]{64})", "([^"]*)"\);', src)
    assert len(sigs) == 3 and len(calls) == 3
    for (seed, msg), sig in zip(calls, sigs):
        m = msg.encode().hex() or "-"
        cases.append(f"E {seed} {m}")
        checks.append(lambda a, w=sig: a == f"0 ok {w}")
    return cases, checks


# A mutant names what it changes, not how `cancho fmt` lays it out: its text is matched as tokens, with any whitespace between
# them, so a reformatting cannot make the script stop (as it did once, on `cancho fmt`'s parentheses and line breaks).
TOKEN = re.compile(r'"(?:[^"\\]|\\.)*"|0x[0-9a-fA-F]+|\d+|[A-Za-z_]\w*|==|!=|<=|>=|<<|>>|&&|\|\||->|\S')


def pattern(old):
    return re.compile(r"\s*".join(re.escape(t) for t in TOKEN.findall(old)))


def mutate(text, old, new):
    """`text` with the one place `old` occurs (as tokens) replaced by `new`; (text, how many places)."""
    found = list(pattern(old).finditer(text))
    if len(found) != 1:
        return None, len(found)
    m = found[0]
    return text[:m.start()] + new + text[m.end():], 1


def run(compiler, sources, driver_src, work, cases, checks):
    paths = []
    for name, text in sources.items():
        text = text.replace(f"module std.{name};", f"module {name};", 1).replace("import std.field25519;", "import field25519;")
        text = text.replace("import std.field25519_51;", "import field25519_51;")
        path = os.path.join(work, f"{name}.cho")
        open(path, "w").write(text)
        paths.append(path)
    drv = os.path.join(work, "driver.cho")
    exe = os.path.join(work, "driver")
    text = driver_src.replace("import std.x25519;", "import x25519;").replace("import std.ed25519;", "import ed25519;")
    open(drv, "w").write(text)
    build = subprocess.run([compiler, "build", "--std", drv, *paths, "-o", exe], capture_output=True, text=True)
    if build.returncode != 0:
        return None, build.stderr.strip().splitlines()[:3]
    out = subprocess.run([exe], input="\n".join(cases) + "\n", capture_output=True, text=True, timeout=900)
    answers = [l.rstrip() for l in out.stdout.splitlines()]
    if out.returncode != 0 or len(answers) != len(cases):
        return True, [f"the driver stopped (status {out.returncode}) after {len(answers)} of {len(cases)} cases"]
    for i, (check, answer) in enumerate(zip(checks, answers)):
        if not check(answer):
            return True, [f"case {i}: {cases[i][:50]}"]
    # The fields' own unit tests (`tests/lex/field25519*_test.cho`), against the local, possibly mutated, module.
    for field in ("field25519", "field25519_51"):
        test = open(os.path.join(ROOT, f"tests/lex/{field}_test.cho")).read().replace(f"import std.{field};", f"import {field};")
        test_path = os.path.join(work, f"{field}_test.cho")
        open(test_path, "w").write(test)
        ran = subprocess.run([compiler, "test", "--std", test_path, os.path.join(work, f"{field}.cho")], capture_output=True, text=True)
        if ran.returncode != 0:
            return True, [f"tests/lex/{field}_test.cho"]
    diff = subprocess.run([sys.executable, os.path.join(ROOT, "scripts/curve25519_differential.py"), exe, "300", "60"],
                          capture_output=True, text=True)
    if diff.returncode != 0:
        return True, ["the OpenSSL differential"]
    return False, []


def main():
    compiler = os.path.abspath(sys.argv[1])
    sources = {n: open(os.path.join(ROOT, f"std/{n}.cho")).read() for n in ("field25519", "field25519_51", "x25519", "ed25519")}
    driver_src = open(os.path.join(ROOT, "tests/programs/curve25519_driver.cho")).read()
    cases, checks = evidence()
    failed = 0
    with tempfile.TemporaryDirectory() as work:
        dead, why = run(compiler, sources, driver_src, work, cases, checks)
        assert dead is False, f"the unmutated files must pass: {why}"
        print(f"unmutated: passes {len(cases)} cases and the differential")
        for file, name, old, new in MUTANTS:
            text, n = mutate(sources[file], old, new)
            assert n == 1, f"{name}: occurs {n} times in {file}"
            mutated = dict(sources)
            mutated[file] = text
            dead, why = run(compiler, mutated, driver_src, work, cases, checks)
            verdict = {True: "killed", False: "SURVIVED", None: "DID NOT BUILD"}[dead]
            print(f"{verdict:13} {file}: {name}: {'; '.join(why)}")
            failed += dead is not True
    print(f"{len(MUTANTS)} mutants, {len(MUTANTS) - failed} killed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
