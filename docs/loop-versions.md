# Loops written twice: the checks a loop's entry can answer for

> **Status: a prototype, measured. A loop is written twice, as it is and with
> the checks of the indexes it steps through left out, and one test at its
> entry picks which runs. Every trap a program had, it still has, at the same
> turn and after the same output.**

[`check-cost.md`](check-cost.md) §3 settled where a check costs: *provable is
free, and loaded is not*. `s[i]` under `while i < len(s)` costs nothing,
because the condition is the loop's own and LLVM deletes the branch. A check
on any other index, one the loop does not bound, stays on every turn and
takes reassociation with it. This document is about the second kind, in the
place it was found: a columnar reader of real files.

---

## 1. Where the cost was found

`table` (alpibrusl/cancho-table) reads Parquet. Its hot loops walk a batch
of rows laid out row by row, one column at a time, so the index is
`row * n + place` or a cell stepped by `n`, never the loop's own counter:

```cho
while row < count {
    var k = vals[row * n + place];
    ...
    row = row + 1;
}
```

Stripping every bounds and overflow check out of `table`'s IR (the `br i1`
to each trap made unconditional, the rest left alone) and timing it against
itself, 20,000,000 rows, one thread, Apple M-series, median of 15:

| plan | as built | no overflow checks | no bounds checks | neither |
|---|---:|---:|---:|---:|
| count by a key | 177 ms | 149 | 149 | 125 |
| count and sum by a key | 321 | 266 | 268 | 235 |
| by a text key | 383 | 329 | 336 | 280 |

That is the ceiling: 25 to 30 percent, half of it each kind. 85 percent of
it is in five functions, 262 checks of them.

None of it was LLVM's to take. A loop rewritten to step its index and test
the whole range once before it (`if place + (count - 1) * n >= len(vals)
{ return 0; }`) still has, after `-O2`, the bounds check and the overflow
check of `cell + n` on every turn: LLVM does not carry a product through
`smul.with.overflow`, and so cannot prove the stepped cell below the
length from a test written in terms of it. Its inductive range check
elimination (IRCE) takes 5 to 11 percent where it is run, but it is not in
`clang -O2`'s pipeline and `cancho build` starts `clang`, not `opt`.

The front end can do what LLVM cannot, because it knows the loop's shape
from the text.

---

## 2. The rule

A `while` is written twice when:

- its condition is `I < E`, alone or one side of an `&&`;
- `I` is stepped by a statement `I = I + 1` of the body's own, not in a
  branch and not in a nested block, and assigned nowhere else;
- `E` is made of literals, names the body never binds, assigns or lends
  `&!`, and `len` of such names;
- at least one index in the body is covered (below).

Other locals may be stepped too, `C = C + K`, by one statement of the body's
own each, with `K` a literal or a name the body leaves alone.

An index `s[x]` is **covered** when `s` is a name the body leaves alone and
`x` is built of literals, such names, stepped locals, `len`, `+`, `-`, `*`
with one side the same on every turn, and `/` by a positive literal.

Such an `x` is monotone in the turn. A stepped local is a line in the turn
(`C0 + t K`, or `C0 + (t + 1) K` after its step), a sum or difference of
lines is a line, a product with a constant is a line, and `/` by a positive
constant keeps a line monotone. Every operation inside `x` is monotone the
same way. So **what each one is on the first turn and on the last bounds
what it is on every turn between**: if neither end overflows, no turn's
does, and if both ends are in the slice, every turn's is.

### 2.1 The test at the entry

Before the loop, written once and run once per entry:

1. `turns = E - I`, with its overflow noticed. No turn at all sends the loop
   as it is (which then does nothing).
2. For each stepped local, its value after the last turn's step,
   `C0 + turns × K`, with every overflow noticed. Each step's value lies
   between `C0` and that, so none overflows.
3. For each covered index, `x` on turn 0 and on turn `turns - 1`, each
   operation's overflow noticed, and each end compared with `len(s)`
   unsigned (a negative index is a large one).

Overflow here is *noticed*, not trapped: `llvm.s*.with.overflow` and an
`or` into one flag. The test traps on nothing, so it never changes what a
program does. It only chooses.

### 2.2 The two loops

```llvm
  br i1 %go, label %vfast, label %vslow
vslow:   the loop as it is, every check in it
  br label %vjoin
vfast:   the copy: the covered indexes without their bounds checks, their
         `+ - *` and the steps as `add nsw` / `sub nsw` / `mul nsw`
  br label %vjoin
vjoin:
```

Every other check stays in the copy: the sum the loop accumulates, an index
read from memory, a division by zero. The copy is the same program with
checks removed that §2's argument shows cannot fail on any turn the loop
runs. A loop that ends early (the other side of `&&`, a `return`) runs fewer
turns than the test assumed, which only narrows the ranges.

