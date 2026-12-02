#!/usr/bin/env python3
"""The vectors of the x86-64 encoder (docs/native-x64.md section 4): for every form of compiler/native/x64.cho, operand choices written as AT&T
assembly, assembled by LLVM's assembler, and the bytes it made written to tests/native/x64.vectors. Run from the root of the repository:

    python3 tests/native/x64_vectors.py            # rewrite tests/native/x64.vectors
    python3 tests/native/x64_vectors.py --check    # exit 1 if it would change

It needs `llvm-mc` and `llvm-objdump` ($LLVM_MC and $OBJDUMP name others). The test that reads the file (tests/native/x64_check.cho) needs neither.
What is here is a second implementation on purpose: this script knows how each form is *written*, LLVM knows what it *is*, and neither is the encoder.
The choices come from a generator of its own (not Python's, whose sequence is a property of the version), so the file is the same on every machine.

A line of the file is `form operand... bytes`, the operands in the order of the function's parameters (a memory operand as its base, index, scale and
displacement: -1 for no base or index, 16 for rip) and the bytes in hexadecimal, then ` ; ` and the assembly it came from. Most lines are assembled with
`llvm-mc -show-encoding`; a jump or a call by a distance is assembled into an object and read back with `llvm-objdump -d`, since `-show-encoding` leaves
a distance as a fixup.
"""
import os, re, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "tests", "native", "x64.vectors")
MC = os.environ.get("LLVM_MC", "llvm-mc")
OBJDUMP = os.environ.get("OBJDUMP", "llvm-objdump")
PER_FORM = 150

state = 0x13198A2E03707344


def rnd(n):
    """0 <= value < n, from a 64-bit linear congruential generator."""
    global state
    state = (state * 6364136223846793005 + 1442695040888963407) & (2**64 - 1)
    return (state >> 33) % n


def signed(bits):
    edge = [-(1 << (bits - 1)), (1 << (bits - 1)) - 1, 0, -1, 1]
    return edge[rnd(len(edge))] if rnd(4) == 0 else rnd(1 << bits) - (1 << (bits - 1))


Q = "rax rcx rdx rbx rsp rbp rsi rdi".split()
SUFFIX = {1: "b", 2: "w", 4: "l", 8: "q"}
CC = "o no b ae e ne be a s ns p np l ge le g".split()
ALU = "add or adc sbb and sub xor cmp".split()
UNARY = "inc dec not neg mul imul div idiv".split()
SHIFT = {0: "rol", 1: "ror", 2: "rcl", 3: "rcr", 4: "shl", 5: "shr", 7: "sar"}


def g(r, w):
    """General register `r` at width `w` bytes."""
    if r < 8:
        if w == 8:
            return "%" + Q[r]
        if w == 4:
            return "%e" + Q[r][1:]
        if w == 2:
            return "%" + Q[r][1:]
        return "%" + ["al", "cl", "dl", "bl", "spl", "bpl", "sil", "dil"][r]
    return "%%r%d%s" % (r, {8: "", 4: "d", 2: "w", 1: "b"}[w])


def xmm(r):
    return "%%xmm%d" % r


def mem(base, index, scale, disp):
    if base == 16:
        return "%d(%%rip)" % disp
    if base < 0 and index < 0:
        return "%d" % disp
    inner = g(base, 8) if base >= 0 else ""
    if index >= 0:
        inner += ",%s,%d" % (g(index, 8), scale)
    return "%d(%s)" % (disp, inner)


def width():
    return [1, 2, 4, 8][rnd(4)]


def wide():
    return [2, 4, 8][rnd(3)]


def reg():
    return rnd(16)


def disp():
    k = rnd(4)
    if k == 0:
        return 0
    if k == 1:
        return signed(8)
    return signed(32)


def address():
    """A memory operand, every kind met: (base, index, scale, displacement)."""
    k = rnd(8)
    if k == 0:
        return [16, -1, 1, signed(32)]
    if k == 1:
        return [-1, -1, 1, signed(32)]
    index = -1
    scale = 1
    if k >= 4:
        index = rnd(15)
        if index >= 4:
            index += 1
        scale = [1, 2, 4, 8][rnd(4)]
    base = -1 if k == 7 else reg()
    return [base, index, scale, disp()]


