#!/usr/bin/env python3
"""vector_random.py -- random functions of the forms of the hardware ciphers' module, for the differential test of their lowering
(docs/native-ciphers.md section 8).

    tests/native/vector_random.py SEED FUNCTIONS OUT.ll

Writes a module of LLVM text with FUNCTIONS functions made from the seed and a `main` that calls each on three inputs and prints what each answers.
A function reads 128 bytes it is given, works on them with the vectors, the integers of 96 and 128 bits, the masks, conversions and intrinsics that
compiler/runtime/crypto_aarch64_linux.ll has (and a few neighbours of them: other lane sizes, other masks, unaligned addresses), calls functions of the
module that take and give vectors (one in a register, a struct of two, a struct of eight) and loops with a vector `phi`, stores some of what it made,
and answers every value folded into one number, the bytes it stored too. Every operation is defined for every input: shifts are by less than the
lane, no lane of a mask is `undef`. tests/native/regalloc_random.sh builds a module three ways (clang -O0; the native code generator with and without
registers) and compares what they print: `GEN=vector sh tests/native/regalloc_random.sh GEN_DUMP SEED 20 WORK`.

With VECTOR_ARCH=x86_64 in the environment the module is x86-64's instead (docs/native-ciphers.md section 13): the intrinsics of
compiler/runtime/crypto_x86_64.ll (AES-NI, `pclmulqdq` with every immediate the file uses and others, the three of SHA-256, `bswap.v4i32`) in place of
AArch64's, and no shift of lanes of 8 bits (x86-64 has none, and the file none): `GEN=vector sh tests/native/x64_random.sh X64_OBJECT SEED 20 WORK`."""
import os
import random
import sys

X86 = os.environ.get("VECTOR_ARCH") == "x86_64"

Q = ["<2 x i64>", "<4 x i32>", "<16 x i8>", "<8 x i16>"]
LANES = {"<2 x i64>": (2, 64), "<4 x i32>": (4, 32), "<16 x i8>": (16, 8), "<8 x i16>": (8, 16)}
FEATURES = '"target-features"="+aes,+sha2,+neon"'

HELPERS = """define internal <2 x i64> @hv1(<2 x i64> %a, <4 x i32> %b, i64 %n, <16 x i8> %c) noinline "target-features"="+aes,+sha2,+neon" {
entry:
  %bb = bitcast <4 x i32> %b to <2 x i64>
  %x = xor <2 x i64> %a, %bb
  %e = call <16 x i8> @llvm.aarch64.crypto.aese(<16 x i8> %c, <16 x i8> %c)
  %ev = bitcast <16 x i8> %e to <2 x i64>
  %y = add <2 x i64> %x, %ev
  %i = insertelement <2 x i64> %y, i64 %n, i32 1
  ret <2 x i64> %i
}
define internal { <4 x i32>, <4 x i32> } @hv2(<4 x i32> %a, <4 x i32> %b) noinline "target-features"="+aes,+sha2,+neon" {
entry:
  %s = call <4 x i32> @llvm.aarch64.crypto.sha256su0(<4 x i32> %a, <4 x i32> %b)
  %t = add <4 x i32> %a, <i32 1, i32 2, i32 3, i32 -4>
  %r0 = insertvalue { <4 x i32>, <4 x i32> } undef, <4 x i32> %s, 0
  %r1 = insertvalue { <4 x i32>, <4 x i32> } %r0, <4 x i32> %t, 1
  ret { <4 x i32>, <4 x i32> } %r1
}
define internal { <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64> } @hv8(ptr %p, <2 x i64> %a) noinline "target-features"="+aes,+sha2,+neon" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %j, %loop ]
  %v = phi <2 x i64> [ %a, %entry ], [ %w, %loop ]
  %o = shl i64 %i, 4
  %q = getelementptr i8, ptr %p, i64 %o
  %k = load <2 x i64>, ptr %q, align 1
  %w = xor <2 x i64> %v, %k
  %j = add i64 %i, 1
  %more = icmp ult i64 %j, 7
  br i1 %more, label %loop, label %done
done:
  %s0 = insertvalue { <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64> } undef, <2 x i64> %w, 0
  %s1 = insertvalue { <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64> } %s0, <2 x i64> %v, 3
  %s2 = insertvalue { <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64> } %s1, <2 x i64> %k, 7
  ret { <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64> } %s2
}
declare <16 x i8> @llvm.aarch64.crypto.aese(<16 x i8>, <16 x i8>)
declare <16 x i8> @llvm.aarch64.crypto.aesmc(<16 x i8>)
declare <4 x i32> @llvm.aarch64.crypto.sha256h(<4 x i32>, <4 x i32>, <4 x i32>)
declare <4 x i32> @llvm.aarch64.crypto.sha256h2(<4 x i32>, <4 x i32>, <4 x i32>)
declare <4 x i32> @llvm.aarch64.crypto.sha256su0(<4 x i32>, <4 x i32>)
declare <4 x i32> @llvm.aarch64.crypto.sha256su1(<4 x i32>, <4 x i32>, <4 x i32>)
declare <16 x i8> @llvm.aarch64.neon.pmull64(i64, i64)
declare <4 x i32> @llvm.bswap.v4i32(<4 x i32>)
"""

