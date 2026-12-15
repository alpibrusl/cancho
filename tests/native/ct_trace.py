#!/usr/bin/env python3
"""The constant-time trace test (docs/native-backend.md section 23): a small linker and interpreter of AArch64.

    python3 tests/native/ct_trace.py OBJECT [--sections MASK] [--runs N] [--show]

OBJECT is `tests/native/ct_trace.cho` built with `--target aarch64-none-elf --emit obj`, by either backend. The object is
laid out in a memory of its own (its sections, a table of the addresses it takes through the GOT, a heap for
`__cancho_heap_start`.. `__cancho_heap_end`, a stack), its relocations are applied, and its C `main` is run, once a
secret, by an interpreter of the encoded instructions. The program's three foreign functions are the interpreter's:
`ct_word(i)` answers word `i` of the run's secret (word -1, which sections to run, is the same for every run),
`ct_mark(k)` begins section `k` (0 ends it), `ct_out(v)` takes a word of the answer. A program may have a fourth, `ct_pub(v)`,
which answers `v` (tests/native/ct_mlkem.cho).

Within a section, the interpreter keeps the address of every instruction executed, and the address and size of every
load and store. A section is constant-time, in the sense of section 23.1, when those two sequences are the same for
every secret. The first run's are compared with each other run's; the first difference is printed with the address it
is at and the symbol that holds it.

Prints one line a section (`section K: N instructions, M accesses, the same for R secrets` or what differs), a line
with a hash of the answers of each run (so that two backends, or a backend and a mutant, can be held to the same
answers), and exits 0 when every section is the same for every secret, 1 when one is not, 2 when the program cannot
be run (an instruction this interpreter does not know, a trap, a fault): what it says then is the reason.

Only what the two backends' code for this program executes is interpreted; an instruction outside that is refused
by name with its word, and the interpreter is extended where a program needs it. No speculation, no timing: the
claim is the one of section 23.1, about branches and addresses.
"""
import array
import hashlib
import struct
import sys

M64 = (1 << 64) - 1
HALT = 0x100
STUBS = 0x200
MEMORY = 24 << 20
STACK_TOP = MEMORY - 64
SECRETS = 160


class Refused(Exception):
    pass


class Word(struct.Struct):
    def __init__(self, fmt, bits):
        super().__init__(fmt)
        self.mask = (1 << bits) - 1


WORDS = {1: Word("<B", 8), 2: Word("<H", 16), 4: Word("<I", 32), 8: Word("<Q", 64)}


# ---- the object ----

def read_object(path):
    data = open(path, "rb").read()
    if data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        raise Refused(f"{path}: not a 64-bit little-endian ELF")
    machine, = struct.unpack_from("<H", data, 18)
    if machine != 183:
        raise Refused(f"{path}: not for AArch64 (machine {machine})")
    shoff, = struct.unpack_from("<Q", data, 0x28)
    shentsize, shnum, shstrndx = struct.unpack_from("<HHH", data, 0x3A)
    sections = []
    for i in range(shnum):
        name, kind, flags, addr, off, size, link, info, align, entsize = struct.unpack_from("<IIQQQQIIQQ", data, shoff + i * shentsize)
        sections.append(dict(name=name, kind=kind, flags=flags, off=off, size=size, link=link, info=info, align=max(align, 1), entsize=entsize))
    strtab = sections[shstrndx]
    for s in sections:
        s["name"] = cstr(data, strtab["off"] + s["name"])
    return data, sections


def cstr(data, at):
    end = data.index(b"\0", at)
    return data[at:end].decode()


