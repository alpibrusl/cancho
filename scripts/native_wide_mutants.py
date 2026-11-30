#!/usr/bin/env python3
"""native_wide_mutants.py -- the wide arithmetic of the native backend broken one line at a time (docs/native-wide.md section 9), each judged by
the unit tests of tests/native/wide_test.cho (`native_wide`) and by eight modules of tests/native/regalloc_random.py with WIDE=1, built by clang and
by the generator with the clean-ups (CLEAN=1) and run under qemu-aarch64 (an x86-64 mutant: by tests/native/x64_random.sh, run on this machine). Each file is put back as it was after its mutant. Not a test of the gate:
it needs what tests/native/regalloc_random.sh needs.

    python3 scripts/native_wide_mutants.py CANCHO WORK [NAME-PREFIX...]

Prints a line a mutant: KILLED or SURVIVED, and by what."""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
C = os.path.abspath(sys.argv[1])
W = os.path.abspath(sys.argv[2])
os.makedirs(W, exist_ok=True)


def sh(cmd, timeout=3000):
    r = subprocess.run(cmd, shell=True, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    return r.returncode, r.stdout + r.stderr


F = "compiler/native/folding.cho"
D = "compiler/native/wide.cho"
G = "compiler/native/a64gen.cho"
N = "compiler/native/a64fn.cho"
X = "compiler/native/x64gen.cho"
M = [
    ("F1 0 - x an identity", F, "} else if what == 'a' && is_number(a, 0) || what == 'm' && is_number(a, 1) {",
     "} else if (what == 'a' || what == 's') && is_number(a, 0) || what == 'm' && is_number(a, 1) {"),
    ("F2 x + 1 an identity", F, "if what == 'a' && is_number(b, 0) || what == 's'", "if what == 'a' && is_number(b, 1) || what == 's'"),
    ("F3 the flag of an identity set", F, "    if k == 1 {\n        return opt.number(0);\n    }\n    return v;", "    if k == 1 {\n        return opt.number(0 - 1);\n    }\n    return v;"),
    ("F4 x * 0 is x", F, "        v = opt.number(0);\n        known = true;", "        v = a;\n        known = true;"),
    ("F5 any index the one extracted", F, "if lm.cell(m, opt.opnd(rec, 2) + 2) == index {", "if lm.cell(m, opt.opnd(rec, 2) + 2) >= 0 {"),
    ("F6 the chain walked by the value", F, "        agg = opt.opnd(rec, 0);\n        steps = steps + 1;", "        agg = opt.opnd(rec, 1);\n        steps = steps + 1;"),
    ("W1 lshr by 63 the high word", D, "lm.cell(m, opt.opnd(rec, 1) + 2) == 64 && is_128", "lm.cell(m, opt.opnd(rec, 1) + 2) >= 63 && is_128"),
    ("W2 any use allowed", D, "    let (all, good) = uses(m, s, w, id, 2);\n    if all != good {", "    let (all, good) = uses(m, s, w, id, 2);\n    if all < good {"),
    ("W3 a zext from fewer bits taken", D, "opt.width_of(m, lm.cell(m, opt.opnd(rec, 0))) == 64 && is_128", "opt.width_of(m, lm.cell(m, opt.opnd(rec, 0))) > 0 && is_128"),
    ("W4 the name's type not changed", D, "        lm.set(m, names + 3 + 4 * id + 2, ty);\n", ""),
    ("W5 a trunc not replaced", D, "            opt.found(s, w, i, t, opt.Val { kind: 1, x: by });\n", ""),
    ("W6 the operands swapped for the low word's", D, "            make(m, names, rec, 3, ty, a, b);", "            make(m, names, rec, 3, ty, a, a);"),
    ("G1 smulh for umulh", G, "        out.emit(o, a64.mulh(1, d, a, b));", "        out.emit(o, a64.mulh(0, d, a, b));"),
    ("R1 the parts moved in one order always", N, "    if r1 != 0 {\n        fr.operand(m, o, first, 0, false);", "    if r1 != 99 {\n        fr.operand(m, o, first, 0, false);"),
    ("R2 the insertvalues skipped, the ret not", N, "        if first > 0 && second > 0 {\n            return_pair(m, o, first, second);", "        if first < 0 && second > 0 {\n            return_pair(m, o, first, second);"),
    ("R3 a chain with an instruction between", N, " || instruction_at(m, next(m, def)) != after {", " {"),
    ("R4 the first not of undef", N, "            if lm.cell(m, agg + 1) != lr.o_word() || lm.cell(m, agg + 2) != 2 && lm.cell(m, agg + 2) != 3 {", "            if false {"),
    ("R5 a part put twice", N, " || k == 0 && p0 != 0 || k == 1 && p1 != 0 {", " {"),
    ("X1 imul for mul on x86-64", X, "        e.unary_r(o, 4, 8, fr.rc());\n        fr.mov(o, fr.ra(), fr.rd());", "        e.unary_r(o, 5, 8, fr.rc());\n        fr.mov(o, fr.ra(), fr.rd());"),
    ("X2 the low word for the high on x86-64", X, "        e.unary_r(o, 4, 8, fr.rc());\n        fr.mov(o, fr.ra(), fr.rd());\n", "        e.unary_r(o, 4, 8, fr.rc());\n"),
]
only = sys.argv[3:]
unit = open(os.path.join(ROOT, "tests/native/wide_test.cho")).read().split("//     cancho test ")[1].split("\n")[0]
for name, f, a, b in M:
    if only and not any(name.startswith(x) for x in only):
        continue
    p = os.path.join(ROOT, f)
    orig = open(p).read()
    if orig.count(a) != 1:
        print("BAD", name, orig.count(a), flush=True)
        continue
    open(p, "w").write(orig.replace(a, b))
    try:
        rc, o = sh(f"{C} test {unit}")
        units = [l for l in o.splitlines() if l.startswith("test ") and not l.startswith("test result") and "FAILED" in l]
        if "test result" not in o:
            units = ["(does not build) " + o.strip().splitlines()[-1][:120] if o.strip() else "(does not build)"]
        diffs = []
        if f == X:
            # x86-64's: the modules built by its generator and run on this machine (tests/native/x64_random.sh).
            rc, o = sh(f"{C} build tests/native/x64_object.cho compiler/native/*.cho --std -o {W}/x64obj")
            if rc == 0:
                rc, o = sh(f"rm -rf {W}/r; for s in 1 2 3 4 5 6 7 8; do WIDE=x64 sh tests/native/x64_random.sh {W}/x64obj $s 30 {W}/r; done")
                diffs = [l for l in o.splitlines() if "DIFF" in l]
        else:
            rc, o = sh(f"{C} build tests/native/gen_dump.cho compiler/native/*.cho --std -o {W}/dump")
            if rc == 0:
                rc, o = sh(f"rm -rf {W}/r; for s in 1 2 3 4 5 6 7 8; do WIDE=1 CLEAN=1 sh tests/native/regalloc_random.sh {W}/dump $s 30 {W}/r; done")
                diffs = [l for l in o.splitlines() if "DIFF" in l]
        print(("KILLED" if units or diffs else "SURVIVED"), name, "| unit tests failing: %d | random modules differing: %d of 8" % (len(units), len(diffs)),
              (units[0][:90] if units else ""), (diffs[0][:90] if diffs else ""), flush=True)
    finally:
        open(p, "w").write(orig)
