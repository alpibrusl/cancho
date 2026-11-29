# The x86-64 encoder (N14, step 1)

> **Status: the encoder is built and held to LLVM's assembler; nothing calls it yet** (epic #840, task N14, issue #855). Selection, the
> System V convention, the relocations of x86-64 and stage `native` on linux-x86_64 are the task's later steps, and are not here. Every
> number below was produced by the command next to it on linux-x86_64 with clang and `llvm-mc` 18.1.3, at the commit that adds this
> document, unless it says otherwise. It is section 25 of [`native-backend.md`](native-backend.md), kept apart because that document
> is long.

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
| `test_rr`, `test_ri` | `test` of two registers, of a register and an immediate | TEST: `84 85 a8 a9 f6 f7` |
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
(an `i128` shift by a number that is not a constant is refused by the generator on AArch64 already; if x86-64 wants it, it is one form).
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

- **every base** (none, the sixteen registers, `rip`) **with every index** (none and the fifteen that may be one), at displacements 0, 1,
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

What the generator will call, and all of it: `x64.mem(base, index, scale, disp)` (and `x64.at(base, disp)`, `x64.rip(disp)` for the
common ones) makes a `Mem`; every form is `x64.NAME(code, at, operands...)` with `code: &!c [byte]`, answering the number of bytes it wrote
at `at` or -1. The names of the registers that have a role (`rax`, `rcx` for a shift, `rdx` for a division, `rsp`, `rbp`) are functions, so
that selection names no number. The encoder has no state and knows nothing of a program, as `a64.cho` does not.

---

## 6. What was measured

Filled in by the commit that adds the encoder.

---

## 7. What D2 got wrong, so far

The measure of D2 is the list of what changed in the processor-independent part to make room for x86-64 (the issue's step 6). Step 1
changed nothing in it, but it shows the first entry, which step 2 will have to make:

1. **The code is words.** `llout.cho` keeps a function's code as 32-bit words (`out.emit`), its relocations name a word, and the object
   writer counts the text in words. x86-64's instructions are bytes, so the place that holds the code, and the offsets of a relocation and
   of a function, have to be counted in bytes for both processors (AArch64's words are then four bytes each, which changes none of them).
   That is a change to the processor-independent part, not a special case: it is recorded here before it is made.
