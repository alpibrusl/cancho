#!/usr/bin/env python3
"""share_random.py -- random functions of aggregates for the differential test of the places they share (docs/native-backend.md section 18.2).

    tests/native/share_random.py SEED FUNCTIONS OUT.ll

Writes a module of LLVM text with FUNCTIONS functions made from the seed (the same seed, the same module) and a `main` that calls each with three pairs
of arguments and prints each result. Each function is written as the front end writes: values in parts kept in `alloca`s of struct and array types (of
two words, of seven with a `double`, an `i8` and an `i1` among them, of ten, which a call returns where `x8` says and passes partly on the stack, and an
array), loaded, passed to a call, the result stored; chains of `insertvalue`; and the shapes that must not share a place, mixed among them: a value loaded
and used after its `alloca` was stored again, or after a call that writes it through its address, or after the chain stored to it began;
an `alloca` stored between the first member of a chain and the store of the chain to it; a call's result
used twice, and stored to an `alloca` that is stored again before the other use; a chain over a value used again after it; a `select` of two aggregates; a value loaded in one block and used in another; a `phi` of an aggregate in a loop; and overflow checks of the six kinds, with a constant or not, branched on or not (section 18.4). Every field is written
before it is read, so that three builds print the same. tests/native/regalloc_random.sh builds each module three ways (GEN=share) and compares them."""
import random
import sys

# Each type: its LLVM spelling, and its scalar parts as (the indices that reach it, its type).
TYPES = [
    ("{ i64, i32 }", [((0,), "i64"), ((1,), "i32")]),
    ("{ { ptr, i64 }, i64, i1 }", [((0, 0), "ptr"), ((0, 1), "i64"), ((1,), "i64"), ((2,), "i1")]),
    ("{ i64, double, i8, i1, [3 x i64] }", [((0,), "i64"), ((1,), "double"), ((2,), "i8"), ((3,), "i1"), ((4, 0), "i64"), ((4, 1), "i64"), ((4, 2), "i64")]),
    ("{ [9 x i64], i64 }", [((0, k), "i64") for k in range(9)] + [((1,), "i64")]),
    ("[4 x i32]", [((k,), "i32") for k in range(4)]),
]


def path(p):
    return ", ".join(str(k) for k in p)


