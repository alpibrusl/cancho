# The second processor: x86-64 (N14)

> **Status: `--backend native` builds programs for Linux on x86-64, with registers and the clean-ups of N9 to N11 (and every value in memory with
> `--no-registers`); the compiler builds itself with it to a fixed point** (epic #840, task N14, issue #855). Steps 1 to 5 of the issue: the encoder
> (sections 1 to 8), the code generator with the System V convention and the relocations of x86-64 (sections 10 and 11), stage `native` of the gate
> and the self-build on linux-x86_64 (section 12), and the list of what decision D2 got wrong (section 9); then the passes made any processor's and
> x86-64's registers and clean-ups (sections 9 and 14). Every number below was produced by the command next to it on linux-x86_64 with clang and
> `llvm-mc` 18.1.3, at the commit that adds the section it is in, unless it says otherwise. It is section 25 of
> [`native-backend.md`](native-backend.md), kept apart because that document is long.

The task is the test of decision D2 of [`native-backend.md`](native-backend.md) section 2: *a target is a table of encodings, a calling
convention and a list of system instructions, and nothing above selection names a processor*. This first step is the table of encodings,
built as N2 built AArch64's (section 11 there): one function a form, pure, held to another implementation's bytes, and a suite that needs no
assembler. What D2 got wrong is listed at the end of the task, in section 7 here; the encoder alone already shows the first item.

---

## 1. Where it starts

`llvm-objdump -d` of the compiler itself, as clang `-O2` builds it for linux-x86_64 (`scripts/build-standalone.sh`, the stamped
`cancho`), every instruction counted by its mnemonic and by the kinds of its operands (register, immediate of 8 or 32 or 64 bits, memory,
memory relative to `rip`, a distance):

| what | count |
|---|---|
| instructions | 630,517 |
| mnemonics (with their size suffix: `movq` and `movl` are two) | 168 |
| mnemonic and kinds of operands (`movq r,m` and `movq m,r` are two) | 307 |
| the first 10 mnemonics | 75 % of the instructions: `movq cmpq ud2 addq jo movl callq pushq jne jae` |
| the first 29 | 93 % |
| what the form table of section 3 encodes, by mnemonic | **97.89 %** |

What it leaves, all of it: `nopw`/`nopl` (10,663: padding to align a loop or a function, which a backend may choose not to do); the
vector instructions LLVM chose for copies and comparisons of bytes (`movups movdqu movdqa pxor pand paddq psrlq por shufps packuswb
punpck* pshufd pcmpeqb`, 2,170); `bt` and `bts` (292, a bit test LLVM prefers to `shr` and `test`); `bswap` (3), `endbr64` (5). None is
something the module asks for that has no other instruction.

The compiler does almost no floating point, so the same was counted for three programs that do (`tests/accept/math_floats.cho`, `f32.cho`,
`linalg_hand_checked.cho`, objects built by the same compiler): 19,535 instructions, 146 mnemonics, **95.01 % encoded by the table**. The rest
is again padding and LLVM's vectorisation (`mulpd addpd unpcklpd movupd`), and `cmpeqsd cmpltsd`, a compare that leaves a mask, which
selection does not need: the native backend selects with a branch or with `cmov` after `ucomisd`.

So the table is the instructions of section 3.2 of `native-backend.md` (the subset the compiler writes) as LLVM itself lowers them on x86-64,
and nothing of SSE beyond scalar arithmetic, conversions, the compare and the bitwise operations that make `fneg` and `fabs`.

---

## 2. Decisions

| | decision | why | what would overturn it |
|---|---|---|---|
| **X1** | **One function a form; the operands are numbers; the answer is the instruction's bytes**, written into the caller's slice at an index, and the function answers how many it wrote, or -1 with nothing written for an operand that does not fit or a slice with no room | AArch64's encoder answers a word, and a word is all an instruction is there. Here an instruction is 1 to 15 bytes, more than an `int` holds (`movabs` is 10), so the bytes go where the caller keeps its code. Writing nothing on a refusal means a caller never has half an instruction | A caller that wants the length before it writes (a branch that is laid out before its target is known). It can encode into scratch bytes; if that turns out to be most calls, a length function is added beside each form |
| **X2** | **The encoder chooses the shortest encoding of the instruction it is asked for, and the choice is LLVM's**: an 8-bit immediate when the value fits one, the short form of `rax`, `d1` for a shift by one, no displacement or an 8-bit one when the address allows it, a SIB byte only when the address needs one, a REX prefix only when a bit of it is set or a byte register is `spl bpl sil dil` | The vectors are LLVM's bytes (section 4): an encoder that chose otherwise would be right and fail them, and a test that cannot tell a right choice from a wrong one would hold nothing. LLVM's choices are also the shortest in every case of the table | A choice LLVM makes that is not the shortest: there is none in the table |
| **X3** | **Which instruction is selection's**: `movl` (which clears the high half), `movq` with 32 bits that are extended, `movabs`; a jump of 8 bits or of 32 when the caller asks for 32; `add $1` or `inc`. The encoder never turns one instruction into another | Each of those is a different instruction with a different meaning or length, and which one is right depends on what selection knows (that the value is not negative, that a branch will be patched). The encoder decides only how an instruction is spelled | Nothing: it is where the line is drawn |
| **X4** | **The high byte registers (`ah ch dh bh`) are not encoded.** A byte register 4 to 7 is `spl bpl sil dil`, with REX | A REX prefix makes 4 to 7 mean `spl..dil`; without one they are `ah..bh`, and an instruction cannot have both. The module never needs `ah`: a backend that wants bits 8 to 15 shifts | A use of `ah`; none in the census above |
| **X5** | **A distance is counted in bytes from the start of the instruction**, as the generator knows it (where the target is, less where this instruction begins); the encoder takes off its own length | The encoder knows its length and the caller does not until it has chosen; AArch64 counts from the instruction too | Nothing |

---

## 3. The forms

The sections are those of the Intel 64 and IA-32 Architectures Software Developer's Manual, volume 2 (instruction set reference), and
chapter 2 there for the encoding itself (2.1 the format, 2.2.1 REX). A general register is its number in the encoding, `rax rcx rdx rbx rsp
rbp rsi rdi` 0 to 7 and `r8`..`r15` 8 to 15; `xmm0`..`xmm15` are 0 to 15. `w` is the width in bytes, 1, 2, 4 or 8. A condition is the
four bits of the manual's `cc` (`o no b ae e ne be a s ns p np l ge le g`, 0 to 15).

**A memory operand** is a `Mem`: a base (a register, -1 for none, or 16 for `rip`), an index (a register other than `rsp`, or -1), a
scale (1, 2, 4 or 8; 1 with no index) and a displacement of 32 bits with its sign. The cases that cost every encoder a mistake are the
manual's table 2-2 and 2-3, and each has its own vectors:

| address | how it is encoded |
|---|---|
| a base, no index, base not `rsp r12 rbp r13` | `mod` 00, 01 or 10 by the displacement (none, 8 bits, 32 bits), `rm` the base |
| base `rsp` or `r12`, no index | the same, with a SIB byte (`index` 100: none, `base` 100), since `rm` 100 means "a SIB follows" |
| base `rbp` or `r13`, displacement 0 | `mod` 01 and a displacement of 0 in 8 bits, since `mod` 00 with `rm` 101 means `rip` |
| base and index | `rm` 100 and a SIB byte; `r12` may be an index (REX.X with 100), `rsp` may not |
| an index and no base | SIB with base 101 and `mod` 00: a displacement of 32 bits always |
| no base and no index | SIB with index 100 and base 101: the address is the displacement, extended (not `rip`-relative) |
| `rip` | `mod` 00, `rm` 101 and 32 bits, from the end of the instruction; no index |

**The prefixes** are written in the order LLVM writes them: `66` (16-bit operand, or mandatory for SSE's `pd` forms), then `f0` (lock),
`f2` or `f3` (mandatory for the scalar forms, `tzcnt lzcnt popcnt`, `pause`), then REX, then the opcode.

| form | instructions | manual |
|---|---|---|
| `alu_rr`, `alu_rm`, `alu_mr`, `alu_ri`, `alu_mi` | `add or adc sbb and sub xor cmp` (`op` 0 to 7, the manual's `/digit`): register and register, register and memory each way, register or memory and an immediate | ADD and the seven others; opcodes `00`..`3d`, `80 81 83` |
| `tst_rr`, `tst_ri` | `test` of two registers, of a register and an immediate (not `test_rr`: a function whose name begins `test_` is a test to `cancho test`) | TEST: `84 85 a8 a9 f6 f7` |
| `mov_rr`, `mov_rm`, `mov_mr`, `mov_ri`, `mov_mi`, `movabs` | `mov` between registers, a load, a store, an immediate of the width (`b0+r b8+r`; `c7` extended from 32 bits for `w` 8), into memory, and `movabs` of 64 bits | MOV: `88 89 8a 8b b0 b8 c6 c7` |
| `extend_rr`, `extend_rm` | `movzx movsx` from 8 or 16 bits to 16, 32 or 64, and `movsxd` from 32 to 64 | MOVZX, MOVSX, MOVSXD: `0f b6 b7 be bf`, `63` |
| `lea` | of 32 or 64 bits | LEA: `8d` |
| `imul_rr`, `imul_rm`, `imul_rri` | `imul` of two operands, and of three with an immediate | IMUL: `0f af`, `6b 69` |
| `unary_r`, `unary_m` | `inc dec not neg mul imul div idiv` (`op` 0 to 7) of a register or memory: `mul`, `div` and their signed twins are the forms that use `rax` and `rdx` | INC, DEC (`fe ff /0 /1`), NOT, NEG, MUL, IMUL, DIV, IDIV (`f6 f7 /2`..`/7`) |
| `shift_ri`, `shift_rc` | `rol ror rcl rcr shl shr sar` (`op` 0 to 5 and 7) by a constant, or by `cl` | SAL/SAR/SHL/SHR, RCL/RCR/ROL/ROR: `c0 c1 d0 d1 d2 d3` |
| `sign_ax` | `cbw cwde cdqe` (`kind` 0), `cwd cdq cqo` (1): the sign of `rax` into itself or into `rdx`, before a division | CBW/CWDE/CDQE, CWD/CDQ/CQO: `98 99` |
| `setcc`, `cmov_rr`, `cmov_rm` | the condition into a byte register; a move if it holds, of 16, 32 or 64 bits | SETcc `0f 90+cc`, CMOVcc `0f 40+cc` |
| `jcc`, `jmp`, `call` | a conditional jump, a jump, a call, by a distance: 8 bits or 32, the shortest unless `long` asks for 32; a call is always 32 | Jcc `70+cc`, `0f 80+cc`; JMP `eb e9`; CALL `e8` |
| `branch_r`, `branch_m` | `jmp` and `call` through a register or memory | JMP, CALL: `ff /4 /2` |
| `stack` | `push` and `pop` of a register | PUSH, POP: `50+r 58+r` |
| `plain` | `ret ud2 int3 nop mfence leave pause` (0 to 6) | each by name |
| `atomic` | `xchg` (which locks itself), `lock xadd`, `lock cmpxchg` of a register and memory: `atomicrmw` and `cmpxchg` | XCHG `86 87`, XADD `0f c0 c1`, CMPXCHG `0f b0 b1` |
| `bit_count` | `bsf bsr tzcnt lzcnt popcnt` (0 to 4) of 16, 32 or 64 bits: `llvm.cttz`, `ctlz`, `ctpop` | BSF, BSR, TZCNT, LZCNT, POPCNT |
| `sse_rr`, `sse_rm`, `sse_store` | `add mul sub div sqrt min max mov` of `sd` or `ss`, and `cvtsd2ss cvtss2sd` (`op` 8), between registers or from memory; `movsd`/`movss` to memory | ADDSD and the others: `f2`/`f3 0f 58 59 5c 5e 51 5d 5f 10 5a`, `0f 11` |
| `sse_compare`, `sse_cmp` | `ucomisd ucomiss comisd comiss`, which set the flags; `cmpsd cmpss` with a predicate, which leave a mask | UCOMISD, COMISD: `0f 2e 2f`; CMPSD `0f c2 ib` |
| `sse_logic` | `and andn or xor` of `pd` or `ps`, and `movapd`/`movaps` (a move of a whole register): `fneg` and `fabs` are a `xor` and an `and` with a constant | ANDPD and the others: `0f 54 55 56 57 28` |
| `cvt_from_int`, `cvtt_to_int` | `cvtsi2sd cvtsi2ss` from 32 or 64 bits; `cvttsd2si cvttss2si`, truncating, to 32 or 64 | CVTSI2SD, CVTTSD2SI: `0f 2a 2c` |
| `movq_xr` | `movd`/`movq` between a general register and an `xmm` (`bitcast`) | MOVD/MOVQ: `66 0f 6e 7e` |

That is 45 forms. Left out, each with the reason: the vector instructions (the census's 2,170, which the module does not ask for: the
generator copies with general registers, as on AArch64); `bt bts bswap` (the module has no `llvm.bswap` outside the hardware ciphers, and a
bit test is a shift and a `test`); the system instructions (`hlt`, `cli`, `in`/`out`, the control registers: not in the task); `shld shrd`
(an `i128` shift by a number that is not a constant is refused by the generator on AArch64 already; if x86-64 wants it, it is one form). *Since:*
[`native-ciphers.md`](native-ciphers.md) section 13 adds `bswap`, `shld`/`shrd` by a constant and the SSE forms of the hardware ciphers, in `x64simd.cho`.
Selection, step 2, may find a form missing: it is added here, with its vectors, before it is used.

---

## 4. Held to another implementation

`tests/native/x64_vectors.py` writes each form's operands as AT&T assembly and has `llvm-mc -triple x86_64 -show-encoding` say its bytes;
a jump or a call by a distance is assembled into an object instead (`-show-encoding` leaves a jump to a label as a fixup), and its bytes
are read back with `llvm-objdump -d`, one instruction a line in the order written. The script knows how an instruction is written, LLVM
knows what it is, and neither is the encoder. The choices come from a generator of the script's own (not Python's, whose sequence is a
property of the version), so the file is the same on every machine. A line of `tests/native/x64.vectors` is the form, its operands in the
order of the function's parameters (a memory operand as its four numbers), the bytes in hexadecimal, then ` ; ` and the assembly.

Beside the random choices (150 a form), four sets are complete, because they are where an encoder of x86-64 goes wrong:

- **every base** (none, the sixteen registers, `rip`) **with every index** (none and the fifteen that may be one; `rip` with none), at displacements 0, 1,
  -1, 127, -128, 128, -129, the largest and the least of 32 bits, through `mov_rm` of 64 bits, the register cycling through all sixteen;
- **every pair of registers at every width**, through `alu_rr` (the operation cycling), so each REX bit and each byte register is met;
- **every pair of `xmm` registers**, through `sse_rr`;
- **every condition into every byte register**, through `setcc`.

`tests/native/x64_check.cho` reads the file and calls the form; it needs no assembler, and the gate runs it
(`tests/commands/native_x64.sh`). `tests/native/x64_test.cho` (the `native_x64` line of `tests/cancho-tests.txt`) is what needs no vector:
operands out of range refused, a slice with no room refused with nothing written, a few instructions known by heart, and a million tuples
of operands for each form of every size and sign, none of which reaches a trap.

---

## 5. The interface D2 gets

What the generator will call, and all of it: `x64.mem(base, index, scale, disp)` (and `x64.based(base, disp)`, `x64.rip_relative(disp)` for
the common ones) makes a `Mem`; every form is `x64.NAME(code, at, operands...)` with `code: &!c [byte]`, answering the number of bytes it wrote
at `at` or -1. The names of the registers that have a role (`rax`, `rcx` for a shift, `rdx` for a division, `rsp`, `rbp`) are functions, so
that selection names no number. The encoder has no state and knows nothing of a program, as `a64.cho` does not.

---

## 6. What was measured

`compiler/native/x64.cho` is 814 lines, one file. `python3 tests/native/x64_vectors.py` writes **10,630 vectors for the 45 forms** (55,549 bytes
of instructions): 150 random choices a form (seven lines for `plain`), the twelve jumps and calls at the edges of their two lengths, and the
four complete sets of section 4 (2,457 addresses, 1,024 pairs of general registers, 256 of `xmm`, 256 `setcc`).

| what | result |
|---|---|
| The 10,630 vectors | every one is the bytes the encoder writes, no more and no fewer, the first time it was run |
| The check itself | one byte of one vector changed, and one byte taken off the end of another, are each said, with the line (`tests/commands/native_x64.sh`) |
| 56 calls with an operand out of range (a register 16, `rsp` as an index, a scale of 3, an immediate a bit too wide at each width, a shift by the width, a distance past 32 bits) | each refused |
| An instruction that does not fit where it is asked for, at either end of the slice | refused, and not one byte of the slice changed; one that just fits is written |
| A million tuples of operands for each of the 45 forms, of every size and sign, at an index from 0 to 15 of 24 bytes (45 million calls, 6.5 s) | each answer is 1 to 15 bytes inside the slice, or a refusal; none traps |
| **The encoder broken 33 ways** (below) | **all 33 caught by the vectors** |

The mutants, each one change to `x64.cho`, the check rebuilt and run against the file, with how many vectors then fail: REX.B of a register
dropped (2,419); REX.R of a register (1,753) and of memory (2,054); REX.X (1,621), and REX.X of an index with no base alone (217); REX.W of
`movabs` (150); `rbp` and `r13` given `mod` 00 at a displacement of 0 (75), and `r13` alone forgotten (38); no SIB for `rsp` and `r12` (76), and
for `r12` alone (40); a displacement of -128 not taken as 8 bits (268); a scale of 8 written as 4 (884); the ModRM of `rip` (282); the SIB of an
address with no base and no index (297); the form of 8 bits never chosen (33), and chosen for bytes too, where there is none (47); the short
form of `rax` never chosen (40); an immediate not read with its sign at its width (25); an immediate of 64 bits written in 8 bytes (137); a
shift by one not `d1` (29); `spl`..`dil` without REX (284), and REX for `bl` too (40); `66` after the other prefix (55); a
short jump's reach counted from its start (4); a long `jmp` of 6 bytes (88); `f2` and `f3` swapped (1,156); the direction of `movd`/`movq`
(150); `tzcnt` without `f3` (26); 16-bit `alu_rr` without `66` (284); `movsx`'s opcode for `movzx` (118); `cmov`'s two registers swapped (140);
a call through a register written as a jump (70); `lock` missing on `cmpxchg` (104). One first attempt, "REX for every byte register from 4",
changed no byte at all: from 8 on a register has REX already, so it was an equivalent mutant, and `bl` was put in its place.

`python3 tests/native/x64_vectors.py --check` regenerates the file and compares: unchanged, on linux-x86_64 with `llvm-mc` 18.1.3.

---

## 7. What D2 got wrong: the first entry

The measure of D2 is the list of what changed in the processor-independent part to make room for x86-64 (the issue's step 6). Step 1
changed nothing in it, but it shows the first entry, which step 2 will have to make:

1. **The code is words.** `llout.cho` keeps a function's code as 32-bit words (`out.emit`), its relocations name a word, and the object
   writer counts the text in words. x86-64's instructions are bytes, so the place that holds the code, and the offsets of a relocation and
   of a function, have to be counted in bytes for both processors (AArch64's words are then four bytes each, which changes none of them).
   That is a change to the processor-independent part, not a special case: it is recorded here before it is made. *Corrected at step 2:*
   the offsets are not counted in bytes; a cell of the code is a unit the target sets (four bytes for AArch64, one for x86-64), and the
   object writer multiplies by it, so that AArch64's code and every offset in it stay as they were (section 9).

Steps 2 to 4 add to the list: section 9.

---

## 8. Not done

- ~~**Nothing calls the encoder.**~~ The code generator does (section 10), through `x64emit.cho`, and it is in `compiler/cancho.files`.
- ~~**A distance or an address a linker fills in.**~~ Section 11: the generator only asks for a relocation where the field is the last four
  bytes of the instruction (`lea` and `mov` relative to `rip`, `call`), so the cell of the field is where the instruction ends, less four.
- **The vectors were made on linux-x86_64 only**, with `llvm-mc` 18.1.3; `python3 tests/native/x64_vectors.py --check` is the command elsewhere.
- **The forms the census leaves** (section 3, the end): vectors, `bt`, `bswap`, `shld`/`shrd`, the system instructions.

---

## 9. What D2 got wrong: the list

The issue's step 6: what changed in the processor-independent part of the native backend to make room for x86-64. Each entry is a change
made, with the files, and each left AArch64's code as it was: the objects of the 150 programs of `tests/accept` and `examples` that build
alone (`--backend native --host linux-aarch64 --emit obj`), the compiler's own object with registers and with `--no-registers`, and
cancho-os's `kernel8.img`, each the same bytes (`md5sum`) before and after the change, built from the same sources.

1. **A cell of the code is a unit the target says** (section 7, corrected). `llout.cho` gains two cells of its header, `h_unit` (bytes a
   cell holds: 4 by default, 1 for x86-64) and `h_machine` (0 AArch64, 1 x86-64), `emit_bytes` (an instruction of bytes, a cell each) and
   `for_x64`; `elf.cho` multiplies every offset of a function and a relocation by the unit, writes each cell as that many bytes, and names
   the machine (62) and its relocations (`R_X86_64_PC32`, `PLT32`, `GOTPCREL`, and `R_X86_64_64` for an address in the data, through
   `value_for`, which takes the kind; `value` keeps AArch64's for the image writer).
2. **What a type is to a code generator, and what a constant comes to, were in the AArch64 frame file.** `word_size`, `int_bits`,
   `float_kind`, `is_wide`, `is_aggregate`, `defined_here`, `constant` (and its `Address`) and `hex` move from `a64frame.cho` to
   `llvalue.cho`; `a64frame.cho` keeps each name as a call of the moved one, so no other AArch64 file changes, but `a64gen.cho`, which
   builds an `Address` itself, names it `lv.Address` (three lines and an import). `elf.cho`, which is no processor's, no longer imports
   `a64frame.cho`. Then two more that x86-64's generator needed and the duplication walk refuses to see twice: `block_of` (the record of a
   block by its label, from `a64fn.cho`) and `part` (where the indices of `extractvalue` and `insertvalue` lead, from `a64gen.cho`), each
   now called there as `lv.block_of`, `lv.part`. Those three files are the only ones of the AArch64 backend edited, and the edits are those
   moves.
3. **The relocation kinds are the processor's.** `llout.cho`'s kinds (`r_call`, `r_page`, ...) are AArch64's instructions; x86-64's are
   three more kinds beside them (`r_pc32`, `r_plt32`, `r_gotpcrel`), whose cell is the byte the field begins at and whose number is the
   addend the object says. Nothing processor-independent reads a kind but the object writer.

Then, for registers and the clean-ups on x86-64 (section 14), the passes that are no processor's were made independent of AArch64's files, each move
checked the same way (the 150 objects, the compiler's two objects, `kernel8.img`: the same `md5sum` before and after):

4. **The overflow check's name was `a64gen.cho`'s.** `overflow_name` (where the name of a `llvm.*.with.overflow.i64` begins) moves to `llvalue.cho`;
   `folding.cho`, `dead.cho` and `ranges.cho`, which imported `a64gen.cho` for it alone, import `llvalue.cho`, and `a64fn.cho` and `a64gen.cho` call
   `lv.overflow_name`.
5. **Two clean-ups asked the AArch64 frame file what a type is.** `opt.cho` (`int_bits`) and `image.cho` (`constant`) call `llvalue.cho`, and neither
   imports `a64frame.cho`. (`image.cho` still imports `a64asm.cho`: it is the writer of the image for no system, whose boot page is AArch64's assembly,
   section 16 of `native-backend.md`; it is no pass.)
6. **Strength reduction was arithmetic and AArch64's instructions in one file.** `reduce.cho` keeps the arithmetic (`power`, `magic`, `divides`) and imports
   only `opt.cho`; the instructions of a signed division by a constant (`signed_division`) move to `a64gen.cho`, beside the one call of them, and x86-64
   writes its own (section 14).
7. **The call walk's cells.** The counts of the walk over the parts of a type (registers of each kind, bytes of the stack), the scratch bytes and the block
   being written are `llout.cho`'s, `h_call_gp`, `h_call_fp`, `h_call_stack`, `h_scratch`, `h_block` (cells 23 to 27, the numbers `a64call.cho` had
   written as literals), and both call files name them; `x64call.cho` no longer borrows the allocator's `h_cond_*` and `h_reach`, which x86-64's generator
   with registers now uses for what they are.
8. **The registers were the allocator's constants.** `regalloc.cho` wrote AArch64's sets as numbers: `x19`..`x28` and `d8`..`d15` a callee keeps, `x0`..`x8`,
   `d0`..`d7`, `d18`..`d31` a caller keeps, eight arguments of a kind in `x0`.. and `d0`.., a result in `x0` or `d0`. They are a description of the processor
   now, `regs.cho` (`regs.of(machine)`, a `Target` of sets of 64 bits, and `regs.argument`), which the allocator reads and which says nothing else:

   | | AArch64 | x86-64 (System V) |
   |---|---|---|
   | a callee keeps | `x19`..`x28`, `d8`..`d15` | `rbx`, `r12`..`r15`; no `xmm` |
   | a caller keeps, written by the generator only at a call, the entry and a `ret` | `x0`..`x8`, `d0`..`d7`, `d18`..`d31` | `rdi`, `xmm2`..`xmm15`; *since `native-backend.md` section 32* `rsi`, `rdi`, `r8`, `r9`, `xmm2`..`xmm15` |
   | of those, written by nothing but a call (a parameter may have them) | `d18`..`d31` | `xmm8`..`xmm15` |
   | arguments in registers, by kind | 8 and 8, `x0`.., `d0`.. | 6 and 8, `rdi rsi rdx rcx r8 r9`, `xmm0`.. |
   | a result | `x0`, `d0` | `rax`, `xmm0` |
   | the generator works in (never given) | `x9`..`x17`, `d16`, `d17` | `rax rcx rdx rsi r8`..`r11`, `xmm0`, `xmm1`; *since `native-backend.md` section 32* `rax rcx rdx r10 r11`, `xmm0`, `xmm1` |

   The last row is what the issue asked of the fixed registers: every register an instruction of x86-64 is fixed to (`rax` and `rdx` of a division and
   of `mul` of 128 bits, `cl` of a variable shift, `rax` of `cmpxchg`) is one the generator works in, and the allocator takes the row out of every set it
   gives from (`regalloc.usable`), so a fixed register is no case of the allocator's: no value is ever in one. `allocate` is `allocate_for` with AArch64;
   the processor is a cell of the allocator's part of the side table. A unit test of `native_regalloc` holds the rows apart for both processors, the
   argument registers of x86-64, and an allocation of two functions for x86-64 to the rows (broken to allocate for AArch64 whatever it is asked, or with
   x86-64's arguments counted AArch64's way, it fails).

9. **Aggregates that share a place were an AArch64 file.** `a64share.cho` (section 18.2 of `native-backend.md`) asked `a64frame.cho` only what a type is;
   it asks `llvalue.cho`, and is `share.cho` (module `selfhost.share`), which both generators run.

---

## 10. The code generator (steps 2 and 3)

`compiler/native/`: `x64emit.cho` (each form of the encoder written into the code of `llout.cho`), `x64frame.cho` (constants, addresses in the
frame, accesses, copies, a value of the module into a register or into memory), `x64call.cho` (what crosses a call), `x64gen.cho` (one
instruction of the module), `x64fn.cho` (a function: frame, entry, blocks, jumps, end; and `generate`). Pure, with no trap on any module the
reader read. It is N3 again, for the other processor: **every value is in memory** (D5), an instruction of the module is lowered alone, its
operands loaded into `rax` and `rcx`, worked on, and the result stored; the same frame, the same two slots of a `phi`, the same lowering
table as section 12.3 of `native-backend.md`, line for line, with x86-64's instructions. What is the processor's and nowhere else:

| what | on x86-64 |
|---|---|
| the frame | `push rbp; mov rbp, rsp; sub rsp, N`, slots at offsets from `rsp`; the end is `leave; ret`. The frame is a multiple of sixteen, so `rsp` is at every call, as System V asks |
| the registers | `rax`, `rcx` the operands, since a shift's count must be in `cl` and a division's dividend in `rax`; `rdx` the high half of a product or a division; `r11` and `r10` addresses, `r9` a piece of a copy, `r8` the count of a long one, `rsi` keeps `r11`; `xmm0`, `xmm1`. All are a callee's to overwrite: nothing is saved but `rbp`. *Since `native-backend.md` section 32 a copy's piece is in `rax` and its count in `rcx`, `r11` is put back by a `lea` rather than kept, and `rsi`, `r8`, `r9` are given to values* |
| fixed registers | division (`cqo; idiv rcx`, the remainder `rdx`), a variable shift (`shl rax, cl`), `cmpxchg` (expected value in `rax`), `mul` of 128 bits (`rdx:rax`): with every value in memory they are where every operand already is, so they constrain nothing. With registers (not done) they are a clobber of `rax`, `rdx` or `rcx` per instruction, the shape AArch64's call already has (section 17.3 of `native-backend.md`): no case of the allocator's own |
| `icmp` | `cmp rax, rcx`, `setcc al`, `movzx`; the ten predicates are `e ne a ae b be g ge l le` |
| `fcmp` | `ucomisd`/`ucomiss`, of `a` and `b` for the predicates true when `a` is the greater and of `b` and `a` for those true when it is the less, so that each is one condition of the flags but `oeq` (ZF and not PF) and `une` (not ZF, or PF) |
| `select` | `test dl, 1` and `cmovz`; of a floating-point value a short jump over `movsd`; of a value in parts two copies (refused in a function marked constant-time, as on AArch64) |
| `fneg` | `xorpd` with the sign bit, made in `rax` |
| `fptosi`, `sitofp`, `fptrunc`, `fpext` | `cvttsd2si`, `cvtsi2sd` of 64 bits, `cvtsd2ss`, `cvtss2sd` |
| a store `seq_cst` | `xchg`, as LLVM writes it; every load is a `mov` |
| `atomicrmw` | `xchg`, `lock xadd` (a `sub` is the negation added), else a loop of `lock cmpxchg` |
| `cmpxchg` | `lock cmpxchg`, and `sete` |
| the overflow checks | `add`, `sub`, `imul` (`seto`), `mul` (whose CF says the high half is not zero), `setb` for the unsigned sum and difference |
| `ctlz`, `cttz`, `ctpop` | `bsr` and `bsf` with a `cmov` for zero (`lzcnt`, `tzcnt` and `popcnt` are not on every x86-64), and the arithmetic of pairs, fours and bytes |
| `memset` | a loop of byte stores (no call) |
| inline assembly | `ud2` and the value barrier, the two strings the compiler writes for x86-64; any other is refused |
| a jump | `jmp` of 32 bits to every block (its distance given when the function is whole), `jcc` of 32 bits over a block's jump; a loop inside one instruction (a copy, `cmpxchg`) is a `jcc` of 8 bits |

**The calling convention** (`x64call.cho`) is the one LLVM applies to the types of the text, which is what the C library was compiled to
meet: a value in parts is its scalars, each as an argument of its own, in `rdi rsi rdx rcx r8 r9` and `xmm0`..`xmm7`, then eight bytes of the
stack each in order; an `i128` two registers or sixteen bytes of the stack at a multiple of sixteen (LLVM 18). A result is in `rax`, `rdx`,
`xmm0`, `xmm1`: so `{i64, i1}`, the overflow checks' type, is `rax` and `dl`. One with more than two of a kind is written where a hidden
first argument (`rdi`) says, and the callee gives the pointer back in `rax`. Every call says in `al` how many `xmm` registers it used, which
a function of any number of arguments (`printf`) reads. Since `rdx`, `rcx`, `r8` and `r9` are both arguments and what an instruction is
worked out in, a call writes every argument that is not a local to the scratch bytes first, each in its own place, and only then moves each
from memory to its register: putting one in place never needs a register another already holds. One walk over the parts of a type does all
five things (count, argument, parameter, result out, result in), as `a64call.walk` does.

---

## 11. Objects (step 4)

`elf.cho` with x86-64's machine (62) and the unit of a byte (section 9). A name of the module is reached with `lea r, [rip + name]`
(`R_X86_64_PC32`), another object's with `mov r, [rip + name@GOTPCREL]` (`R_X86_64_GOTPCREL`), a function called with `call name`
(`R_X86_64_PLT32`), each with the addend less the four bytes of the field, which is the last four of the instruction; an address in the data is
`R_X86_64_64`. `R_X86_64_32S` is not needed: no code names an address in 32 bits, since the program is position-independent as clang's are on
Linux. The system's linker links the object as it links clang's.

---

## 12. What was measured (step 5)

On linux-x86_64, clang 18.1.3 as the other compiler and the system's linker (started as `clang`) linking the objects; the machine shared
with other builds, so the times are slow and only compare with each other.

| what | result |
|---|---|
| `tests/native/gen/tricky.ll` (15 functions, every lowered form), `vars.ll`, and `narrow.ll` (the integers of fewer than 64 bits that have a sign, which no fixture divides) | each object linked and run prints what clang's build of the module prints, and exits with its status; tricky's object is kept (`tests/native/gen/tricky-x64.o.hex`, 7,623 bytes of code, 62 relocations) and written again by `tests/commands/native_x64gen.sh` |
| Stage `walk` with `--backend native`: the 133 programs of `tests/accept` and the 16 examples, built and run, each held to what its fixture says | **all pass** |
| The 27 `cancho test` runs of `tests/cancho-tests.txt`, every test built by the native backend | **all pass**, the counts they must (`native_reader` and `http_client` the longest, 69 s and 8 s) |
| The 30 command tests of `tests/native/commands.txt`, their programs built by the native backend | **all pass**. The whole stage, `scripts/gate.sh --only native`, took 6 min 58 s. One earlier run, with two other builds on the machine, failed `directory_rename_new` once (its transcript cut short); alone it passed three times, and in the run that took those 7 minutes |
| **The compiler itself**, built with `--backend native` (stage 2 of `scripts/build-standalone.sh --backend native`) | 13 s from sources to the program (the front end is most of it), 14.8 MB against clang's 4.9 MB. It runs: it **writes the compiler's own module, 33.6 MB, byte for byte as the clang-built compiler does**, in 103 s against clang's build's 12 s (every value in memory, as on AArch64 before N9) |
| The fixed point | stage 3 (built by stage 2 with `--backend native`) is the same file as stage 2 (`build-standalone.sh` checks it); the objects the clang-built, the natively built and the twice natively built compilers write for the compiler are the same 16.5 MB |
| Stage `walk` of the gate with the compiler the native backend built (`build-standalone.sh --backend native`, 3 min 17 s for its three stages) | **passes**: the 437 programs of `tests/reject` refused by their rules, the 133 of `tests/accept` and the 16 examples built (by the LLVM backend, as the walk asks) and run as their fixtures say |
| AArch64's code after every change of this task | the same bytes: the 150 objects, the compiler's object with and without registers, cancho-os's `kernel8.img` (section 9) |

**Tests that can fail.** Ten mistakes put into the generator one at a time, each built into a compiler that then built and ran the fixtures of
`tests/accept` (stage `walk` with `--backend native`), and each tried against the three modules above (`tests/commands/native_x64gen.sh`):

| the mistake | the fixtures | the three modules |
|---|---|---|
| the first two argument registers swapped | caught | caught |
| a parameter on the stack read eight bytes too low | caught | caught |
| `sdiv` of operands not sign-extended | **missed**: no fixture divides a negative integer of fewer than 64 bits | caught (`narrow.ll` was written for it) |
| `icmp ugt` as `uge` | caught | caught |
| `fcmp olt` not swapped | caught | caught |
| a `phi` given its value in its own slot, not its second | caught (a program never ended) | caught |
| a load of 16 bits sign-extended | caught | caught |
| the loop of a long copy one piece short | **missed**: no fixture copies more than 128 bytes and reads the end | caught (`narrow.ll`'s copy of 200 bytes) |
| a result's second register read from `rax` | caught | **missed**: no result of the three modules is two registers |
| a name's address relocated without the field's four bytes | caught | caught |

Each mistake is caught by one of the two; the kept bytes of `tricky.ll` change for eight of them, which is what the gate holds on a machine that
cannot run x86-64.

Stage `native` of the gate now runs on Linux on x86-64 as well (`scripts/gate.sh`; in CI a job for each machine, `gate-native`, beside
`native-self-build` for each), and the other stages of the gate's first part skip it (`--skip native` in `.github/workflows/gate.yml`).

---

## 13. Not done (at step 5)

*Superseded by section 14 for the first two.* At step 5: registers and the clean-ups were AArch64's alone (x86-64's generator was N3's, every
value in memory, no inlining, no folding, no removal of the checks that cannot fail); the passes were processor-independent but called
`a64gen.cho`; the constant-time mark was kept trivially. **macOS** (N15), and x86-64 with no system, are not in this task. *(x86-64 with no system is
built since by [`x86-bare.md`](x86-bare.md): target 4 takes target 0's generator, whose frame keeps nothing below `rsp` and whose integer code uses no
`xmm`.)*

---

## 14. Registers and the clean-ups on x86-64

Section 9's entries 4 to 9 made the passes any generator's; this section is what x86-64's generator does with them. It is N9 to N11 again for the other
processor, with the same side table and the same passes in the same order, run by `x64fn.function` as `a64fn.attempt` runs them: `mem2reg.promote`, the
clean-ups before the checks (`passes.before`: folding and the rewriting of uses), the checks that cannot fail (`ranges.decide`), dead code
(`passes.after`), then the allocation (`regalloc.allocate_for` with `regs.x86_64()`), and the small functions copied into their callers before any of it
(`inline.cho`, now for target 0 too in `llback.through`). `--no-registers` (an empty side table) runs none of it, and is slice 2's code byte for byte. *Corrected by
`native-backend.md` section 32: it is slice 2's code but for the registers a copy works in (`rax` and `rcx` for `r9` and `r8`), so its objects changed then.*

### 14.1 What a register holds, and where it is read

The generator of section 10 is kept: an instruction of the module is still worked out in `rax` and `rcx` (and `rdx`, `cl`, `xmm0`, `xmm1` as the
instruction needs), so every fixed register of an instruction is one the generator works in and none the allocator gives (section 9, entry 8). What
changes is where a value lives between two instructions: in the register the allocation gave it, or in its slot when it has none. A general register
holds a value as a load of its slot would give it, the bits above its width zero (`x64frame.hold` cuts a result to its width: `mov r32`, `movzx`); an
`xmm` register holds it in its low bits. The places that read or write a local are the frame file's (`load_local`, `operand_fp`, `set_result`,
`set_result_fp`, `in_frame`), and each asks `llout.reg` first; what writes a value to its slot as bytes (a call's result through the walk, a part taken out
of an aggregate, a `bitcast`) then `settle`s it into its register, and what wants a value's bytes in memory (`in_frame`: a `ret` of parts, a call that
stages its arguments) has it `spill`ed to the scratch bytes, each argument in its own eight-aligned place (`x64gen.staging` counts the locals too with
registers).

| what | with registers |
|---|---|
| an operand that is a register | `mov rax, r` (`movsx`/`movsxd` when it is wanted with its sign); the second operand of `add sub mul and or xor` and of `icmp` taken where it is (`alu rax, r`, `cmp r1, r2`), and a number of 32 bits as the immediate |
| a result | worked out in its own register when the operation leaves what the register holds (64 bits, or `and or xor` of two registers), else in `rax` and moved, cut to its width |
| `icmp` whose only use is the `br` after it | `cmp` and one `jcc` (`x64gen.condition`, the header's `h_cond_*`, as section 18.4 of `native-backend.md`) |
| an overflow check and its two `extractvalue`s | one instruction, its value straight to its register, and its flag a `jo`/`jno` (`jb`/`jae` without a sign) of the `br` after it, or a `setcc` (`x64gen.overflow_into`; `share.overflow_parts`, moved from `a64fn.cho`, says when) |
| `load`, `store` of a scalar | through the pointer's own register (`[r]`, else `r11`), into or from the value's register, a number stored as the immediate |
| `getelementptr` | one `lea` of the pointer, at most one index that is not a number times 1, 2, 4 or 8, and the sum of the rest (`x64gen.one_lea`), when that is so |
| `br` | an edge that gives no `phi` a value is a `jcc` to its block, the edge to the block written next falls through |
| a `phi` with a register | given its value by a move on the edge; the moves of an edge are one parallel copy (`x64fn.parallel_copy`, a cycle broken through `r10` or `xmm1`), after the `phi`s in memory have been given theirs; the moves' five cells are `llvalue.cho`'s, shared with AArch64 |
| a parameter that arrives in a register | moved straight to its own (cut to its width, an `i1` masked), with no store: rule 4 of `native-backend.md` section 20.2 is why no move writes a register another parameter is still in |
| a call whose arguments are scalars (locals or small constants; an integer of the stack too) or values in parts in their slots | each put straight in its register, a value in parts by the walk from its slot (`x64gen.direct_arguments`): the only registers a value may be in that are argument registers are `rdi` and `xmm2` to `xmm7`, and only when it is the very argument that goes there (rule 2; since `native-backend.md` section 29 the scalars are one parallel copy, and since its section 32 `rsi`, `r8` and `r9` are given too); a scalar result straight into its register. Any other call stages its arguments in memory as before. A call with a result in memory is never direct: `rdi` is the hidden pointer then, which rule 2 does not count |
| `ret` of a scalar | straight into `rax` or `xmm0`; the registers a callee keeps restored, `leave`, `ret`; each later `ret` is a `jmp` to the first one's end (`native-backend.md` 20.3) |
| the entry | `push rbp; mov rbp, rsp; sub rsp, N`, then each register a callee keeps that the allocation used stored at the bottom of the frame (just above the stack arguments); restored before `leave` |
| strength reduction | `mul` by 2^k a `shl`, `udiv` by it a `shr`, `sdiv` and `srem` by a constant the shifts of a power of two or the multiplication by `reduce.magic`'s number (`imul` of one operand, `rdx:rax`), `x64gen.signed_division` |
| a `select` of doubles in a function marked as constant-time | the two values' bits chosen by `cmovz` in `rax` and `rcx`, not the short jump over `movsd` of section 10, which is a branch on the condition (`native-backend.md` 23.3); unmarked, and with `--no-registers` unmarked, as before |

Not done for x86-64 of AArch64's slices: aggregates sharing a place (`share.cho` is run only to count each local's uses), and constants as immediates of
other instructions than those above.

### 14.2 The sets

Section 9 entry 8 has them: `rbx`, `r12` to `r15` a callee keeps; `rdi`, `xmm2` to `xmm15` a caller keeps, `xmm8` to `xmm15` written by nothing but a
call. `rbp` stays the frame pointer (a sixth register a callee keeps would save one more slot in a function with five values live across calls, and cost
the frame's addressing from `rbp` that `returnaddress` and the stack parameters use). The generator was read for every place it names a register, as
section 20.1 of `native-backend.md` did for AArch64: `rdi` is written only by a call (an argument, the hidden pointer of a result in memory) and read at the
entry; `xmm2` to `xmm7` only by a call's arguments; `xmm8` up by nothing; `r10` is a copy's source and the cycle's register, and never a value's. Since
`native-backend.md` section 32 the same is true of `rsi`, `r8` and `r9`, which are given as `rdi` is.

### 14.3 What says it is right

| what | result |
|---|---|
| `tests/native/gen/tricky.ll`, `vars.ll`, `narrow.ll` with registers (`x64_object MODULE registers`), linked and run on linux-x86_64 | each prints what clang's build prints; tricky's object is kept (`tests/native/gen/tricky-x64-registers.o.hex`, 5,555 bytes of code against 7,623 in memory; `vars.ll` 973 against 3,382) and written again by `tests/commands/native_x64gen.sh`. *Since [`native-wide.md`](native-wide.md) section 8 it is 5,473 bytes: folding takes apart a pair made right before it, and the new object was linked and run and printed `tricky.run` again* |
| `native_x64reg` (11 unit tests, `tests/native/x64reg_test.cho`) | a value across a call in `rbx`..`r15` saved and restored, a parameter passed on in `rdi` not moved, `cmp`/`jge` and no `setcc`, two `phi`s that swap through `r10`, one end for two `ret`s, the variables of `mem2reg` with no slot read in the loop, a `select` of doubles with no branch when marked, a parameter of 32 bits cut as it arrives, a checked sum an `add` and one `jo`/`jno`, an element one `lea`, a store from a register its type's width; and no damaged byte reaches a trap |
| `native_regalloc` | the descriptions of section 9 entry 8 |
| The random differentials, natively (`tests/native/x64_random.sh`, x86-64's `regalloc_random.sh`): 100 modules of `regalloc_random.py` of 50 functions, with their inlined copies (`INLINE=`), and 100 of `share_random.py` of 20, each built by clang `-O0` and by the generator with and without registers, linked and run | **all the same**, at each code commit of the task (at the last, 365,827 values given registers and 20,076 left in their slots). The first run of 40 found one mistake, in 7 of them: a number of an `i1` taken with its sign as an immediate (`xor i1 %x, true` became `xor rax, -1`, a byte of 255 where the slot keeps 0 or 1); numbers of widths other than 8, 16, 32, 64 bits are taken without it now (`x64gen.by_sign`) |
| The rest of the gate (`scripts/gate.sh --skip native --jobs 3 --keep-going`, the stamped compiler of the last code commit) | every stage passes but the three command tests that fail in this container on `main` too (`cli_origin`, `cli_vcs_lock`: no origin for git; `conn_peer_sock`: no IPv6); `sockets`, which failed once in an earlier run under the load of three jobs, passed alone and in this run |
| stage `native` of the gate (`scripts/gate.sh --only native`: the 149 programs of `tests/accept` and the examples, the 28 `cancho test` runs of `tests/cancho-tests.txt`, the 30 command tests, every program built by the native backend with registers), with the stamped compiler of each of this task's commits | **passes** (5 min 38 s, at a load of 1 to 3) |
| The self-build with the native backend (`scripts/build-standalone.sh --backend native`: stages 2 and 3 built by the native backend with registers) | **a fixed point**: stage 3 is stage 2, 8,337,840 bytes (14.8 MB in memory, 4.9 MB by clang); the three stages took 2 min 17 s; the objects the clang-built, the natively built (with registers and without) compilers write for the compiler are the same bytes |
| The rules broken one at a time (each a change to the generator, run against `native_x64reg` and the three modules) | the registers a callee keeps not restored: 1 unit test and all three modules; a cycle's readers not sent to `r10`: 2 unit tests, `tricky` and `vars`; every `ret` writing the end again: 1 unit test (the code is right, only longer); a marked `select` of doubles a branch: 1 unit test; a fused branch on the inverse condition: all three modules; a parameter not cut to its width: 1 unit test (the three modules' callers are the generator's own, which cut); a call with a result in memory made direct: `tricky`; every result worked out in its register uncut: `tricky`; a register read without its sign: `tricky`, `narrow`; no `lea` for an element: 1 unit test; an overflow check not one with its parts: 1 unit test; a load of a register's value reading 8 bytes: `tricky`; a store from a register writing 8 bytes: 1 unit test (missed by the three modules and by 12 random modules, whose stores of fewer bytes are promoted first, so the unit test was written for it) |
| AArch64's code, and x86-64's with `--no-registers` | the same bytes as before (section 9's check, and the 150 objects and the compiler's object for x86-64) |


### 14.4 What was measured

On this machine (Linux on x86-64, 4 cores of an Intel Xeon at 2.1 GHz, a load of about 1 from other work), every program run natively, no emulator.
`scripts/measure-gap.sh` takes `--machine x86-64` now (programs built with `--host linux`, run as they are; part `os` is AArch64's only):

```sh
sh scripts/measure-gap.sh --cancho CANCHO --machine x86-64 --tools ../cancho-tools --rounds 3 --only compilers --only self --only tls --only tools
```

`CANCHO` is the stamped compiler of the task's last code commit, built by clang `-O2` (`build-standalone.sh`). The column "in memory" is the same work
by the same compiler's `--no-registers` build, run by hand the same way (two or three runs).

| what | LLVM (`clang -O2`) | native, registers | native, in memory | registers against in memory |
|---|---|---|---|---|
| **the self-build**: the compiler, built by each backend, building the compiler to an object with `--backend native` (the same object, byte for byte, from each) | **15.2 s** | **62.9 s** (61.0 to 62.9) | **139.3 s** | 2.2 times as fast |
| the compiler's code (`size`'s text) | 4,736,028 | 7,838,297 | 14,506,539 | 46 % less |
| the compiler from its sources to a program (the backend's own time, built by the clang-built compiler) | 65.5 s | 15.7 s | 13.0 s (one run, at the commit before) | |
| `hash` of cancho-tools over a file of 256 MiB (SHA-256 in software) | 1.57 s | 5.39 s | 17.9 s | 3.3 times as fast |
| `seek` of a word in every line of it (`gamma`), and of one in none (`omega`) | 1.12 s, 0.54 s | 2.73 s, 0.71 s | | |
| tls-perf's primitives in software (16 operations: X25519, P-256, ECDSA verification, SHA-384, ChaCha20-Poly1305, HKDF-SHA-384; `tests/programs/tls_prims_bench.cho`) | 1 | geometric mean **13.4** times as long (10.9 to 21.2) | 35.9 | 2.7 times as fast |
| the same with LLVM's build using the processor's AES and SHA-256 instructions (16 operations; the native backend has no such instructions) | 1 | 106 (4.2 to 585). *Since [`native-ciphers.md`](native-ciphers.md) section 13 the native build has the instructions too: 6.03 (3.19 to 8.67), measured 2026-11-30* | | |
| `hash`'s, `seek`'s and the bench's code | 171,661, 188,993, 304,447 | 626,155, 652,958, 567,759 | 905,654 (`hash`), 1,404,451 (the bench) | |

What the self-build was before this task's last two commits, the same way: 72 to 79 s (the commit with registers alone, section 14.1 without the rows of
loads, stores, elements, overflow checks and calls of values in parts), so those took about a sixth off. The answers are the same: the self-build's
objects, `hash`'s digest (which is `sha256sum`'s), and the bench's checksum (LLVM's less the 28 of the hardware path's table, as on AArch64).

Where the time goes is not measured with a profiler (there is none on this machine); a sampled stack (`gdb -batch -ex bt` once a second, 50 samples)
of the self-build puts half the samples in one small accessor of the native backend's own tables, which LLVM inlines and this backend calls (the
inliner's limit is 16 instructions, AArch64's measured default; `--inline 64` made the self-build 63 s, so the call is not what costs), whose five
arguments arrive in registers the generator works in and so are moved to the registers a callee keeps, saved and restored on every call. That is the
first thing the sets of section 14.2 cost: x86-64 has one register a caller keeps that a value may have (`rdi`), where AArch64 has nine.

### 14.5 Not done

- **More registers a caller keeps.** `rsi`, `r8`, `r9`, `r10` and `r11` are the generator's (a copy's pointers, its piece and its count, a name's large
  addend); only the instructions that copy or zero bytes use them, so with those instructions described as clobbering them (the shape a call already has
  for the allocator) they could be given to values that do not live across one, and a parameter could stay where it arrives. Not done: it is the next
  step, and the one section 14.4 points at. *Done for `rsi`, `r8` and `r9` in [`native-backend.md`](native-backend.md) section 32, and not by describing
  clobbers: the generator's uses of them were moved to `rax`, `rcx` and `r10`, so that nothing but a call, the entry and a `ret` writes them, and they
  are given as `rdi` is. `r10` and `r11` stay the generator's.*
- **Aggregates that share a place** (`share.cho`'s rules) and constants as immediates of more instructions are AArch64's only.
- **A call whose arguments are not all scalars, locals in parts, or small constants** (a constant aggregate, a value of 128 bits, a `double` of the
  stack, a result in memory) stages every argument in memory first, as in section 10.
- **The constant-time trace** (section 23.5 of `native-backend.md`) interprets AArch64's code only; for x86-64 the guarantee is kept by the same rule
  (no rewrite of N9 to N11 turns data into control, and a `select` of doubles in a marked function is `cmovz`, a `select` of an aggregate refused), held
  by unit tests (`native_x64reg`, `native_ct`), not by a trace of x86-64's code, which needs an interpreter of x86-64 that the test does not have.
- **A call that never returns** (a check's trap) still counts as a call to the allocator, so a value whose interval passes over one keeps a register a
  callee keeps; the change was tried (a flag of the description) and moved the self-build by nothing measurable, so it was left out.
- **macOS** (N15), and x86-64 with no system.