HELPERS_X86 = """define internal <2 x i64> @hv1(<2 x i64> %a, <4 x i32> %b, i64 %n, <16 x i8> %c) noinline "target-features"="+aes,+pclmul,+sha,+sse4.1,+ssse3" {
entry:
  %bb = bitcast <4 x i32> %b to <2 x i64>
  %x = xor <2 x i64> %a, %bb
  %cv = bitcast <16 x i8> %c to <2 x i64>
  %e = call <2 x i64> @llvm.x86.aesni.aesenc(<2 x i64> %cv, <2 x i64> %cv)
  %y = add <2 x i64> %x, %e
  %i = insertelement <2 x i64> %y, i64 %n, i32 1
  ret <2 x i64> %i
}
define internal { <4 x i32>, <4 x i32> } @hv2(<4 x i32> %a, <4 x i32> %b) noinline "target-features"="+aes,+pclmul,+sha,+sse4.1,+ssse3" {
entry:
  %s = call <4 x i32> @llvm.x86.sha256msg1(<4 x i32> %a, <4 x i32> %b)
  %t = add <4 x i32> %a, <i32 1, i32 2, i32 3, i32 -4>
  %r0 = insertvalue { <4 x i32>, <4 x i32> } undef, <4 x i32> %s, 0
  %r1 = insertvalue { <4 x i32>, <4 x i32> } %r0, <4 x i32> %t, 1
  ret { <4 x i32>, <4 x i32> } %r1
}
""" + HELPERS[HELPERS.index("define internal { <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64> } @hv8"):HELPERS.index("declare")].replace(
    '"+aes,+sha2,+neon"', '"+aes,+pclmul,+sha,+sse4.1,+ssse3"') + """declare <2 x i64> @llvm.x86.aesni.aesenc(<2 x i64>, <2 x i64>)
declare <2 x i64> @llvm.x86.aesni.aesenclast(<2 x i64>, <2 x i64>)
declare <2 x i64> @llvm.x86.pclmulqdq(<2 x i64>, <2 x i64>, i8)
declare <4 x i32> @llvm.x86.sha256rnds2(<4 x i32>, <4 x i32>, <4 x i32>)
declare <4 x i32> @llvm.x86.sha256msg1(<4 x i32>, <4 x i32>)
declare <4 x i32> @llvm.x86.sha256msg2(<4 x i32>, <4 x i32>)
declare <4 x i32> @llvm.bswap.v4i32(<4 x i32>)
"""
if X86:
    FEATURES = '"target-features"="+aes,+pclmul,+sha,+sse4.1,+ssse3"'


def vconst(r, t):
    n, bits = LANES[t]
    elem = "i%d" % bits
    return "<" + ", ".join("%s %d" % (elem, r.randrange(-(1 << (bits - 1)), 1 << (bits - 1))) for _ in range(n)) + ">"