def link(path):
    data, sections = read_object(path)
    mem = bytearray(MEMORY)
    at = 0x10000
    place = {}
    for i, s in enumerate(sections):
        if s["flags"] & 2 and s["size"] > 0:
            at = (at + s["align"] - 1) // s["align"] * s["align"]
            place[i] = at
            if s["kind"] != 8:
                mem[at:at + s["size"]] = data[s["off"]:s["off"] + s["size"]]
            at += s["size"]
    symtab = next(s for s in sections if s["kind"] == 2)
    names = sections[symtab["link"]]
    symbols = []
    stubs = {"ct_word": STUBS, "ct_mark": STUBS + 4, "ct_out": STUBS + 8, "ct_pub": STUBS + 12}
    got_at = (at + 15) // 16 * 16
    got = {}
    heap_start = (got_at + 8 * 4096 + 0xFFFF) // 0x10000 * 0x10000
    heap_end = (STACK_TOP - (2 << 20)) // 0x10000 * 0x10000
    defined = {"__cancho_heap_start": heap_start, "__cancho_heap_end": heap_end}
    for k in range(symtab["size"] // 24):
        name, info, other, shndx, value, size = struct.unpack_from("<IBBHQQ", data, symtab["off"] + 24 * k)
        name = cstr(data, names["off"] + name)
        if shndx == 0:
            if k == 0:
                address = 0
            elif name in stubs:
                address = stubs[name]
            elif name in defined:
                address = defined[name]
            else:
                raise Refused(f"the program calls or names `{name}`, which this machine does not have")
        elif shndx == 0xFFF1:
            address = value
        elif shndx in place:
            address = place[shndx] + value
        else:
            address = 0
        symbols.append((name, address, size, info & 15))
    for i, s in enumerate(sections):
        if s["kind"] != 4 or s["info"] not in place:
            continue
        base = place[s["info"]]
        for k in range(s["size"] // 24):
            off, info, addend = struct.unpack_from("<QQq", data, s["off"] + 24 * k)
            sym, kind = info >> 32, info & 0xFFFFFFFF
            P = base + off
            S = symbols[sym][1]
            if kind in (311, 312):
                if S not in got:
                    got[S] = got_at + 8 * len(got)
                    struct.pack_into("<Q", mem, got[S], S)
                G = got[S]
            relocate(mem, kind, P, S + addend, G if kind in (311, 312) else 0)
    functions = sorted((a, n, sz) for n, a, sz, t in symbols if t == 2)
    entry = next((a for n, a, sz, t in symbols if n == "main"), None)
    if entry is None:
        raise Refused("the object defines no `main`")
    return mem, entry, functions


def relocate(mem, kind, P, X, G):
    word, = struct.unpack_from("<I", mem, P)
    if kind == 257:  # ABS64
        struct.pack_into("<Q", mem, P, X & M64)
        return
    if kind == 261:  # PREL32
        struct.pack_into("<i", mem, P, X - P)
        return
    if kind == 258:  # ABS32
        struct.pack_into("<I", mem, P, X & 0xFFFFFFFF)
        return
    if kind in (282, 283):  # JUMP26, CALL26
        word = word & 0xFC000000 | ((X - P) >> 2) & 0x3FFFFFF
    elif kind in (275, 311):  # ADR_PREL_PG_HI21, ADR_GOT_PAGE
        target = G if kind == 311 else X
        page = ((target & ~0xFFF) - (P & ~0xFFF)) >> 12
        word = word & 0x9F00001F | (page & 3) << 29 | ((page >> 2) & 0x7FFFF) << 5
    elif kind == 277:  # ADD_ABS_LO12_NC
        word = word & 0xFFC003FF | (X & 0xFFF) << 10
    elif kind in (278, 284, 285, 286, 299):  # LDST8, 16, 32, 64, 128 _ABS_LO12_NC
        shift = {278: 0, 284: 1, 285: 2, 286: 3, 299: 4}[kind]
        word = word & 0xFFC003FF | ((X & 0xFFF) >> shift) << 10
    elif kind == 312:  # LD64_GOT_LO12_NC
        word = word & 0xFFC003FF | ((G & 0xFFF) >> 3) << 10
    elif kind == 280:  # CONDBR19
        word = word & 0xFF00001F | (((X - P) >> 2) & 0x7FFFF) << 5
    elif kind == 279:  # TSTBR14
        word = word & 0xFFF8001F | (((X - P) >> 2) & 0x3FFF) << 5
    else:
        raise Refused(f"a relocation of kind {kind} at {P:#x}, which this linker does not apply")
    struct.pack_into("<I", mem, P, word)


# ---- the machine ----

def sx(v, bits):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


def ones(n):
    return (1 << n) - 1


def ror(v, r, w):
    r %= w
    return ((v >> r) | (v << (w - r))) & ones(w) if r else v


def bitmask(n, imms, immr, w):
    length = (n << 6 | (~imms & 0x3F)).bit_length() - 1
    if length < 1:
        raise Refused("a logical immediate with no element size")
    size = 1 << length
    levels = size - 1
    s, r = imms & levels, immr & levels
    if s == levels:
        raise Refused("a logical immediate of all ones")
    elem = ror(ones(s + 1), r, size)
    out = 0
    for k in range(w // size):
        out |= elem << (k * size)
    return out


class Machine:
    def __init__(self, mem, entry, functions, secret, mask, keep):
        self.mem = mem
        self.X = [0] * 34
        self.X[32] = STACK_TOP
        self.tpidr = 0
        self.F = [0, 0, 0, 0]
        self.V = [0] * 32
        self.entry = entry
        self.functions = functions
        self.secret = secret
        self.mask = mask
        self.code = {}
        self.section = 0
        # One array of each, emptied where a section begins; at its end what it holds is kept whole (`keep`) or as its length and a hash.
        self.pcs = array.array("I")
        self.accesses = array.array("I")
        self.note = self.accesses.append
        self.keep = keep
        self.traces = {}
        self.out = []

    # memory, each access kept while a section runs
    def load(self, a, n):
        if a < 0x10000 or a + n > MEMORY:
            raise Refused(f"a load of {n} bytes at {a:#x}, outside the memory")
        self.note(a << 6 | n << 1)
        f = WORDS.get(n)
        if f:
            return f.unpack_from(self.mem, a)[0]
        return int.from_bytes(self.mem[a:a + n], "little")

    def store(self, a, n, v):
        if a < 0x10000 or a + n > MEMORY:
            raise Refused(f"a store of {n} bytes at {a:#x}, outside the memory")
        self.note(a << 6 | n << 1 | 1)
        f = WORDS.get(n)
        if f:
            f.pack_into(self.mem, a, v & f.mask)
        else:
            self.mem[a:a + n] = (v & ones(8 * n)).to_bytes(n, "little")

    def cond(self, c):
        N, Z, C, V = self.F
        base = c >> 1
        r = (Z == 1, C == 1, N == 1, V == 1, C == 1 and Z == 0, N == V, N == V and Z == 0, True)[base]
        return (not r) if (c & 1 and c != 15) else r

    def addc(self, x, y, carry, w, setflags):
        m = ones(w)
        x &= m
        y &= m
        u = x + y + carry
        r = u & m
        if setflags:
            s = sx(x, w) + sx(y, w) + carry
            self.F[:] = [r >> (w - 1), int(r == 0), u >> w, int(s != sx(r, w))]
        return r

    def symbol(self, a):
        best = None
        for start, name, size in self.functions:
            if start <= a:
                best = (name, a - start)
        return f"{best[0]}+{best[1]:#x}" if best else "?"

    def run(self):
        pc = self.entry
        X = self.X
        X[0] = 0
        X[1] = 0
        X[30] = HALT
        code = self.code
        for stub in (STUBS, STUBS + 4, STUBS + 8, STUBS + 12):
            code[stub] = self.foreign
        mem = self.mem
        executed = self.pcs.append
        steps = 0
        while pc != HALT:
            f = code.get(pc)
            if f is None:
                if pc < 0x10000 or pc + 4 > MEMORY:
                    raise Refused(f"a jump to {pc:#x}, outside the code")
                f = self.decode(pc, int.from_bytes(mem[pc:pc + 4], "little"))
                code[pc] = f
            executed(pc)
            pc = f(pc)
            steps += 1
            if steps > 600_000_000:
                raise Refused("more than 600,000,000 instructions")
        return X[0]

    def foreign(self, pc):
        X = self.X
        v = X[0]
        if pc == STUBS:
            i = sx(v, 64)
            X[0] = self.mask if i == -1 else (self.secret[i] if 0 <= i < len(self.secret) else 0)
        elif pc == STUBS + 4:
            k = sx(v, 64)
            if self.section:
                # The call of `ct_mark` itself is no instruction of the section.
                pcs, acc = self.pcs[:-1], self.accesses
                if self.keep:
                    self.traces[self.section] = (pcs, array.array("I", acc))
                else:
                    self.traces[self.section] = (len(pcs), hashlib.sha256(pcs.tobytes()).hexdigest(), len(acc), hashlib.sha256(acc.tobytes()).hexdigest())
            self.section = k
            del self.pcs[:]
            del self.accesses[:]
            X[0] = 0
        elif pc == STUBS + 12:
            # `ct_pub(v)` is `v`: it is for an instrument that tracks what is secret (tests/ct/mlkem_ct.c), and this one does not.
            pass
        else:
            self.out.append(v)
            X[0] = 0
        # A foreign function may use the registers a caller does not keep: nothing the program keeps is left in them.
        for r in range(1, 18):
            X[r] = 0
        return X[30]

    # ---- decoding: each instruction a function of its address, answering the next ----
    def decode(self, pc, w):
        f = (self.dp_imm(w) if (w >> 26) & 7 == 4 else
             self.branch(w) if (w >> 26) & 7 == 5 else
             self.dp_reg(w) if (w >> 25) & 7 == 5 else
             self.ldst(w) if (w >> 25) & 5 == 4 else
             self.simd(w) if (w >> 25) & 7 == 7 else None)
        if f is None:
            if w >> 16 == 0:
                def trap(pc):
                    raise Refused(f"a trap (udf) at {pc:#x} ({self.symbol(pc)})")
                return trap
            raise Refused(f"an instruction this interpreter does not know: {w:08x} at {pc:#x} ({self.symbol(pc)})")
        return f

    def dp_imm(self, w):
        X, F = self.X, self.F
        op = (w >> 23) & 7
        sf = w >> 31
        width = 64 if sf else 32
        m = ones(width)
        rd, rn = w & 31, (w >> 5) & 31
        if op in (0, 1):  # ADR, ADRP
            imm = sx(((w >> 5) & 0x7FFFF) << 2 | (w >> 29) & 3, 21)
            page = w >> 31
            d = rd if rd != 31 else 33

            def adr(pc):
                X[d] = ((pc & ~0xFFF) + (imm << 12) if page else pc + imm) & M64
                return pc + 4
            return adr
        if op == 2:  # add/sub immediate
            sub, s = (w >> 30) & 1, (w >> 29) & 1
            imm = ((w >> 10) & 0xFFF) << (12 if (w >> 22) & 1 else 0)
            n = 32 if rn == 31 else rn
            d = (33 if rd == 31 else rd) if s else (32 if rd == 31 else rd)
            if not s:
                if sub:
                    def subi(pc):
                        X[d] = (X[n] - imm) & m
                        return pc + 4
                    return subi

                def addi(pc):
                    X[d] = (X[n] + imm) & m
                    return pc + 4
                return addi
            y = (~imm) if sub else imm

            def addsi(pc):
                X[d] = self.addc(X[n], y, sub, width, True)
                return pc + 4
            return addsi
        if op == 4:  # logical immediate
            opc = (w >> 29) & 3
            imm = bitmask((w >> 22) & 1, (w >> 10) & 0x3F, (w >> 16) & 0x3F, width)
            d = (33 if rd == 31 else rd) if opc == 3 else (32 if rd == 31 else rd)
            n = rn

            def logi(pc):
                a = X[n] & m
                r = a & imm if opc in (0, 3) else a | imm if opc == 1 else a ^ imm
                X[d] = r
                if opc == 3:
                    F[:] = [r >> (width - 1), int(r == 0), 0, 0]
                return pc + 4
            return logi
        if op == 5:  # move wide
            opc = (w >> 29) & 3
            hw = (w >> 21) & 3
            imm = ((w >> 5) & 0xFFFF) << (16 * hw)
            d = 33 if rd == 31 else rd
            if opc == 0:
                v = (~imm) & m

                def movn(pc):
                    X[d] = v
                    return pc + 4
                return movn
            if opc == 2:
                def movz(pc):
                    X[d] = imm
                    return pc + 4
                return movz
            if opc == 3:
                keep = ~(0xFFFF << (16 * hw)) & m

                def movk(pc):
                    X[d] = X[d] & keep | imm
                    return pc + 4
                return movk
            return None
        if op == 6:  # bitfield
            opc = (w >> 29) & 3
            immr, imms = (w >> 16) & 0x3F, (w >> 10) & 0x3F
            d = 33 if rd == 31 else rd
            n = rn
            if imms >= immr:
                fw, pos, shift = imms - immr + 1, 0, immr
            else:
                fw, pos, shift = imms + 1, width - immr, 0

            def bf(pc):
                field = (X[n] >> shift) & ones(fw)
                if opc == 0:
                    X[d] = (sx(field, fw) << pos) & m
                elif opc == 2:
                    X[d] = (field << pos) & m
                else:
                    X[d] = (X[d] & m & ~(ones(fw) << pos)) | (field << pos)
                return pc + 4
            if opc == 3:
                return None
            return bf
        if op == 7:  # extract
            rm, imms = (w >> 16) & 31, (w >> 10) & 0x3F

            def extr(pc):
                X[33 if rd == 31 else rd] = (((X[rn] & m) << width | (X[rm] & m)) >> imms) & m
                return pc + 4
            return extr
        return None

    def branch(self, w):
        X = self.X
        top = w >> 26
        if top & 0x1F == 5:  # B, BL
            off = sx(w & 0x3FFFFFF, 26) * 4
            if top >> 5:
                def bl(pc):
                    X[30] = pc + 4
                    return pc + off
                return bl
            return lambda pc: pc + off
        if w >> 24 == 0x54:  # B.cond
            off = sx((w >> 5) & 0x7FFFF, 19) * 4
            c = w & 15
            return lambda pc: pc + off if self.cond(c) else pc + 4
        if (w >> 25) & 0x3F == 0x1A:  # CBZ, CBNZ
            off = sx((w >> 5) & 0x7FFFF, 19) * 4
            m = M64 if w >> 31 else 0xFFFFFFFF
            t, nz = w & 31, (w >> 24) & 1
            return lambda pc: pc + off if ((X[t] & m) != 0) == bool(nz) else pc + 4
        if (w >> 25) & 0x3F == 0x1B:  # TBZ, TBNZ
            off = sx((w >> 5) & 0x3FFF, 14) * 4
            bit = (w >> 31) << 5 | (w >> 19) & 31
            t, nz = w & 31, (w >> 24) & 1
            return lambda pc: pc + off if (X[t] >> bit) & 1 == nz else pc + 4
        if w & 0xFF9FFC1F == 0xD61F0000:  # BR, BLR, RET
            opc = (w >> 21) & 3
            n = (w >> 5) & 31
            if opc == 1:
                def blr(pc):
                    t = X[n]
                    X[30] = pc + 4
                    return t
                return blr
            return lambda pc: X[n]
        if w & 0xFFFFF01F == 0xD503301F:  # the barriers (dsb, dmb, isb): one processor here, so nothing to order
            return lambda pc: pc + 4
        if w == 0xD503201F or w & 0xFFFFF01F == 0xD503201F:  # NOP and hints
            return lambda pc: pc + 4
        if w & 0xFFFFFFE0 in (0xD518D080, 0xD538D080):  # msr and mrs of tpidr_el1: a kernel's state of the run per core (docs/cores.md)
            t = w & 31
            if w & 0x200000:
                def mrs(pc):
                    if t != 31:
                        X[t] = self.tpidr
                    return pc + 4
                return mrs
            def msr(pc):
                self.tpidr = X[t] if t != 31 else 0
                return pc + 4
            return msr
        return None

    def shifted(self, v, kind, amount, width):
        m = ones(width)
        v &= m
        if kind == 0:
            return (v << amount) & m
        if kind == 1:
            return v >> amount
        if kind == 2:
            return (sx(v, width) >> amount) & m
        return ror(v, amount, width)

    def dp_reg(self, w):
        X, F = self.X, self.F
        sf = w >> 31
        width = 64 if sf else 32
        m = ones(width)
        rd, rn, rm = w & 31, (w >> 5) & 31, (w >> 16) & 31
        d = 33 if rd == 31 else rd
        if (w >> 24) & 0x1F == 0x0A:  # logical, shifted register
            opc, kind, neg, amount = (w >> 29) & 3, (w >> 22) & 3, (w >> 21) & 1, (w >> 10) & 0x3F

            def logr(pc):
                b = self.shifted(X[rm], kind, amount, width)
                if neg:
                    b = ~b & m
                a = X[rn] & m
                r = a & b if opc in (0, 3) else a | b if opc == 1 else a ^ b
                X[d] = r
                if opc == 3:
                    F[:] = [r >> (width - 1), int(r == 0), 0, 0]
                return pc + 4
            return logr
        if (w >> 24) & 0x1F == 0x0B:
            sub, s = (w >> 30) & 1, (w >> 29) & 1
            if (w >> 21) & 1 == 0:  # add/sub, shifted register
                kind, amount = (w >> 22) & 3, (w >> 10) & 0x3F

                def addr(pc):
                    b = self.shifted(X[rm], kind, amount, width)
                    X[d] = self.addc(X[rn], ~b if sub else b, sub, width, s)
                    return pc + 4
                return addr
            option, amount = (w >> 13) & 7, (w >> 10) & 7  # add/sub, extended register
            n = 32 if rn == 31 else rn
            dd = d if s else (32 if rd == 31 else rd)

            def adde(pc):
                v = X[rm]
                size = 8 << (option & 3)
                v &= ones(size)
                if option & 4:
                    v = sx(v, size) & M64
                b = (v << amount) & m
                X[dd] = self.addc(X[n], ~b if sub else b, sub, width, s)
                return pc + 4
            return adde
        group = (w >> 21) & 0xFF
        if group == 0xD0:  # ADC, SBC
            sub, s = (w >> 30) & 1, (w >> 29) & 1

            def adc(pc):
                b = X[rm]
                X[d] = self.addc(X[rn], ~b if sub else b, F[2], width, s)
                return pc + 4
            return adc
        if group == 0xD4:  # conditional select
            op, o2, c = (w >> 30) & 1, (w >> 10) & 3, (w >> 12) & 15

            def csel(pc):
                if self.cond(c):
                    X[d] = X[rn] & m
                else:
                    v = X[rm] & m
                    if o2 == 1:
                        v = (v + 1) & m if not op else (-v) & m
                    elif op:
                        v = ~v & m
                    X[d] = v
                return pc + 4
            if (w >> 29) & 1 or o2 > 1:
                return None
            return csel
        if group == 0xD2 and (w >> 29) & 1:  # CCMP, CCMN
            sub = (w >> 30) & 1
            c, nzcv, isimm = (w >> 12) & 15, w & 15, (w >> 11) & 1

            def ccmp(pc):
                if self.cond(c):
                    b = rm if isimm else X[rm]
                    self.addc(X[rn], ~b if sub else b, sub, width, True)
                else:
                    F[:] = [nzcv >> 3, (nzcv >> 2) & 1, (nzcv >> 1) & 1, nzcv & 1]
                return pc + 4
            return ccmp
        if group == 0xD6:
            opcode = (w >> 10) & 0x3F
            if (w >> 30) & 1:  # one source
                def one(pc):
                    v = X[rn] & m
                    if opcode == 4:
                        X[d] = width - v.bit_length()
                    elif opcode == 0:
                        X[d] = int(format(v, f"0{width}b")[::-1], 2)
                    elif opcode in (2, 3) or opcode == 1:
                        unit = {1: 16, 2: 32 if sf else width, 3: 64}[opcode]
                        r = 0
                        for k in range(width // unit):
                            part = (v >> (k * unit)) & ones(unit)
                            r |= int.from_bytes(part.to_bytes(unit // 8, "little"), "big") << (k * unit)
                        X[d] = r
                    else:
                        raise Refused(f"a one-source operation {opcode} at {pc:#x}")
                    return pc + 4
                return one

            def two(pc):
                a, b = X[rn] & m, X[rm] & m
                if opcode == 2:
                    X[d] = 0 if b == 0 else a // b
                elif opcode == 3:
                    if b == 0:
                        X[d] = 0
                    else:
                        x, y = sx(a, width), sx(b, width)
                        q = abs(x) // abs(y)
                        X[d] = (q if (x < 0) == (y < 0) else -q) & m
                elif 8 <= opcode <= 11:
                    X[d] = self.shifted(a, opcode - 8, b % width, width)
                else:
                    raise Refused(f"a two-source operation {opcode} at {pc:#x}")
                return pc + 4
            return two
        if (w >> 24) & 0x1F == 0x1B:  # three sources
            op31, o0, ra = (w >> 21) & 7, (w >> 15) & 1, (w >> 10) & 31

            def three(pc):
                a, b, c = X[rn], X[rm], X[ra]
                if op31 == 0:
                    p = (a & m) * (b & m)
                    X[d] = (c - p if o0 else c + p) & m
                elif op31 in (1, 5):
                    if op31 == 1:
                        p = sx(a, 32) * sx(b, 32)
                    else:
                        p = (a & 0xFFFFFFFF) * (b & 0xFFFFFFFF)
                    X[d] = (c - p if o0 else c + p) & M64
                elif op31 == 2:
                    X[d] = ((sx(a, 64) * sx(b, 64)) >> 64) & M64
                elif op31 == 6:
                    X[d] = (a * b) >> 64
                else:
                    raise Refused(f"a multiplication {op31} at {pc:#x}")
                return pc + 4
            return three
        return None

    def ldst(self, w):
        X, V = self.X, self.V
        rt, rn = w & 31, (w >> 5) & 31
        n = 32 if rn == 31 else rn
        vec = (w >> 26) & 1
        if (w >> 27) & 7 == 5:  # pairs
            opc, mode, ld = w >> 30, (w >> 23) & 3, (w >> 22) & 1
            rt2 = (w >> 10) & 31
            size = (4 << opc) if vec else (8 if opc & 2 else 4)
            signed = not vec and opc == 1
            off = sx((w >> 15) & 0x7F, 7) * size
            if mode == 0:
                return None

            def pair(pc):
                base = X[n]
                a = (base + off) & M64 if mode != 1 else base
                if ld:
                    v1, v2 = self.load(a, size), self.load(a + size, size)
                    if signed:
                        v1, v2 = sx(v1, 32) & M64, sx(v2, 32) & M64
                    if vec:
                        V[rt], V[rt2] = v1, v2
                    else:
                        if rt != 31:
                            X[rt] = v1
                        if rt2 != 31:
                            X[rt2] = v2
                else:
                    if vec:
                        self.store(a, size, V[rt])
                        self.store(a + size, size, V[rt2])
                    else:
                        self.store(a, size, X[rt])
                        self.store(a + size, size, X[rt2])
                if mode != 2:
                    X[n] = (base + off) & M64
                return pc + 4
            return pair
        if (w >> 27) & 7 != 7:
            if (w >> 27) & 7 == 3 and (w >> 24) & 3 == 0:  # load literal
                off = sx((w >> 5) & 0x7FFFF, 19) * 4
                opc = w >> 30
                size = (4 << opc) if vec else (8 if opc == 1 else 4)

                def literal(pc):
                    v = self.load(pc + off, size)
                    if vec:
                        V[rt] = v
                    elif rt != 31:
                        X[rt] = sx(v, 32) & M64 if opc == 2 else v
                    return pc + 4
                return literal
            return None
        size = w >> 30
        opc = (w >> 22) & 3
        if vec:
            size = size | (opc & 2) << 1
            nbytes = 1 << size
            ld, signed, wide = opc & 1, False, True
        else:
            nbytes = 1 << size
            ld = opc != 0
            signed = opc >= 2
            wide = opc == 2 or size == 3
            if size == 3 and opc >= 2:
                return None  # prefetch
        if (w >> 24) & 3 == 1:  # unsigned offset
            imm = ((w >> 10) & 0xFFF) * nbytes
            mode = 0
        elif (w >> 21) & 1 == 0:
            imm = sx((w >> 12) & 0x1FF, 9)
            mode = (w >> 10) & 3  # 0 unscaled, 1 post, 3 pre
            if mode == 2:
                return None
        else:
            if (w >> 10) & 3 != 2:
                return None
            rm, option, scale = (w >> 16) & 31, (w >> 13) & 7, (w >> 12) & 1
            mode = 4
            imm = 0
        bits = 8 * nbytes

        def access(pc):
            base = X[n]
            if mode == 4:
                v = X[rm]
                es = 32 if option & 3 == 2 else 64
                v &= ones(es)
                if option & 4:
                    v = sx(v, es) & M64
                a = (base + (v << (size if scale else 0))) & M64
            elif mode == 1:
                a = base
            else:
                a = (base + imm) & M64
            if ld:
                v = self.load(a, nbytes)
                if vec:
                    V[rt] = v
                elif rt != 31:
                    if signed:
                        v = sx(v, bits) & (M64 if wide else 0xFFFFFFFF)
                    X[rt] = v
            else:
                self.store(a, nbytes, V[rt] if vec else X[rt])
            if mode in (1, 3):
                X[n] = (base + imm) & M64
            return pc + 4
        return access

    def simd(self, w):
        X, V = self.X, self.V
        rd, rn, rm = w & 31, (w >> 5) & 31, (w >> 16) & 31
        q = (w >> 30) & 1
        lanes = M64 if not q else (1 << 128) - 1
        # FMOV between a general register and a vector's low 64 or 32 bits
        if w & 0x7F3FFC00 == 0x1E260000 or w & 0x7F3FFC00 == 0x1E270000:
            to_gp = (w >> 16) & 1 == 0
            m = M64 if w >> 31 else 0xFFFFFFFF

            def fmov(pc):
                if to_gp:
                    X[33 if rd == 31 else rd] = V[rn] & m
                else:
                    V[rd] = X[rn] & m
                return pc + 4
            return fmov
        # DUP (general): Vd.T, Xn
        if w & 0xBFE0FC00 == 0x0E000C00:
            imm5 = (w >> 16) & 31
            esize = 8 << ((imm5 & -imm5).bit_length() - 1)

            def dup(pc):
                e = X[rn] & ones(esize)
                v = 0
                for k in range((128 if q else 64) // esize):
                    v |= e << (k * esize)
                V[rd] = v
                return pc + 4
            return dup
        # DUP (element): Vd.T, Vn.Ts[i]
        if w & 0xBFE0FC00 == 0x0E000400:
            imm5 = (w >> 16) & 31
            low = (imm5 & -imm5).bit_length() - 1
            esize, index = 8 << low, imm5 >> (low + 1)

            def dup_element(pc):
                e = (V[rn] >> (index * esize)) & ones(esize)
                v = 0
                for k in range((128 if q else 64) // esize):
                    v |= e << (k * esize)
                V[rd] = v
                return pc + 4
            return dup_element
        # three same, compares: CMGT, CMHI (00110), CMGE, CMHS (00111), CMTST, CMEQ (10001); each lane all ones or zeros
        if w & 0x9F200400 == 0x0E200400 and (w >> 11) & 31 in (6, 7, 17):
            u, size, opcode = (w >> 29) & 1, (w >> 22) & 3, (w >> 11) & 31
            es = 8 << size

            def compare(pc):
                a, b = V[rn], V[rm]
                r = 0
                for k in range((128 if q else 64) // es):
                    x, y = (a >> (k * es)) & ones(es), (b >> (k * es)) & ones(es)
                    if opcode == 17:
                        t = (x & y) != 0 if not u else x == y
                    elif u:
                        t = x > y if opcode == 6 else x >= y
                    else:
                        t = sx(x, es) > sx(y, es) if opcode == 6 else sx(x, es) >= sx(y, es)
                    if t:
                        r |= ones(es) << (k * es)
                V[rd] = r
                return pc + 4
            return compare
        # NOT (MVN) of a vector
        if w & 0xBFFFFC00 == 0x2E205800:
            def vnot(pc):
                V[rd] = ~V[rn] & lanes
                return pc + 4
            return vnot
        # MOVI (64-bit form, op=1 cmode=1110) and the byte form
        if w & 0x9FF80400 == 0x0F000400:
            op, cmode = (w >> 29) & 1, (w >> 12) & 15
            imm8 = ((w >> 16) & 7) << 5 | (w >> 5) & 31
            if cmode == 14 and op == 1:
                e = 0
                for k in range(8):
                    if (imm8 >> k) & 1:
                        e |= 0xFF << (8 * k)
                v = e | (e << 64 if q else 0)
            elif cmode == 14 and op == 0:
                v = int.from_bytes(bytes([imm8]) * (16 if q else 8), "little")
            else:
                return None

            def movi(pc):
                V[rd] = v
                return pc + 4
            return movi
        # three same, logical: AND, BIC, ORR, ORN, EOR, BSL, BIT, BIF
        if w & 0x9F20FC00 == 0x0E201C00:
            u, size = (w >> 29) & 1, (w >> 22) & 3

            def logic(pc):
                a, b, dv = V[rn] & lanes, V[rm] & lanes, V[rd] & lanes
                if not u:
                    r = (a & b, a & ~b, a | b, a | ~b)[size]
                else:
                    r = (a ^ b, (dv & a) | (~dv & b), (dv & ~b) | (a & b), (dv & b) | (a & ~b))[size]
                V[rd] = r & lanes
                return pc + 4
            return logic
        # EXT
        if w & 0xBFE08400 == 0x2E000000:
            index = (w >> 11) & 15
            nb = 16 if q else 8

            def ext(pc):
                both = (V[rm] & ones(8 * nb)) << (8 * nb) | (V[rn] & ones(8 * nb))
                V[rd] = (both >> (8 * index)) & ones(8 * nb)
                return pc + 4
            return ext
        # ADD and SUB of vectors (three same, opcode 10000)
        if w & 0x9F20FC00 == 0x0E208400:
            u, size = (w >> 29) & 1, (w >> 22) & 3
            es = 8 << size

            def vadd(pc):
                a, b = V[rn], V[rm]
                r = 0
                for k in range((128 if q else 64) // es):
                    x, y = (a >> (k * es)) & ones(es), (b >> (k * es)) & ones(es)
                    r |= ((x - y if u else x + y) & ones(es)) << (k * es)
                V[rd] = r
                return pc + 4
            return vadd
        # UMOV / MOV (to general)
        if w & 0xBFE0FC00 == 0x0E003C00:
            imm5 = (w >> 16) & 31
            low = (imm5 & -imm5).bit_length() - 1
            es = 8 << low
            index = imm5 >> (low + 1)

            def umov(pc):
                X[33 if rd == 31 else rd] = (V[rn] >> (index * es)) & ones(es)
                return pc + 4
            return umov
        # INS (general): MOV Vd.T[i], Xn
        if w & 0xFFE0FC00 == 0x4E001C00:
            imm5 = (w >> 16) & 31
            low = (imm5 & -imm5).bit_length() - 1
            es = 8 << low
            index = imm5 >> (low + 1)

            def ins(pc):
                V[rd] = (V[rd] & ~(ones(es) << (index * es))) | ((X[rn] & ones(es)) << (index * es))
                return pc + 4
            return ins
        return None


def secret_for(run, n):
    if run == 1:
        return [0] * n
    if run == 2:
        return [M64] * n
    out = []
    for i in range(n):
        out.append(int.from_bytes(hashlib.sha256(f"ct_trace {run} {i}".encode()).digest()[:8], "little"))
    return out


def machine(linked, run, mask, keep):
    mem, entry, functions = linked
    m = Machine(bytearray(mem), entry, functions, secret_for(run, SECRETS), mask, keep)
    status = m.run()
    if status != 0:
        raise Refused(f"the program ended with {status} for secret {run}")
    return m


# Where section `k` of secret `run` first differs from secret 0's: both run again, keeping every address.
def where(linked, run, mask, k, first):
    mine, theirs = machine(linked, 0, mask, True).traces[k], machine(linked, run, mask, True).traces[k]
    said = []
    for what, a, b in (("instruction", mine[0], theirs[0]), ("access", mine[1], theirs[1])):
        if a == b:
            continue
        j = next((j for j in range(min(len(a), len(b))) if a[j] != b[j]), min(len(a), len(b)))
        if what == "instruction":
            at = a[j] if j < len(a) else a[-1]
            place = f"after {at:#x} ({first.symbol(at)})" if j == len(a) else f"at {at:#x} ({first.symbol(at)})"
        else:
            place = f"of {a[j] >> 6:#x}" if j < len(a) else "past the end"
        said.append(f"{what} {j} differs {place} ({len(a)} and {len(b)})")
    return "; ".join(said)


def main(argv):
    if len(argv) < 2:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 2
    path = argv[1]
    mask = 1023
    runs = 4
    show = False
    i = 2
    while i < len(argv):
        if argv[i] == "--sections" and i + 1 < len(argv):
            mask = int(argv[i + 1], 0)
            i += 2
        elif argv[i] == "--runs" and i + 1 < len(argv):
            runs = int(argv[i + 1])
            i += 2
        elif argv[i] == "--show":
            show = True
            i += 1
        else:
            print(f"ct_trace: an argument this test does not take: {argv[i]}", file=sys.stderr)
            return 2
    try:
        linked = link(path)
        machines = [machine(linked, run, mask, False) for run in range(runs)]
    except Refused as why:
        print(f"ct_trace: {why}")
        return 2
    first = machines[0]
    bad = 0
    for k in sorted(first.traces):
        n_pcs, h_pcs, n_acc, h_acc = first.traces[k]
        line = f"section {k}: {n_pcs} instructions, {n_acc} accesses"
        differs = []
        for run, m in enumerate(machines[1:], 1):
            other = m.traces.get(k)
            if other is None:
                differs.append(f"secret {run} did not run it")
            elif other != first.traces[k]:
                differs.append(f"secret {run}: " + where(linked, run, mask, k, first))
        if differs:
            bad += 1
            print(f"{line}: NOT the same: " + "; ".join(differs))
        else:
            print(f"{line}, the same for {runs} secrets")
    for run, m in enumerate(machines):
        digest = hashlib.sha256(" ".join(str(v) for v in m.out).encode()).hexdigest()[:16]
        print(f"answers of secret {run}: {len(m.out)} words, {digest}" + (f": {m.out[:8]}" if show else ""))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
