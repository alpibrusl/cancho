# Wide arithmetic and the field code through the native backend

> **Status: built for both machines, measured, AArch64 in QEMU only** (candidate 2 of [`native-gap.md`](native-gap.md) section 5, "Wide arithmetic and the
> field code"; [`native-backend.md`](native-backend.md) section 28 points here). Sections 1 to 7 are the design, written before the code, with the numbers it
> starts from; sections 8 to 10 are what was built and measured. In one line: `std.field25519_51.mac` went from 56 instructions to 14 on AArch64 and from
> 124 to 51 on x86-64; one X25519 from 9.2 to 4.7 times clang's instructions on AArch64 and from 14.2 to 8.1 on x86-64, one P-256 verification from 7.3 to
> 4.0 and from 11.2 to 6.8; SHA-384 and ChaCha20 did not move, as section 3.3 said they would not. Every number was produced on linux-x86_64 (4 cores of an Intel Xeon at 2.3 GHz, shared with other work, the load 4 to 6; clang 18.1.3,
> valgrind 3.22, `qemu-aarch64` 8.2.2) by the command next to it, with the compiler of 3f48eb5 built by `scripts/build-standalone.sh`. **Every AArch64
> number is of code run under `qemu-aarch64`**; x86-64 code ran on the machine.

N13 measured the cryptography done in software at 8 to 24 times LLVM's time on AArch64 (X25519 10.9, P-256 verification 10.2, SHA-384 24.5,
ChaCha20-Poly1305 3.9) and guessed the cause: "what the native code does with the 64-by-64 multiplications, carries and rotations". The guess was not
measured. This document measures it, by counting instructions rather than timing them, and finds that the guess names the right code but not the
right cause: most of the instructions are not the multiplications themselves but the 128-bit value and the pair of words around each one, kept in
memory, and the call of the small function that makes them.

---

## 1. Where it starts

The bench is `tests/programs/tls_prims_bench.cho` (what `scripts/measure-gap.sh --only tls` times). Each figure is the instructions **one call** of the
operation executes, counted as section 2 says. The five primitives of the task: X25519's shared secret (operation 2), ECDSA P-256 verification (5),
SHA-384 of 16 KiB (9), ChaCha20-Poly1305 seal of 16 KiB (15), and Poly1305 inside the last.

| one call of | AArch64, LLVM (`clang -O2`) | AArch64, native | ratio | x86-64, LLVM | x86-64, native | ratio |
|---|---|---|---|---|---|---|
| X25519 shared secret | 521,298 | 4,816,468 | **9.2** | 694,512 | 9,829,478 | **14.2** |
| ECDSA P-256 verify | 1,661,073 | 12,091,939 | **7.3** | 2,136,527 | 23,984,303 | **11.2** |
| SHA-384, 16 KiB | 659,180 | 7,678,429 | **11.6** | 824,475 | 11,896,512 | **14.4** |
| ChaCha20-Poly1305 seal, 16 KiB | 1,699,354 | 7,429,829 | **4.4** | 1,630,985 | 12,600,446 | **7.7** |
| of which Poly1305's `mac` (the only part counted apart: the rest of Poly1305 is in functions it shares with nothing) | (inlined) | 517,104 | | (inlined) | 1,145,016 | |

The ratios of instructions are of the order of N13's ratios of time under qemu (9.2 against 10.9, 7.3 against 10.2, 4.4 against 3.9), so counting
is a fair stand-in for timing here, and it is exact, where time on this shared machine is not. SHA-384 is 11.6 times by count and was 24.5 by time:
its native code is mostly calls and branches (section 3.3), which qemu costs more than straight arithmetic.

## 2. How it was counted

`scripts/count_prims.py` (new, not a test of the gate) runs the bench with `<rounds>` 1 and 2 for the one operation and takes the difference, so that
the setup, the start and the printing are not counted:

```sh
cancho build --std tests/programs/tls_prims_bench.cho [--backend native] [--host linux-aarch64 --clang A64CC] -o PROGRAM
python3 scripts/count_prims.py x86 PROGRAM 2 0        # valgrind --tool=callgrind; callgrind_annotate per function
python3 scripts/count_prims.py a64 PROGRAM 2 0        # qemu-aarch64 -d in_asm,exec,nochain; each block's bytes, each execution
```