class Fn:
    def __init__(self, r, name):
        self.r = r
        self.name = name
        self.lines = []
        self.n = 0
        self.block = "entry"

    def new(self):
        self.n += 1
        return "%%v%d" % self.n

    def emit(self, s):
        self.lines.append("  " + s)

    def scalar(self, t, base):
        """A value of scalar type `t` made from the i64 `base`."""
        d = self.new()
        if t == "i64":
            self.emit("%s = add i64 %s, %d" % (d, base, self.r.randrange(-9, 10)))
        elif t in ("i32", "i8"):
            self.emit("%s = trunc i64 %s to %s" % (d, base, t))
        elif t == "i1":
            self.emit("%s = icmp slt i64 %s, %d" % (d, base, self.r.randrange(-5, 6)))
        elif t == "double":
            self.emit("%s = sitofp i64 %s to double" % (d, base))
        else:
            self.emit("%s = inttoptr i64 %s to ptr" % (d, base))
        return d

    def to_i64(self, t, v):
        if t == "i64":
            return v
        d = self.new()
        if t in ("i32", "i8"):
            self.emit("%s = sext %s %s to i64" % (d, t, v))
        elif t == "i1":
            self.emit("%s = zext i1 %s to i64" % (d, v))
        elif t == "double":
            self.emit("%s = fptosi double %s to i64" % (d, v))
        else:
            self.emit("%s = ptrtoint ptr %s to i64" % (d, v))
        return d

    def add_acc(self, v):
        a = self.new()
        self.emit("%s = load i64, ptr %%acc" % a)
        m = self.new()
        self.emit("%s = mul i64 %s, 31" % (m, a))
        x = self.new()
        self.emit("%s = xor i64 %s, %s" % (x, m, v))
        self.emit("store i64 %s, ptr %%acc" % x)

    def base(self):
        return self.r.choice(["%a", "%b"])

    def whole(self, ty, start, count=None):
        """A chain of `insertvalue` from `start` writing `count` parts (all of them when None): its last value."""
        spelling, parts = TYPES[ty]
        chosen = parts if count is None else self.r.sample(parts, min(count, len(parts)))
        cur = start
        for p, t in chosen:
            v = self.scalar(t, self.base())
            d = self.new()
            self.emit("%s = insertvalue %s %s, %s %s, %s" % (d, spelling, cur, t, v, path(p)))
            cur = d
        return cur

    def extract(self, ty, x):
        spelling, parts = TYPES[ty]
        p, t = self.r.choice(parts)
        e = self.new()
        self.emit("%s = extractvalue %s %s, %s" % (e, spelling, x, path(p)))
        self.add_acc(self.to_i64(t, e))

    def load(self, ty, s):
        d = self.new()
        self.emit("%s = load %s, ptr %s" % (d, TYPES[ty][0], s))
        return d

    def modified(self, ty, x):
        d = self.new()
        self.emit("%s = call %s @mod%d(%s %s, i64 %s)" % (d, TYPES[ty][0], ty, TYPES[ty][0], x, self.base()))
        return d

    def op(self, slots):
        r = self.r
        s, ty = r.choice(slots)
        others = [x for x, t in slots if t == ty]
        to = r.choice(others)
        spelling = TYPES[ty][0]
        k = r.randrange(18)
        if k >= 15:
            return self.checked()
        if k == 0:
            # loaded, passed, the result stored (the commonest shape)
            self.emit("store %s %s, ptr %s" % (spelling, self.modified(ty, self.load(ty, s)), to))
        elif k == 1:
            self.extract(ty, self.load(ty, s))
        elif k == 2:
            # used after the alloca was stored again
            x = self.load(ty, s)
            self.emit("store %s %s, ptr %s" % (spelling, self.modified(ty, self.load(ty, to)), s))
            self.extract(ty, x)
        elif k == 3:
            # used after a call that writes the alloca through its address
            x = self.load(ty, s)
            self.emit("call void @poke%d(ptr %s, i64 %s)" % (ty, s, self.base()))
            self.extract(ty, x)
            self.extract(ty, self.load(ty, s))
        elif k == 4:
            # a chain over a loaded value, stored
            x = self.load(ty, s)
            self.emit("store %s %s, ptr %s" % (spelling, self.whole(ty, x, r.randrange(1, 3)), to))
        elif k == 5:
            # a whole value from undef, stored
            self.emit("store %s %s, ptr %s" % (spelling, self.whole(ty, "undef"), to))
        elif k == 6:
            # loaded again while the chain to be stored is being written
            x = self.load(ty, s)
            c = self.whole(ty, x, 1)
            y = self.load(ty, s)
            self.emit("store %s %s, ptr %s" % (spelling, c, s))
            self.extract(ty, y)
        elif k == 7:
            # a result used twice
            v = self.modified(ty, self.load(ty, s))
            self.emit("store %s %s, ptr %s" % (spelling, v, to))
            self.extract(ty, v)
        elif k == 8:
            c = self.new()
            self.emit("%s = icmp sgt i64 %s, %d" % (c, self.base(), r.randrange(-20, 20)))
            x = self.load(ty, s)
            y = self.load(ty, to)
            d = self.new()
            self.emit("%s = select i1 %s, %s %s, %s %s" % (d, c, spelling, x, spelling, y))
            self.emit("store %s %s, ptr %s" % (spelling, d, s))
        elif k == 9:
            h = self.new()
            self.emit("%s = call i64 @sum%d(%s %s)" % (h, ty, spelling, self.load(ty, s)))
            self.add_acc(h)
        elif k == 10:
            # the value stored before the alloca is loaded, then the load used after a later store of a chain began
            x = self.load(ty, s)
            v = self.modified(ty, x)
            self.extract(ty, x)
            self.emit("store %s %s, ptr %s" % (spelling, v, s))
        elif k == 12:
            # a chain over a value that is used again after it
            x = self.load(ty, s)
            self.emit("store %s %s, ptr %s" % (spelling, self.whole(ty, x, 1), to))
            self.extract(ty, x)
        elif k == 13:
            # a result stored, the alloca stored again, the result used
            v = self.modified(ty, self.load(ty, s))
            self.emit("store %s %s, ptr %s" % (spelling, v, to))
            self.emit("store %s %s, ptr %s" % (spelling, self.load(ty, s), to))
            self.extract(ty, v)
        elif k == 11:
            # the alloca stored again while the chain to be stored to it is being written
            c = self.whole(ty, "undef")
            self.emit("store %s %s, ptr %s" % (spelling, self.load(ty, s), to))
            self.emit("store %s %s, ptr %s" % (spelling, c, to))
        else:
            # a stored value whose chain began before a load of the alloca that is used later
            x = self.load(ty, to)
            c = self.whole(ty, "undef")
            self.extract(ty, x)
            self.emit("store %s %s, ptr %s" % (spelling, c, to))