def imm(w):
    """An immediate the form takes at width `w`: of 64 bits, 32 extended; else with its sign, or now and then without."""
    bits = 32 if w == 8 else 8 * w
    k = rnd(6)
    if k == 0:
        return signed(8)
    if k == 1 and w != 8:
        return rnd(1 << bits)
    return signed(bits)


vectors = []  # (form, operands, assembly, how): how is "enc" or "obj"


def add(form, operands, text, how="enc"):
    vectors.append((form, [int(o) for o in operands], text, how))


def rel(d):
    return ".+%d" % d if d >= 0 else ".-%d" % -d


def generate():
    for _ in range(PER_FORM):
        op, w, rd, rs = rnd(8), width(), reg(), reg()
        s = SUFFIX[w]
        add("alu_rr", [op, w, rd, rs], "%s%s %s, %s" % (ALU[op], s, g(rs, w), g(rd, w)))
        m = address()
        add("alu_rm", [op, w, rd] + m, "%s%s %s, %s" % (ALU[op], s, mem(*m), g(rd, w)))
        m = address()
        add("alu_mr", [op, w] + m + [rs], "%s%s %s, %s" % (ALU[op], s, g(rs, w), mem(*m)))
        i = imm(w)
        rd2 = 0 if rnd(4) == 0 else rd
        add("alu_ri", [op, w, rd2, i], "%s%s $%d, %s" % (ALU[op], s, i, g(rd2, w)))
        m, i = address(), imm(w)
        add("alu_mi", [op, w] + m + [i], "%s%s $%d, %s" % (ALU[op], s, i, mem(*m)))
        add("tst_rr", [w, rd, rs], "test%s %s, %s" % (s, g(rs, w), g(rd, w)))
        i = imm(w)
        add("tst_ri", [w, rd2, i], "test%s $%d, %s" % (s, i, g(rd2, w)))
        add("mov_rr", [w, rd, rs], "mov%s %s, %s" % (s, g(rs, w), g(rd, w)))
        m = address()
        add("mov_rm", [w, rd] + m, "mov%s %s, %s" % (s, mem(*m), g(rd, w)))
        m = address()
        add("mov_mr", [w] + m + [rs], "mov%s %s, %s" % (s, g(rs, w), mem(*m)))
        i = imm(w)
        add("mov_ri", [w, rd, i], "mov%s $%d, %s" % (s, i, g(rd, w)))
        m, i = address(), imm(w)
        add("mov_mi", [w] + m + [i], "mov%s $%d, %s" % (s, i, mem(*m)))
        i = signed(64) if rnd(2) else signed(32)
        add("movabs", [rd, i], "movabsq $%d, %s" % (i, g(rd, 8)))
        # The extensions: from 8 bits to 16, 32, 64; from 16 to 32, 64; from 32 to 64 with the sign.
        sgn, ws = rnd(2), [1, 1, 2, 4][rnd(4)]
        if ws == 4:
            sgn = 1
        wd = [2, 4, 8][rnd(3)] if ws == 1 else ([4, 8][rnd(2)] if ws == 2 else 8)
        name = "movslq" if ws == 4 else "mov%s%s%s" % ("zs"[sgn], SUFFIX[ws], SUFFIX[wd])
        add("extend_rr", [sgn, wd, ws, rd, rs], "%s %s, %s" % (name, g(rs, ws), g(rd, wd)))
        m = address()
        add("extend_rm", [sgn, wd, ws, rd] + m, "%s %s, %s" % (name, mem(*m), g(rd, wd)))
        lw, m = [4, 8][rnd(2)], address()
        add("lea", [lw, rd] + m, "lea%s %s, %s" % (SUFFIX[lw], mem(*m), g(rd, lw)))
        ww = wide()
        add("imul_rr", [ww, rd, rs], "imul%s %s, %s" % (SUFFIX[ww], g(rs, ww), g(rd, ww)))
        m = address()
        add("imul_rm", [ww, rd] + m, "imul%s %s, %s" % (SUFFIX[ww], mem(*m), g(rd, ww)))
        i = imm(ww)
        add("imul_rri", [ww, rd, rs, i], "imul%s $%d, %s, %s" % (SUFFIX[ww], i, g(rs, ww), g(rd, ww)))
        add("unary_r", [op, w, rd], "%s%s %s" % (UNARY[op], s, g(rd, w)))
        m = address()
        add("unary_m", [op, w] + m, "%s%s %s" % (UNARY[op], s, mem(*m)))
        sop = [0, 1, 2, 3, 4, 5, 7][rnd(7)]
        n = [1, 0, 8 * w - 1][rnd(3)] if rnd(3) == 0 else rnd(8 * w)
        add("shift_ri", [sop, w, rd, n], "%s%s $%d, %s" % (SHIFT[sop], s, n, g(rd, w)))
        add("shift_rc", [sop, w, rd], "%s%s %%cl, %s" % (SHIFT[sop], s, g(rd, w)))
        kind = rnd(2)
        add("sign_ax", [kind, ww], [["cbtw", "cwtl", "cltq"], ["cwtd", "cltd", "cqto"]][kind][[2, 4, 8].index(ww)])
        cc = rnd(16)
        add("setcc", [cc, rd], "set%s %s" % (CC[cc], g(rd, 1)))
        add("cmov_rr", [cc, ww, rd, rs], "cmov%s%s %s, %s" % (CC[cc], SUFFIX[ww], g(rs, ww), g(rd, ww)))
        m = address()
        add("cmov_rm", [cc, ww, rd] + m, "cmov%s%s %s, %s" % (CC[cc], SUFFIX[ww], mem(*m), g(rd, ww)))
        # Distances: near the edges of 8 bits often, else anywhere 32 bits reach.
        long = rnd(4) == 0
        d = rnd(270) - 135 if rnd(2) else signed(31)
        add("jcc", [cc, d, int(long)], "%sj%s %s" % ("{disp32} " if long else "", CC[cc], rel(d)), "obj")
        d = rnd(270) - 135 if rnd(2) else signed(31)
        add("jmp", [d, int(long)], "%sjmp %s" % ("{disp32} " if long else "", rel(d)), "obj")
        d = signed(31) if rnd(2) else rnd(270) - 135
        add("call", [d], "callq %s" % rel(d), "obj")
        c = rnd(2)
        add("branch_r", [c, rd], "%s *%s" % (["jmpq", "callq"][c], g(rd, 8)))
        m = address()
        add("branch_m", [c] + m, "%s *%s" % (["jmpq", "callq"][c], mem(*m)))
        p = rnd(2)
        add("stack", [p, rd], "%sq %s" % (["push", "pop"][p], g(rd, 8)))
        aop, m = rnd(3), address()
        add("atomic", [aop, w] + m + [rs], "%s%s %s, %s" % (["xchg", "lock xadd", "lock cmpxchg"][aop], s, g(rs, w), mem(*m)))
        bop = rnd(5)
        add("bit_count", [bop, ww, rd, rs], "%s%s %s, %s" % (["bsf", "bsr", "tzcnt", "lzcnt", "popcnt"][bop], SUFFIX[ww], g(rs, ww), g(rd, ww)))
        # SSE2, scalar.
        fop, dbl, xd, xs = rnd(9), rnd(2), reg(), reg()
        def sse(op, dbl):
            if op == 8:
                return "cvtsd2ss" if dbl else "cvtss2sd"
            return ["add", "mul", "sub", "div", "sqrt", "min", "max", "mov"][op] + ("sd" if dbl else "ss")
        add("sse_rr", [fop, dbl, xd, xs], "%s %s, %s" % (sse(fop, dbl), xmm(xs), xmm(xd)))
        m = address()
        add("sse_rm", [fop, dbl, xd] + m, "%s %s, %s" % (sse(fop, dbl), mem(*m), xmm(xd)))
        m = address()
        add("sse_store", [dbl] + m + [xs], "%s %s, %s" % ("movsd" if dbl else "movss", xmm(xs), mem(*m)))
        c = rnd(2)
        add("sse_compare", [c, dbl, xd, xs], "%s%s %s, %s" % (["ucomis", "comis"][c], "ds"[1 - dbl], xmm(xs), xmm(xd)))
        pred = rnd(8)
        add("sse_cmp", [pred, dbl, xd, xs], "cmp%s $%d, %s, %s" % ("sd" if dbl else "ss", pred, xmm(xs), xmm(xd)))
        lop = rnd(5)
        add("sse_logic", [lop, dbl, xd, xs], "%s%s %s, %s" % (["and", "andn", "or", "xor", "mova"][lop], "pd" if dbl else "ps", xmm(xs), xmm(xd)))
        iw = [4, 8][rnd(2)]
        add("cvt_from_int", [dbl, iw, xd, rs], "cvtsi2s%s%s %s, %s" % ("ds"[1 - dbl], SUFFIX[iw], g(rs, iw), xmm(xd)))
        add("cvtt_to_int", [dbl, iw, rd, xs], "cvtts%s2si %s, %s" % ("ds"[1 - dbl], xmm(xs), g(rd, iw)))
        t = rnd(2)
        mv = "movq" if iw == 8 else "movd"
        if t:
            add("movq_xr", [1, iw, xd, rs], "%s %s, %s" % (mv, g(rs, iw), xmm(xd)))
        else:
            add("movq_xr", [0, iw, xd, rs], "%s %s, %s" % (mv, xmm(xd), g(rs, iw)))
    # The forms that are few are written out whole.
    for n, name in enumerate(["retq", "ud2", "int3", "nop", "mfence", "leave", "pause"]):
        add("plain", [n], name)
    # The jumps at the edges of their two lengths.
    for d in [-126, -127, -128, 129, 130, 131, 0, 2, 2**31 + 5, 2**31 + 6, -(2**31) + 6, -(2**31) + 5]:
        if -(2**31) <= d - 6 < 2**31:
            add("jcc", [5, d, 0], "jne %s" % rel(d), "obj")
        if -(2**31) <= d - 5 < 2**31:
            add("jmp", [d, 0], "jmp %s" % rel(d), "obj")
            add("call", [d], "callq %s" % rel(d), "obj")
    # Every base with every index at the displacements where the encoding changes, the register cycling.
    k = 0
    for base in [-1] + list(range(16)) + [16]:
        for index in [-1] + [i for i in range(16) if i != 4]:
            if base == 16 and index >= 0:
                continue
            for dd in [0, 1, -1, 127, -128, 128, -129, 2**31 - 1, -(2**31)]:
                scale = 1 if index < 0 else [1, 2, 4, 8][k % 4]
                m = [base, index, scale, dd]
                add("mov_rm", [8, k % 16] + m, "movq %s, %s" % (mem(*m), g(k % 16, 8)))
                k += 1
    # Every pair of registers at every width; every pair of xmm registers; every condition into every byte register.
    k = 0
    for w in [1, 2, 4, 8]:
        for rd in range(16):
            for rs in range(16):
                op = k % 8
                add("alu_rr", [op, w, rd, rs], "%s%s %s, %s" % (ALU[op], SUFFIX[w], g(rs, w), g(rd, w)))
                k += 1
    for xd in range(16):
        for xs in range(16):
            add("sse_rr", [k % 4, 1, xd, xs], "%ssd %s, %s" % (["add", "mul", "sub", "div"][k % 4], xmm(xs), xmm(xd)))
            k += 1
    for cc in range(16):
        for r in range(16):
            add("setcc", [cc, r], "set%s %s" % (CC[cc], g(r, 1)))