When the test says no, the loop as it is runs. It traps at the turn it
always trapped at, after what it always wrote: `tests/commands/loop_versions.cho`
holds that to the program's standard error.

---

## 3. How it is written

The compiler checks and writes in one pass over the tree (`body.cho`), so
there is no IR of its own to copy. The loop is **walked twice** instead.
`versions.plan` decides and marks; `versions.test` writes the test; the
`while` is lowered by `while_once` as it always was, and then again between
`versions.enter` and `versions.leave`. Temporaries, labels and stack slots
come from the same counters as ever and do not clash. Linearity already
requires a loop's body to leave the state as it found it, so a second walk
starts from the same state as the first.

- A covered `EIndex` node, and each `+`, `-` and `*` inside it or stepping a
  local, keeps in **slot 15** the `while` that covered it. A node keeps its
  first owner: an inner loop does not take a node the outer one covered.
- `st[135]`, the last free word of the state's header, keeps the stack of
  copies being written (a `while` node and one; each keeps the one below in
  its own slot 15) and one bit above it, `emit.fast_bit()`, that
  `exprs.binary_expr` sets for the next `emit.checked`.
- `emit.is_fast` answers whether a node's owner is on that stack. In the
  copy, `index_expr` and an assignment through an index use
  `emit.element_unchecked` (`mul nuw nsw`, `getelementptr inbounds`), and
  `emit.checked` writes `add nsw` and its kin.

`versions.cho` is the analysis and the test. A name is "left alone" when
no statement in the body binds it (`let`, a destructuring, a match arm,
the name of a borrow), assigns it, or lends it `&!`. A `system` block counts
as all three.

---

## 4. What it measured

`table` built twice from the same sources by the same compiler, with and
without this, the same answer from both for every plan:

| plan | without | with | |
|---|---:|---:|---:|
| count by a key | 171 ms | 142 ms | −17% |
| count and sum by a key | 321 | 275 | −14% |
| by a text key | 384 | 348 | −9% |
| a `--where` on an integer column | 197 | 163 | −17% |
| a `--where` with a range | 375 | 317 | −15% |
| a `--where` on a text column | 346 | 286 | −17% |

About half of §1's ceiling. The rest is checks this cannot reach: sums
into an accumulator, indexes read from memory (`seen[k]`), and loops
whose counter is not stepped by one.

The executable grew 6 percent (1,913,400 to 2,029,544 bytes), and building
it took 12 seconds against 9 (one build each). The compiler built with
itself reproduces itself (stage 2 equals stage 3).

The TLS primitives' instruction counts (`tls-perf`, under valgrind on
linux-x86_64) fell too, the loops over a block's words being of this
shape: SHA-384 by 15 to 25 percent, SHA-256, HMAC and HKDF by 4 to 20,
ChaCha20-Poly1305 by 3, and nothing else moved by more than 3 percent.
Those 20 rows of `benches/tls_baseline.json` are re-recorded with this
change, as docs/tls-performance.md section 1.3 asks.

---

## 5. How it is held

`tests/commands/loop_versions.cho`, 21 programs built and run:

- copies that must run and give the program's values: rows of a column,
  a cell read and written, `/ 3`, the step before the read, nested loops,
  no turn at all, `&&` on either side;
- traps the copy would have missed, which the test must catch: one row too
  many, a cell stepped past the end, an index below zero on the first
  turn, a step that overflows, and `i * m / 2^62`, whose product overflows
  and would wrap back into the slice;
- loops that must not be copied: a bound doubled by the body, a name bound
  again by a `let` in a branch, a step in a branch, a cell stepped twice,
  and `i * c` with both stepped (0, 3, 4, 3, 0: both ends in the slice, the
  middle past it).

Twelve mutants of `versions.cho` were run against it. Ten are caught. Two
are equivalent: refusing a local stepped twice is redundant with refusing a
local assigned outside its step (the second step is such an assignment),
and refusing a loop of no turns changes nothing (the copy's condition is
false on entry, so its body never runs).

---

## 6. What this does not do

- **Only `I < E` with `I = I + 1`.** `<=`, a counter that counts down, and a
  loop ended by its index (`while cell < stop`) are not copied.
- **Only indexes of a name.** `contents(b)[i]` and a slice made in the
  body are not covered.
- **Sums stay checked.** `t = t + xs[i]` keeps its overflow check in the
  copy. That is `overflow-cost.md`'s cost, and a scoped `@wrapping` is
  the open question there, not this one.
- **Code size.** Each loop copied is written twice, and a copied loop in a
  copied loop four times.
- **One machine.** Darwin on AArch64, through `clang -O2`. The native
  backend reads the same IR (it takes `nsw`, `nuw` and `inbounds`) and has
  its own range analysis (`docs/native-backend.md`); this has not been
  measured there.