class Fn:
    def __init__(self, r, name):
        self.r = r
        self.name = name
        self.lines = []
        self.n = 0
        self.vals = {t: [] for t in Q + ["i128", "i64"]}

    def new(self):
        self.n += 1
        return "%%v%d" % self.n

    def emit(self, s):
        self.lines.append("  " + s)

    def pick(self, t):
        return self.r.choice(self.vals[t])

    def put(self, t, v):
        self.vals[t].append(v)
        return v

    def cast(self, t):
        """Any 16-byte value, as type `t`."""
        kinds = [k for k in Q + ["i128"] if self.vals[k]]
        k = self.r.choice(kinds)
        v = self.pick(k)
        if k == t:
            return v
        d = self.new()
        self.emit("%s = bitcast %s %s to %s" % (d, k, v, t))
        return self.put(t, d)

    def load(self):
        r = self.r
        t = r.choice(Q)
        off = r.choice([0, 16, 32, 48, 64, 80, 96, 112, r.randrange(0, 113)])
        p, d = self.new(), self.new()
        self.emit("%s = getelementptr i8, ptr %%in, i64 %d" % (p, off))
        self.emit("%s = load %s, ptr %s, align 1" % (d, t, p))
        self.put(t, d)

    def step(self):
        r = self.r
        k = r.randrange(22)
        d = self.new()
        if k == 0:
            self.load()
            return
        if k == 1:
            t = r.choice(Q + ["i128"])
            a, b = self.cast(t), self.cast(t)
            self.emit("%s = %s %s %s, %s" % (d, r.choice(["xor", "and", "or"]), t, a, b))
            self.put(t, d)
        elif k == 2:
            t = r.choice(Q)
            a = self.cast(t)
            b = vconst(r, t) if r.randrange(2) else self.cast(t)
            self.emit("%s = %s %s %s, %s" % (d, r.choice(["add", "sub"]), t, a, b))
            self.put(t, d)
        elif k == 3:
            t = r.choice([q for q in Q if not (X86 and q == "<16 x i8>")])
            n, bits = LANES[t]
            s = r.randrange(1, bits)
            elem = "i%d" % bits
            self.emit("%s = %s %s %s, <%s>" % (d, r.choice(["shl", "lshr"]), t, self.cast(t), ", ".join("%s %d" % (elem, s) for _ in range(n))))
            self.put(t, d)
        elif k == 4:
            op = r.choice(["sub", "shl", "lshr", "xor", "and"])
            a = self.cast("i128")
            if op == "sub":
                b = r.choice(["0", str(r.randrange(1, 1 << 62)), "257870231182273679343338569694386847745", self.cast("i128")])
                if r.randrange(3) == 0:
                    a, b = "0", a
            elif op in ("shl", "lshr"):
                b = str(r.choice([1, 5, 57, 63, 64, 65, 100, 127, r.randrange(1, 128)]))
            else:
                b = r.choice(["257870231182273679343338569694386847745", "-3", str(r.randrange(0, 1 << 60)), self.cast("i128")])
            self.emit("%s = %s i128 %s, %s" % (d, op, a, b))
            self.put("i128", d)
        elif k == 5:
            t = r.choice(Q)
            n, bits = LANES[t]
            two = r.randrange(2)
            if t == "<16 x i8>" and r.randrange(2):
                mask = list(range(15, -1, -1))
            elif X86 and t in ("<4 x i32>", "<2 x i64>") and r.randrange(2):
                # The masks of crypto_x86_64.ll and their neighbours: one instruction each on x86-64 (pshufd, palignr, pslldq, psrldq).
                if t == "<4 x i32>":
                    k0 = r.randrange(4)
                    mask = [[2, 3, 0, 0], [k0, k0 + 1, k0 + 2, k0 + 3], [r.randrange(4) for _ in range(4)]][r.randrange(3)]
                    two = 1 if max(mask) >= 4 else two
                else:
                    mask = r.choice([[2, 0], [1, 2], [0, 2], [3, 1]])
                    two = 1
            else:
                mask = [r.randrange(2 * n if two else n) for _ in range(n)]
            b = self.cast(t) if two == 1 and r.randrange(2) else "zeroinitializer"
            self.emit("%s = shufflevector %s %s, %s %s, <%d x i32> <%s>" % (d, t, self.cast(t), t, b, n, ", ".join("i32 %d" % m for m in mask)))
            self.put(t, d)
        elif k == 6:
            t = r.choice(Q)
            n, bits = LANES[t]
            v = self.cast(t)
            self.emit("%s = extractelement %s %s, i32 %d" % (d, t, v, r.randrange(n)))
            if bits < 64:
                z = self.new()
                self.emit("%s = zext i%d %s to i64" % (z, bits, d))
                d = z
            self.put("i64", d)
        elif k == 7:
            t = r.choice(Q)
            n, bits = LANES[t]
            s = self.pick("i64")
            if bits < 64:
                c = self.new()
                self.emit("%s = trunc i64 %s to i%d" % (c, s, bits))
                s = c
            base = self.cast(t) if r.randrange(3) else r.choice(["undef", "zeroinitializer"])
            if base == "undef":
                # Every lane written, so nothing printed depends on what `undef` was.
                cur = base
                for i in range(n):
                    nxt = self.new()
                    self.emit("%s = insertelement %s %s, i%d %s, i32 %d" % (nxt, t, cur, bits, s, i))
                    cur = nxt
                self.put(t, cur)
                return
            self.emit("%s = insertelement %s %s, i%d %s, i32 %d" % (d, t, base, bits, s, r.randrange(n)))
            self.put(t, d)
        elif X86 and k in (8, 9, 10, 11, 12):
            self.x86(k, d)
            return
        elif k == 8:
            a, b = self.cast("<16 x i8>"), self.cast("<16 x i8>")
            self.emit("%s = call <16 x i8> @llvm.aarch64.crypto.aese(<16 x i8> %s, <16 x i8> %s)" % (d, a, b))
            self.put("<16 x i8>", d)
        elif k == 9:
            self.emit("%s = call <16 x i8> @llvm.aarch64.crypto.aesmc(<16 x i8> %s)" % (d, self.cast("<16 x i8>")))
            self.put("<16 x i8>", d)
        elif k == 10:
            f = r.choice(["sha256h", "sha256h2", "sha256su1"])
            self.emit("%s = call <4 x i32> @llvm.aarch64.crypto.%s(<4 x i32> %s, <4 x i32> %s, <4 x i32> %s)" % (d, f, self.cast("<4 x i32>"), self.cast("<4 x i32>"), self.cast("<4 x i32>")))
            self.put("<4 x i32>", d)
        elif k == 11:
            self.emit("%s = call <4 x i32> @llvm.aarch64.crypto.sha256su0(<4 x i32> %s, <4 x i32> %s)" % (d, self.cast("<4 x i32>"), self.cast("<4 x i32>")))
            self.put("<4 x i32>", d)
        elif k == 12:
            self.emit("%s = call <16 x i8> @llvm.aarch64.neon.pmull64(i64 %s, i64 %s)" % (d, self.pick("i64"), self.pick("i64")))
            self.put("<16 x i8>", d)
        elif k == 13:
            self.emit("%s = call <4 x i32> @llvm.bswap.v4i32(<4 x i32> %s)" % (d, self.cast("<4 x i32>")))
            self.put("<4 x i32>", d)
        elif k == 14:
            # The state of SHA-256 as the library keeps it: eight lanes of 64 bits, cut to 32 and back.
            off = r.choice([0, 64])
            p, w, t2 = self.new(), self.new(), self.new()
            self.emit("%s = getelementptr i8, ptr %%in, i64 %d" % (p, off))
            self.emit("%s = load <8 x i64>, ptr %s, align 8" % (w, p))
            self.emit("%s = trunc <8 x i64> %s to <8 x i32>" % (t2, w))
            lo, hi = self.new(), self.new()
            self.emit("%s = shufflevector <8 x i32> %s, <8 x i32> poison, <4 x i32> <i32 0, i32 1, i32 2, i32 3>" % (lo, t2))
            self.emit("%s = shufflevector <8 x i32> %s, <8 x i32> poison, <4 x i32> <i32 4, i32 5, i32 6, i32 7>" % (hi, t2))
            self.put("<4 x i32>", lo)
            self.put("<4 x i32>", hi)
            cat, z, q = self.new(), self.new(), self.new()
            self.emit("%s = shufflevector <4 x i32> %s, <4 x i32> %s, <8 x i32> <i32 0, i32 1, i32 2, i32 3, i32 4, i32 5, i32 6, i32 7>" % (cat, self.cast("<4 x i32>"), self.cast("<4 x i32>")))
            self.emit("%s = zext <8 x i32> %s to <8 x i64>" % (z, cat))
            self.emit("%s = getelementptr i8, ptr %%out, i64 %d" % (q, r.choice([128, 192])))
            self.emit("store <8 x i64> %s, ptr %s, align 8" % (z, q))
            return
        elif k == 15:
            # The nonce: 96 bits, then 128.
            p, w = self.new(), self.new()
            self.emit("%s = getelementptr i8, ptr %%in, i64 %d" % (p, r.randrange(0, 117)))
            self.emit("%s = load i96, ptr %s, align 1" % (w, p))
            self.emit("%s = zext i96 %s to i128" % (d, w))
            self.put("i128", d)
        elif k == 16:
            self.emit("%s = call <2 x i64> @hv1(<2 x i64> %s, <4 x i32> %s, i64 %s, <16 x i8> %s)" % (d, self.cast("<2 x i64>"), self.cast("<4 x i32>"), self.pick("i64"), self.cast("<16 x i8>")))
            self.put("<2 x i64>", d)
        elif k == 17:
            a, b = self.new(), self.new()
            self.emit("%s = call { <4 x i32>, <4 x i32> } @hv2(<4 x i32> %s, <4 x i32> %s)" % (d, self.cast("<4 x i32>"), self.cast("<4 x i32>")))
            self.emit("%s = extractvalue { <4 x i32>, <4 x i32> } %s, 0" % (a, d))
            self.emit("%s = extractvalue { <4 x i32>, <4 x i32> } %s, 1" % (b, d))
            self.put("<4 x i32>", a)
            self.put("<4 x i32>", b)
        elif k == 18:
            S = "{ <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64>, <2 x i64> }"
            self.emit("%s = call %s @hv8(ptr %%in, <2 x i64> %s)" % (d, S, self.cast("<2 x i64>")))
            for i in (0, 3, 7):
                e = self.new()
                self.emit("%s = extractvalue %s %s, %d" % (e, S, d, i))
                self.put("<2 x i64>", e)
        elif k == 19:
            t = r.choice(Q)
            q = self.new()
            self.emit("%s = getelementptr i8, ptr %%out, i64 %d" % (q, r.randrange(0, 113)))
            self.emit("store %s%s %s, ptr %s, align 1" % (r.choice(["", "volatile "]), t, self.cast(t), q))
            return
        elif k == 20:
            # A loop of a vector `phi`, as counter mode's and GHASH's.
            t = r.choice(["<2 x i64>", "<4 x i32>"])
            n = r.randrange(1, 6)
            start = self.cast(t)
            step = vconst(r, t)
            lbl = self.name + "_l%d" % self.n
            pre = self.new()
            self.emit("br label %%%s_pre" % lbl)
            self.lines.append("%s_pre:" % lbl)
            self.emit("br label %%%s" % lbl)
            self.lines.append("%s:" % lbl)
            i, v, w, j, c = self.new(), self.new(), self.new(), self.new(), self.new()
            self.emit("%s = phi i64 [ 0, %%%s_pre ], [ %s, %%%s ]" % (i, lbl, j, lbl))
            self.emit("%s = phi %s [ %s, %%%s_pre ], [ %s, %%%s ]" % (v, t, start, lbl, w, lbl))
            self.emit("%s = add %s %s, %s" % (w, t, v, step))
            self.emit("%s = add i64 %s, 1" % (j, i))
            self.emit("%s = icmp ult i64 %s, %d" % (c, j, n))
            self.emit("br i1 %s, label %%%s, label %%%s_end" % (c, lbl, lbl))
            self.lines.append("%s_end:" % lbl)
            self.emit("%s = add i64 0, 0" % pre)
            self.put(t, w)
            return
        else:
            self.load()
            return

    def x86(self, k, d):
        """x86-64's intrinsics in place of steps 8 to 12."""
        r = self.r
        if k in (8, 9):
            f = ["aesenc", "aesenclast"][k - 8]
            self.emit("%s = call <2 x i64> @llvm.x86.aesni.%s(<2 x i64> %s, <2 x i64> %s)" % (d, f, self.cast("<2 x i64>"), self.cast("<2 x i64>")))
            self.put("<2 x i64>", d)
        elif k == 10:
            self.emit("%s = call <4 x i32> @llvm.x86.sha256rnds2(<4 x i32> %s, <4 x i32> %s, <4 x i32> %s)" % (d, self.cast("<4 x i32>"), self.cast("<4 x i32>"), self.cast("<4 x i32>")))
            self.put("<4 x i32>", d)
        elif k == 11:
            f = r.choice(["sha256msg1", "sha256msg2"])
            self.emit("%s = call <4 x i32> @llvm.x86.%s(<4 x i32> %s, <4 x i32> %s)" % (d, f, self.cast("<4 x i32>"), self.cast("<4 x i32>")))
            self.put("<4 x i32>", d)
        else:
            imm = r.choice([0, 1, 16, 17, r.randrange(256)])
            self.emit("%s = call <2 x i64> @llvm.x86.pclmulqdq(<2 x i64> %s, <2 x i64> %s, i8 %d)" % (d, self.cast("<2 x i64>"), self.cast("<2 x i64>"), imm - 256 if imm > 127 else imm))
            self.put("<2 x i64>", d)

    def fold(self):
        """Every value into one number: each 16 bytes as two lanes of 64 bits, the scalars as they are, and the bytes stored."""
        acc = "0"
        for t in Q + ["i128"]:
            for v in self.vals[t]:
                b = v
                if t != "<2 x i64>":
                    b = self.new()
                    self.emit("%s = bitcast %s %s to <2 x i64>" % (b, t, v))
                for lane in range(2):
                    e, s, x = self.new(), self.new(), self.new()
                    self.emit("%s = extractelement <2 x i64> %s, i32 %d" % (e, b, lane))
                    self.emit("%s = mul i64 %s, 3" % (s, acc))
                    self.emit("%s = xor i64 %s, %s" % (x, s, e))
                    acc = x
        for v in self.vals["i64"]:
            x = self.new()
            self.emit("%s = add i64 %s, %s" % (x, acc, v))
            acc = x
        for off in range(0, 256, 8):
            p, w, x = self.new(), self.new(), self.new()
            self.emit("%s = getelementptr i8, ptr %%out, i64 %d" % (p, off))
            self.emit("%s = load i64, ptr %s, align 8" % (w, p))
            self.emit("%s = xor i64 %s, %s" % (x, acc, w))
            acc = x
            y = self.new()
            self.emit("%s = mul i64 %s, 5" % (y, acc))
            acc = y
        return acc