def _checked(self):
    """An overflow check of `llvm.*.with.overflow.i64`, its two parts, and (mostly) a branch on the second, as the front end writes them."""
    r = self.r
    what = r.choice(["sadd", "ssub", "smul", "uadd", "usub", "umul"])
    a = self.base()
    b = r.choice(["%a", "%b", str(r.randrange(0, 5000)), str(r.choice([1, 4095, 4096, 1 << 40, -1, -7]))])
    t = self.new()
    self.emit("%s = call {i64, i1} @llvm.%s.with.overflow.i64(i64 %s, i64 %s)" % (t, what, a, b))
    v = self.new()
    self.emit("%s = extractvalue {i64, i1} %s, 0" % (v, t))
    o = self.new()
    self.emit("%s = extractvalue {i64, i1} %s, 1" % (o, t))
    k = r.randrange(3)
    if k == 0:
        # the flag used as a value, not branched on
        self.add_acc(self.to_i64("i1", o))
        self.add_acc(v)
        return
    over = "ov%d" % self.n
    fine = "ok%d" % self.n
    self.emit("br i1 %s, label %%%s, label %%%s" % (o, over, fine))
    self.lines.append(over + ":")
    self.add_acc(str(r.randrange(1, 100)))
    self.emit("br label %%%s" % fine)
    self.lines.append(fine + ":")
    self.block = fine
    if k == 1:
        self.add_acc(v)


Fn.checked = _checked


def function(r, name):
    f = Fn(r, name)
    slots = []
    for k in range(r.randrange(2, 5)):
        ty = r.randrange(len(TYPES))
        slots.append(("%%s%d" % k, ty))
    # two of a type, so that one can be stored to the other
    slots.append(("%%s%d" % len(slots), slots[0][1]))
    f.lines.append("define i64 @%s(i64 %%a, i64 %%b) {" % name)
    f.lines.append("entry:")
    f.emit("%acc = alloca i64")
    for s, ty in slots:
        f.emit("%s = alloca %s" % (s, TYPES[ty][0]))
    f.emit("store i64 7, ptr %acc")
    for s, ty in slots:
        if r.random() < 0.3:
            f.emit("store %s zeroinitializer, ptr %s" % (TYPES[ty][0], s))
        else:
            f.emit("store %s %s, ptr %s" % (TYPES[ty][0], f.whole(ty, "undef"), s))
    for _ in range(r.randrange(2, 8)):
        f.op(slots)
    # a value loaded here and used in the loop
    s0, t0 = slots[0]
    early = f.load(t0, s0)
    f.emit("br label %loop")
    before = f.block
    f.lines.append("loop:")
    f.emit("%%i = phi i64 [ 0, %%%s ], [ %%i2, %%latch ]" % before)
    f.emit("%%p = phi %s [ %s, %%%s ], [ %%p2, %%latch ]" % (TYPES[t0][0], early, before))
    for _ in range(r.randrange(1, 5)):
        f.op(slots)
    f.emit("%%c = icmp slt i64 %%i, %d" % r.randrange(0, 3))
    f.emit("br i1 %c, label %then, label %else")
    f.lines.append("then:")
    for _ in range(r.randrange(0, 3)):
        f.op(slots)
    f.emit("br label %latch")
    f.lines.append("else:")
    for _ in range(r.randrange(0, 3)):
        f.op(slots)
    f.emit("br label %latch")
    f.lines.append("latch:")
    f.emit("%%p2 = call %s @mod%d(%s %%p, i64 %%i)" % (TYPES[t0][0], t0, TYPES[t0][0]))
    f.emit("%i2 = add i64 %i, 1")
    f.emit("%%d = icmp slt i64 %%i2, %d" % r.randrange(1, 4))
    f.emit("br i1 %d, label %loop, label %exit")
    f.lines.append("exit:")
    f.emit("store %s %%p2, ptr %s" % (TYPES[t0][0], s0))
    for s, ty in slots:
        h = f.new()
        f.emit("%s = call i64 @sum%d(%s %s)" % (h, ty, TYPES[ty][0], f.load(ty, s)))
        f.add_acc(h)
    last = f.new()
    f.emit("%s = load i64, ptr %%acc" % last)
    f.emit("ret i64 %s" % last)
    f.lines.append("}")
    return "\n".join(f.lines)


