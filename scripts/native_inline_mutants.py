#!/usr/bin/env python3
"""native_inline_mutants.py -- the inliner's leaf rule (docs/native-backend.md section 21.9) broken one line at a time, each judged by the unit
tests of tests/native/inline_test.cho (`native_inline`). The file is put back as it was after each mutant. Not a test of the gate: it measures
whether the tests can fail.

    python3 scripts/native_inline_mutants.py CANCHO [NAME-PREFIX...]

Prints a line a mutant: KILLED or SURVIVED, and by which test."""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
C = os.path.abspath(sys.argv[1])
I = "compiler/native/inline.cho"
M = [
    ("L1 a leaf copied whatever its cost", "(size <= p[h_limit()] || leaf && cost <= p[h_limit()])", "(size <= p[h_limit()] || leaf)"),
    ("L2 any function counted by its cost", "(size <= p[h_limit()] || leaf && cost <= p[h_limit()])", "(size <= p[h_limit()] || cost <= p[h_limit()])"),
    ("L3 a call of what the module does not define kept in a leaf",
     "if op_of(m, at) == lr.op_call() && !calls_named(text, m, at, \"@cancho_trap\", false) && !calls_named(text, m, at, \"@llvm.\", true) {",
     "if op_of(m, at) == lr.op_call() && callee(m, at) != 0 && !calls_named(text, m, at, \"@llvm.\", true) {"),
    ("L4 a copy that is no leaf kept in a leaf", "                if fc(p, g, c_state()) & s_leaf() == 0 {\n                    leaf = false;", "                if false {\n                    leaf = false;"),
    ("L5 a copied callee's cost not counted", "                cost = cost + fc(p, g, c_cost());\n", ""),
    ("S1 a slot stored twice taken for a number", "flags_of(p, s) & t_kept() != 0 && flags_of(p, s) / t_store() == 1;", "flags_of(p, s) & t_kept() != 0 && flags_of(p, s) / t_store() >= 1;"),
    ("S2 a slot lent to a call made a value", "        add_flags(p, id, t_escapes());\n", ""),
    ("S3 a slot's load a number whatever was stored", "flags_of(p, s) & t_kept() != 0 && flags_of(p, s) / t_store() == 1;", "flags_of(p, s) / t_store() == 1;"),
    ("K1 true and false not numbers", "kind == lr.o_int() || kind == lr.o_word() && (lm.cell(m, o + 2) == 5 || lm.cell(m, o + 2) == 6)", "kind == lr.o_int()"),
    ("K2 an extractvalue never a number", "    if op >= 22 && op <= 24 && n >= 1 || op == lr.op_extractvalue() && n == 2 {", "    if op >= 22 && op <= 24 && n >= 1 {"),
    ("K3 the parameters' bits one off", "        if mask >> j & 1 == 1 {", "        if mask >> (j + 1) & 1 == 1 {"),
    ("T1 a trap counted after a decided branch", "            open = op_of(m, at) == lr.op_br() && lm.cell(m, at + 9) == 3 && !known(m, p, opnd(at, 0));",
     "            open = op_of(m, at) == lr.op_br() && lm.cell(m, at + 9) == 3;"),
    ("T2 a trap never counted", "            if open && calls_named(text, m, at, \"@cancho_trap\", false) {\n                cost = cost + 1;", "            if false {\n                cost = cost + 1;"),
    ("P1 a caller's parameter a number though it is never copied", "            var mask = 0;\n            if candidate(p, u) {", "            var mask = 0;\n            if true {"),
    ("P2 a call that gives no number does not narrow the mask", "                    if g >= 0 && fc(p, g, c_mask()) & numbers_given(m, p, at) != fc(p, g, c_mask()) {", "                    if false {"),
    ("P3 a function no call names given every number", "            if fc(p, u, c_mask()) < 0 {\n                set_fc(p, u, c_mask(), 0);\n            }\n", ""),
    ("P4 the callees walked first", "        var i = p[h_ordered()] - 1;\n        while i >= 0 {\n            let u = lm.cell(p, ob + i);",
     "        var i = p[h_ordered()] - 1;\n        while i >= 0 {\n            let u = lm.cell(p, ob + p[h_ordered()] - 1 - i);"),
]
only = sys.argv[2:]
unit = open(os.path.join(ROOT, "tests/native/inline_test.cho")).read().split("//     cancho test ")[1].split("\n")[0]
p = os.path.join(ROOT, I)
killed = 0
tried = 0
for name, a, b in M:
    if only and not any(name.startswith(x) for x in only):
        continue
    orig = open(p).read()
    if orig.count(a) != 1:
        print("BAD", name, orig.count(a), flush=True)
        continue
    open(p, "w").write(orig.replace(a, b))
    try:
        r = subprocess.run(f"{C} test {unit}", shell=True, cwd=ROOT, capture_output=True, text=True, timeout=3000)
        o = r.stdout + r.stderr
        units = [l for l in o.splitlines() if l.startswith("test ") and not l.startswith("test result") and "FAILED" in l]
        if "test result" not in o:
            units = ["(does not build) " + (o.strip().splitlines()[-1][:120] if o.strip() else "")]
        tried += 1
        killed += 1 if units else 0
        print(("KILLED" if units else "SURVIVED"), name, "| unit tests failing: %d" % len(units), (units[0][:100] if units else ""), flush=True)
    finally:
        open(p, "w").write(orig)
print("killed %d of %d" % (killed, tried))