def generate_rotations():
    """`ror` of a 32-bit and a 64-bit register by every number, the form `x64gen.lower` writes for a rotation (docs/native-backend.md section 33). Made
    after every other vector, so the lines before them are what they were."""
    for w in (4, 8):
        for k in range(1, 8 * w):
            r = (5 * k + w) % 16
            add("shift_ri", [1, w, r, k], "ror%s $%d, %s" % (SUFFIX[w], k, g(r, w)))


def generate_simd():
    """The forms of compiler/native/x64simd.cho (docs/native-ciphers.md section 13): the instructions of the hardware ciphers. Made after every other
    vector, so the lines before them are what they were."""
    WHOLE = "pand pandn por pxor paddb paddw paddd paddq psubb psubw psubd psubq movdqa punpcklqdq".split()
    CRYPTO = "aesenc aesenclast aesdec aesdeclast aesimc sha256rnds2 sha256msg1 sha256msg2".split()
    for _ in range(PER_FORM):
        load, x, xs = rnd(2), reg(), reg()
        m = address()
        if load:
            add("vector_move", [1, x] + m, "movdqu %s, %s" % (mem(*m), xmm(x)))
        else:
            add("vector_move", [0, x] + m, "movdqu %s, %s" % (xmm(x), mem(*m)))
        op = rnd(14)
        add("vector_rr", [op, x, xs], "%s %s, %s" % (WHOLE[op], xmm(xs), xmm(x)))
        right, size = rnd(2), 1 + rnd(4)
        if size == 4:
            n = rnd(16)
            name = ["pslldq", "psrldq"][right]
        else:
            n = rnd(8 << size)
            name = ["psll", "psrl"][right] + "wdq"[size - 1]
        add("vector_shift", [right, size, x, n], "%s $%d, %s" % (name, n, xmm(x)))
        op = rnd(8)
        add("crypto", [op, x, xs], "%s %s, %s" % (CRYPTO[op], xmm(xs), xmm(x)))
        i = rnd(256)
        add("clmul", [x, xs, i], "pclmulqdq $%d, %s, %s" % (i, xmm(xs), xmm(x)))
        bw = [4, 8][rnd(2)]
        add("bswap", [bw, x], "bswap %s" % g(x, bw))
        right, dw = rnd(2), wide()
        n = rnd(8 * dw)
        rd, rs = reg(), reg()
        add("double_shift", [right, dw, rd, rs, n], "%s%s $%d, %s, %s" % (["shld", "shrd"][right], SUFFIX[dw], n, g(rs, dw), g(rd, dw)))
    add("cpuid", [], "cpuid")
    for _ in range(PER_FORM):
        op, x, xs, i = rnd(2), reg(), reg(), rnd(256)
        add("vector_imm", [op, x, xs, i], "%s $%d, %s, %s" % (["pshufd", "palignr"][op], i, xmm(xs), xmm(x)))