def helpers():
    out = []
    for ty, (spelling, parts) in enumerate(TYPES):
        # mod: every part changed by k
        lines = ["define %s @mod%d(%s %%v, i64 %%k) {" % (spelling, ty, spelling), "entry:"]
        cur = "%v"
        for j, (p, t) in enumerate(parts):
            lines.append("  %%e%d = extractvalue %s %%v, %s" % (j, spelling, path(p)))
            if t == "i64":
                lines.append("  %%n%d = add i64 %%e%d, %%k" % (j, j))
            elif t in ("i32", "i8"):
                lines.append("  %%t%d = trunc i64 %%k to %s" % (j, t))
                lines.append("  %%n%d = add %s %%e%d, %%t%d" % (j, t, j, j))
            elif t == "i1":
                lines.append("  %%t%d = trunc i64 %%k to i1" % j)
                lines.append("  %%n%d = xor i1 %%e%d, %%t%d" % (j, j, j))
            elif t == "double":
                lines.append("  %%t%d = and i64 %%k, 7" % j)
                lines.append("  %%u%d = sitofp i64 %%t%d to double" % (j, j))
                lines.append("  %%n%d = fadd double %%e%d, %%u%d" % (j, j, j))
            else:
                lines.append("  %%n%d = getelementptr i8, ptr %%e%d, i64 %%k" % (j, j))
            lines.append("  %%w%d = insertvalue %s %s, %s %%n%d, %s" % (j, spelling, cur, t, j, path(p)))
            cur = "%%w%d" % j
        lines.append("  ret %s %s" % (spelling, cur))
        lines.append("}")
        # poke: the first part written through the address
        p, t = parts[0]
        lines.append("define void @poke%d(ptr %%p, i64 %%k) {" % ty)
        lines.append("entry:")
        lines.append("  %%q = getelementptr %s, ptr %%p, i32 0, %s" % (spelling, ", ".join("i32 %d" % k for k in p)))
        if t == "i64":
            lines.append("  store i64 %k, ptr %q")
        elif t == "i32":
            lines.append("  %t = trunc i64 %k to i32")
            lines.append("  store i32 %t, ptr %q")
        else:
            lines.append("  %t = inttoptr i64 %k to ptr")
            lines.append("  store ptr %t, ptr %q")
        lines.append("  ret void")
        lines.append("}")
        # sum: the parts hashed
        lines.append("define i64 @sum%d(%s %%v) {" % (ty, spelling))
        lines.append("entry:")
        acc = "7"
        for j, (p, t) in enumerate(parts):
            lines.append("  %%e%d = extractvalue %s %%v, %s" % (j, spelling, path(p)))
            if t == "i64":
                x = "%%e%d" % j
            else:
                conv = {"i32": "sext i32", "i8": "sext i8", "i1": "zext i1", "double": "fptosi double", "ptr": "ptrtoint ptr"}[t]
                lines.append("  %%x%d = %s %%e%d to i64" % (j, conv, j))
                x = "%%x%d" % j
            lines.append("  %%m%d = mul i64 %s, 131" % (j, acc))
            lines.append("  %%h%d = add i64 %%m%d, %s" % (j, j, x))
            acc = "%%h%d" % j
        lines.append("  ret i64 %s" % acc)
        lines.append("}")
        out.append("\n".join(lines))
    return "\n".join(out)


def main():
    seed = int(sys.argv[1])
    count = int(sys.argv[2])
    r = random.Random(seed)
    parts = ['@fmt = private constant [5 x i8] c"%ld\\0A\\00"', "declare i32 @printf(ptr, ...)", helpers()]
    for what in ["sadd", "ssub", "smul", "uadd", "usub", "umul"]:
        parts.append("declare {i64, i1} @llvm.%s.with.overflow.i64(i64, i64)" % what)
    names = []
    for k in range(count):
        name = "f%d" % k
        names.append(name)
        parts.append(function(r, name))
    calls = ["define i32 @main(i32 %argc, ptr %argv) {", "entry:"]
    n = 0
    for name in names:
        for _ in range(3):
            n += 1
            calls.append("  %%r%d = call i64 @%s(i64 %d, i64 %d)" % (n, name, r.randrange(-1000, 1000), r.randrange(-1000, 1000)))
            calls.append("  %%q%d = call i32 (ptr, ...) @printf(ptr @fmt, i64 %%r%d)" % (n, n))
    calls.append("  ret i32 0")
    calls.append("}")
    parts.append("\n".join(calls))
    open(sys.argv[3], "w").write("\n".join(parts) + "\n")


if __name__ == "__main__":
    main()