`A64CC` is the cross clang `measure-gap.sh` writes (`clang --target=aarch64-linux-gnu -fuse-ld=lld`). On AArch64 `qemu-aarch64` here has no plugins
(23.5 of the backend's document), so the script logs every block qemu runs (`nochain` keeps it from chaining blocks unseen) and the bytes of each
block once, finds where the program was loaded by finding a block's bytes in its `.text`, and gives each instruction to the function whose symbol
holds it. The two counts are exact for the program's code: no sampling. A function is named in the module by its node (`@lexs_<n>`); which is which
was read from the module (`--emit ll`) and the source.

## 3. Where the instructions go

### 3.1 One function, `mac`, is most of X25519, P-256 and Poly1305

`std.field25519_51.mac(hi, lo, a, b)` is the step of every field multiplication of the library: `(hi, lo) + a * b`, a 128-bit accumulator as two words.
`std.p256_kernels` and Poly1305 use the same function (#381). Its source is three lines, `mul_wide`, `add_carry` and a `wrapping_add`, and the front end
writes it (`compiler/wordcode.cho`) as:

```
%wa = zext i64 %a to i128              ; mul_wide(a, b)
%wb = zext i64 %b to i128
%p  = mul i128 %wa, %wb
%l  = trunc i128 %p to i64
%t  = lshr i128 %p, 64
%h  = trunc i128 %t to i64
      insertvalue {i64,i64} ... ; extractvalue ...      ; the pair (h, l), taken apart at once
%z  = icmp ne i64 0, 0                 ; add_carry(lo, l, 0): the carry in is the constant 0
%c0 = zext i1 %z to i64
%s1 = call {i64,i1} @llvm.uadd.with.overflow.i64(i64 %lo, i64 %l)
%s2 = call {i64,i1} @llvm.uadd.with.overflow.i64(i64 %v1, i64 %c0)
%o  = or i1 %o1, %o2
%c  = zext i1 %o to i64
      insertvalue ... ; extractvalue ...                ; the pair (s, c)
      add, add; insertvalue {i64,i64} ...; ret          ; (hi + h + c, s)
```

| | instructions one call of `mac` executes | calls in one X25519 | in one P-256 verify | in one seal of 16 KiB (Poly1305) |
|---|---|---|---|---|
| clang `-O2` (inlined into its caller: `mul`, `umulh`, `adds`, `adc`; x86-64 `mulx` or `mul`, `add`, `adc`) | **4** | | | |
| native, AArch64 | **56**, and about 9 more at each call | 51,285 | 128,490 | 9,234 |
| native, x86-64 | **124**, and about 12 more at each call | 51,285 | 128,490 | 9,234 |

The calls are the function's instructions in section 1's counts divided by its length (2,871,960 / 56 for X25519 on AArch64); x86-64 gives the same
numbers. `mac` alone is **59.6 %** of X25519's native instructions on AArch64 and 64.7 % on x86-64, 59.5 % and 66.4 % of P-256's verification.

Its 56 instructions on AArch64, read from `objdump -d` of the native program and grouped by the line of the module they come from:

| what | AArch64 | x86-64 | what clang writes for it |
|---|---|---|---|
| the frame (`stp`, `mov x29`, `sub sp`; `mov sp`, `ldp`, `ret`) | 6 | 16 (with four registers a callee keeps saved and restored, and three parameters moved) | 0 (inlined) |
| **the two `zext` to `i128`**: each a store of the word and a store of a zero, after a move | 6 | 6 | 0 |
| **`mul i128`**: four loads, `umulh`, two `madd` by the zero high words, `mul`, two stores | 10 | 10 | `mul`, `umulh` |
| **the two `trunc` and the `lshr` by 64**: loads, stores, a store of zero, moves | 7 | 7 | 0 |
| **the two pairs** (`insertvalue` twice into a slot, `extractvalue` twice out of it) | 12 | 50 | 0 |
| **`add_carry` with a carry in of 0**: `adds`, `cset`, `adds #0`, `cset`, `orr`, `uxtb` | 6 | 15 | `adds` (and the carry into the next `adc`) |
| the sum `hi + h + c` | 2 | 2 | `adc` |
| **the result**: a pair built in a slot and loaded into `x0`, `x1` | 7 | 18 | 0 |

So of 56, **23 are the 128-bit value in memory, 19 the pairs in memory, 6 the constant carry not folded, 6 the frame and 2 the arithmetic**. The
128-bit value lives in a slot because `regalloc.class_of` gives an `i128` no register (the `wide` path of `a64gen.cho` loads both halves of each operand,
multiplies the full 128 by 128 bits, and stores both halves), although every one of the ten `mul i128` of the module is of two `zext`s from 64 bits
and is taken apart at once. The pairs are aggregates, which the generator keeps in memory (section 12.2 of the backend's document); `extractvalue` of
the `insertvalue` that has just made the pair is not folded (`folding.cho` folds an `extractvalue` only of an overflow check of two numbers). The carry
in is the number 0, so `icmp ne 0, 0` folds, but `llvm.uadd.with.overflow(x, 0)` does not: the native code adds zero and asks whether that carried.

### 3.2 `mac` is a call because of the size the inliner counts

The inliner (21.2) copies a function of at most 16 instructions, counted in the text as the front end writes it: `mac` there is 54 (*corrected*: this said 49, and the inliner's own count, `inline_dump`'s `costs` of [`native-backend.md`](native-backend.md) 21.9, is 54; 8 `alloca`, 4
stores of its parameters, the loads of its variables, the pairs). After `mem2reg` and folding it would be about 16; after the changes of section 5 about
eight. **Inlining alone buys little while the lowering is as it is**, measured with the inliner's own limit (`--inline N`, 21.2):

| `--inline` | X25519, AArch64 | P-256 verify, AArch64 | SHA-384 16 KiB, AArch64 | seal 16 KiB, AArch64 | X25519, x86-64 | SHA-384, x86-64 |
|---|---|---|---|---|---|---|
| 16 (the default) | 4,816,468 | 12,091,939 | 7,678,429 | 7,429,829 | 9,829,478 | 11,896,512 |
| 64 | 3,879,147 | 10,132,885 | 5,882,733 | 6,180,249 | 9,048,992 | 9,023,391 |
| 128 | 3,878,957 | 10,135,891 | 3,360,885 | 6,099,344 | 9,048,719 | 5,433,536 |

At 64 `mac` is copied into its callers, and the copy still writes the 128-bit value, the pairs and the constant carry through memory, and its result
through the `alloca` the inliner makes for it (an aggregate, which `mem2reg` does not promote): X25519 drops 19 %, not the 59 % that is `mac`'s.

### 3.3 SHA-384 and ChaCha20: rotations that are calls

SHA-384's compression (`std.crypto`, SHA-512's) rotates with `rotr64(x, n)`, which is `lshr64(x, n) | x << 64 - n`, and `lshr64` is
`x >> n & low_mask64(64 - n)`, whose `low_mask64` branches on `k == 63`. Each is a function with the checks of its shifts and subtractions, so none is
within 16 instructions, and each rotation by a constant is three calls, six checks and a branch: **69 % of SHA-384's native instructions on AArch64 are
in those three functions** (5,304,480 of 7,678,429), 68 % on x86-64. clang inlines them, folds the constant `n` through the branch and the checks, and
writes `ror`. ChaCha20's `rotl32(x, n)` is the same in 32 bits (`m32(x << n | x >> 32 - n)`): 1,480,320 of the seal's 7,429,829 (20 %), 3,042,880 of
12,600,446 on x86-64, plus its `m32`. So the rotations are not lowered badly; they are never seen as rotations, because they are calls.
*Corrected by [`native-backend.md`](native-backend.md) 33.1*: ChaCha20's is not "the same in 32 bits". `m32(x << n | x >> 32 - n)` is a rotation of
`x`'s low 32 bits only when `x`'s bits from 32 up are zero, and `quarter` rotates words loaded from memory, which nothing in the text bounds: clang does
not write a 32-bit rotation for it either (its builds of the bench have none, on either machine). Once copied, it stays two shifts, an `or` and an `and`.
*Since [`native-backend.md`](native-backend.md) 34* `rotl32` cuts its word to 32 bits first, and then it is the same in 32 bits: one `ror` of a 32-bit
register on both machines (and clang's `rol` on x86-64), the seal 5.2 % fewer instructions on AArch64 and 14.2 % on x86-64.

### 3.4 What is not a cause

- **`llvm.fshl`, rotates in the module, shifts of `i128`, `select`**: the bench's module has none of the first two (the language has no rotate; the census
  of the module: 945 `sadd`, 250 `smul`, 204 `ssub`, 27 `uadd`, 15 `usub` with overflow, and the ten `mul i128`); its other `i128` forms (`shl`, `lshr` by 127,
  `and`, `xor`, `sub`) are the hardware ciphers' GHASH, not the software primitives; `select` is not in the hot functions.
- **The loads of the field elements**: each limb read is a check of its index and a load, in both backends (clang keeps the ten checks of a field
  multiplication too); the native code has them as `mov`, `cmp`, `b.cc` against clang's `cmp`, `b.ls`, one more for the constant index. Small beside the
  above.
- **The multiplications by 19** of `field25519_51.mul` are `mov x10, #19; mul` each time; clang keeps the constant in a register. Four instructions a
  field multiplication.

## 4. The patterns, by what they cost

On AArch64, in one X25519 (51,285 calls of `mac`; the counts of section 3.1 times the calls):

| | pattern | instructions in one X25519, AArch64 | x86-64 | where it would be fixed |
|---|---|---|---|---|
| P1 | the 128-bit product of two words in memory (`zext`, `mul i128`, `trunc`, `lshr`) | 1,179,555 (23 a call) | the same 23 | the generator, given the product as two words (`mul` and `umulh`) |
| P2 | a pair made and taken apart at once (`extractvalue` of `insertvalue`) | 615,420 (12) | 2,564,250 (50) | folding, shared by both machines |
| P3 | `llvm.{u,s}add.with.overflow` and `sub` with an operand of 0 (`add_carry`'s constant carry) | 205,140 (4 of the 6) | 564,135 (11) | folding, shared |
| P4 | a pair returned through a slot, and taken from `x0`, `x1` through a slot by the caller | 461,565 (7 + 2) | 1,538,550 | the generator's `ret` and call |
| P5 | the call of `mac` at all (the frame and the arguments) | 666,705 (6 + 7) | 1,435,980 | the inliner (section 3.2), once P1 to P4 make the copy small |
| P6 | the carry taken out with `cset` and added, where clang chains `adc` | 51,285 (1) | 51,285 | the generator: an `add` of the `zext` of a carry just made |
| P7 | rotations by a constant as calls of three functions with checks (SHA-384, ChaCha20) | 69 % of SHA-384, 20 % of the seal | 68 %, 24 % | the inliner (a call with constant arguments), then `ror` for `x >> n | x << 64 - n` |

## 5. The design: what is done

**F1, folding (shared, `compiler/native/folding.cho`): P2 and P3.** Two more cases of `value_of`, each an identity LLVM's own folding has:

- `extractvalue` of an `insertvalue`: walking the chain of `insertvalue`s back from the aggregate, the value inserted at the same index is the value
  extracted (a number or another local); an index inserted elsewhere is passed over; anything else (`undef`, a call, a load) is not known. Only a scalar
  part, of one index, is found, as the pass finds only scalars.
- An overflow check with an identity operand: `add` of 0 (either side), `sub` of 0, `mul` by 1 (either side) is its other operand and no overflow; `mul`
  by 0 is 0 and no overflow, signed or not. Part 0 is that operand (a number or a local), part 1 is `false`.

Both are what `folding.cho` already does for numbers, extended to values; `opt.rewrite` writes the uses, and `dead.cho` removes the `insertvalue`s and checks
nothing uses. Folding is the same code for both machines, so x86-64's objects change too, without a line of `x64*.cho`. A `phi` of aggregates and an
aggregate in memory are untouched. In `mac` this leaves `mul_wide`'s four lines, one `adds` and `cset` for the carry, and the two `add`s.

**F2, the product of two words (`wide.cho`, new in the native backend, run by AArch64's generator only; *corrected when built*: by x86-64's too, section 8): P1.** After folding, for each `mul i128` both of
whose operands are `zext`s from 64 bits and every use of which is a `trunc` to 64 bits, or an `lshr` by 64 every use of which is such a `trunc`:

- the `mul` is made a `mul i64` of the two words (its record's type and operands rewritten; the low word of the product is that);
- each `lshr` by 64 is made the high word of the product, a new instruction of the table, `umulh i64`, of the two words (op 48, a number the reader never
  gives; `wide.op_umulh`);
- each `trunc` is replaced by the `mul` or the `umulh` it takes, as folding replaces a value by another (`opt.found`, `opt.rewrite`);
- the two `zext`s are then used by nothing, and dead code removes them.

It runs after `passes.before` and before `ranges.cho`: the intervals see a `mul i64`, which is exactly what it is, and know nothing of `umulh` (an
instruction they do not know is every value, `ranges.computed`), and dead code then removes the `zext`s. Every value is then 64 bits, so the allocator
gives each a register as it gives any `i64`. The generator writes the new instruction as `umulh xd, xa, xb` (`a64gen.binary`), and strength reduction
(`reduce.cho`, the generator's) is not asked of it, so a product by a power of two keeps its high word. A `mul i128` of any other shape (an operand that is
not a `zext` from 64 bits, a use that is not a `trunc` to 64 bits, an `lshr` by anything but 64) is left as it is, and written by the `wide` path as
before. With `--no-registers`, or with `--without fold` (the pass is a folding of an idiom, and runs only with folding), nothing changes.

**Why a pass on the table and not a pattern in the generator:** the generator writes one record at a time, and the registers are chosen before it: a
`trunc` written as `mul` of the `zext`s' operands would read two words whose intervals the allocator ended at the `zext`s. Rewriting the table before
the allocation makes the uses real uses.

**Why AArch64 only:** x86-64's generator is being changed by other work (the hardware ciphers) in the same files, and its multiplication is another
shape (`mul` of `rax` leaves the high word in `rdx`, one instruction for both words, `x64gen`'s `imul` of one operand). The table rewrite is the same for
it; what it needs is `x64gen.binary` writing op 48 as `mov rax, a; mul b; mov d, rdx`, and `x64fn` calling `wide.run` where `a64fn` does. Designed here,
not done (section 6). *Corrected when built:* the other work finished first, and the two hunks are small (section 8): done for x86-64 too.

**Constant time.** Neither change makes a branch or a memory access: F1 replaces values by values and removes instructions; F2 replaces a multiplication
by two (`mul`, `umulh`, whose time is the multiplier's, as before: the `wide` path already used `umulh` and `madd`), and loads and stores of slots whose
offsets are constants by nothing. The mark of 23.2 is not consulted, as no rewrite of 23.3 is added. `ct_trace` (23.5) is the judge.

**Expected** (not a measurement): `mac` on AArch64 from 56 to about 15 (the frame 6, `mul`, `umulh`, `adds`, `cset`, two `add`s, and the result
through its slot, 5); X25519 from 4.82 million to about 2.7 million, P-256's verification from 12.1 to about 6.8.

## 6. Not done, by design

- **P4, a pair in registers across a call.** A `ret` of an `insertvalue` chain that fills a two-word struct could put each part in `x0`, `x1`, and a
  call's `extractvalue`s take them from there, as the overflow check and its parts are written as one (18.4). Left for after F1 and F2 are measured.
  *Corrected when built:* F1 and F2 left the `ret` 8 of `mac`'s 19 instructions, so the `ret`'s half was done for AArch64 (F3, section 8); the call's
  half, and x86-64's `ret`, are not.
- **P5 and P7, the inliner.** A function whose size after `mem2reg` and folding is within the limit, or a call whose constant arguments fold the
  callee's branches and checks, is not copied, since the size is counted in the text before either. Counting after them is a change of what 21.7
  measured (the compiler's code and time, the kernel's image and frames) and needs that curve again; it is the largest item left for SHA-384 and ChaCha20.
- **P6, `adc`**: an `add` of the `zext` of the carry an `adds` just set, with nothing between that writes the flags.
- **A rotation**: `or` of a shift right and a shift left by `64 - n` as `ror`, which needs P7 first to see a constant. *Done* ([`native-backend.md`](native-backend.md) 33).
- ~~**x86-64's F2** (section 5); F1 applies to it already.~~ Done (section 8).

## 7. What will say it worked

- **The known answers** of each primitive, built natively with registers, with `--no-registers` and with `--inline 0`: the differential and command
  tests of curve25519, ECDSA, ECDH, ChaCha20, Poly1305 and SHA-384/512 (section 8 lists them as run).
- **The random differential** against clang (`tests/native/regalloc_random.sh`): its generator given the shapes F1 and F2 look for (a product of two words
  taken apart, a pair made and taken apart, an overflow check with an operand of 0), so the rewrites are reached by modules no person wrote.
- **A unit test for each rewrite** (`tests/native/wide_test.cho`), and each test shown able to fail by mutants of the code it holds.
- **`ct_trace`** passing (the X25519, P-256, Poly1305 sections reach every changed path) and its controls failing.
- **The bytes of everything else**: an object with no `mul i128`, no `extractvalue` of an `insertvalue` and no overflow check with an operand of 0 is the
  same bytes as at 3f48eb5; which objects change, and why, is counted.
- **The counts of section 1 again, and `measure-gap.sh --only tls`** before and after, on both machines.

## 8. What was built

- **F1** (`compiler/native/folding.cho`, shared): `identity_part` and `inserted`, as section 5 says. A part that is a local is found as that local
  (`opt.found`), so `opt.rewrite` writes the uses and dead code removes the check or the chain when nothing else uses it.
- **F2** ([`compiler/native/wide.cho`](../compiler/native/wide.cho), new, 188 lines): `wide.run(m, s, func)`, called by `a64fn.attempt` and by
  `x64fn` right after `passes.before`, when folding is on. Besides the record, it writes the new type of the local into the function's names
  (`names + 3 + 4 * id + 2`), which the allocator (`regalloc.class_of`) and the frame read: without it the two words were made but kept in slots (found
  when built; the mutant W4 of section 9 is that). AArch64 writes op 48 as `umulh` (`a64gen.lower`); x86-64 as `mov rax, a; mov rcx, b; mul rcx;
  mov rax, rdx` (`x64gen.lower`).
- **F3, a pair returned in `x0` and `x1`** (`compiler/native/a64fn.cho`, AArch64 only): a `ret` of a struct of two words (`i64` or a pointer each) made by
  the two `insertvalue`s right before it, the first into `undef` or `poison`, one for each part, puts the parts in `x0` and `x1` from wherever they are
  (through `x9` when each is in the other's register), and the two `insertvalue`s write nothing. "Right before" is the condition that keeps it right: the
  allocator ended the parts' intervals at the `insertvalue`s, and nothing that is given a register is made between them and the `ret` (the two results are
  aggregates); with an instruction between, the pair goes through its slot as before (a unit test, and the mutant R3). Only with folding on.
- **The x86-64 hunks**, against the other work's files (merged before this): `x64fn.cho` +6 lines after `cleaned = passes.before(...)` and two imports
  (`selfhost.opt`, `selfhost.wide`); `x64gen.cho` +8 lines in `lower` after the `binary_fp` branch, and one import (`selfhost.wide`). No other x86-64 file.
- **Tests**: `tests/native/wide_test.cho` (`native_wide`, 7 tests); `tests/native/regalloc_random.py` with `WIDE=1` (or `WIDE=x64`: x86-64's generator
  refuses an `lshr i128` by less than 64, which AArch64's writes) makes some `i64`s by the four shapes (a product taken apart, with an `lshr` by 63
  sometimes; overflow checks of each of the six kinds chained with 0, 1 or a value; a pair made and taken apart; a call of a `@mac` that returns its
  pair); without it every seed's module is what it was (compared byte for byte). `scripts/native_wide_mutants.py` breaks the code 20 ways.
- `wide.cho` is added to `compiler/cancho.files` and to every list of the native files the tests build.

## 9. What was measured

On the machine of section 1, at the commit of section 8 (`a65b893`), with the compiler stamped by `scripts/build-standalone.sh` from it.

**Instructions one call executes** (`scripts/count_prims.py`; AArch64 under `qemu-aarch64`):

| one call of | AArch64: LLVM | native before | native after | ratio before → after | x86-64: LLVM | native before | native after | ratio before → after |
|---|---|---|---|---|---|---|---|---|
| X25519 shared secret | 521,298 | 4,816,468 | **2,459,113** | 9.2 → **4.7** | 694,512 | 9,829,478 | **5,652,717** | 14.2 → **8.1** |
| ECDSA P-256 verify | 1,661,073 | 12,091,939 | **6,694,327** | 7.3 → **4.0** | 2,136,527 | 23,984,303 | **14,601,716** | 11.2 → **6.8** |
| SHA-384, 16 KiB | 659,180 | 7,678,429 | 7,678,429 | 11.6 | 824,475 | 11,896,512 | 11,896,512 | 14.4 |
| ChaCha20-Poly1305 seal, 16 KiB | 1,699,354 | 7,429,829 | **7,011,212** | 4.4 → **4.1** | 1,630,985 | 12,600,446 | **11,856,669** | 7.7 → **7.3** |
| of which Poly1305's `mac` | (inlined) | 517,104 | **129,276** | | (inlined) | 1,145,016 | **470,934** | |
| one call of `mac` itself | 4 | 56 | **14** | | 4 | 124 | **51** | |

On AArch64 `mac` is now `stp`, `mov x29`, `sub sp`, `mul`, `umulh`, `adds`, `cset`, two `add`s, `mov x0`, `mov x1`, `mov sp`, `ldp`, `ret`: the frame and
the call are what is left of 14 against clang's 4 inlined. On x86-64 the product is `imul` and `mul` and the carry `add`, `setb`, but the pair is still
returned through its slot (18 instructions) and the frame saves four registers (14): section 10. SHA-384 is the same count to the instruction, as
section 3.3 predicted: its time is calls of rotations, which none of this touches.

The constant-time trace (`tests/native/ct_trace.py`, the interpreter's count of the sections' instructions, AArch64's code with every pass; 3f48eb5 →
this): `x25519.scalarmult` 6,758,381 → 4,401,026; `p256_pt.base_multiply` 6,068,982 → 4,243,546; `point_multiply` 23,330,807 → 15,818,651; P-384's
`ecdh.public_key` 83,691,564 → 58,276,170; `bigmod` 5,239 → 3,631; `chacha20.poly1305` 7,590 → 5,949; `canon_p`, `canon_n` 933 → 913; the three `cswap`
sections unchanged. Every section the same for four secrets, and the answers of the four secrets the same as at 3f48eb5.

**Time** (`scripts/measure-gap.sh --only tls --rounds 3`, each cell the median of three rounds; AArch64 under `qemu-aarch64`, both backends' programs in
the same emulator):

Each cell is native over LLVM, before (3f48eb5, 2026-11-30 17:52 to 18:06 UTC, the load 4 to 6) and after (`a65b893`, 19:33 to 19:47 UTC, the load about 1);
the nanoseconds a call are in the two runs' logs (`--work`), each operation's line `row: tls ...`. The checksums are what they were (LLVM's, and
natively 28 less on x86-64, whose native build has no hardware table, as before).

| operation | AArch64 (qemu) before | after | x86-64 before | after |
|---|---|---|---|---|
| X25519 public key | 10.27 | **7.96** | 11.36 | **7.28** |
| X25519 shared secret | 10.77 | **8.42** | 11.77 | **6.99** |
| P-256 public key | 9.92 | **7.90** | 11.32 | **8.37** |
| P-256 shared secret | 8.77 | **6.76** | 11.55 | **7.61** |
| ECDSA P-256 verify | 9.99 | **8.21** | 11.45 | **7.45** |
| the same against the key's table | 10.46 | **8.64** | 11.53 | **7.42** |
| SHA-384, 64 B / 1 KiB / 16 KiB | 17.11 / 24.54 / 24.09 | 16.34 / 23.34 / 24.42 | 15.05 / 16.70 / 16.89 | 14.91 / 17.62 / 16.87 |
| ChaCha20-Poly1305 seal, 64 B / 1 KiB / 16 KiB | 4.17 / 4.26 / 3.98 | **3.62 / 3.62 / 3.71** | 8.95 / 8.21 / 8.00 | **8.08 / 7.58 / 7.79** |
| ChaCha20-Poly1305 open, the same | 4.25 / 4.35 / 4.25 | **3.77 / 3.81 / 3.82** | 8.75 / 7.71 / 8.53 | **8.46 / 7.70 / 8.14** |
| HKDF-Expand-Label over SHA-384 | 16.57 | 17.14 | 16.00 | 15.57 |
| **the 16 in software, geometric mean** | 8.62 (3.98 to 24.54) | **7.54** (3.62 to 24.42) | 11.10 (7.71 to 16.89) | **9.30** (6.99 to 17.62) |
| ECDSA signing (3 operations, with HMAC-SHA-256) | 9.27 | **7.80** | 11.64 | **8.24** |
| the 16 with the processor's AES and SHA-256 where a build has them (not this work's) | 2.27 | 2.37 | 87.78 | 88.54 |

**Time moved less than the count.** X25519 on x86-64, run on the machine, went from 11.8 to 7.0 times LLVM's time where its instructions went from 14.2 to
8.1 times; under qemu from 10.8 to 8.4 where its instructions went from 9.2 to 4.7. What was taken out is mostly loads and stores of slots that a cache
and qemu's translation both make cheap, and what is left (the calls, the `mul`/`umulh` pairs, which qemu runs as helper functions) is what costs; so on
AArch64 the instruction count overstates the gain, and only an AArch64 machine would say by how much. SHA-384 and HKDF over it are within the noise, as
expected (section 3.3).

**Correctness.**

| what | result |
|---|---|
| The known answers: `tests/commands/x25519.cho` (RFC 7748, Wycheproof X25519 and Ed25519), `ecdh`, `ecdsa`, `ecdsa_sign`, `p256`, `aead` (RFC 8439 and Wycheproof ChaCha20-Poly1305), `kdf` (the CAVP files of SHA-384 and SHA-512, HKDF), every program they build made natively, for each machine with registers (the default), `--no-registers` and `--inline 0`: 42 runs, the AArch64 programs under `qemu-aarch64` | **all `ok`**, one at a time (run side by side they share a driver's fixed name under `/tmp`, and two failed that way; alone each passes) |
| The unit suites: `native_wide` 7, and the 16 other `native_*` of `tests/cancho-tests.txt` | all pass |
| The random differential, AArch64 (`tests/native/regalloc_random.sh`, `CLEAN=1`, `INLINE=` at 64): 100 modules of 50 functions with `WIDE=1`, 40 without, 40 of `share_random.py` | **the same seven ways**, but seed 59 of `WIDE=1`, which the generator refuses with the clean-ups: an overflow check whose flag nothing uses, written alone. **It refuses that at 3f48eb5 too**, on both machines (a module of eleven lines shows it); it is not this change's, and is left as a task. *Since* (#931, `native-backend.md` 22.4): the flag was used, and the clean-ups folded its last use away; the check is now written with its value alone, and seed 59 is the same as clang's on both machines |
| The same on x86-64 (`tests/native/x64_random.sh`, `INLINE=` at 64): 100 modules with `WIDE=x64`, 40 without | the same, but seed 59 again, the same refusal |
| `ct_trace` (`tests/commands/ct_trace.sh`) and P-384 by hand | its expected output: every marked function the same for four secrets, the two planted controls seen; P-384 the same for four secrets |
| Stage `native` of the gate on x86-64 (`scripts/gate.sh --only native`, the stamped compiler) | **passes** (4 min 21 s): the 149 programs, the `cancho test` runs and the 30 command tests, built natively |

**The mutants** (`python3 scripts/native_wide_mutants.py CANCHO WORK`): **19 of 20 killed**. Each is judged by `native_wide` and by eight modules of the
random differential (`WIDE=1`, `CLEAN=1`; an x86-64 mutant by `x64_random.sh` with `WIDE=x64`):

| mutant | unit tests failing | random modules differing (of 8) |
|---|---|---|
| F1 `0 - x` taken for an identity | 1 | 1 |
| F2 `x + 1` taken for one | 1 | 0 |
| F3 the flag of an identity set | 1 | 8 |
| F4 `x * 0` taken for `x` | 1 | 0 |
| F5 any index taken for the one extracted | 1 | 2 |
| F6 the chain walked through the value, not the aggregate | 1 | 0 |
| W1 an `lshr` by 63 taken for the high word | 0 | 2 |
| W2 any use of the product allowed | 1 | 3 |
| W3 a `zext` from fewer than 64 bits taken | 1 | 0 |
| W4 the local's type in the names not changed (the words kept in slots) | 1 | 0 |
| W5 a `trunc` not replaced | 1 | 7 |
| W6 the low word made of one operand twice | 0 | 6 |
| G1 `smulh` for `umulh` | 1 | 5 |
| R1 the two parts moved in one order always | 1 | 0 |
| R2 the `insertvalue`s skipped and the `ret` written as before | 1 | 3 |
| R3 a chain with an instruction between taken | 1 (once the test counted the `ret`'s loads: it first lived, as section 8 says) | 0 |
| R4 the first `insertvalue` not of `undef` | 1 | 0 |
| X1 x86-64: `imul` of one operand (signed) for `mul` | 1 | 6 |
| X2 x86-64: the low word for the high | 0 | 6 |
| R5 a part put twice | **lived**: equivalent. A chain that puts one part twice leaves the other part 0, and a pair with a part 0 is refused by the condition after it | |

**Which objects changed** (`--backend native --emit obj` of the 150 single files of `tests/accept` and `examples` that build, for `linux-aarch64` and for
`linux`, by the compiler of 3f48eb5 and by this one; two are refused by both): **on x86-64 37 of 150 differ, on AArch64 49 of 150**; the rest are the same
bytes. x86-64's change is F1 (one of the 37 has a `mul i128` too): a function where a pair is taken apart right after it is made (the front end's tuples)
or an overflow check has an identity operand. AArch64's twelve more are F3, a function that returns a pair. `--no-registers` changes nothing (none of
the three runs without the clean-ups).

**The gate**, with the compiler stamped at `a65b893` (`scripts/build-standalone.sh`): stage `native` passes (above); `scripts/gate.sh --skip native
--jobs 3 --keep-going` (33 minutes, beside other work): `fmt`, `files`, `links`, `seed`, `walk` pass, and `reject` (run again alone, since the stage
before it failed); of stage `tests` every test passes but seven: the three that fail in this container on `main` too (`cli_origin`, `cli_vcs_lock`: no
origin for git; `conn_peer_sock`: no IPv6), and four this change made wrong and corrected (each then run again alone and passing): `bootstrap` and
`duplication`, whose transcripts count the files (160 in the command line's closure, 365 walked, with `wide.cho`; its place in `compiler/cancho.files`
is the closure's order), and `native_x64gen` and `native_macho`, which keep the objects of `tests/native/gen/tricky.ll` with registers and the clean-ups
as bytes: folding takes a pair apart there now, so x86-64's object is 5,473 bytes of code where it was 5,555 (linked and run again by the test, printing
`tricky.run`), and the Mach-O object changed the same way (its AArch64 code, written as ELF and run under `qemu-aarch64`, prints what clang's build
prints). Both kept files are written again; [`native-x64.md`](native-x64.md) 14.3 is corrected in place. **The self-build with the native backend on
x86-64** (`build-standalone.sh --backend native`) is a fixed point (stage 3 is stage 2, 1 min 53 s), and the natively built compiler writes the bench's
objects for both machines byte for byte as the clang-built one does.

## 10. Not done

- **The call's half of a pair** (P4): after `bl`, `x0` and `x1` are stored to the result's slot and the `extractvalue`s load them (5 instructions a call
  of `mac`); and **x86-64's `ret` of a pair** (18 of its 51). Both are the generator's, as F3 is.
- **The inliner** (P5, P7): the largest item left. `mac` is 14 instructions and a call; SHA-384 (11.6 times) and ChaCha20 are calls of rotations.
  Section 3.2's measurement says what copying alone buys; with F1 to F3 the copy of `mac` is about six instructions, so a size counted after `mem2reg`
  and folding, or a bonus for a call with constant arguments, is what would close them. It changes what 21.7 measured and needs its curve again.
  *Done* ([`native-backend.md`](native-backend.md) 21.9 and 21.10): a leaf is counted by what its copy leaves, with the parameters every call gives a
  number; `mac`, the rotations and their callees are copied at the default limit. In instructions on AArch64, SHA-384 went from 11.6 to 5.1 times
  LLVM's, X25519 from 4.7 to 3.3, the seal from 4.1 to 3.4, P-256 verify from 4.0 to 3.1; the curve was measured again.
- **P6, `adc`**, and a rotation as `ror` (now the copies' shift, mask, shift and `or`: `native-backend.md` 21.11). *The rotation done*
  ([`native-backend.md`](native-backend.md) 33): SHA-384's 64-bit ones are one `ror`; ChaCha20's 32-bit ones are not rotations the text proves (3.3).
- **The frame of a leaf**: `mac`'s `stp`, `mov`, `sub`, `mov sp`, `ldp` (5 of 14) are for a function that calls nothing and keeps nothing.
- **An overflow check written alone** with its flag unused is refused by both generators with the clean-ups on (section 9); found by the new shapes of
  the random differential, present at 3f48eb5.
- An AArch64 machine and the board: every AArch64 number here is QEMU's.
