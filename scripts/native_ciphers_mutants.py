#!/usr/bin/env python3
"""native_ciphers_mutants.py -- the lowering of the hardware ciphers broken one line at a time (docs/native-ciphers.md section 10), each judged by what
should see it: a mutant of the encoder (`compiler/native/a64simd.cho`) by clang's words in tests/native/a64.vectors, a mutant of the lowering
(`a64vec.cho`, `a64call.cho`, `share.cho`) by six modules of tests/native/vector_random.py built by clang and by the generator and run under qemu-aarch64.
The mutants named X are x86-64's (section 13): of its encoder (`x64simd.cho`) judged by tests/native/x64.vectors, of its lowering (`x64vec.cho`,
`x64call.cho`, `x64frame.cho`, `x64fn.cho`, `regs.cho`) by six modules of vector_random.py for x86-64 run natively (tests/native/x64_random.sh), and of
`cpuid` by tests/native/gen/cpuid.ll run natively and the known answers (tests/commands/crypto_builtins.sh and sha256_builtins.sh) with a compiler built from the changed tree by CANCHO.
Each file is put back as it was after its mutant. Not a test of the gate: it needs what tests/native/regalloc_random.sh needs (x86-64's on Linux on x86-64).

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
 ("L1 reversal ext #0", "compiler/native/a64vec.cho compiler/native/llvector.cho", "simd.vector_ext(16, 16, 16, 8)", "simd.vector_ext(16, 16, 16, 0)", "gen"),
 ("L2 xor as orr", "compiler/native/a64vec.cho compiler/native/llvector.cho", "out.emit(o, simd.vector_logic(4, 16, 16, 17));", "out.emit(o, simd.vector_logic(2, 16, 16, 17));", "gen"),
 ("L3 sub as add", "compiler/native/a64vec.cho compiler/native/llvector.cho", "simd.vector_add(op - 1, size, 16, 16, 17)", "simd.vector_add(0, size, 16, 16, 17)", "gen"),
 ("L4 shl128 extr", "compiler/native/a64vec.cho compiler/native/llvector.cho", "a64.extr(1, 10, 10, 9, 64 - c)", "a64.extr(1, 10, 10, 9, 63 - c)", "gen"),
 ("L5 lshr128 asr", "compiler/native/a64vec.cho compiler/native/llvector.cho", "out.emit(o, a64.shift_imm(1, 1, 10, 10, c));", "out.emit(o, a64.shift_imm(1, 2, 10, 10, c));", "gen"),
 ("L6 sub128 adc", "compiler/native/a64vec.cho compiler/native/llvector.cho", "simd.carry(1, 1, 0, 10, 10, 12)", "simd.carry(1, 0, 0, 10, 10, 12)", "gen"),
 ("L7 big halves swapped", "compiler/native/a64vec.cho compiler/native/llvector.cho", "fr.access(o, 3, 0, 0, 9, fr.sp(), scratch + 8);", "fr.access(o, 3, 0, 0, 9, fr.sp(), scratch + 0);", "gen"),
 ("L8 extract lane", "compiler/native/a64vec.cho compiler/native/llvector.cho", "fr.access(o, size, 0, 1, r, fr.sp(), from + (i << size));", "fr.access(o, size, 0, 1, r, fr.sp(), from + (i << 3));", "gen"),
 ("L9 zext lane load", "compiler/native/a64vec.cho compiler/native/llvector.cho", "    var narrow = fs;", "    var narrow = ts;", "gen"),
 ("L10 i96 reads 8", "compiler/native/a64vec.cho compiler/native/llvector.cho", "        fr.access(o, wide_rest(bits), 0, 1, 10, a, 8);", "        fr.access(o, 3, 0, 1, 10, a, 8);", "gen"),
 ("L11 sha256h2 as h", "compiler/native/a64vec.cho compiler/native/llvector.cho", "word = simd.sha3(5, 16, 17, 18);", "word = simd.sha3(4, 16, 17, 18);", "gen"),
 ("L12 pmull same operand", "compiler/native/a64vec.cho compiler/native/llvector.cho", "out.emit(o, a64.fp_int(1, 1, 5, 17, b));", "out.emit(o, a64.fp_int(1, 1, 5, 17, a));", "gen"),
 ("L13 shuffle from b", "compiler/native/a64vec.cho compiler/native/llvector.cho", "                source = sb;\n", "                source = sa;\n", "gen"),
 ("L14 vector arg register", "compiler/native/a64call.cho", "    o[h_fp()] = r + 1;\n    if way == w_argument()", "    o[h_fp()] = r + 2;\n    if way == w_argument()", "gen"),
 ("L15 insertelement lane", "compiler/native/a64vec.cho compiler/native/llvector.cho", "return fr.access(o, size, 0, 0, r, fr.sp(), d + (i << size));", "return fr.access(o, size, 0, 0, r, fr.sp(), d);", "gen"),
 ("L16 shift amount splat ignored", "compiler/native/a64vec.cho compiler/native/llvector.cho", "let word = simd.vector_shift(right, size, 16, 16, amount);", "let word = simd.vector_shift(right, size, 16, 16, 1);", "gen"),
 ("L17 bitcast shared when used twice", "compiler/native/share.cho", "if b >= 0 && b < n && a >= 0 && a != b && get(o, a, c_uses()) == 1 && get(o, a, c_kind()) < 0 {", "if b >= 0 && b < n && a >= 0 && a != b && get(o, a, c_uses()) >= 1 && get(o, a, c_kind()) < 0 {", "gen"),
]
V="compiler/native/x64vec.cho"
M+=[
 ("XE1 movdqu opcode", "compiler/native/x64simd.cho", "0x0f7f - 16 * load", "0x0f7f - 15 * load", "enc-x"),
 ("XE2 punpcklqdq as punpckhqdq", "compiler/native/x64simd.cho", " 6f 6c ", " 6f 6d ", "enc-x"),
 ("XE3 shift digit", "compiler/native/x64simd.cho", "0x0f70 + size, 2, 6 - 4 * right", "0x0f70 + size, 2, 6 - 2 * right", "enc-x"),
 ("XE4 aesenc opcode", "compiler/native/x64simd.cho", "0x0f38dc + op", "0x0f38dd + op", "enc-x"),
 ("XE5 sha with 66", "compiler/native/x64simd.cho", "return x64.regs(b, at, false, 0, false, false, 0x0f38c6 + op", "return x64.regs(b, at, true, 0, false, false, 0x0f38c6 + op", "enc-x"),
 ("XE6 pclmulqdq operands swapped", "compiler/native/x64simd.cho", "0x0f3a44, 3, xd, xs, imm, 1", "0x0f3a44, 3, xs, xd, imm, 1", "enc-x"),
 ("XE7 bswap REX.W as REX.R", "compiler/native/x64simd.cho", "rex = rex | 8;", "rex = rex | 4;", "enc-x"),
 ("XE8 shld operands swapped", "compiler/native/x64simd.cho", "0x0fa4 + 8 * right, 2, rs, rd, n, 1", "0x0fa4 + 8 * right, 2, rd, rs, n, 1", "enc-x"),
 ("XE9 pshufd operands swapped", "compiler/native/x64simd.cho", "0x0f70, 2, xd, xs, imm, 1", "0x0f70, 2, xs, xd, imm, 1", "enc-x"),
 ("XE10 palignr opcode", "compiler/native/x64simd.cho", "0x0f3a0f", "0x0f3a0e", "enc-x"),
 ("XL1 xor as or", V, "} else if op == 9 {\n        which = 3;", "} else if op == 9 {\n        which = 2;", "gen-x"),
 ("XL2 sub as add", V, "which = 8 + size;", "which = 4 + size;", "gen-x"),
 ("XL3 sub128 sbb as sub", V, "e.alu_rr(o, 3, 8, fr.rd(), fr.counter());", "e.alu_rr(o, 5, 8, fr.rd(), fr.counter());", "gen-x"),
 ("XL4 shl128 shld amount", V, "e.double_shift(o, 0, 8, fr.rd(), fr.ra(), c);", "e.double_shift(o, 0, 8, fr.rd(), fr.ra(), c - 1);", "gen-x"),
 ("XL5 lshr128 sar", V, "e.shift_ri(o, 5, 8, fr.rd(), c);", "e.shift_ri(o, 7, 8, fr.rd(), c);", "gen-x"),
 ("XL6 big constant halves swapped", V, "return (good && lv.is_wide(m, ty), low, high);", "return (good && lv.is_wide(m, ty), high, low);", "gen-x"),
 ("XL7 extract lane", V, "fr.access(o, 1 << size, 1, fr.ra(), fr.sp(), from + (i << size));", "fr.access(o, 1 << size, 1, fr.ra(), fr.sp(), from + (i << 3));", "gen-x"),
 ("XL8 zext lane load", V, "        var narrow = fs;", "        var narrow = ts;", "gen-x"),
 ("XL9 sha256rnds2 operands swapped", V, "fetch(text, m, o, a, lm.cell(m, a), 1);\n        fetch(text, m, o, b, lm.cell(m, b), 2);", "fetch(text, m, o, a, lm.cell(m, a), 2);\n        fetch(text, m, o, b, lm.cell(m, b), 1);", "gen-x"),
 ("XL10 pclmulqdq immediate dropped", V, "e.clmul(o, 0, 1, imm);", "e.clmul(o, 0, 1, 0);", "gen-x"),
 ("XL11 aesenclast as aesenc", V, '"x86.aesni.aesenclast") {\n        op = 1;', '"x86.aesni.aesenclast") {\n        op = 0;', "gen-x"),
 ("XL12 bswap lanes turned by 16", V, "e.shift_ri(o, 1, 8, fr.ra(), 32);", "e.shift_ri(o, 1, 8, fr.ra(), 16);", "gen-x"),
 ("XL13 reversal words not swapped", V, "fr.access(o, 8, 1, fr.rd(), fr.sp(), from);\n    fr.access(o, 8, 1, fr.ra(), fr.sp(), from + 8);", "fr.access(o, 8, 1, fr.rd(), fr.sp(), from + 8);\n    fr.access(o, 8, 1, fr.ra(), fr.sp(), from);", "gen-x"),
 ("XL14 pshufd immediate", V, "imm = imm | pick << 2 * k;", "imm = imm | pick << k;", "gen-x"),
 ("XL15 palignr amount", V, "e.vector_imm(o, 1, 1, 0, 4 * start);", "e.vector_imm(o, 1, 1, 0, 8 * start);", "gen-x"),
 ("XL16 lanes joined at the wrong place", V, "e.shift_ri(o, 4, 8, fr.rc(), 8 * w * j);", "e.shift_ri(o, 4, 8, fr.rc(), 8 * j);", "gen-x"),
 ("XL17 vector argument register", "compiler/native/x64call.cho", "    o[h_fp()] = x + 1;", "    o[h_fp()] = x + 2;", "gen-x"),
 ("XL18 constant lanes misplaced", V, "low = low | v << k * bits % 64;", "low = low | v << k * bits % 32;", "gen-x"),
 ("XL19 wide copy by eight", "compiler/native/x64frame.cho", "        k = k + 16;\n", "        k = k + 8;\n", "gen-x"),
 ("XL20 pslldq as psrldq", V, "e.vector_shift(o, 0, 4, 0, 8);", "e.vector_shift(o, 1, 4, 0, 8);", "gen-x"),
 ("XL21 insertelement lane", V, "                    if k == i {\n                        from[k] = inserted();", "                    if k == 0 {\n                        from[k] = inserted();", "gen-x"),
 ("XL22 i96 reads 8", V, "        fr.access(o, 1 << vf.wide_rest(bits), 1, fr.rd(), base, 8);", "        fr.access(o, 8, 1, fr.rd(), base, 8);", "gen-x"),
 ("XL23 parameters moved before all are stored", "compiler/native/x64fn.cho", "    if lm.cell(m, func + 12) != 0 {\n        return vector_entry(m, o, func);", "    if lm.cell(m, func + 12) != 0 && false {\n        return vector_entry(m, o, func);", "gen-x"),
 ("XL24 xmm2 and xmm3 given to values", "compiler/native/regs.cho", "scratch: t.scratch | 3 << 34 };", "scratch: t.scratch | 0 << 34 };", "gen-x"),
 ("XK1 cpuid's rbx not restored", "compiler/native/x64gen.cho", "    return fr.mov(o, 3, fr.src());\n}", "    return 0;\n}", "gen-x"),
 ("XK2 cpuid's ecx at ebx's place", "compiler/native/x64gen.cho", "fr.access(o, 4, 0, fr.rc(), fr.sp(), place + 8);", "fr.access(o, 4, 0, fr.rc(), fr.sp(), place + 4);", "kat-x"),
]
nat=open(ROOT+"/tests/commands/native_ciphers.sh").read().split('native="')[1].split('"')[0]
xnat=open(ROOT+"/tests/commands/native_ciphers.sh").read().split('x64native="')[1].split('"')[0]
only=sys.argv[3:]
for name, f, a, b, kind in M:
    if only and not any(name.startswith(x) for x in only): continue
    p=os.path.join(ROOT,f); orig=open(p).read()
    if orig.count(a)!=1: print("BAD", name, orig.count(a)); continue
    open(p,'w').write(orig.replace(a,b))
    try:
        if kind=="enc-x":
            rc,o=sh(f"{C} build tests/native/x64_check.cho tests/native/x64_forms.cho compiler/native/x64.cho compiler/native/x64simd.cho --std -o {W}/xcheck && {W}/xcheck tests/native/x64.vectors")
            print(("KILLED" if rc!=0 else "SURVIVED"), name, "by the encoder's vectors:", o.strip().splitlines()[-1] if o.strip() else "", flush=True)
        elif kind=="gen-x":
            rc,o=sh(f"{C} build tests/native/x64_object.cho {xnat} --std -o {W}/xobject")
            if rc!=0: print("BUILD", name, o[:300]); continue
            rc,o=sh(f"for s in 1 2 3 4 5 6; do GEN=vector sh tests/native/x64_random.sh {W}/xobject $s 20 {W}/xr; done; "
                    f"cd {W} && clang -O0 -Wno-override-module {ROOT}/tests/native/gen/cpuid.ll -o cpuid-c && ./xobject {ROOT}/tests/native/gen/cpuid.ll registers > cpuid.o 2> /dev/null && clang cpuid.o -o cpuid-n && "
                    f"if [ \"$(./cpuid-c)\" = \"$(./cpuid-n)\" ]; then echo 'cpuid same ok'; else echo 'cpuid DIFF'; fi")
            diffs=[l for l in o.splitlines() if "DIFF" in l]
            same=[l for l in o.splitlines() if " same " in l]
            print(("KILLED" if diffs else "SURVIVED"), name, "by the random differential and cpuid.ll: %d of %d differ" % (len(diffs), len(diffs)+len(same)), (diffs[0][:100] if diffs else ""), flush=True)
        elif kind=="kat-x":
            files=" ".join("compiler/"+l.strip() for l in open(ROOT+"/compiler/cancho.files") if l.strip())
            rc,o=sh(f"{C} build {files} --std -o {W}/xcancho")
            if rc!=0: print("BUILD", name, o[:300]); continue
            open(W+"/xnat","w").write('#!/bin/sh\ncase "$1" in build|run|test) exec %s/xcancho "$@" --backend native ;; *) exec %s/xcancho "$@" ;; esac\n' % (W, W))
            os.chmod(W+"/xnat", 0o755)
            rc,o=sh(f"rm -rf {W}/kat && mkdir -p {W}/kat/c {W}/kat/s && sh tests/commands/crypto_builtins.sh {W}/xnat {W}/kat/c; sh tests/commands/sha256_builtins.sh {W}/xnat {W}/kat/s")
            bad=[l for l in o.splitlines() if not l.startswith("ok ")]
            print(("KILLED" if bad else "SURVIVED"), name, "by the known answers:", (bad[0][:120] if bad else ""), flush=True)
        elif kind=="enc":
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