def encodings(lines):
    """The bytes llvm-mc -show-encoding says for each line."""
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, "v.s")
        open(src, "w").write("".join(l + "\n" for l in lines))
        done = subprocess.run([MC, "-triple", "x86_64", "-show-encoding", src], capture_output=True, text=True)
    if done.returncode != 0:
        sys.exit("llvm-mc refused: %s" % done.stderr[:800])
    found = [bytes(int(x, 16) for x in m.group(1).split(",")) for m in re.finditer(r"encoding: \[([0-9a-fx,]*)\]", done.stdout)]
    assert len(found) == len(lines), "llvm-mc said %d encodings of %d lines" % (len(found), len(lines))
    return found


def objects(lines):
    """The bytes of each line assembled into an object, read back one instruction a line."""
    with tempfile.TemporaryDirectory() as d:
        src, obj = os.path.join(d, "v.s"), os.path.join(d, "v.o")
        open(src, "w").write("".join(l + "\n" for l in lines))
        done = subprocess.run([MC, "-triple", "x86_64", "-filetype=obj", src, "-o", obj], capture_output=True, text=True)
        if done.returncode != 0:
            sys.exit("llvm-mc refused: %s" % done.stderr[:800])
        dump = subprocess.run([OBJDUMP, "-d", obj], capture_output=True, text=True, check=True).stdout
    found = [bytes(int(x, 16) for x in m.group(1).split()) for m in re.finditer(r"^\s+[0-9a-f]+:\s+((?:[0-9a-f]{2} )+)", dump, re.M)]
    assert len(found) == len(lines), "llvm-objdump said %d instructions of %d lines" % (len(found), len(lines))
    return found


def main():
    generate()
    generate_simd()
    generate_rotations()
    enc = [v for v in vectors if v[3] == "enc"]
    obj = [v for v in vectors if v[3] == "obj"]
    made = dict(zip((id(v) for v in enc), encodings([v[2] for v in enc])))
    made.update(zip((id(v) for v in obj), objects([v[2] for v in obj])))
    text = "".join("%s %s%s ; %s\n" % (f, "".join("%d " % o for o in ops), made[id(v)].hex(), t) for v in vectors for (f, ops, t, _) in [v])
    if "--check" in sys.argv:
        same = os.path.exists(OUT) and open(OUT).read() == text
        print("x64 vectors: %d, %s" % (len(vectors), "unchanged" if same else "WOULD CHANGE"))
        sys.exit(0 if same else 1)
    open(OUT, "w").write(text)
    print("x64 vectors: %d of %d forms" % (len(vectors), len({v[0] for v in vectors})))


main()