def function(r, name):
    f = Fn(r, name)
    f.emit("call void @llvm.memset.p0.i64(ptr %out, i8 0, i64 256, i1 false)")
    for _ in range(2):
        f.load()
    first = f.new()
    f.emit("%s = load i64, ptr %%in, align 1" % first)
    f.put("i64", first)
    for _ in range(r.randrange(10, 40)):
        f.step()
    acc = f.fold()
    f.emit("ret i64 %s" % acc)
    return "define i64 @%s(ptr %%in, ptr %%out) %s {\nentry:\n%s\n}\n" % (name, FEATURES, "\n".join(f.lines))


def main():
    seed = int(sys.argv[1])
    count = int(sys.argv[2])
    r = random.Random(seed)
    parts = ['@fmt = private constant [5 x i8] c"%ld\\0A\\00"', "declare i32 @printf(ptr, ...)", "declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)",
             (HELPERS_X86 if X86 else HELPERS).rstrip("\n")]
    for k in range(3):
        parts.append("@in%d = private constant [128 x i8] c\"%s\"" % (k, "".join("\\%02X" % r.randrange(256) for _ in range(128))))
    parts.append("@out = internal global [256 x i8] zeroinitializer, align 16")
    names = []
    for k in range(count):
        name = "f%d" % k
        names.append(name)
        parts.append(function(r, name).rstrip("\n"))
    calls = ["define i32 @main(i32 %argc, ptr %argv) {", "entry:"]
    n = 0
    for name in names:
        for k in range(3):
            n += 1
            calls.append("  %%r%d = call i64 @%s(ptr @in%d, ptr @out)" % (n, name, k))
            calls.append("  %%q%d = call i32 (ptr, ...) @printf(ptr @fmt, i64 %%r%d)" % (n, n))
    calls.append("  ret i32 0")
    calls.append("}")
    parts.append("\n".join(calls))
    open(sys.argv[3], "w").write("\n".join(parts) + "\n")


if __name__ == "__main__":
    main()
