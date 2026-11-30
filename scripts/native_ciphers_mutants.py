#!/usr/bin/env python3
"""native_ciphers_mutants.py -- the lowering of the hardware ciphers broken one line at a time (docs/native-ciphers.md section 10), each judged by what
should see it: a mutant of the encoder (`compiler/native/a64simd.cho`) by clang's words in tests/native/a64.vectors, a mutant of the lowering
(`a64vec.cho`, `a64call.cho`, `share.cho`) by six modules of tests/native/vector_random.py built by clang and by the generator and run under qemu-aarch64.
Each file is put back as it was after its mutant. Not a test of the gate: it needs what tests/native/regalloc_random.sh needs.

    python3 scripts/native_ciphers_mutants.py CANCHO WORK [NAME-PREFIX...]

Prints a line a mutant: KILLED or SURVIVED, and by what."""
import subprocess, sys, os
ROOT=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
C=os.path.abspath(sys.argv[1])
W=os.path.abspath(sys.argv[2])
os.makedirs(W, exist_ok=True)
def sh(cmd, timeout=3000):
    r=subprocess.run(cmd, shell=True, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    return r.returncode, r.stdout+r.stderr
M=[
 ("E1 aes opcode", "compiler/native/a64simd.cho", "return 0x4e280800 | op << 12", "return 0x4e281800 | op << 12", "enc"),
 ("E2 pmull2 bit", "compiler/native/a64simd.cho", "0x0ee0e000 | upper << 30", "0x0ee0e000 | upper << 29", "enc"),
 ("E3 ushr amount", "compiler/native/a64simd.cho", "0x6f000400 | 2 * lane - amount << 16", "0x6f000400 | 2 * lane - amount + 1 << 16", "enc"),
 ("E4 ext index", "compiler/native/a64simd.cho", "index << 11 | rn << 5", "index << 10 | rn << 5", "enc"),
 ("E5 ldr q bit", "compiler/native/a64simd.cho", "0x3d800000 | load << 22", "0x3d800000 | load << 23", "enc"),
 ("E6 sbc bit", "compiler/native/a64simd.cho", "sub << 30 | s << 29", "sub << 29 | s << 29", "enc"),
 ("L1 reversal ext #0", "compiler/native/a64vec.cho", "simd.vector_ext(16, 16, 16, 8)", "simd.vector_ext(16, 16, 16, 0)", "gen"),
 ("L2 xor as orr", "compiler/native/a64vec.cho", "out.emit(o, simd.vector_logic(4, 16, 16, 17));", "out.emit(o, simd.vector_logic(2, 16, 16, 17));", "gen"),
 ("L3 sub as add", "compiler/native/a64vec.cho", "simd.vector_add(op - 1, size, 16, 16, 17)", "simd.vector_add(0, size, 16, 16, 17)", "gen"),
 ("L4 shl128 extr", "compiler/native/a64vec.cho", "a64.extr(1, 10, 10, 9, 64 - c)", "a64.extr(1, 10, 10, 9, 63 - c)", "gen"),
 ("L5 lshr128 asr", "compiler/native/a64vec.cho", "out.emit(o, a64.shift_imm(1, 1, 10, 10, c));", "out.emit(o, a64.shift_imm(1, 2, 10, 10, c));", "gen"),
 ("L6 sub128 adc", "compiler/native/a64vec.cho", "simd.carry(1, 1, 0, 10, 10, 12)", "simd.carry(1, 0, 0, 10, 10, 12)", "gen"),
 ("L7 big halves swapped", "compiler/native/a64vec.cho", "fr.access(o, 3, 0, 0, 9, fr.sp(), scratch + 8);", "fr.access(o, 3, 0, 0, 9, fr.sp(), scratch + 0);", "gen"),
 ("L8 extract lane", "compiler/native/a64vec.cho", "fr.access(o, size, 0, 1, r, fr.sp(), from + (i << size));", "fr.access(o, size, 0, 1, r, fr.sp(), from + (i << 3));", "gen"),
 ("L9 zext lane load", "compiler/native/a64vec.cho", "    var narrow = fs;", "    var narrow = ts;", "gen"),
 ("L10 i96 reads 8", "compiler/native/a64vec.cho", "        fr.access(o, wide_rest(bits), 0, 1, 10, a, 8);", "        fr.access(o, 3, 0, 1, 10, a, 8);", "gen"),
 ("L11 sha256h2 as h", "compiler/native/a64vec.cho", "word = simd.sha3(5, 16, 17, 18);", "word = simd.sha3(4, 16, 17, 18);", "gen"),
 ("L12 pmull same operand", "compiler/native/a64vec.cho", "out.emit(o, a64.fp_int(1, 1, 5, 17, b));", "out.emit(o, a64.fp_int(1, 1, 5, 17, a));", "gen"),
 ("L13 shuffle from b", "compiler/native/a64vec.cho", "                source = sb;\n", "                source = sa;\n", "gen"),
 ("L14 vector arg register", "compiler/native/a64call.cho", "    o[h_fp()] = r + 1;\n    if way == w_argument()", "    o[h_fp()] = r + 2;\n    if way == w_argument()", "gen"),
 ("L15 insertelement lane", "compiler/native/a64vec.cho", "return fr.access(o, size, 0, 0, r, fr.sp(), d + (i << size));", "return fr.access(o, size, 0, 0, r, fr.sp(), d);", "gen"),
 ("L16 shift amount splat ignored", "compiler/native/a64vec.cho", "let word = simd.vector_shift(right, size, 16, 16, amount);", "let word = simd.vector_shift(right, size, 16, 16, 1);", "gen"),
 ("L17 bitcast shared when used twice", "compiler/native/share.cho", "if b >= 0 && b < n && a >= 0 && a != b && get(o, a, c_uses()) == 1 && get(o, a, c_kind()) < 0 {", "if b >= 0 && b < n && a >= 0 && a != b && get(o, a, c_uses()) >= 1 && get(o, a, c_kind()) < 0 {", "gen"),
]
nat=open(ROOT+"/tests/commands/native_ciphers.sh").read().split('native="')[1].split('"')[0]
only=sys.argv[3:]
for name, f, a, b, kind in M:
    if only and not any(name.startswith(x) for x in only): continue
    p=os.path.join(ROOT,f); orig=open(p).read()
    if orig.count(a)!=1: print("BAD", name, orig.count(a)); continue
    open(p,'w').write(orig.replace(a,b))
    try:
        if kind=="enc":
            rc,o=sh(f"{C} build tests/native/a64_check.cho tests/native/a64_forms.cho compiler/native/a64.cho compiler/native/a64simd.cho compiler/native/a64sys.cho --std -o {W}/check && {W}/check tests/native/a64.vectors")
            print(("KILLED" if rc!=0 else "SURVIVED"), name, "by the encoder's vectors:", o.strip().splitlines()[-1] if o.strip() else "", flush=True)
        else:
            rc,o=sh(f"{C} build tests/native/gen_dump.cho {nat} --std -o {W}/dump")
            if rc!=0: print("BUILD", name, o[:300]); continue
            rc,o=sh(f"for s in 1 2 3 4 5 6; do GEN=vector sh tests/native/regalloc_random.sh {W}/dump $s 20 {W}/r; done")
            diffs=[l for l in o.splitlines() if "DIFF" in l]
            same=[l for l in o.splitlines() if " same " in l]
            print(("KILLED" if diffs else "SURVIVED"), name, "by the random differential: %d of %d seeds differ" % (len(diffs), len(diffs)+len(same)), (diffs[0][:100] if diffs else ""), flush=True)
    finally:
        open(p,'w').write(orig)
