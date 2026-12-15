# A backend of cancho's own

> **Status: it builds programs for AArch64 on Linux and (N14, [`native-x64.md`](native-x64.md)) for x86-64 on Linux, and (N15, [`native-macho.md`](native-macho.md), not yet run on a Mac) Mach-O objects for macOS on AArch64, and objects for AArch64 with no system; it is not the default, and writes no image** (epic #840; N0 in #858, N1 in #860, N2 in #863. What exists: `scripts/ll-census.cho` and `tests/native/subset.txt` (what the compiler may write, by name), the reader
> and its printer (`compiler/native/`, section 10), `--backend roundtrip` (every program a test of the reader) and `--backend native`,
> which reads the module with vectors refused and, for a machine it has no code for, refuses the program by `unsupported-by-backend`. The AArch64 encoder (section 11, N2) is held to clang's assembler, and the first code generator (section 12, N3) makes code that was
> run under qemu, the compiler's own included; N4 writes ELF objects, and `--backend native` builds programs for AArch64 on Linux and objects for no system (section 13). Images, and the other machines, are N5 to N15. Every number below was produced by the command next to it
> on linux-x86_64 (clang 18.1.3), at the commit that adds the section it is in, unless it says it is the epic's.

The goal, in one sentence: from a cancho program to machine code and to a file that runs, with no clang, no LLVM and no system
linker in the path. The first user is [cancho-os](https://github.com/alpibrusl/cancho-os), a kernel that should one day rebuild
itself on the board it runs on; so the first target is AArch64 with no system under the program, then AArch64 on Linux, then
x86-64, then macOS. LLVM stays the default and the release compiler until a measured gap says otherwise (N13).

---

## 1. The shape

```
source ──front end──▶ LLVM text (as today) ──┬──▶ clang -O2 ──▶ executable                                    (stays)
                                            └──▶ reader ─▶ SSA in memory ─▶ select ─▶ encode ─▶ object / image   (new)
```

| stage | what it is | task |
|---|---|---|
| **reader** | the text the compiler already writes, into functions, blocks, instructions with typed operands, globals and declarations; anything outside the subset of section 3 is refused by a rule, with the line | N1 |
| **SSA in memory** | the form the text is already in, kept so that register allocation and the few optimisations have something to work on | N1, used from N9 |
| **selection** | one instruction of the subset to the instructions of a processor; at first every value has a slot in the frame | N3 |
| **encoding** | an instruction to its four bytes, checked against clang's assembler | N2 |
| **object** | an ELF relocatable object, linked by the system's linker as today | N4 |
| **image** | the bare program laid out and written by the compiler: no linker | N7 |

The hand-kept runtime (`compiler/runtime/*.ll`, 19 files, 16,794 lines) goes through the same reader, because it is the same text.
The three files of hardware ciphers do not (section 3.3).

---

## 2. Decisions

Each is the epic's, with its reason and what would overturn it. N0 was asked to check D1 honestly; section 3 is that check, and
it changes what D1 costs but not D1.

| | decision | why | what would overturn it |
|---|---|---|---|
| **D1** | Read the LLVM text; do not emit a second form | One front end, one text, two consumers. Every existing test becomes a test of the reader by a round trip (N1), and the two backends are compared on the same input (D4). A second emitter would be a second `emit.cho` and its eleven companions (section 3.1), to be kept in step by hand | The subset turning out too wide to read cheaply, or the text losing something a backend needs. Measured: 171 forms (section 3.2), and one thing lost, which D6 names (the constant-time mark is in the text only as a value barrier). Neither overturns it |
| **D2** | AArch64 first; a target is a table of encodings, a calling convention and a list of system instructions. Nothing above selection names a processor | The first user is a Raspberry Pi; and the reader, the form in memory and the object writer are then shared by x86-64 (N14) | A second target that needs the form in memory changed. N14 is where that is found out. *Measured at N14:* x86-64 needed no change to the form in memory; what changed is listed in `native-x64.md` section 9 |
| **D3** | ELF relocatable objects first, linked by the system's linker | The backend is useful and tested (the whole suite, the self-build) before a linker of our own exists | Nothing found. The image writer (N7) is the first place where no outside tool runs. *At N16:* a hosted program on Linux needs no linker either (`--link own`, [`native-link.md`](native-link.md)), and that is the default there now (section 9.5 there); the system's linker stays the default on macOS, with `-l`/`-L`, and for `--link system` |
| **D4** | Differential testing is the definition of correct: a program built by both backends prints the same bytes and exits with the same status | There is an oracle, and it is the backend every release has shipped with. `docs/differential.md` is how the compiler in cancho was held to the Rust one | A difference where LLVM is the one that is wrong; then it is recorded, with the program, in this document |
| **D5** | Every value in memory first; no register allocation until the whole suite passes without it | The first code generator has one way to be wrong per instruction, not two | Nothing: it is an order of work |
| **D6** | A function that must run in constant time is marked, and the mark survives every optimisation; until N12 the native backend optimises nothing. *Corrected at N12:* N9 to N11 optimised before N12 landed; the mark is the barrier itself, and section 23 is what keeps it | Today the mark reaches the text as `call i64 asm "", "=r,0"(i64 x)`, a value barrier for LLVM's optimiser (section 3.2). A backend that does nothing clever keeps constant time by construction; one that does needs the mark on the function | N12 designs the mark. If it cannot be carried in the text, D1 gains a comment line the reader keeps, which is still one text |
| **D7** | The repository's rules: no file over 2,000 lines, design before code, every refusal a rule tag, no input reaches a panic | `CONTRIBUTING.md` | Nothing |

---

## 3. What the compiler writes: D1, checked

The epic counted two modules with a throwaway script and concluded: about forty instructions, a dozen intrinsics, six scalar
types, vectors only in the hardware ciphers. The count is now a program, it was run on 459 modules, and the sources were read
for what no module happened to use. **The names the epic gave are all found again; the list is wider than it said, in six
places**, and the reader's contract is the wider list.

### 3.1 Method

```sh
cancho build scripts/ll-census.cho --std -o census
cancho build $(sed 's|^|compiler/|' compiler/cancho.files) --std --emit ll --host darwin -o compiler.ll
./census compiler.ll --apart compiler/runtime/crypto_x86_64.ll --apart compiler/runtime/crypto_aarch64_darwin.ll --apart compiler/runtime/crypto_aarch64_linux.ll
```

- **The census** (`scripts/ll-census.cho`) prints a line for each form with its count, sorted by bytes: `instruction load`,
  `intrinsic llvm.sadd.with.overflow.i64`, `type i64`, `type {...}`, `constant undef`, `word add nsw`, `word icmp slt`,
  `word global unnamed_addr`, `asm "udf #0xc11f", ""`, `top define`. It has no list of LLVM's words: a word is classified by
  where it stands (the first word of an instruction is its name; any other bare word is a `word` of that instruction or of that
  top-level line), so a form nobody thought of appears under its own name. With `--apart FILE.ll` the functions that file defines
  are counted as `apart ...`; with `--subset SET` it prints only the forms that are not in SET and exits 1 if there are any.
- **The modules**: every program of `tests/accept` and `examples` that is one file (150 of 152 build so; the two others need a
  second file), and the compiler itself (115 files, 75,407 lines), each for `--host linux`, `darwin` and `linux-aarch64`: 453
  modules. Then the six probes of `tests/probes` that build for `--target aarch64-none-elf`.
- **The sources**: the string literals of the twelve files that write text (`emit.cho`, `driver.cho`, `wordcode.cho`,
  `floatcode.cho`, `threadcode.cho`, `cryptocode.cho`, `filecode.cho`, `netcode.cho`, `externcode.cho`, `consteval.cho`,
  `platform.cho`, `bare.cho`) and the runtime files, read for every form. Nothing was found there that the 459 modules do not
  also hold, so the committed set is the census and nothing was added by hand.
- **cancho-os's kernel** (0.0.30 at `adaf83e`, with cancho-ssh at the commit it pins), counted again with N1, when cancho-ssh
  could be read: 143,933 lines, **834 functions, 846 globals and 18 strings of assembly, as the epic said**, and every form of
  it is in the set. (N0 wrote here that it had not been measured, and relied on probes for the forms a kernel uses.)

The compiler's module for darwin, counted again: **454,230 lines, 2,947 functions, 8,719 globals**, the epic's numbers exactly,
and `load` 114,283, `call` 51,779, `br` 46,825, `store` 44,788, as it said. Writing it takes 7.2 s on this machine (3.7 s on the
epic's); the census of it takes 0.39 s.

### 3.2 The set

`tests/native/subset.txt` is the set: **171 forms** and two patterns (the registers of `Cpu` are 171 names, each a string of
assembly, accepted by how the string begins), plus 85 lines for what the hardware ciphers' functions hold, counted apart. By kind:

| kind | the forms |
|---|---|
| **instructions** (46) | `add sub mul sdiv srem udiv and or xor shl ashr lshr` · `fadd fsub fmul fdiv fneg` · `icmp fcmp select phi` · `trunc zext sext fptrunc fpext fptosi sitofp bitcast inttoptr ptrtoint` · `alloca load store getelementptr extractvalue insertvalue` · `call ret br switch unreachable` · `atomicrmw cmpxchg` · `insertelement shufflevector` |
| **intrinsics** (12) | `llvm.sadd/ssub/smul/uadd/usub/umul.with.overflow.i64` · `llvm.memset.p0.i64` · `llvm.sqrt.f64` `llvm.sqrt.f32` · `llvm.ctlz.i64` `llvm.cttz.i64` `llvm.ctpop.i64` |
| **types** (15) | `i1 i8 i16 i32 i64 i128 float double ptr void label` · `{...}` (also `{}`, a capability erased) · `[N x T]` · `<N x T>` · `...` (a function type with more arguments, of a foreign call) |
| **constants** (11) | integers · floats as `0x` and sixteen hexadecimal digits, never decimal · `null true false undef poison zeroinitializer` · `c"..."` (escapes `\0A`, `\00`) · `[...]` · `{...}` |
| **predicates** | `icmp`: `eq ne slt sle sgt sge ult ule ugt uge` · `fcmp`: `oeq oge ogt ole olt une uno` |
| **flags** | `nsw` on `add sub mul` · `inbounds`, `nuw` on `getelementptr` · `align N` on `alloca load store atomicrmw cmpxchg`, and once on a call's argument · `volatile` on `load store` · `atomic` with `acquire`, `release` on `load store` · `seq_cst` on `atomicrmw cmpxchg` · `asm`, `sideeffect` on `call` |
| **constant expressions** | `ptrtoint (ptr getelementptr (T, ptr null, i32 1) to i64)`, the size of `T` (section 4), as an operand of `add`, `mul`, `call` · `getelementptr inbounds (...)` as the address of `load`, `atomicrmw`, `call` · `inttoptr (i64 -1 to ptr)` in an `icmp` |
| **top level** | `define`, `declare`, a global, `%name = type {...}` (three, in `signals_darwin.ll`), `source_filename`. No `target triple`, no `target datalayout`, no `attributes`, no metadata |
| **words of a line** | `define`: `internal`, `noreturn`, `noinline`, and the string `"no-builtins"` · a global: `private internal external common global constant unnamed_addr align` |
| **inline assembly** | the trap (`ud2`; `udf #0xc11f`) · the value barrier of constant-time code, `asm "", "=r,0"(i64 x)` · for no system: `mrs $0, REG`, `msr REG, $0` with `isb`, `wfi`, `tlbi vmalle1` with `dsb nsh` and `isb` · for another core (docs/cores.md): `wfe`, `sev`, `dmb ish`, `dc cvac` with `dsb sy`, `dsb sy` with `sev`, and the start of a core (`cancho_core_enter`) |

**What the epic's count did not have**, each found by the census and then in the sources:

| | the epic said | measured |
|---|---|---|
| 1 | vectors only in the hardware ciphers | **the emitter writes vectors itself**: `byte_mask64` is `insertelement`, `shufflevector`, `load <16 x i8>`, `icmp eq <16 x i8>`, `bitcast <16 x i1> ... to i16` (`compiler/wordcode.cho`, `docs/byte-search.md`). The compiler's own module holds it, so N6 needs it |
| 2 | no `i128`, no `float`, no `i16` in either module | `i128` in `mul_wide` (`zext`, `mul i128`, `lshr`, `trunc`: `docs/wide-multiply.md`); `float` for `f32` (`fptrunc`, `fpext`, `llvm.sqrt.f32`); `i16` in the mask above and in two calls of the runtime. The compiler's module holds all three types |
| 3 | no atomics but `cmpxchg` | `atomicrmw add ... seq_cst` (the count of threads, `threadcode.cho`, and the runtime), `load atomic` and `store atomic` (the network runtime) |
| 4 | `udiv` absent | once, in the network runtime (`net_*.ll`) |
| 5 | one string of assembly on a hosted target | two: the trap, and the value barrier |
| 6 | every instruction on one line | the one `switch` of `runtime.ll` is four lines, a case each |

Also wider than the two programs showed, and in the set: `llvm.usub.with.overflow.i64`, `llvm.cttz.i64`, `llvm.ctpop.i64`,
`fcmp uno`, `icmp ule`, `nuw` on `getelementptr`, a call through a pointer (`call T %t(...)`), and a call with its function type
written out.

**Not in the set, and so refused by the reader**: `urem`, `frem`, `fptoui`, `uitofp`, `freeze`, `fence`, `invoke`,
`landingpad`, `resume`, `indirectbr`, `callbr`, `va_arg`, `addrspacecast`; `llvm.memcpy` and `llvm.memmove` (the library's
`memmove` is an ordinary call); `exact` and the fast-math flags; `tail`, `musttail`; metadata and attribute groups; `thread_local`,
`section`, aliases, comdats, `weak`, `linkonce`; packed structs, `opaque`, `half`, `fp128`; decimal floating-point constants;
quoted names; a module with a `target triple` for a machine the backend has no table for.

One thing found that is the LLVM path's own: `llvm.cttz.i64` and `llvm.ctpop.i64` are called and declared nowhere, and
`llvm.ctlz.i64` is declared only in `bare.ll`. clang accepts a call of an intrinsic it knows without a declaration; a reader must
too, or the driver must declare them. N1 decides which; nothing is changed here.

### 3.3 The hardware ciphers, apart

`compiler/runtime/crypto_x86_64.ll`, `crypto_aarch64_darwin.ll` and `crypto_aarch64_linux.ll` (4,498 lines) are the AES, GHASH
and SHA-256 that use the processor's own instructions. Their functions hold what nothing else does: `extractelement`, eight
vector types, `i96`, `llvm.bswap.v4i32`, the `llvm.aarch64.*` and `llvm.x86.*` intrinsics, `cpuid`, the `"target-features"`
strings. With the native backend they are left out, the `hw_*` builtins answer "not here", and the software paths run (N5). The
census counts them `apart` so that the test can hold both things at once: today's modules pass, and a vector written anywhere
else is still named (the test writes one into the probe and sees it refused). *Corrected since:* [`native-ciphers.md`](native-ciphers.md) gives the two files for AArch64 to the
native backend, which reads and lowers them (section 26); the `hw_*` builtins answered "not here" natively on x86-64 only, until its section 13 gave
x86-64's file to the native backend too.

### 3.4 What this means for the tasks

- **N1 (the reader)** takes the set of section 3.2. Its issue says vectors are "parsed far enough to be refused"; that holds
  for the ciphers, but `<16 x i8>` in `byte_mask64` is the compiler's own, so the reader must take it, or the front end must
  write a scalar form of that one builtin when the backend is native (as it will for `hw_*`). **Proposal: the second.** It is
  one builtin, sixteen lines of `wordcode.cho`, and it keeps vectors out of the code generator altogether. N1 or N3 decides.
- **N3 (the code generator)** has `i128` only as `zext`, `mul`, `lshr 64`, `trunc` (one multiply and `umulh`), `float` as five
  operations, and atomics as two instructions with one ordering each. None is large; all were uncounted.
- **N5 (the runtime)** has the multi-line `switch`, numbered values (`%0`), names with a dot or a hyphen (`%.atomictmp`,
  `%atomic-temp`), and lines with no indentation, all from files clang once wrote.

---

## 4. The data layout the reader assumes

`emit.cho` names no size and no offset. It writes the type, and where it needs a size it writes the constant expression
`ptrtoint (ptr getelementptr (T, ptr null, i32 1) to i64)` (`size_of`) and leaves the arithmetic to LLVM, under clang's default
layout for the target (the module has no `target datalayout`). So the layout below is LLVM's, and a backend that reads the same
text must compute the same numbers. Measured by compiling exactly that expression for each type with clang 18.1.3, for
`aarch64-none-elf`, `aarch64-unknown-linux-gnu` and `x86_64-unknown-linux-gnu`; the three agree on every row:

| type | size | alignment |
|---|---|---|
| `i1`, `i8` | 1 | 1 |
| `i16` | 2 | 2 |
| `i32`, `float` | 4 | 4 |
| `i64`, `double`, `ptr` | 8 | 8 |
| `i128` | 16 | 16 |
| `{}` | 0 | 1 |
| `{ T1, T2, ... }` | each field at the next multiple of its alignment; the whole rounded up to the largest alignment | the largest of its fields' |
| `[N x T]` | N times the size of `T` | that of `T` |

Checked rows: `{ i8, i64 }` 16/8, `{ i64, i1 }` 16/8, `{ ptr, i64 }` 16/8 (a slice), `{ i32, i8 }` 8/4, `[3 x { i32, i8 }]`
24/4, `{ i8, { i8, i32 }, i8 }` 16/4, `{ i8, i16, i8 }` 6/2, `{ i1, double }` 16/8, `{ i8, i128 }` 32/16, `[5 x i8]` 5/1.
Little-endian on all four targets. `i1` is stored as a byte holding 0 or 1. An `alloca` or a global with no `align` takes its
type's alignment; `align N` where written (the runtime) is honoured. `arm64-apple-darwin` was not measured here (no macOS
machine); N15 measures it before it relies on it.

N1's first test is this table: the reader's sizes against clang's, for every type that appears in the compiler's module.

---

## 5. What is refused, and how

- **`unsupported-by-backend`** is the one rule (number 58, the 64th tag). Today it refuses every program given `--backend native`,
  as a refusal about the program (no place in its source is at fault), after the front end has accepted the program: a program
  that is wrong is refused by its own rule first. `check --output json` carries the tag; the status is 1; nothing is written.
- Since N1 the reader runs first, and a module with a form it does not read is refused **naming the line of the module** and the
  reason (thirteen of them, `llmod.why_text`): `line 3008 of the module (--emit ll writes it): a vector, which the native backend
  has no code for`. A module it reads is refused for the code generator there is not yet. A person who meets
  it has either called something the native backend does not build yet (said in words) or found a change to the compiler that
  widened the text without widening the reader (a bug, which the test of section 6 exists to catch first).
- No input reaches a panic: N1 carries a test in which every single-byte damage and every truncation of three modules is read
  or refused by this rule.

---

## 6. The contract as a test

`tests/commands/native_subset.sh`, in stage `tests` of the gate (11 s here):

1. builds the compiler (for the machine the gate runs on) and `tests/probes/freestanding.cho` (for no system) to LLVM text,
   and the census finds no form outside `tests/native/subset.txt`;
2. the census of the compiler counts what the module is made of, twice the same, sorted;
3. **it can fail**: one call of `llvm.bitreverse.i64` written into the probe's module is named, and so are an instruction
   (`urem`), a type (`half`), a flag (`nuw` on `add`) and a vector instruction in a function that is not a cipher's;
4. `--backend native` on `build` (an executable, a module, an object for no system), `check`, `run` and `test`: status 1, the
   rule, and nothing written; `--backend llvm` writes the module byte for byte as no flag does.

A later change to `emit.cho` or to `compiler/runtime/` that writes a new form fails step 1 with the form's name. The fix is to
add the line to `subset.txt` and the row to section 3.2 in the same pull request, which is the moment the reader's owner sees it.

What step 1 does not see: a form only another host writes (the gate runs on linux-x86_64 and darwin-aarch64, so linux-aarch64's
runtime is read by neither), and a form no part of the compiler uses (floating point). The 459-module census of section 3.1
covers both and is run by hand; it is cheap to make a nightly job of, and N1's round trip over the whole suite replaces it.

---

## 7. For the owner

| | the question | proposal |
|---|---|---|
| **O1** | The flag's name | `--backend native`, built so. `--backend` already existed (`llvm`; `cranelift` is refused as not in this build), so no flag was added: a value was |
| **O2** | How a bare program's page of boot assembly reaches the image without an assembler | **Bytes the program supplies**: `--prepend FILE` in N7, the file being the page assembled once by any assembler and committed with its source beside it, with a test that the two agree where clang is present. cancho-os's `board/boot.S` holds boot, the exception stub and the loader's entry and changes rarely; a table of encodings or a small assembler is more compiler for the same bytes. Revisit if the page starts to change often |
| **O3** | Whether the seed may be built by the native backend once N8 holds | **Not yet.** The seed stays LLVM text built by clang (`docs/seed.md`) until N13's numbers exist: it is the root of trust and its reseed compares hashes of text, which the native backend does not change. What can change sooner is the release binary, per target, under O4 |
| **O4** | When the default flips, per target | **Never by date.** For `aarch64-none-elf` first, when N8 has booted the board and N13 states the cost; hosted targets after the self-build (N6) has run in CI for a release with no difference found. `--backend llvm` stays for as long as clang is what the differential tests compare with |

---

## 8. The flag

```sh
cancho build x.cho --backend llvm     # the default; the module and the program are byte for byte what they were
cancho build x.cho --backend native   # for AArch64 on Linux, on macOS or with no system, and x86-64 on Linux: the program, with no clang and no LLVM (section 13)
```

(Until N4 the second line was true of every machine, and this section said so. Until N15 two more lines said that `--host darwin`, and before N14
`--host linux`, was refused by `unsupported-by-backend` with nothing written; since N15 every machine the compiler builds for has the backend's code,
`native-macho.md` section 8.)

`--backend` is taken by `build`, `check`, `run` and `test` (`compiler/cliprog.cho`, `clitest.cho`, `clibase.backend_of`); a
command that builds nothing (`ids`, `layout`, `authority`) refuses it as a usage error, and so is a value that is neither.
All four check the program first. (`test --backend native` refused before it read the files until N1, when there was nothing
to read a module with.) `tests/reject/backend_native_not_built.cho` was the rule's fixture until N15, with a new header line,
`//~ BACKEND native --host linux` (`--host darwin` from N14, when Linux on x86-64 became a machine the backend has), that the fixture walker passes to `check` as it passes `//~ TARGET` (the words after the
backend's name are passed too, since N4: the fixture must be refused on a machine the backend does write code for). N15 left no machine to refuse, and the
fixture was removed: `native-macho.md` section 8 says where the rule is reached now.

---

## 9. Not done

- Any encoder, code generator, object or image writer: N2 to N8.
- The census as a job over every module of every host; today it is the gate's host and the bare probe.
- Section 10.7 lists what the reader itself leaves for later.

---

## 10. The reader (N1)

`compiler/native/`: `llmod.cho` (the table, the tokens, the names, the types), `llread.cho` (types, values, constants),
`llbody.cho` (instructions), `lltop.cho` (the lines outside a function, and `read`), `llprint.cho` (the module written back),
`llback.cho` (what the command line asks of them). 3,700 lines; all but the printer are pure: no capability, no heap, and no trap
on any text.

```
room(text)                 how many cells the table needs
read(text, m, strict)      0, or 1 with the line, the reason and the place in the header of m
print(heap, text, m)       the module as LLVM text
```

### 10.1 One table

The module is one `[int]` the caller allocates. Nothing is copied out of the text: a name, a number and a string are where
they are in it, so the text must live as long as the table. The first 64 cells are the header; then come regions laid out once,
from a count of the text (lines, tokens, the longest line, the longest function, names, brackets):

| region | what it holds | sized from |
|---|---|---|
| tokens | the tokens of the line being read: kind, start, end | the longest line |
| operands | a stack: the operands of the instruction being read, the fields of the type being read | the longest line and the longest function (a `switch` keeps its cases there across lines) |
| types | a record a type, found again by a hash of its kind and parts | the brackets in the text |
| names of the module | a hash table: where the name is, its length, the record that defines it, whether it is used | the lines that begin `@`, `define`, `declare` |
| names of the function | a hash table stamped with the function's number, so that a new function empties it at no cost; and what is known of each name | the longest function |
| records | everything else, in the order of the text | 16 cells a line and 2 a token |

A write past a region's end is a refusal (`the module is larger than the room the reader was given for it`), never a trap; a test
gives the reader every table size from none to enough.

Measured on the compiler's module (453,709 lines, 19.9 MB): `room` asks for 37.1 million cells (297 MB), of which the records use
9.9 million (79 MB). The bound is loose on purpose: it must hold for any text, and the count that makes it is one pass. Tightening
it is worth doing before the compiler runs on a board with 1 GB (section 10.7).

### 10.2 Types

A type is a number. `void i1 i8 i16 i32 i64 i128 float double ptr label` are 0 to 10; every other type is made when the text first
names it and is the same number each time after (466 types in the compiler's module). A type's record is its kind, a count and
its parts:

| kind | count | parts |
|---|---|---|
| integer | bits (1 to 128) | |
| struct | fields | the type of each |
| array, vector | length | the element |
| function | parameters | the result, each parameter, 1 if more may follow |
| named (`%struct.x`) | | the slot of its name, where the type it names is kept |

### 10.3 Values, and what a use refers to

An operand is four cells: its type, its kind, and two cells the kind gives a meaning to.

| kind | first cell | second cell |
|---|---|---|
| local | its number in the function | where its name is |
| global | the slot of its name | where its name is |
| integer | the value | where it is written |
| integer too large for 64 bits | | where it is written |
| floating point | its 64 bits (`0x` and sixteen digits) | where it is written |
| word | which of `null undef poison zeroinitializer true false none` | |
| constant with parts | its record | |
| label | the block's number | where its name is |
| type alone | | |
| index (of `extractvalue`) | the index | |
| inline assembly | where its two strings start | where they end |
| `align N` of a call's argument | N | |

**A local is a number, dense in its function**, given at its first sight, use or definition. When the function ends its names
are written as a record, four cells each (the name, the record that defines it, its type, whether it is a label), so that a use
finds its definition in one step; a name used and never defined is refused there, with the line of the use. **A global is a
slot** in the module's table, so a function may be called before the line that defines it; the slot holds the defining record
once that line is read, and a name still undefined at the end is refused, unless it is a function of LLVM's own (`llvm.`), which
clang too takes without a declaration (section 3.2).

**A constant with parts is a record written before the record that uses it**: an array, a struct, a vector, a `c"..."` string,
or a constant expression (`getelementptr`, `ptrtoint`, `inttoptr`, `bitcast`, each with the operands of the instruction of that
name). An array whose elements are all integers of one type is one cell an element: the compiler's string literals are such
arrays, 1.9 million elements in its own module.

### 10.4 Records

Each begins with its kind and its size, so a reader of the table walks it with no index:

| record | cells after the kind and the size |
|---|---|
| line kept as written | start, end (`source_filename`, `target`) |
| named type | the slot of its name, the type |
| global | name, slot, flags (`private internal external common unnamed_addr constant`), type, alignment, line, value (an operand; kind 0 for none) |
| declaration | name, slot, function type, line |
| function | name, slot, flags, result type, parameters, where its attributes start and end, the record of its names, blocks, instructions, the line of its first vector, line; then each parameter's type, number and name |
| block | the label's number, where its name is (-1: the first block, with no label written) |
| instruction | its number in the list below, flags, the local it defines and where that name is, the type of its result, a number (alignment or predicate), line, operands |
| constant | its kind, type, parts, two cells for the kind, the parts |
| names of a function | how many, then four cells each |
| end of a function | |

### 10.5 The shape of each instruction

A line of another shape is refused. `T` is a type, `a` a value of the type before it, `N` a number.

| instruction | shape | flags | result |
|---|---|---|---|
| `add sub mul sdiv srem udiv and or xor shl ashr lshr` | `T a, b` | `nsw`, `nuw` | `T` |
| `fadd fsub fmul fdiv` · `fneg` | `T a, b` · `T a` | | `T` |
| `icmp` · `fcmp` | `PREDICATE T a, b` | | `i1`, or a vector of them |
| `select` | `T c, T a, T b` | | the type of `a` |
| `phi` | `T [ a, %from ], ...` | | `T` |
| `trunc zext sext fptrunc fpext fptosi sitofp bitcast inttoptr ptrtoint` | `T a to T` | | the second `T` |
| `alloca` | `T [, T count] [, align N]` | | `ptr` |
| `load` | `[atomic] [volatile] T, ptr p [ORDERING] [, align N]` | | `T` |
| `store` | `[atomic] [volatile] T a, ptr p [ORDERING] [, align N]` | | none |
| `getelementptr` | `[inbounds] [nuw] T, ptr p, T i, ...` | | `ptr` |
| `extractvalue` · `insertvalue` | `T a, N, ...` · `T a, T b, N, ...` | | the part the indices lead to · `T` |
| `call` | `T [(T, ..., [...])] CALLEE(T [align N] a, ...)` where the callee is `@name`, `%pointer` or `asm [sideeffect] "text", "constraints"` | | `T` |
| `ret` · `unreachable` | `void` or `T a` · nothing | | none |
| `br` | `label %to` or `i1 c, label %then, label %else` | | none |
| `switch` | `T a, label %default [ T k, label %to ... ]`, the cases a line each or not | | none |
| `atomicrmw` | `[volatile] OPERATION ptr p, T a ORDERING [, align N]` | | `T` |
| `cmpxchg` | `[volatile] ptr p, T old, T new ORDERING ORDERING [, align N]` | | `{ T, i1 }` |
| `insertelement` · `extractelement` · `shufflevector` | `T v, T a, T i` · `T v, T i` · `T a, T b, T mask` | | the vector · its element · a vector as long as the mask |

Predicates, orderings and the operations of `atomicrmw` are LLVM's lists (`llread.cho`); an attribute of a parameter or of a
function other than `noreturn noinline alwaysinline nounwind` and a string, metadata, `tail`, `exact`, a fast-math flag and a
decimal floating-point number are refused, each with the reason of section 5 that fits.

**Vectors are read, and refused only when asked.** N1's issue has the reader refuse a vector; but the compiler's own module has
them (section 3.2), so a reader that refused them could not be tested on the compiler. The reader reads them, notes for each
function the line of its first one, and takes a flag: with `strict` a vector type is a refusal. `--backend roundtrip` reads
without it; `--backend native` reads with it, which is what a code generator with no vectors needs to be told.

**A first block with no label** has a number all the same (LLVM numbers what has no name as it comes: the parameters, that
block, the instructions), and a `phi` may name it by that number. The reader gives it that number when the function ends; found
by the third test module, which is as clang wrote the runtime.

### 10.6 What was measured

```sh
cancho build FILES --std --emit ll --backend roundtrip -o module.ll     # the module read and written back
cancho build | run | test ... --backend roundtrip                       # the same, then clang as usual
cancho test --std compiler/native/llmod.cho compiler/native/llread.cho compiler/native/llbody.cho compiler/native/lltop.cho compiler/native/llprint.cho tests/native/reader_test.cho
```

`--backend roundtrip` is not in `--help`: it is a way to test, not a backend to build with.

| what | result |
|---|---|
| The compiler's module (478,646 lines with the reader in it), read | 0.9 s; writing it takes 7.2 s. Read and written back: 1.2 s on top of the 7.2 |
| The same, for `--host linux`, `darwin`, `linux-aarch64` | all three read; 2,947 functions and 366,000 instructions each at N0's commit |
| What clang makes of the compiler's module before and after (`clang -O2 -c`) | **the same object, byte for byte** |
| The census of the compiler's module before and after | the same line for line: every form counted the same (the gate's test) |
| The compiler built from modules that went through the reader, three times over | stage 2 equals stage 3, **and both equal the compiler built without it** (one sha256) |
| `tests/accept` and `examples` with every build through the reader (stage `walk`) | 133 and 16 fixtures pass |
| The `cancho test` suites of `tests/cancho-tests.txt` through the reader | all 14 pass (the issue says 18; the list has 13, and this adds one) |
| Probes for no system (`freestanding`, `cpu`, `mmio`, `bare_heap`), `clang -O1 -c` before and after | the same objects (the gate's test) |
| A vector, `invoke`, `urem`, `tail`, metadata, an attribute, a quoted name, an unknown target: 18 forms | each refused with its reason and its line |
| Every byte of three modules (5,000 bytes) made each of ten bytes, strict and not; every truncation | each read or refused; none reaches a trap (100,000 reads, 6 s) |
| The reader broken on purpose in seven ways (the printer drops `volatile`; an undefined name, a name defined twice, a vector and an unknown instruction let through; the room's check removed; a hexadecimal number of any length taken) | five were caught by the suite as it was written; the last two had no test, and have one now |
| cancho-os's kernel (0.0.30, `adaf83e`) built by its own `build.sh` with every module through the reader | `kernel.o`, `kernel8.img` and `kernel-virt.elf` are **the same bytes** as without it; the image boots in QEMU 8.2.2 (`raspi3b`) and `./test.sh about 'echo ci' ticks crash about` answers as it should, the trap of `crash` included |

The round trip is stronger than N1 asked: it asked that programs behave the same, and the objects are the same bytes, so the
printer loses nothing clang reads. What it does lose is what clang does not read: comments, and the spacing.

### 10.7 Left for later

- **The room.** `room` is an upper bound that holds for any text; it is four times what the compiler's module uses.
- **`byte_mask64` under the native backend** (section 3.4): still a vector, so `--backend native` refuses a program that
  searches bytes, at the line. N3 decides between a scalar form in the front end and vectors in the code generator.
- **Undeclared intrinsics** are accepted, as clang accepts them; the driver could declare them instead.
- **A layout module** (the sizes and offsets of section 4, from the type table) is N3's first step; the table has what it needs.

---

## 11. The AArch64 encoder (N2)

`compiler/native/a64.cho`: one function a form, the operands checked, answering the 32 bits or -1 for an operand that does not
fit. `compiler/native/a64sys.cho`: the system registers by name. Both are pure, with no trap on any operand, and neither knows
anything of a program: choosing instructions is N3's, and relocations N4's.

### 11.1 The forms

The sections are those of the Arm Architecture Reference Manual for A-profile (DDI 0487), chapter C4, "A64 Instruction Set
Encoding", and C6 for each instruction by name. A register is its number; 31 is the stack pointer or the zero register, as
the form has it. An offset of a branch is counted in instructions.

| form | instructions | section |
|---|---|---|
| `movw` | `movn movz movk` | C4.1.86, move wide |
| `adr` | `adr adrp` | C4.1.86, PC-relative addressing |
| `addsub_imm` | `add adds sub subs` with twelve bits, shifted twelve or not (`cmp cmn`, `mov` to and from `sp`) | C4.1.86, add/subtract immediate |
| `logic_imm`, with `logical_imm` and its inverse `logical_value` | `and orr eor ands` with a logical immediate (`tst`, `mov` of a mask) | C4.1.86, logical immediate |
| `bitfield`, `shift_imm`, `extend` | `sbfm bfm ubfm`; `lsl lsr asr` by a constant; `sxtb sxth sxtw uxtb uxth` | C4.1.86, bitfield |
| `extr` | `extr` (`ror` by a constant) | C4.1.86, extract |
| `addsub_shift` | `add adds sub subs` with a shifted register (`cmp`, `neg`) | C4.1.89, add/subtract shifted register |
| `addsub_ext` | the same with an extended register, the form that takes `sp` | C4.1.89, add/subtract extended register |
| `logic_shift` | `and orr eor ands bic orn eon bics` with a shifted register (`mov`, `mvn`, `tst`) | C4.1.89, logical shifted register |
| `dp2` | `udiv sdiv lslv lsrv asrv rorv` | C4.1.89, data-processing 2 source |
| `dp1` | `rbit rev16 rev32 rev clz cls` | C4.1.89, data-processing 1 source |
| `madd`, `mulh` | `madd msub` (`mul`, `mneg`); `smulh umulh` | C4.1.89, data-processing 3 source |
| `csel` | `csel csinc csinv csneg` (`cset`, `csetm`, `cinc`) | C4.1.89, conditional select |
| `branch`, `branch_cond`, `compare_branch`, `bit_branch`, `branch_reg` | `b bl`; `b.cond`; `cbz cbnz`; `tbz tbnz`; `br blr ret` | C4.1.87 |
| `udf`, `exception`, `eret` | `udf`; `svc brk`; `eret` | C4.1.87; `udf` is C6.2 |
| `hint`, `barrier` | `nop yield wfe wfi`; `dsb dmb isb` | C4.1.87, hints and barriers |
| `system_register`, `sys` | `mrs msr`; `sys` (`tlbi`, `dc`) | C4.1.87, system register move and system instructions |
| `load_store` | `ldr str ldrb strb ldrh strh ldrsb ldrsh ldrsw`, and `ldr str` of `s` and `d`, at an index | C4.1.88, load/store register (unsigned immediate) |
| `load_store_offset` | the same at a byte offset (`ldur stur ...`), post-index and pre-index | C4.1.88, unscaled immediate, immediate post-indexed and pre-indexed |
| `load_store_reg` | the same at a register, extended and scaled or not | C4.1.88, register offset |
| `load_store_pair` | `ldp stp` of two registers of 32 or 64 bits, or two of `s` or `d`: offset, post-index, pre-index | C4.1.88, load/store register pair |
| `load_literal` | `ldr` from a distance | C4.1.88, load register (literal) |
| `exclusive`, `ordered` | `ldxr stxr ldaxr stlxr`; `ldar stlr`, of 8 to 64 bits | C4.1.88, load/store exclusive and ordered |
| `fp2`, `fp1`, `fcmp`, `fcsel` | `fmul fdiv fadd fsub`; `fmov fabs fneg fsqrt fcvt`; `fcmp` (with zero too); `fcsel` | C4.1.90, floating-point data-processing, compare, conditional select |
| `fp_int` | `scvtf ucvtf fcvtzs fcvtzu`, and `fmov` between a register and its floating-point twin | C4.1.90, conversion between floating-point and integer |

That is what N3 needs for the subset of section 3.2: `cmpxchg` and `atomicrmw` are loops of `ldaxr` and `stlxr`, since a
Raspberry Pi 4's processor (Cortex-A72, ARMv8.0) has no `cas`; the 128-bit multiply is `mul` and `umulh`; `llvm.ctlz` is `clz`,
`llvm.cttz` is `rbit` and `clz`. Left out, with the task: NEON, SVE, the cryptography extension, `cas`, pointer authentication.
`llvm.ctpop.i64` has no instruction outside NEON (`cnt`); N3 writes it as arithmetic or takes the one NEON instruction then.

### 11.2 Held to another implementation

`tests/native/a64_vectors.py` writes each form's operands as assembly (150 choices a form, from a generator of its own so that the
file is the same on every machine), has `clang --target=aarch64-none-elf` assemble them, and writes the words to
`tests/native/a64.vectors`: **6,144 vectors for 40 forms**, a line each (`addsub_imm 0 1 1 28 2 0 0 7100005c ; subs w28, w2, #0`).
The script knows how an instruction is written, clang knows what it is, and neither is the encoder. The gate does not run the
script: `tests/native/a64_check.cho` reads the file and needs no assembler.

**The system registers are clang's answers too.** For each of the 171 names `Cpu` accepts (`compiler/bare.cho`), the script
assembles `mrs x9, NAME` or `msr NAME, x9` (both, where both are allowed: 284 lines), takes the fifteen bits out of the word, and
writes them into `a64sys.cho`'s table. So the table is not a second copy of the reference manual typed by hand; and 150 more
vectors name a register by its numbers (`S3_0_C1_C0_0`), which is where the encoder's own layout of the fifteen bits is tested.

| what | result |
|---|---|
| The 6,144 vectors | every one is the word the encoder gives, the first time it was run |
| Every thirteen bits of a logical immediate, decoded, and the encoder asked for that value | the encoder's bits say the same value; 5,334 values for 64 bits and 1,302 for 32, each with one spelling the encoder gives back as it is |
| A million values made of one to three runs of ones | taken exactly when some bits say them |
| 63 calls with an operand out of range | each refused |
| A million tuples of operands for each of the 40 forms, of every size and sign (40 million calls, 4 s) | each answer is 32 bits or a refusal; none traps |
| The encoder broken 189 ways: one bit of each of its 38 constants, one more place for each of its 151 shifts | 188 caught by the vectors; the last is in `logical_value`, which only the suite uses, and the suite catches it |

### 11.3 Not done

- **`adrp` has one vector**, for a distance of zero: with any other, the assembler leaves a relocation and a zero in the word.
  It shares its layout with `adr` (150 vectors); N4, which resolves such a relocation itself, is where it is tested whole.
- **The vectors regenerated on linux-aarch64 and on darwin-aarch64** give the same file, the task says. They were made on
  linux-x86_64 with clang 18.1.3 only; `python3 tests/native/a64_vectors.py --check` is the command, and exits 1 on a difference.
- Nothing called the encoder when this was written; N3 (section 12) does, and brought it into `compiler/cancho.files`.

---

## 12. The first code generator (N3)

`compiler/native/`: `lllayout.cho` (the sizes and offsets of section 4, from the reader's types), `llout.cho` (what is written: the
words, the relocations, where each function is), `a64frame.cho` (constants, slots, copies, a value of the module into a register
or into memory), `a64call.cho` (what crosses a call, and where), `a64gen.cho` (one instruction of the module), `a64fn.cho` (a
function: frame, entry, blocks, branches, end; and `generate`). Pure, with no trap on any module the reader read.

**Every value is in memory** (D5). An instruction of the module is lowered alone: its operands are loaded from their slots into
scratch registers, worked on, and the result stored. Nothing is in a register between two instructions, so no instruction's
lowering knows another's. That is slow on purpose; N9 changes where a value lives, and the lowering goes through the two
functions that fetch an operand and store a result so that "where" can then be a register.

### 12.1 The frame

```
            the caller's arguments that did not fit registers
x29 + 16 ─▶
x29      ─▶ the caller's x29, the return address          stp x29, x30, [sp, #-16]! ; mov x29, sp
            the bytes of each alloca
            a slot for each value; a second for each phi
            the scratch bytes (as large as the largest value any instruction works on)
            the registers x19-x28, d8-d15 the allocation uses (section 17.3; none with --no-registers)
sp       ─▶ the arguments of this function's calls that do not fit registers
```

The stack pointer does not move between the entry and the end, so a slot is at one offset from it throughout, and that offset
is not negative. An `alloca` is bytes of the frame and its value is their address; one whose count is not a number is refused
(the compiler writes none). A slot is the type's size, rounded up to eight bytes, at the type's alignment (at least eight).

**Offsets the instructions do not reach.** A load or a store reaches 4,095 times its size; past that the address is worked out
in `x17` first, in one `add` (to 4 KiB), two (to 16 MiB) or a constant and an `add` (beyond). The frame itself is taken off the
stack pointer the same three ways. `tests/native/gen/tricky.ll` has a function with 5,000 bytes and 2.4 MiB of `alloca`, which
writes at both ends of each and was run.

**The registers.** `x9` to `x15` hold what one instruction works on; `x16` is the address of a name and of what is called
through a pointer; `x17` is an address the immediates do not reach, and a constant on its way to a floating-point register;
`d16` and `d17` are the floating-point operands. All are registers a callee may overwrite, so a function saves nothing but
`x29` and `x30`. *Since N9 slice 2* (section 17.3) a value may live in `x19` to `x28` or `d8` to `d15` instead of its slot; those
are the callee's to keep, and a function saves exactly the ones it uses. The generator itself names none of them: the compiler's own object built with
`--no-registers`, disassembled by `aarch64-linux-gnu-objdump`, has no instruction that does.

### 12.2 Values

| type | in its slot | in a register |
|---|---|---|
| `i1` | a byte, 0 or 1 | bit 0; a parameter and a result are masked on arrival, since the other bits of their register are not defined |
| `i8 i16 i32 i64 ptr` | its bytes | zero-extended to 64 bits when loaded, or sign-extended for the instruction that reads the sign |
| `float double` | its bytes | `s` or `d` |
| `i128` | sixteen bytes, the low word first | never whole: see `mul` and `lshr` below |
| a struct, an array | its bytes, laid out as section 4 | never: copied, in pieces of the alignment its place is known to have |
| a vector | refused, with its line | |

A constant with parts (a struct of constants, a string) is written into memory part by part where it is used. A constant
expression is worked out when the program is built: a name and a number added to it, which is one relocation.

### 12.3 The lowering

`tests/native/lowering.txt` has a line for each instruction and each function of LLVM's own that `tests/native/subset.txt` lets
the compiler write: `lowered`, or `refused` with the reason. A test fails when a form is in one file and not the other.

| instruction | what it becomes |
|---|---|
| `add sub mul and or xor shl lshr udiv` | both operands zero-extended, one instruction of 64 bits, the result stored at its width |
| `sdiv ashr` · `srem` | the same, sign-extended · `sdiv` and `msub` |
| `mul i128`, `lshr i128` by 64 or more, `zext` to and `trunc` from `i128` | `mul`, `umulh` and the two cross products; the high word; a word and a zero; the low word. Any other use of 128 bits is refused |
| `fadd fsub fmul fdiv fneg` | the instruction of that name on `d16`, `d17` |
| `icmp` | `cmp` and `cset`, sign-extended for `slt sle sgt sge` |
| `fcmp` | `fcmp` and `cset`; `one` and `ueq` are two conditions joined |
| `select` | `tst` of bit 0 and `csel` or `fcsel`; for a value in parts, one of two copies |
| `trunc zext sext inttoptr ptrtoint` | the load that extends, the store that cuts; `sext i1` is a negation |
| `bitcast` | the same bytes |
| `fptosi sitofp fptrunc fpext` | `fcvtzs`, `scvtf`, `fcvt` |
| `alloca` | the address of its bytes in the frame |
| `load store` | through the pointer, at the type's width; a value in parts is a copy; `atomic` with `acquire`, `release` or `seq_cst` is `ldar`, `stlr` |
| `getelementptr` | the pointer, plus each index times the size of what it counts; the indices that are numbers are added up when the program is built |
| `extractvalue insertvalue` | a copy of the part's bytes; a copy of the whole and then the part |
| `phi` | nothing where it is written: see the blocks below |
| `br` | `tbz` of the condition's bit 0 over a jump; each jump is an unconditional `b`, which reaches 128 MiB |
| `switch` | a compare a case, in the order written, then the default |
| `ret` | the value into `x0`... or to where `x8` said; the frame given back |
| `unreachable` | `udf #0` |
| `atomicrmw` · `cmpxchg` | a loop of `ldaxr` and `stlxr` (a Raspberry Pi 4's processor has no `cas`) |
| `call` | section 12.4 |
| `llvm.sadd/ssub.with.overflow` · `uadd/usub` | `adds`/`subs` and `cset vs` · `cset cs`/`cc` |
| `llvm.smul.with.overflow` · `umul` | `mul`, `smulh`, and whether the high half is the sign of the low · `umulh` and whether it is zero |
| `llvm.memset` | a loop of byte stores (no call: the module may have no `memset`) |
| `llvm.sqrt` · `ctlz` · `cttz` · `ctpop` | `fsqrt` · `clz` · `rbit` and `clz` · arithmetic on pairs, fours and bytes, and a multiply (NEON has the one instruction) |
| inline assembly | the strings the compiler writes and no other: the trap `udf #0xc11f`; the value barrier (a copy: there is no optimiser to hide from); `mrs`, `msr` and `isb` of a register `Cpu` accepts; `wfi`; `isb`; `tlbi vmalle1` with `dsb nsh` and `isb`; `wfe`, `sev`, `dmb ish`, `dc cvac`, `dsb sy` (with `sev`) and the seven instructions that start another core (docs/cores.md) |
| `insertelement shufflevector extractelement`, and any vector | refused |

**Blocks and `phi`.** A `phi` has two slots. A jump to its block writes the value it has "when come to from here" into the
second; the block, when it begins, moves every `phi`'s second slot into its first. So two `phi`s that read each other (a swap
in a loop) each see the other's old value, with no temporary to choose: the test module has that loop, run for five turns and
for six. Because a jump carries those copies, a conditional branch is a test over one jump to another, never a conditional
jump to a block.

### 12.4 Calls

The rule is the one LLVM applies to the types of the text, since the code this meets (the C library, and for now any function
clang still compiles) was compiled by it:

- a value in parts is its scalars, one after another, each as if it were an argument of its own;
- integers and pointers take `x0` to `x7`, floating-point values `d0` to `d7`; then eight bytes of the stack each;
- an array goes whole in registers or whole on the stack; an `i128` takes two registers from an even one;
- a result is in `x0`..., `d0`... the same way; one that needs more than eight registers of a kind is written where `x8` says,
  and the caller passes the address of the result's own slot;
- a function with more arguments than its type names (`printf`) is called the same way on Linux. On macOS it is not, which is
  one reason `--backend native` refuses to make code for that machine (N15).

One walk over the parts of a type (`a64call.walk`) does all five things that need this: counting the stack a call takes, an
argument out, a parameter in, a result out, a result in.

### 12.5 What is written

`llout`: the words of every function, one after another; for each function its record, its first word and the word after its
last; and the relocations, each a kind, a word, a name and a number: `bl name`; `adrp` and `add` of a name this module defines;
`adrp` and `ldr` through the linker's table of addresses for a name it does not. N4 puts them in an object.

### 12.6 How it was run, and what was found

There is no object writer yet, so the code was run by another road: `tests/native/gen_dump.cho` writes the words as assembly
(`.inst 0x...`, and the instruction itself where a name is), clang assembles that and compiles the module's data, and the two are
linked and run under `qemu-aarch64` (`tests/native/gen_run.sh`). The gate has no AArch64 machine and runs none of it; what the
gate holds is that the generator writes again, word for word, the text that was run.

| what | result |
|---|---|
| `tests/native/gen/tricky.ll` (15 functions, every lowered form) | prints what clang's build prints, line for line; the gate keeps its 1,581 words |
| `tests/accept` and `examples`, each built for linux-aarch64 both ways and run under qemu on the same input (150 programs that build alone) | **148 the same.** `word_scan` traps, as it must: it searches bytes with the vector builtin (section 3.4). `process_group_kill` prints what its fixture expects and exits 0 natively, where clang's build did not finish in 20 s under qemu, twice; not looked into further |
| **The compiler itself** (3,245 functions; 19 that use a vector made traps for the run) | 1.78 million instructions, 7.1 MB. It runs: it says its version, checks a program, and **writes the compiler's own module, 29 MB, byte for byte as the clang-built compiler does** (5 min 31 s under qemu) |
| The time from text to code for the compiler's module | 1.1 s, reader included |
| cancho-os's kernel (834 functions) | code for all of it: 422,119 instructions, 1.69 MB. **It does not link**: the kernel's link script refuses an image past 2 MB, and clang's whole object is 0.4 MB. Booting it is N8, and the size is N8's first number |
| The probes for no system, with all 171 registers | code for each (the gate's test) |
| A vector, an `alloca` of unknown size, assembly and a register that are not in the table, `add i128`, an unknown function of LLVM's, a `phi` with no value for a block | each refused with its line and its reason |
| Every byte of a module of most forms made each of fourteen bytes, and every truncation, read and then generated (26,000 modules) | none traps |
| Tables for the code of every size below what is needed | each a refusal |

Two mistakes were found by running and by no review: `cttz` was written as `clz` alone (the test of the name looked at the
wrong letter), which only clang's output for the same module showed; and the pattern for `msr NAME, $0` was one byte too long,
which the kernel's module showed.

### 12.7 Not done

- ~~Objects, and so `--backend native` building anything~~: done, section 13.
- ~~Vectors: `byte_mask64` is still one~~: for the native backend the driver writes it with none, section 13.2. The generator
  still has no vector, and refuses one.
- ~~The hardware ciphers~~: the driver writes the two answers "no" and the traps that the runs above were given by hand,
  section 13.2. The instructions themselves are still not used by the native backend's programs.
- **Speed.** Nothing is measured against clang's code but the 5 min 31 s above, which is mostly qemu's.
- **The stack is not probed.** A frame of megabytes is taken in one step past any guard page.
- macOS (N15). ~~x86-64 (N14)~~: `native-x64.md`.

---

## 13. Objects (N4)

`compiler/native/elf.cho` writes what the generator made as an ELF relocatable object for AArch64, and `cancho build
--backend native` is then a program: the object is linked by the system's linker, started through the same `--clang` as
before, which is given an object and compiles nothing. For a machine with no system, `--emit obj` is the object and nothing
is started at all.

### 13.1 The file

Eleven sections, always the same ones in the same order, so that two runs write the same bytes:

| section | holds |
|---|---|
| `.text` | the functions, one after another, each aligned to 4 |
| `.rodata` | the constants in which no address is written |
| `.data` | the other values of the module, a constant that holds an address among them |
| `.bss` | the values that are all zero (no bytes in the file) |
| `.symtab`, `.strtab` | a symbol for each name the module defines (the `internal` ones first, as the format asks), and an undefined one for each name it only uses |
| `.rela.text` | `R_AARCH64_CALL26` for a call; `ADR_PREL_PG_HI21` and `ADD_ABS_LO12_NC` for the address of a name of the module; `ADR_GOT_PAGE` and `LD64_GOT_LO12_NC` for one of another object |
| `.rela.data` | `R_AARCH64_ABS64` for an address written in a value |
| `.shstrtab`, `.note.GNU-stack` | the sections' names; and the empty note that says the stack is not code |

The generator's relocations (section 12.5) already had these six kinds; the writer gives each its symbol and its addend and
changes no word of the code. There is one `.text`, not a section for each function, so a link drops nothing the program does
not reach: N7 needs that for a kernel, and section 12.6's 1.69 MB is what it costs today.

### 13.2 What the module carries for this backend

The generator has no vectors and none of the processor's cipher instructions, and three pieces of the text the driver writes
are made of them. Asked for the native backend, the driver (`compiler/nativert.cho`, a bit of the feature cell) writes each
another way; asked for LLVM it writes what it always wrote, byte for byte.

| what | for LLVM | for the native backend |
|---|---|---|
| `byte_mask64`, the search of `std.bytes` | four compares of 16 bytes | `@cancho_byte_mask64`: a loop of 64 single compares |
| "has the processor AES and the carry-less multiply?", "has it SHA-256?" | asked of the processor | no, both |
| the functions that use those instructions | the instructions | traps that nothing reaches, since the answers are no |

So the library takes the paths it takes on a processor with no such instruction, which the suites already test. This is
slower, and it is the answer section 3.4 asked for only in part: a search of bytes is 64 loads where it was four.

### 13.3 The gate

Stage `native` of `scripts/gate.sh` builds the programs of stage `walk` that are run (`tests/accept`, `examples`) and every
`cancho test` run of stage `tests` with `--backend native`, and holds each to what its fixture says it prints and to its number
of tests. It runs where the backend has a machine, Linux on AArch64 (a job of its own in CI, `gate-native`); elsewhere it says
it does not run and passes. The programs of `tests/reject` are not run again: a program the front end refuses never reaches a
backend, and `tests/commands/native_elf.sh` holds three of them to the same answer with either.

On every machine, `tests/commands/native_elf.sh` holds the writer to the bytes of the object that was linked and run
(`tests/native/gen/tricky.o.hex`, 9,592 bytes; `llvm-readelf -a` and `llvm-objdump -dr` read it with no warning, and what
`readelf` says is kept beside it), shows that one instruction or one value changed is another object, and builds the four
programs for no system as objects with a `--clang` that does not exist.

### 13.4 What was measured

Linux on x86-64, clang 18.1.3 as the other compiler, `qemu-aarch64` 8.2.2 as the machine. The linker was `aarch64-linux-gnu-gcc`,
given as `--clang`, and for the runs below it left a script at the output that starts the program under qemu, so that the
compiler on x86-64 and the walker could run what they had built.

| what | result |
|---|---|
| `tests/native/gen/tricky.ll` as an object | 9,592 bytes; `llvm-readelf -a` and `llvm-objdump -dr` read it with no warning; linked, it prints what section 12.6's run printed |
| **Every `cancho test` run of `tests/cancho-tests.txt`** (17 runs, 266 tests), built with `--backend native` and run under qemu | **all pass**, with the number of tests each must have. `native_reader`, whose tests damage a module a byte at a time, takes 410 s there |
| **`tests/accept` and `examples`, by the gate's own walker** (134 and 16 programs) | all the examples, and all of `tests/accept` **but two**: `exec_spawn_under` and `exec_spawn_detached_under` print `worker code 127`. Built by clang and run under the same qemu they print the same: the emulator does not start a program by a directory and a name. **On a real machine they pass**: the first run of the CI job of section 13.3 (Linux on AArch64, a GitHub runner) passed the whole stage, these two included, in 9 minutes from the checkout, the compiler's own build from the seed among them |
| **The compiler, built by the native backend, building itself with the native backend** (under qemu), and that one again | the second object and the third are the same 11,673,352 bytes, **and they are the bytes the clang-built compiler writes for the same sources**. 517 s for one build under qemu |
| The compiler's object, from its sources, on x86-64 | 10.6 s with `--backend native`, of which 9.7 s is the front end writing the module; clang takes 45 s for the object alone. 11.7 MB against clang's 5.2 MB |
| The four programs for no system (`freestanding`, `cpu`, `mmio`, `bare_heap`) with `--emit obj` and a `--clang` that does not exist | four objects for AArch64; the LLVM backend, asked the same, fails for want of clang |
| `llvm-nm -u` on the objects | for a program of Linux, functions of the C library and nothing else; for `bare_heap`, the heap's two ends and nothing else. (The first objects also named LLVM's own functions, `llvm.ctlz.i64` and eleven more, as symbols for the linker to find; nothing used them, so every link passed, and `nm` showed it) |
| One `sub` made an `add` in the module, and one value 5 made 6 | each one line of the object's bytes changed: the gate's comparison can fail |

A `cancho test` run built natively was also the first time section 13.2 was run whole: the searches of `std.bytes` and the
ciphers' tests pass with no vector and no cipher instruction in the program.

### 13.5 Not done

- **A section for each function**, and so a link that drops what is not reached: N7.
- **Debug information, and unwinding tables.** A debugger sees symbols and no lines.
- **Vectors and the cipher instructions** in the generator (section 13.2 goes round them).
- **The linker.** On Linux the compiler writes the executable itself by default (N16, [`native-link.md`](native-link.md) section 9.5; `--link system` asks for the system's linker, and `-l`/`-L` choose it); on macOS it is the system's; N7 writes an image for no system without one.
- ~~macOS (N15)~~: [`native-macho.md`](native-macho.md). ~~x86-64 (N14)~~: `native-x64.md` section 11.

---

## 14. The runtime through the native backend (N5)

Most of this task was done by N4 without being asked for: the hand-kept runtime is text the driver writes into the program's
one module, so the native backend reads it with the rest and the object it writes is the whole program. Nothing of the runtime
is given to clang. What N5 adds is the proof, and the gate.

**What the runtime's files needed.** Nothing was widened for them and no line of them was rewritten: the reader of section 10
and the lowering of section 12 already took every form the 16 files without vectors use (the census of section 3 was run over
the module the driver writes, runtime included, which is why). A variadic function of the C library (`open`, `fcntl`,
`syscall`, `printf`) is called as any other on AArch64 Linux, where a variadic argument goes where a named one would; on Apple's
AArch64 it goes on the stack, and that is N15's.

**The three cipher files are not written** for this backend (section 13.2): `hw_sha256` and `hw_aes_gcm` answer no, and the
library's own code runs. `tests/commands/native_elf.sh` reads that in the module (no vector, none of the instructions, and the
question's whole body is `ret i8 0`); that the answers are the published ones is every hash and cipher test of the gate, built
by this backend in stage `native`.

**What an object leaves to the link** is read by `nm`, in `tests/commands/freestanding.sh`: for `bare_heap` with no system, the
heap's two ends and nothing else, with `malloc`, `free` and `main` defined in it by this backend; for a program of Linux, functions
of the C library and no name of the runtime or of LLVM. The test failed on N4's first objects, which named twelve functions of
LLVM's as symbols.

**Stage `native` of the gate now runs command tests** too: the twenty-nine of `tests/native/commands.txt`, which are the ones that
use the runtime hardest (files, directories, sockets, processes, terminals, the ciphers, certificates, TLS). Each test's own
program is built as always and is handed a compiler that asks for the native backend, so every program the test builds and
runs is this backend's; each is named before it runs and has twenty minutes.

This section first said all 55 command tests, and the stage ran them all. **The first run of that on a real machine lost the
machine**: 71 minutes in, the runner stopped answering and left no log, so which test did it is not known. Several command
tests push memory to a limit on purpose, and unoptimised code is some 24 times slower (section 15.1). The list is what is left
when those are taken out; the others wait to be run one at a time where a person can watch.

**On a real machine** (CI, Linux on AArch64) the second run took the list in five minutes and **twenty-nine pass**:
`aead`, `gcm`, `kdf`, `io`, `stdin_bulk`, `filesystem`, `file_writes`, the ten `directory_*`, `close_on_exec`, `process_group`,
`spawn_under` and `spawn_detached_under` (which the emulator could not run), `tty`, `net_bounds`, `net_hosts`, `net_split`,
`listen_host`, `http_client`, `x509`, `x509_verify`. The thirtieth was `tls_scripts`, and it fails there as it does under qemu,
in one scenario of twenty: 64 TLS connections on one thread have thirty seconds between them, and this code does not make
it. That is a deadline missed and not a wrong answer (under qemu the connections that fail all say `timeout`, and how many
varies from run to run), but nothing here proves it, so the test is out of the list by name and comes back with N9.

### 14.1 What was measured

On Linux x86-64, the programs built for `linux-aarch64` by the native backend and run under `qemu-aarch64` 8.2.2 (section 13.4
says how). Of the 55 command tests:

| | |
|---|---|
| pass | **50**: `filesystem`, `file_writes`, the ten `directory_*`, `net_bounds`, `listen_host`, `http_client`, `process_group`, `close_on_exec`, `tty`, `stdin_bulk`, `aead`, `gcm`, `kdf`, `rsa`, `ecdh`, `ecdsa`, `ecdsa_sign`, `x25519`, `x509`, `x509_verify`, `traps`, `memory`, `word_scan` and the rest |
| `spawn_under`, `spawn_detached_under` | fail under the emulator, which does not start a program by a directory and a name; clang's build fails there the same way (section 13.4) |
| `global_state` | the test runs its program under a limit on memory, and qemu itself cannot start under it (`allocate 134217728 bytes for jit buffer`) |
| `region_cache` | the test counts `malloc` with a library loaded before the program (`LD_PRELOAD`), built for the machine it runs on; under the emulator that library is loaded into the emulator |
| `tls_scripts` | 19 of its 20 scenarios pass. The last opens 64 TLS connections on one thread with 30 s to finish; emulated, unoptimised code finishes 33 to 40 of them and the rest say `timeout` |

None of the five is a wrong answer from a program; each is the emulator or the clock.

### 14.2 Not done

- **`tls_scripts` natively**: its scenario with a deadline (above).
- **Twenty-five command tests on a real AArch64 machine** (above): `memory`, `region_cache`, `region_limit`, `global_state`,
  `traps` and the rest that `tests/native/commands.txt` does not name.
- Vector instructions, and the ciphers fast: N9 to N11 help the second, nothing here does.

---

## 15. The compiler builds itself with the native backend (N6)

`scripts/build-standalone.sh --backend native`: stage 1 is built as always (by the seed, through clang); stage 2 by stage 1
with `--backend native`; stage 3 by stage 2 the same way; and the script fails unless stage 2 and stage 3 are the same file.
Between the compiler's sources and stage 2's object there is then no clang and no LLVM; `clang` is still the name the system's
linker is started by. A job of CI on Linux on AArch64 (`native-self-build`) does this on every change, and then runs stage
`walk` of the gate with the compiler it made: a compiler this backend miscompiled would refuse, accept or build some fixture
differently.

### 15.1 What was measured

Under `qemu-aarch64` 8.2.2 on Linux x86-64, since that is the AArch64 machine there was; the compilers were cross-built and
linked by `aarch64-linux-gnu-gcc`. The figures of a real machine are the CI job's, which prints them.

| what | result |
|---|---|
| The natively built compiler builds itself natively, and that one again | the second object and the third are the same file (section 13.4), **and the same file the clang-built compiler writes**: the three compilers are one program |
| The text each compiler writes for its own sources (29 MB), clang-built on x86-64, clang-built for AArch64, natively built for AArch64 | the same file, three times |
| The time to write that text | clang-built (`-O2`): 41 s. Natively built: 7 min 19 s. **10.6 times slower**, both emulated, on a machine doing other work |
| The size of the compiler | clang-built 4,262,248 bytes; natively built 10,066,960: 2.4 times |
| The text for each program of `tests/accept` and `examples`, written by the clang-built compiler on x86-64 and by the natively built one under qemu (`--emit ll --host linux-aarch64`) | **150 the same file, none different**; two more are refused by both alike (they are not programs alone) |

**On a real machine** (the CI job's first run: a GitHub runner, Linux on AArch64, at the commit that adds this section):

| what | result |
|---|---|
| Stage 2 against stage 3, both built by the native backend | **the same file** (10,067,768 bytes); the clang-built stage 1 is 4,263,072 |
| Stage 2: the clang-built compiler builds the compiler with the native backend, sources to linked program | 9 s |
| Stage 3: the natively built compiler does the same | 3 min 33 s: **about 24 times slower**. Emulation flattered it: qemu costs optimised code more than it costs this code |
| Stage `walk` of the gate with the natively built compiler | passes: 437 programs refused, 133 built and run, 16 examples. 52 minutes, where the clang-built compiler takes a few |

The slowdown is the price of section 12's "every value in memory", with no instruction chosen for speed and none removed;
N9 to N11 are where it is paid back, and this number is what they are measured against.

### 15.2 Not done

- The whole gate (not only `walk`) with the natively built compiler as the one under test: the job runs `walk`, which is
  every fixture built, run and refused, and that alone is 52 minutes. Until N9 the job is the slowest of CI.
- The seed is still built by clang (decision O3).

---

## 16. The image for no system (N7)

`cancho build k.cho --target aarch64-none-elf --backend native --layout board/pi.layout -o kernel8.img` is the whole build of
a program with no system under it: no linker, no `objcopy`, no assembler from outside. Three pieces, each pure:
`compiler/native/layout.cho` reads the layout, `a64asm.cho` assembles the boot page, `image.cho` places everything, resolves
every address and writes the file.

### 16.1 The layout description

A text the program keeps beside its sources. It is not a linker's script language: it is a list of lines, each one of twelve
words and its operands, read from top to bottom with one number in hand, **the place** (an address). `#` starts a comment.
Numbers are decimal or `0x`; every address in the file is counted from `base`.

| line | what it does |
|---|---|
| `base ADDRESS` | where the machine's memory starts; every other address in the file is added to it. One line differs between two boards |
| `at OFFSET` | the place becomes `base + OFFSET`. It may only go forward |
| `boot FILE` | the boot page: assembly (section 16.3), the file named from the layout's own directory. Its sections are put at the place, in the order the file has them |
| `text` | the functions the image reaches, at the place |
| `rodata`, `data` | the constants, and the values that change, that the image reaches |
| `bss` | the values that start as zero: they take room at the place and no bytes of the file |
| `align N` | the place goes up to a multiple of `N` (a power of two) |
| `skip N` | the place goes up by `N` |
| `symbol NAME` | `NAME` is the place. `symbol NAME = OFFSET` is `base + OFFSET` whatever the place is |
| `limit OFFSET` | refuse the build if the place is past `base + OFFSET`, saying by how much |
| `entry NAME` | where the machine starts (an ELF executable records it; a flat image starts at its first byte, and `entry` must then be that byte) |

Each of `boot`, `text`, `rodata`, `data`, `bss` is written once at most; a program with values of a kind the layout does not
place is refused. The file is the bytes from the first thing placed to the last byte of the last thing placed that has bytes
(`bss` has none); a gap is zeros. cancho-os's link script for a Raspberry Pi, as a layout:

```
base 0
at 0x80000
symbol __text_start
boot boot.S
text
align 4096
symbol __text_end
rodata
align 4096
symbol __rodata_end
data
align 16
symbol __bss_start
bss
symbol __bss_end
limit 0x200000
at 0x200000
symbol __tables
skip 32768
symbol __fault_note
skip 4096
at 0x210000
skip 0x10000
symbol __stage
skip 0x200000
symbol __stage_end
symbol __mapped_start = 0x1000
symbol __copier = 0x2000
align 4096
symbol __cancho_heap_start
symbol __cancho_heap_end = 0x3c000000
entry _start
```

and for QEMU's `virt` the same with `base 0x40000000`. What a linker's script can say and this cannot: an expression, a
pattern of section names, a section made of parts of several files, a load address other than the address the code runs at.

### 16.2 What is placed, and what is dropped

Every name is one of the module's (a function, a value), one of the boot page's labels, or a `symbol` of the layout; a name
used and defined by none of the three is a refusal that names it, and so is a name two of them define.

**What the image does not reach is not in it.** The roots are the boot page (all of it), `entry`, and what they name; a
function or a value is kept when a kept one names it, in code or in a value. This is what `--gc-sections` did for the kernel,
with a section for each function; here the unit is the function and the value themselves, since the image writer has the
code generator's tables and needs no sections to know where one ends. The kept ones stay in the module's order. (The same rule is applied to hosted programs since [`native-link.md`](native-link.md) section 13, at the link and over
the object's own table of symbols and relocations, which is all the hosted path still has there.)

**Addresses.** A call is the distance to its function (26 bits of words). The address of a name is `adrp` and `add`, the page
and the 12 bits below it. A name of "another object", which an object reaches through the linker's table of addresses
(`adrp`, `ldr` from the table), has no table here: every name is in the image, so the `ldr` is rewritten as the `add` it would
have been (the relaxation a linker does). An address written in a value is its 8 bytes. A distance that does not fit its
field is a refusal, with the two names.

### 16.3 The boot page (decision O2)

The owner chose, of the three proposals, **a small assembler**: the boot page stays the assembly file that was reviewed and
that booted a real board, and the compiler assembles exactly the instructions and directives it uses, with the encoder of
section 11. (A file of bytes kept in the repository would need an assembler from outside whenever it changed; the page
rewritten as calls of the encoder in cancho would be a new page nobody has booted, and needs the compiler to run the
program's code while it builds.) The assembler is held to clang's: the same sections, bytes, labels and relocations for the
test sources, checked from a file clang made (`tests/native/asm_vectors.py`), as the encoder's vectors are.

### 16.4 The two files

`--emit image` (what `--layout` means when no `--emit` is given): the flat file, what `objcopy -O binary` wrote.
`--emit exe` with `--layout`: an ELF executable with one loaded segment and the entry, which QEMU's `-kernel` takes for the
`virt` machine. `--emit obj` stays, for a program that wants its own linker.

### 16.5 What was measured

Linux x86-64, clang 18.1.3 and `ld.lld` as the other implementations, `qemu-system-aarch64` 8.2.2 as the machine.

| what | result |
|---|---|
| The probe for no system (`tests/probes/freestanding.cho`) with `tests/native/asm/virt.S` and `virt.layout`, as a flat image and as an ELF executable, in QEMU's `virt` | both print `probe be`: the probe's foreign function was reached with 190. The executable's loaded part is the flat image, byte for byte |
| The same object and boot page linked by `ld.lld` under a script that says what the layout says | prints the same line |
| The build with a `PATH` that has no program in it | it succeeds: the compiler started nothing (the gate's test builds every image so) |
| The size of the probe's image | **20,912 bytes.** `ld.lld` makes 240,336 of the native backend's object, which is one `.text` it cannot drop from (section 13.5): what is not reached is eleven twelfths of the module. From clang's object at `-O2`, with a section a function and `--gc-sections`, `ld.lld` makes 4,880: the native image is 4.3 times that, which is section 12's code and not the image writer's |
| The assembler against clang's, on `tests/native/asm/forms.S` (every form), `virt.S`, **and cancho-os's own `board/boot.S`** | the same sections, bytes, alignments, labels and relocations for all three. cancho-os's file is not in this repository; it was assembled where it is |
| 2,700 single instructions made at random, each given to both assemblers | every line both take gives the same word, and none is taken here that clang refuses |
| Every beginning of the three sources, and thousands of bytes of each replaced by each of twenty | refused or assembled; none traps (`tests/commands/native_asm.sh` runs it for the two kept sources) |
| The layout reader on every beginning of a kernel's layout and every byte replaced by each of fourteen (8,000 texts) | none traps |
| Eight layouts that cannot be followed, a boot page that is not there, and one with an instruction the assembler has not | each refused by the rule, with the name, the number or the line; nothing written |
| **cancho-os's kernel** through `--layout`, with its layout as section 16.1 has it | its boot page assembles, the image is placed, and **it is refused by the layout's own `limit`: the image is 139,856 bytes past the 2 MB where the kernel's tables are.** The linker's image of clang's code is 349,200 bytes; this one would be about 1.71 MB, 4.9 times. Booting it is N8, and needs either smaller code (N9) or the tables moved, which is cancho-os's to decide |

Running against clang found two mistakes in the assembler that no reading had: `mov wzr, #0xff000` was taken as an `orr` whose
destination is then the stack pointer, and `msr` to a register that can only be read was encoded; clang refuses both, and so
does the assembler now. It also found one of clang's: `ldr w0, =V` and `ldr x1, =V` in one section share a 4-byte entry of
the pool, so the second reads past it; the assembler refuses a value loaded in both sizes rather than copy that.

**What the assembler takes** is what cancho-os's page uses and little more; `compiler/native/a64asm.cho` lists it. What clang
takes and it refuses, on purpose: `/* */` comments, upper-case mnemonics, a macro used in a macro, a numbered label of another
section, `.section` with flags other than `"ax"`, arithmetic on `sp` between registers. `ldr r, =NUMBER` is a `movz` when one
says it and an entry of a pool at the end of the section otherwise, as clang does it.

### 16.6 Not done

- **The image writer has no run of damaged inputs of its own**: it is given only what the reader, the generator, the layout
  reader and the assembler accepted, each of which has one, and the gate's script gives it eight layouts it must refuse.
- **cancho-os built this way** (N8): today its image passes its own limit.
- **A map of the image** (where each name went), which a person debugging a kernel wants and a linker gives.
- **Debug information.** An ELF executable from here has one loaded part and no sections or symbols. `llvm-readelf -l` reads it and
  QEMU loads it; `llvm-objdump -d` finds no section to disassemble and says the file ends early.
- **Images for another processor**, and position-independent ones.
- The QEMU run in the gate needs `qemu-system-aarch64`; where there is none the image is made and not booted, and the script
  says so. CI's Linux gate installs it.

---

## 17. Values in registers (N9): the design

This is the design N9's issue asks for before the code, and its numbers are the baseline the code is measured against. Slice 1
(`mem2reg`, section 17.7) is built: `compiler/native/mem2reg.cho`, and what was measured of it is section 17.8. Slice 2 (linear
scan) is built: `compiler/native/regalloc.cho`, corrected in section 17.3 where building it showed the design short, and measured in
section 17.9. Where building it
showed the design wrong or short, the design is corrected below, and each correction says so.

### 17.1 Where the instructions go today

The module the compiler writes of its own sources for the native backend (`--emit ll --host linux-aarch64 --backend native`,
3,746 functions, 431,436 instructions):

| instruction | count | share |
|---|---|---|
| `load` | 133,944 | 31.0 % |
| `call` | 62,235 | 14.4 % |
| `br` | 56,934 | 13.2 % |
| `store` | 51,542 | 11.9 % |
| `alloca` | 34,086 | 7.9 % |
| `extractvalue` | 25,296 | 5.9 % |
| `icmp` | 18,300 | 4.2 % |
| everything else | 49,099 | 11.4 % |

The front end keeps every local in an `alloca` and reads and writes it through `load` and `store`. **32,499 of the 34,086
`alloca`s (95.3 %) are used by nothing but `load`s and `store`s of their own type, at their own address**, and those
account for 127,556 of the loads and 47,673 of the stores. So 207,728 of the 431,436 instructions (48 %) are a variable
being read or written; and under section 12's lowering each such `load` is itself a load from the variable's bytes and a store
to the load's slot, which the next use loads again. In cancho-os's kernel, 31,087 times in 421,006 instructions a value is
stored to a slot and the next instruction loads it back. (Counted with a script over the text; it is not in the repository.)
What stops the other 1,587: the address is stored somewhere (1,414), passed to a call (116), or offset (57).
(Counted again on the module of the commit that adds `mem2reg`, with a script of the same rule: 33,070 of 34,650; of those 2,309 are
aggregates, which slice 1 leaves in memory, section 17.2.)

That is why the order is the issue's: **`mem2reg` first**, as its own step with its own tests, and the allocator after it.

### 17.2 `mem2reg`

A promotable `alloca` is one whose every use is a `load` of its type from it or a `store` of its type to it (not of it).
*Corrected when it was built:* slice 1 asks more of it, so that what it promotes fits one register-sized slot: its type is an
integer of at most 64 bits, `ptr`, `float` or `double` (an aggregate or an `i128` stays in memory), its count is absent or the
constant 1, and no `load` or `store` of it is `volatile` or `atomic`. For each function, on the reader's table, which stays as it
was read; what the pass makes is a side table the generator reads:

1. **Dominators**, by Cooper, Harvey and Kennedy's iteration over reverse postorder, and the **dominance frontiers**.
2. **Where a `phi` goes**: for each promotable `alloca`, the iterated dominance frontier of the blocks that store to it
   (Cytron et al.); only where the variable is live in (a block that loads it before storing it, or reaches one), so that
   no dead `phi` is made.
3. **Renaming**, a walk of the dominator tree with a stack per variable: a `load` is replaced by the value on top of its
   stack; a `store` pushes its value; a new `phi` pushes itself; at each successor the new `phi`s take the value on top.
   A `load` before any `store` reads `undef`, which the generator writes as zero (what the front end never does: it
   initialises every local; the census of section 3 would show it otherwise).
4. The side table: for each instruction, the value that replaces it (a `load`), or that it is gone (an `alloca`, a
   `store`); for each block, its new `phi`s, each with a value for each predecessor. The new `phi`s have ids after the
   module's, and the generator's `phi` lowering (section 12.3: a value per edge, a second slot, the copy when the block
   begins) takes them as it takes the module's own.

*As built*, which is narrower or different in five places:

- **A replaced `load` shares a slot rather than being rewritten at each use.** A value is zero (what a variable never stored
  holds), a local of the function, or an operand of the module (a constant a `store` stored). When it is a local, the `load`
  is given that local's slot in the frame and emits nothing, so every instruction that reads it reads the right bytes with
  no change to the fetch of an operand: this is sound because in SSA the definition of the local dominates the `load`, which
  dominates each of its uses, so between the `load` and a use the local is not defined again without the `load` being run
  again. When it is a constant or zero, the `load` keeps its slot and the constant is written there where the `load` was. A
  chain (a `store` of a promoted `load`) is followed by the pass, not the generator: the walk of the dominator tree meets the
  `load` first, so the `store` stores what replaced it.
- **Per function, one table, laid out once.** The side table is sized by `room(m)` from the most names, instructions, blocks
  and edges any function of the module has, and `promote(m, s, func)` refills it for each function; a table smaller than
  `room(m)` is a refusal (`more code than the room the code generator was given`). The `phi`s, their values and the dominance
  frontiers go in a pool, the rest of the table: `room` gives it 6 cells an instruction, 4 an edge, 4 a block and 256, which
  no function of the compiler comes near (section 17.8).
- **What the pass cannot make sense of is left as it is**, which is always right: a block that does not end with `br`,
  `switch`, `ret` or `unreachable` or has one before its end, a label that names no block, a first block that is jumped to,
  a `store` of a promoted `load` that the walk has not met (no dominance: the module is not SSA), or a pool too small. Then
  every instruction of that function stays, the code generator writes it as section 12 does, and it counts the function
  (`llout.h_left`; none in the compiler's module).
- **Blocks no jump reaches** are not walked: a promoted `load` there reads zero, a `store` there goes. A reached block's new
  `phi` has a value (zero) for such a block that jumps to it, so the jump that is never taken is still written.
- **Pruning computes the whole iterated frontier and keeps only where the variable is live in.** A block in the frontier
  where it is not live has no `phi`, but still joins the worklist, so that what lies past it is found as in Cytron et al.

What it is held to: `opt -passes=mem2reg` is the other implementation. The text it writes cannot be compared with ours (it
names values its own way), so the comparison is the one D4 makes: every program of `tests/accept` and `examples`, and the
compiler itself, built with the pass and without it, run, and their outputs compared; and a count that can fail, the
promoted `alloca`s of the compiler's module against the 32,499 above. No trap on any module the reader read, as for the rest.

### 17.3 Linear scan

After `mem2reg` the values are SSA values with one definition each. For each function:

1. **An order**: the blocks in reverse postorder, each instruction a number, two apart (a move between two instructions has
   a number of its own).
2. **Liveness**, by the usual backward iteration over blocks to a fixed point, sets of value ids as bit sets; then for each
   value **one interval**, from its definition to its last use in that order, widened over every loop it is live across.
   One interval a value, not a list of ranges: simpler, and the price is registers held through holes.
3. **Allocation** (Poletto and Sarkar): the intervals by their start; at each start, the intervals that have ended give back
   their register; if none is free, the active interval that ends last is spilled, to the slot it would have had anyway.
4. **Which registers.** The first version allocates only those a callee must keep: `x19` to `x28` (ten) and `d8` to `d15`
   (eight), saved in the prologue and restored before each `ret` only if used. Then nothing changes at a call, and the
   convention cannot be broken by it. `x0` to `x15` stay what they are today (arguments, results, scratch). Caller-saved
   registers for intervals that cross no call are the second version, measured against the first. *Built* in slice 4: section 20,
   which also lets a value that ends at a call stay in the register it is passed in, and a parameter in the one it arrives in.
5. **Values that never get a register**: aggregates, `i128`, an `alloca`'s address (a frame offset already), and anything of a
   function that has an instruction the generator lowers through memory as a whole (section 12.3). Each keeps its slot.

The generator already goes through two functions to fetch an operand and to store a result (section 12); with an allocation
they read and write the register when the value has one, and the slot otherwise. Section 12's `phi` copies become moves
between registers, in the order that a `phi` reading another's old value needs (the parallel copy is sequentialised; a cycle
is broken through `x17`); a critical edge is split by a block of its own.

*As built* (slice 2), which is different in these places:

- **The positions.** A block begins at a position of its own; each instruction is two after the one before. An instruction
  reads its operands at its position and defines its result at the one after, so an operand whose last use is an instruction
  may give its register to that instruction's result. A `phi` (the module's or a new one) is defined where its block begins.
  The values an edge gives the `phi`s of the block it goes to are used one after the last instruction of the block it leaves,
  where the values live out of that block are too. An interval is the hull of a value's definition, its uses and the
  beginnings and ends of the blocks it is live into and out of; "widened over every loop it is live across" needs nothing
  more, because liveness already makes a value used in a loop live out of the block that goes back to its head.
- **Two intervals that meet at a position overlap**: one is expired only when it ends before the other begins.
- **A value with no use gets no register**, and a function where a value other than a parameter is live into the first block
  (a module not in SSA form) gets none at all. A promoted `load` that is another local (section 17.2) is that local: its uses
  are the local's, and it has the local's register as it has its slot.
- **Which values never get a register** is decided by the value, not by the function. The type rule is the one above
  (integers of at most 64 bits, `ptr`, `float`, `double`); then an `alloca`'s address, a label, a removed instruction. The
  places section 12 lowered by addressing a value's slot directly were made to go through the operand and result functions
  instead, so that no value is excluded for them: a call's arguments and result and a function's parameters and its result
  move between the value's register and `x0`... or `d0`... (`a64call.from_register`, the same walk as section 12.4's, so a
  ninth argument still goes to the stack); `extractvalue` of a scalar loads the part straight into the register; `bitcast`
  between an integer and a floating-point value is an `fmov`; the copies of a value of the side table read the register; and
  what still asks for a value's bytes (`a64frame.in_frame`) is given them in the scratch bytes.
- **What is in a register** is what its slot would give back: a value of fewer than 64 bits zero-extended from the width of its
  access (a byte for an `i1`), so that an instruction that reads it sees the same bits as before; a result of fewer bits is cut
  (`uxtb`, `uxth`, `mov w`) unless what made it already cut it (a compare, a load). An operand to be sign-extended is
  `sxtb`/`sxth`/`sxtw` into a scratch register; otherwise an instruction reads the value's register itself and writes its
  result straight into its own register when the lowering is one instruction that reads before it writes.
- **No edge is split.** The code of a jump is already the edge's own: a conditional branch is a test over one jump to another
  and each case of a `switch` is a compare over its jump (section 12.3), and a `phi`'s value is given on that jump, after the
  condition has been read and before the branch. So the moves for one edge run only when that edge is taken. On that edge a
  register a `phi` is given may only hold, before it, a value that is dead on the edge or one the moves read: a value live into
  the target block overlaps the `phi` where the block begins. The `phi`s that have registers are given their values as one
  parallel copy: a move is made when no move left reads its register; when every move left is read by another, the moves left
  are cycles of registers only (each register is written by one move at most; when no move can be made, the register each move
  left writes is read by another move left, so following them from any move closes a cycle, and a move that reads a constant or
  a slot cannot be on one), and the register of the first is copied into
  `x17` (or `d17`), which the move that read it then reads. The `phi`s in memory are given theirs into their second slots
  first, as section 12 does, and take them when their block begins.
- **The table** is the allocator's part of `mem2reg`'s side table (its region `r_alloc`, sized by `mem2reg.alloc_room` from the
  most names, instructions and blocks a function of the module has), so `--no-registers`, the empty table, runs neither.
- **The registers kept for the caller** are saved just above the outgoing arguments (section 12.1), in pairs (`stp`, `ldp`)
  where two of a kind are next to each other, and restored before each `ret`.

### 17.4 A compare and its branch

An `icmp` whose only use is the `br` after it is not materialised: the branch is the `b.cond` of the compare's flags (built as
section 18.4). 4.2 % of
the instructions are `icmp`, and most are the condition of a `br`.

### 17.5 Switched off

`cancho build --backend native --no-registers` builds as sections 12 to 16 do, with neither `mem2reg` nor the allocation,
so that a program that runs wrongly with them can be bisected to them. It is a flag of the command line, not of the language.
*As built:* `build`, `run`, `test` and `check` take it, and only with `--backend native` (with the LLVM backend it is a usage
error, status 2). The code generator is given an empty side table, so the pass is not run, and the code is the same words as
before it existed: `tests/native/gen/tricky.s` is that code, and `tests/native/gen/vars-no-registers.s` is the code of a module
the pass does change.

### 17.6 What will say it worked

From N9's issue, each able to fail: stage `native`, the native self-build (stage 2 is stage 3) and cancho-os's native job pass
with the step on; a few thousand generated straight-line and loop functions give the same results with it on and off; and
**the step is kept only if the natively built compiler's self-build falls by at least a third**. The figures it is measured
against are section 15.1's: 3 min 33 s for the natively built compiler to build the compiler on a GitHub runner, and the
image size of section 16.5, 1.71 MB for cancho-os, which must come under its 2 MB limit for N8 to boot it.

### 17.7 In slices

1. `mem2reg`, the side table, its use by the generator, `--no-registers`, the differential run. Measured alone. **Done**:
   section 17.8.
2. Liveness, intervals, linear scan over `x19`-`x28` and `d8`-`d15`, register moves for `phi`s. **Done**: section 17.9.
3. The fused compare and branch. **Done**, with the copies of aggregates, the jump to the next block and constant operands:
   section 18.
4. Caller-saved registers, if 2 leaves a third of the self-build time still to find. **Done**, with one end a function: section 20.

### 17.8 What was measured

Slice 1 alone, at the commit that adds `compiler/native/mem2reg.cho`, on Linux x86-64; AArch64 code under `qemu-aarch64` 8.2.2 with
`-L /usr/aarch64-linux-gnu`, programs linked by `aarch64-linux-gnu-gcc ... -lpthread -lm`. Nothing below was run on an AArch64
machine; stage `native` of the gate and the CI job `native-self-build` were not run for it.

```sh
cancho test --std compiler/native/{llmod,llread,llbody,lltop,lllayout,llout,a64,a64sys,a64frame,a64call,a64gen,a64fn,mem2reg}.cho tests/native/mem2reg_test.cho
cancho build F --std --backend native [--no-registers] --host linux-aarch64 --clang a64cc -o OUT   # and OUT run under qemu
```

| what | result |
|---|---|
| The pass over the compiler's own module (`--emit ll --host linux-aarch64 --backend native` of `compiler/cancho.files`: 3,885 functions) | **30,761 of 34,650 `alloca`s promoted**; 121,907 `load`s replaced, 41,433 `store`s removed, 12,518 new `phi`s. No function left as it is. 0.8 s with the reader |
| Against the count of section 17.1 (32,499 of 34,086, on an older module) | that count was of every type. The same rule counted again by a script over this module: 33,070, of which 2,309 are aggregates this slice keeps in memory and **30,761 are scalars: the pass's number exactly** |
| The side table for that module | 75,746 cells; the most of its pool any function used is 6,816 of 18,698 |
| The compiler's object (`--emit obj`) with the pass and with `--no-registers` | 10,476,504 bytes against 12,277,640; its code and constants (`size`: text) 8,272,240 against 10,073,852, **17.9 % less**. Linked: 8,776,096 against 10,545,568 bytes. Making the object takes 10.2 s against 9.8 s |
| `tests/accept` and `examples` (152 files), each built both ways and run under qemu, the output and the status compared | **149 the same**. 2 are built neither way: `audio_hello` and `aliasing_in_a_slice_of_references` are refused by the front end ("the compiler in cancho has no code for what is here"), the pass never sees them. 1 differed once: `process_group_kill` ended 0 with the pass and did not end in 20 s without it, in a run of four at a time. Run again, 16 times each with eight at a time, it ended 1 four times with the pass and twice without, and alone it passed five times of five both ways: a race of the program under qemu, the same in both builds |
| The same 152 built with `--no-registers` (`--emit obj`) by this compiler and by the compiler of the commit before it | **150 the same bytes**; the 2 above refused by both |
| `tests/native/gen/vars.ll` (front-end style: a swap through a third variable in a loop, a diamond, nested loops, `double` and `float`, `i1` `i8` `i16` through a `switch`, an alloca that escapes, a pointer variable, a block no jump reaches) | 703 words with the pass, 722 without; both linked and run, and both print what clang's build prints (`tests/native/gen/vars.printed`). `tricky.ll` has the same 1,581 words both ways (its two allocas are aggregates) |
| The natively built compiler building the compiler (sources to linked program, `--backend native`), built with the pass and without it, under qemu, one after the other | 496 s with, 633 s without: **21.6 % less**. An earlier pair, the second of which shared the machine: 449 s and 589 s (23.8 %). The two stage-3 compilers and the one the x86-64 compiler built have the same `.text`, `.data` and `.rodata` |
| Tables for the pass of every size below `room` | each a refusal, by the pass and by the code generator |
| Every byte of two modules made each of thirteen and eight bytes, and every truncation, read, then the pass over each function and the code generated with it (about 10,000 modules) | none traps |
| The pass broken on purpose three ways: pruning removed, the renaming's log not given back, the new `phi`s not copied when their block begins | the first two caught by the suite (one and three tests) and all three by `tests/commands/native_gen.sh` (the words of `vars.s`); the last two also make `vars.ll` print wrong numbers when run. A dead `phi` (the first) changes the code but not what the program prints, as it should |

Measured against section 17.6: the self-build falls by about a fifth (21.6 % to 23.8 %), where the step as a whole must reach a
third; slices 2 and 3 are where the rest is to come from. The object is 17.9 % smaller in code, not yet the image size N8 needs
(section 16.5): cancho-os's image was not built for this.

Two mistakes running found and no review: `alloc` is a name of cancho's prelude, which the type checker reports at its use and
not as a name taken (the pass's allocation of the pool is `take`); and `--no-registers` was at first read as a file by the list
of the program's files (`cliprog.files_of_args`), which only building a program with it showed.

### 17.9 What was measured of slice 2

Slices 1 and 2 together, at the commit that adds `compiler/native/regalloc.cho`, on Linux x86-64; AArch64 code under `qemu-aarch64`
8.2.2 as in section 17.8. Nothing below was run on an AArch64 machine; stage `native` of the gate and the CI job
`native-self-build` were not run for it.

```sh
cancho test --std compiler/native/{llmod,llread,llbody,lltop,lllayout,llout,a64,a64sys,a64frame,a64call,a64gen,a64fn,mem2reg,regalloc}.cho tests/native/regalloc_test.cho
GEN_DUMP MODULE.ll registers counts     # tests/native/gen_dump.cho: the words, and what was promoted and allocated
seq 1 100 | xargs -P 4 -I{} sh tests/native/regalloc_random.sh GEN_DUMP {} 50 WORK
```

| what | result |
|---|---|
| The compiler's own module (`--emit ll --host linux-aarch64 --backend native`, 3,988 functions) | 31,369 `alloca`s promoted; **106,602 values given a register, 5,268 that wanted one left in their slots** (4.7 %); no function left without. `gen_dump` over it takes 1.34 s with the allocation and 1.24 s with the pass alone (the reader, the pass, the code, the text) |
| Its words: none, `mem2reg` alone, both | 2,034,653 · 1,575,416 · **1,206,999** (23.4 % fewer than slice 1, 40.7 % fewer than none). `mem2reg` alone is the build of this commit with the allocation made to do nothing, and its words for `vars.ll` are slice 1's `vars.s` exactly |
| The compiler's object (`--emit obj`), with both and with `--no-registers` | `size`'s text 6,878,916 against 10,189,532 (**32.5 % less**; slice 1 alone was 17.9 % less); the files 9,111,656 and 12,421,800 bytes. Making it takes 13.3 s against 13.0 s |
| **The natively built compiler building the compiler** (sources to linked program, `--backend native`, under qemu, one after the other, as in section 17.8) | **377 s with both slices, 710 s with `--no-registers`: 46.9 % less.** A third less is met. Slice 1's pair was 496 s and 633 s on another day; against its 633 s, 377 s is 40.4 % less. The compiler built with both, the two stage-3 compilers it and the `--no-registers` one built, have the same `.text`, `.data` and `.rodata` (by `md5sum` of each) |
| `tests/accept` and `examples` (152 files), each built both ways and run under qemu, output and status compared | **150 the same**; `audio_hello` and `aliasing_in_a_slice_of_references` refused by the front end both ways, as in section 17.8. In a first run, before the fix below, `process_group_kill` ended by the 20 s limit with registers and 0 without, four at a time; alone it ended 0 five times of five both ways, and in the second whole run it was the same: the race of section 17.8 |
| The same 152 built with `--no-registers` (`--emit obj`) by this compiler and by slice 1's | 150 the same bytes, the 2 refused by both; and the compiler's own object, the same bytes |
| **The random differential**: 100 modules of `tests/native/regalloc_random.py` (seeds 1 to 100, 50 functions each: 5,000 functions, a third straight-line, a third loops of `phi`s that swap and rotate with a diamond inside, a third written as the front end writes, with calls of ten arguments and of a `double`), each built by clang and by the generator with and without the step, linked and run under qemu | **all 15,000 results the same three ways**; 280,241 values given registers, 17,089 left in slots. The first run differed on 52 of 100 modules, both builds of ours alike against clang's: `sext i1 true` was 1, a mistake of section 12's generator (the constant was fetched sign-extended, -1, and then negated) |
| `tests/native/gen/vars.ll` and `tricky.ll` with both | 419 words (703 slice 1 alone, 722 none) and 1,162 (1,581); `vars.s` and `tricky-registers.s` are kept, and each, linked and run, printed what clang's build prints (`vars.printed`, `tricky.printed`). `--no-registers` writes `vars-no-registers.s` and `tricky.s` as before |
| cancho-os's kernel (0.0.30) through `board/pi.layout` | **901,280 bytes** (slice 1 alone: 1,335,456; with `--no-registers` it is refused, 139,856 bytes past the 2 MB limit). Booted in QEMU's raspi3b and virt from a scratch copy of cancho-os's tree: `about`, `echo ci`, `ticks` answer, `crash` reports the trap and halts as the slice 1 image does; on virt, with a key built into the image, OpenSSH logged in and ran `about` |
| cancho-os's kernel of 0.0.52 (its `main` after alpibrusl/cancho-os#67: the tools, the heap, the lent clock), with its own `build.sh`, `BACKEND=native` | **refused, 504,616 bytes past the 2 MB limit** (slice 1 alone: 1,200,936 past it); through LLVM it is 790,888 bytes. The kernel grew faster than this step shrank its code, so cancho-os's native boot stays allowed to fail |
| The suite (`native_regalloc`, 9 tests) broken on purpose | intervals never ended (no register given back): 2 tests fail and `vars.s` differs, the code still right (the random run the same 20 of 20); the cycle not kept in `x17`: 1 test fails, 18 of 20 random modules differ; the values an edge uses not made live: the test of the inner loop fails, 3 of 20 random modules differ; the registers not saved at the entry: 1 test fails, every random module differs |

Measured against section 17.6: the self-build falls by more than a third, so the step is kept. The image of the kernel 17.6 measured
is under its limit by more than half, but cancho-os's kernel of today is not under it (the row above): N8 waits on more of N9 (section 18 is that, and the kernel fits after it). What is left is slice 3 (the fused compare and branch) and slice 4 (caller-saved registers), and these: a constant
operand is still put in `x10` before an instruction that could take it as an immediate; a value given back to its slot is in
memory for its whole life, since an interval is not split; and a value is moved into `x0`... for a call one argument at a time.

Mistakes running found and no review: the `sext i1` above, by the random differential and by no test of section 12; `narrow` is a
name of cancho's prelude, as `alloc` was in slice 1 (the function that cuts a result to its width is `a64frame.held`); and a test
module written with `1.0` as a `double` constant, which the reader refuses (LLVM writes the sixteen hexadecimal digits), was seen
only as a trap of the test, which a failed `test.assert` is.

---

## 18. Smaller code (N9 slice 3): the design

Section 17.9 left cancho-os's kernel of 0.0.52 504,616 bytes past the limit of its layout (`limit 0x200000`, the image starting at
`0x80000`: 1.5 MB of code and data). The image must lose about 126,000 instructions. This section is the design of what does it,
written before the code; what was measured of each step as it was built is section 18.6, and where building showed a claim here
wrong it is corrected in place and says so.

### 18.1 Where the instructions go

The kernel's object built natively with slices 1 and 2 (`--emit obj` of the files `build.sh` lists, cancho-os at alpibrusl/cancho-os#67)
has **486,605 instructions**; through LLVM the same files are 188,088. Two counts, both by a script over a build of the generator
that wrote a marker word before each instruction of the module (the markers counted out; neither the script nor that build is kept):
what each instruction of the module became, and patterns in the disassembly.

| instruction of the module | how many | words | of which |
|---|---|---|---|
| `call`, a scalar result and scalar arguments | 16,480 | 63,005 | 14,539 `add x13/x14, sp, #..` (an argument fetched from memory through a register) |
| `br` | 25,945 | 64,386 | `tbz` over two `b`s, and the `phi` moves of each edge |
| `icmp` | 13,045 | 40,526 | a constant into `x10`, `cmp`, `cset` |
| `call` with an aggregate argument and result · result only · argument only | 1,425 · 5,448 · 225 | 39,756 · 38,998 · 3,794 | the overflow checks (4,590 of the 5,448) store both halves of `{i64, i1}` to the result's slot |
| `load` of an aggregate | 2,487 | 38,308 | 15,963 pairs `ldr x15` / `str x15`: a copy from the `alloca` into the load's slot |
| `store` of an aggregate | 2,112 | 33,109 | 14,029 pairs: a copy from the value's slot to the `alloca` |
| `insertvalue` | 2,029 | 28,862 | 6,116 pairs: the whole aggregate copied, then one part written |
| `ret` | 2,745 | 27,931 | the registers kept for the caller restored and the frame given back, at each `ret` |
| `extractvalue` | 11,478 | 16,647 | one load each, mostly |
| the entries | 1,482 | 19,705 | |

What the copies of aggregates are: the front end keeps a value in parts (a struct, a slice's pair) in an `alloca` and passes it
by value, so the commonest shapes are `%v = load T, ptr %s` then `call f(T %v)`, and `%r = call T f(...)` then `store T %r, ptr %s`
(2,054 of the 2,487 loads and 1,710 of the 2,112 stores are of an `alloca` that no instruction uses but whole `load`s and `store`s
of its own type), and chains of `insertvalue`, each the only use of the one before. Each costs a copy of the whole value from
one place of the frame to another, word by word. Of the aggregate `phi`s, select and so on there are none in the kernel.

### 18.2 A. Aggregates that share a place

An aggregate value has a place in the frame (its slot, section 12.1). A copy between two places is unnecessary when the two can
be one place: the value is then *given* the other's place, and the copy becomes a copy of bytes onto themselves, which the
generator does not write. This is decided per function, before the frame is laid out, by a pass of its own
(`compiler/native/share.cho`, `a64share.cho` until N14 made it any generator's), only with registers (the side table not empty): with `--no-registers` every value has its slot and
the code is the same words as before.

Words used: an aggregate `alloca` `A` (no count, or a count of 1) is **private** when every use of its address is the address of
a `load` or a `store` of `A`'s own type that is neither `volatile` nor atomic; otherwise it **escapes**. Positions are the order of
the instructions in their block. A value *shares* `A` when its place is `A`'s bytes; it shares another value when it has that
value's place.

1. **Chains.** `%b = insertvalue %a, ...` where `%a` is a local whose only use is this instruction: `%b` gets `%a`'s place (the
   root's, through a chain). Sound because `%a` is never read after `%b` writes into it. `%a` may be in another block.
2. **A stored value.** `store %v, ptr A`, `A` private, where `%v` (the last of a chain, or alone) is used by nothing but this
   store, every member of its chain is in the store's block, and the first of them (the *root*, at position `R`) is a `call`, a
   `load` or an `insertvalue`: the chain gets `A`'s bytes, so it is written there from `R` on. It is refused when, strictly
   between `R` and the store, any instruction loads or stores `A`; when a value loaded from `A` before `R` is used after `R`; or
   when another stored value of `A` in the block was given `A` at a position after `R`'s (two intervals of `A` may not overlap: the
   store that ends the first is an access of `A` after `R`). The second of the three is also guarded by step 3, which refuses such a
   load `A`'s bytes when a member of the chain is written before its last use; a load that keeps its own slot was copied before `R`.
   Sound because nothing reads `A`'s old contents after `R`, nothing writes `A` before the store, and after the store `A` holds the
   value, as it would. The root reads its operands before it writes its result (a `call` passes its arguments, by value, before
   it is made, and writes the result after; a result written where `x8` says is written by the callee, which cannot reach `A`
   because `A` is private; an `insertvalue` whose aggregate is in the same place copies nothing), so a value loaded from `A` that is
   used by the root itself is still right.
3. **A loaded value.** `%v = load T, ptr A`, not the member of a chain, every use of `%v` in its block and none a `phi`: `%v` gets
   `A`'s bytes when nothing between the load and its last use (exclusive) can write `A`: for a private `A`, no `store` to `A` and
   no root of step 2 of `A`; for one that escapes, no `store`, `call`, `atomicrmw` or `cmpxchg` at all. Sound because every use of
   an aggregate reads it (an `extractvalue`, an argument, a `store`, a `ret`, a `select`, an `insertvalue` that copies it into its
   own place): none writes the place of an operand.

The generator is changed in three places, each of which writes nothing only when the copy would be of bytes onto themselves:
`load` when its result's place is the bytes of the `alloca` it loads; `store` when the value's place is the bytes of the
`alloca` it stores to; `insertvalue` when its aggregate operand's place is its own (it then writes the part only). A value that
shares a place is given no slot of its own, so the frame is smaller too. Also with registers only: an `insertvalue` into `undef`
or `poison` writes its part and leaves the rest as it was (LLVM's `undef` may be anything; `zeroinitializer` is still zeros).
*Corrected when it was built:* not for a type with an `i1` among its parts, which is still written as zeros first. An `i1` is kept
as 0 or 1 in memory (section 12.2), and a part never written would be bytes that are neither, which a `zext` of it would show as
a value no `i1` has. The rest of the saving stays: 5,020 words of the kernel with it for every type, 3,746 without the `i1` ones.

### 18.3 B. A jump to the next block

A function's blocks are written in the order of the module, so a jump to the block written next, when it is the last word of
its block's code, is dropped. With the condition of 18.4 this is also how a conditional branch is laid out: the edge to the next
block is the one that falls through.

### 18.4 C. A branch on a condition

`br i1 %c, label %t, label %f` is today `tbz` of `%c` over one jump, then the other (section 12.3), so that each edge's `phi`
moves run only on that edge. An edge *has moves* when its target block has a `phi` (the module's or a new one). With registers:

- the condition is **the flags** when `%c` is an `icmp` written immediately before the `br` and used by nothing else (the `icmp`
  writes its `cmp` and no `cset`), or the overflow bit of `llvm.*.with.overflow.i64` when the call, its two `extractvalue`s and
  the `br` are written one after another and the bit is used by nothing else; else **a register**, tested by `cbz`/`cbnz` (a value
  `i1` is 0 or 1 in a register and in its slot, section 12.2);
- an edge with no moves is a conditional branch to its block (`b.cond`, `cbnz`); an edge with moves is a jump after its moves,
  reached by a conditional branch over it; the last jump is dropped when its block is the next (18.3); when the true edge's block
  is the next and the false edge has no moves the condition is inverted, so that the true edge falls through.

A conditional branch reaches 1 MiB; a function's code is not known to be shorter until it is written. So the function is
written, and if any conditional branch to a block does not reach, it is written again with each edge a `b` (which reaches
128 MiB), as section 12 writes it. The reach is a parameter of the generator, so that a test can make it short.
*As built:* the long form keeps the layout and the fused conditions, and writes each conditional branch to a block as a
conditional branch over the next word, which is a `b` to the block. A branch over the moves of an edge (both edges have moves) is
given its distance at once; it is refused (`a frame or an offset larger than the native backend reaches`) if one edge's moves
are more than a mebibyte of code, which no `phi` copy comes near.

### 18.5 D. A constant operand

`add`, `sub`, `icmp` against a constant that fits twelve bits (or twelve shifted by twelve): the instruction's immediate form,
and the negated constant with the other instruction (`add` of -5 is `sub` of 5). `and`, `or`, `xor` with a constant that is a
logical immediate (`a64.logical_imm`): that form. An `icmp eq`/`ne` with zero whose result is a branch's condition: `cbz`/`cbnz`.
*As built*, also: a shift by a constant less than the width is `lsl`, `lsr` or `asr` by it; a case of a `switch` and an overflow
check of `add` or `sub` take the constant as the immediate (the overflow check only a constant of 0 to 4,095 or a multiple of
4,096 below 2^24, with the instruction it names: the flags of `adds` of a number and of a register holding it are the same, and
an unsigned check of the negation would not be); a `store` of zero stores `xzr`. A constant of fewer than 64 bits may be taken as
itself or as its sign-extension, since the result is cut to its width afterwards as before.

### 18.6 What was measured

At the two commits of the slice (step A; steps B, C and D), on Linux x86-64; AArch64 code under `qemu-aarch64` and
`qemu-system-aarch64` 8.2.2 as in section 17.9. Nothing below was run on an AArch64 machine or on a real board; stage `native` of
the gate and the CI job `native-self-build` were not run for it. cancho-os is at alpibrusl/cancho-os#67 (0.0.52), built from a
scratch worktree with its own `build.sh` and `BACKEND=native`; its words are those of `--emit obj` of the same files, counted by
`llvm-objdump -d` (which gave the same numbers as `gen_dump` of the module's text at every step).

```sh
cancho test --std compiler/native/{llmod,llread,llbody,lltop,lllayout,llout,a64,a64sys,a64frame,a64call,a64gen,a64fn,mem2reg,regalloc,a64share}.cho tests/native/share_test.cho    # and branch_test.cho
seq 1 100 | xargs -P 4 -I{} env GEN=share sh tests/native/regalloc_random.sh GEN_DUMP {} 20 WORK
GEN_DUMP MODULE.ll registers counts short     # every conditional branch taken to reach eight words: the long form
```

| step | the kernel's instructions | cancho-os's image against its limit |
|---|---|---|
| slices 1 and 2 (section 17.9) | 486,605 | 504,616 bytes past |
| A, aggregates that share a place | 411,176 (-75,429) | 201,512 bytes past |
| B, the jump to the next block dropped | 404,771 (-6,405, the count of 18.1 exactly) | (not built alone) |
| C, a branch on a condition | 336,442 (-68,329; 40,509 before the mistake below was mended) | (not built alone) |
| D, constant operands | **325,229** (-11,213; 8,601 before the same) | **1,413,360 bytes: under the 1.5 MiB by 159,504** |
| LLVM, for the same files | 188,088 | |

The patterns of 18.1's count, before and after: pairs `ldr x15` / `str x15` 47,230 and 19,276; register-to-register `mov`
32,430 and 27,188; a constant into `x10` or `w10` 18,841 and 7,556; `cset` and a branch on it 9,303 and 2,122; a `b` to the next
instruction 6,405 and 1,779 (a jump over the moves of an edge that ends next to its block, which is not the last word of its block).
The step's numbers (B alone, C alone, D alone) are of `gen_dump` with the others switched off in a copy of the files, which is not kept.

| what | result |
|---|---|
| **cancho-os's kernel booted** | through `board/pi.layout` in QEMU's raspi3b and through `board/virt.layout` in QEMU's virt (with `-nic none` added to a copy of `test.sh`, since the container has no `efi-virtio.rom`, and the forwarded ports moved, since another QEMU of the machine had them): `about`, `echo ci`, `ticks` answer, and `crash` reports the trap and halts, both machines; on virt `net up` brings the link up, `heap` answers, and with a key built into the image (`AUTHORIZED=`) OpenSSH logged in and ran `about`, exit status 0 |
| **The natively built compiler building the compiler** (sources to an object, `--backend native --no-registers` in all three runs, so that each does the same work; under qemu, one after the other, the same day) | **273 s with this slice, 355 s with slice 2's generator, 647 s with `--no-registers`**: 23.1 % less than slice 2, 57.8 % less than none. The three stage-3 compilers have the same `.text`, `.data` and `.rodata` as the one the x86-64 compiler built with `--no-registers` (by `md5sum` of each) |
| The compiler's own object (`--emit obj --host linux-aarch64`) | `size`'s text 5,515,728 against slice 2's 6,924,860 (20.3 % less) and `--no-registers`' 10,289,340; making it takes 12.0 s against 11.8 s |
| `tests/accept` and `examples` (152 files), each built natively with registers and by LLVM, run under qemu, output and status compared | **150 the same**; `audio_hello` and `aliasing_in_a_slice_of_references` refused by the front end, as before. At step A, 149 and `process_group_kill`, whose LLVM build ended by the 20 s limit (alone, it did twice of three; the native build ended 0 three times): the race of section 17.8 |
| The same 152, and the compiler's own object, built with `--no-registers` by this compiler and by slice 2's | **the same bytes**, the 2 refused by both: `--no-registers` writes what it wrote |
| The random differential of section 17.9 (100 modules of 50 functions) | all the same three ways after A, after B to D, and with every conditional branch taken to reach eight words (`short`: in seed 40, 33 of its 53 functions written again in the long form) |
| **The random differential of aggregates** (`share_random.py`, 100 modules of 20 functions, with overflow checks from the second commit) | all the same three ways after A (73,908 values sharing a place) and after B to D, and the same with `short` |
| `tests/native/gen/vars.ll` and `tricky.ll` with registers | 380 words (419 slice 2) and 1,066 (1,162); both linked and run printed what clang's build prints. `--no-registers` writes `vars-no-registers.s` and `tricky.s` as before |
| The tests broken on purpose (`native_share`, 2 tests; `native_branch`, 6; the two random differentials, 20 modules each) | rule 3 not stopped by a store between: unit test and 20 of 20 random modules differ; rule 2 not stopped by an access between: 20 of 20 random, and the unit test once it had that shape (it had not: the shape was added); a chain over a value used twice: the unit test and 18 of 20; a stored value used twice: the unit test and 20 of 20; a value of an `alloca` that escapes not stopped by a call: the unit test and 17 of 20; the inverted condition of a `br` whose true edge is next not inverted: 4 unit tests, 20 and 20 random; the jump to any block dropped: 20 and 20 random; the condition of `cbz`/`cbnz` against zero inverted: 1 unit test (the random modules have no such compare before a branch); the unsigned overflow check of a constant given the other condition: 20 of 20 of the aggregates' random (the others have no overflow check); `cmn` written as `cmp`: 4 and 10 random. Two changes make no program print otherwise: rule 2's refusal of a value loaded before the root and used after it fails the unit test (which expects that chain in its own place) and no random module, since rule 3 then refuses that load its `alloca`'s bytes and it is a copy made before the root writes; and the condition of a `br` forgotten at each other instruction fails nothing (the `br` also checks that the condition is the value it branches on). Both are kept as a second guard |

Measured against N8's need: cancho-os's kernel of 0.0.52 now fits its layout, 159,504 bytes under. The kernel grows; this is about
40,000 instructions of room, a little more than a quarter of what this slice took away.

A mistake running found and no review: the `extractvalue`s of an overflow check were matched by an index operand of kind
`o_int`, where the reader writes `o_index`, so no overflow check was fused and the kernel was 39,033 instructions larger than it
had to be. The unit test of the fused check found it on its first run; the random differentials could not, since the code was
right, only longer. And the gate's bootstrap test found the new file put out of the import closure's order in
`compiler/cancho.files`.

`scripts/gate.sh --skip native` with the stamped compiler of the second commit: every stage passes but three command tests that
fail in this container on `main` too (`cli_origin`, `cli_vcs_lock`: no origin for git; `conn_peer_sock`: no IPv6), after the fix
of the file list above.

What is left: caller-saved registers (slice 4); a value moved into `x0`... one argument at a time; one epilogue a function
instead of one a `ret` (2,745 `ret`s in 1,482 functions of the kernel); the address of an `alloca` stored in a slot and loaded at
each use, where it is a constant offset from the stack pointer; a call's aggregate argument and result still walked through `x14`.

---

## 19. A block that runs, through the native backend (N8)

cancho-os's `src/run.cho` runs each program in a block of its own (`system ... runs (block, at, size) as (...) in { }`,
`docs/bare-system.md` 11e), and that statement was refused with `--backend native` (`unsupported-by-backend`) until the native
backend wrote three things LLVM was given and it was not: the switch between two stacks, the check of the stack's end at every
function, and the trap's way out of a program. So cancho-os could not be built natively at all. This section is the design,
written before the code, and what was measured of it.

### 19.1 What the LLVM path writes for `runs`, and what the native reader lacked

Read from `--emit ll` of `tests/probes/bare_runs.cho` (and `compiler/syscode.cho`, `compiler/driver.cho`, `runtime/bare.ll`):

| what | the form | native, before |
|---|---|---|
| the switch | 28 lines of `module asm` (`.text`, `.p2align 2`, the label `cancho_switch:`, 25 instructions) and `declare void @cancho_switch(ptr, ptr)` | **refused**: the reader takes no `module asm` line |
| the room left on a program's stack, in `@cancho_runs_away` | `call i64 asm "mov $0, sp", "=r"()` | refused: inline assembly it has no instruction for |
| where a trap was called from, in the trap of a module with a block that runs | `call ptr @llvm.returnaddress(i32 0)` | refused: a function of LLVM's own it has no code for |
| the check at every function | `call void @cancho_stack_check()`, first in each function's entry (`emit.header_end`) | not written for the native backend; `@cancho_stack_check` itself (`bare.ll`: an `alloca`, `ptrtoint`, a compare) it had |
| the rest | `noreturn noinline` functions, a call through a loaded pointer (`call void %hook(ptr %at)`), a function's address stored, `llvm.memset` | read and lowered already |

No naked function and no other inline assembly is in the module. The census against `tests/native/subset.txt` of the probe's
module as the native backend is now given it found two more forms nothing had counted, a constant `getelementptr inbounds` as
the address of a `store` (what is lent, stored in `@cancho_sys_lent`); the generator lowered them already.

### 19.2 The switch: one list, two assemblers, the same words

Three ways were open: the reader takes `module asm` and the native backend assembles it; or it is given the switch as a function
whose body it knows; or the switch is written in the encoder and nothing in the module says what it is. The last keeps no text
the two backends share, and so nothing that shows they are the same. The first needs `stp`, `ldp`, `ret`, the `d` registers and
`mov` to and from `sp` in `a64asm.cho` (section 16.3), and a way for the object writer and the image writer to put assembled
sections among the module's functions, which neither has; it is the more general road, for a second piece of assembly that
needs it.

**The second is taken.** `compiler/syscode.cho` keeps the 25 instructions as one list (`switch_lines`). For LLVM they are written
as before, as `module asm`, and LLVM's module is byte for byte what it was. For the native backend they are written as

```
define internal void @cancho_switch(ptr %from, ptr %to) naked noinline {
entry:
  call void asm sideeffect "stp x19, x20, [x0, #0]\0A...\0Aret", ""()
  unreachable
}
```

which is also what LLVM's documentation asks of a naked function (assembly and `unreachable`), so clang takes it too. The reader
takes the word `naked` among a function's attributes. A function so marked is written by `a64gen.naked_function` with no
frame, no prologue and no return: its one block may hold `call ... asm` of a text the generator knows and `unreachable`, which
writes nothing; anything else, another text included, is refused (`inline assembly the native backend has no instruction for`,
a rule of the generator, not a trap). The text of the switch is known as a whole string, and its words come from the encoder
(`a64gen.switch_words`: six `stp`, `mov x9, sp`, `str`, four `stp` of `d` registers, the same loads from `x1`, `ret`).

Why this keeps the two backends provably the same: there is one list of instructions in the compiler, and the words are held to
clang's assembler. **The 25 words in LLVM's object (assembled by LLVM from the `module asm`), in the native object (written by
the encoder) and in clang's object of the native form of the module are the same**, and the test holds both of the compiler's
objects, and the native executable, to the words clang's assembler made, recorded in the test as bytes (`freestanding.sh`); it
also holds the native function to its 100 bytes, so that a frame taken around them (which the test showed can work by luck,
below) fails it. A change to the list that the generator does not know is a refusal of the native build, not a wrong switch.

What the switch relies on of the code around it is the calling convention's: a call keeps `x19` to `x29`, `sp` and `d8` to
`d15`, and nothing else. The native backend keeps values across a call only in those (section 17.3, `x19`..`x28`, `d8`..`d15`),
addresses its frame from `sp` and keeps `x29` as the frame pointer, so for it, as for LLVM, a switch is a call that comes back
with what a call keeps.

**The trap's where.** `llvm.returnaddress(i32 0)` is `ldr x9, [x29, #8]`: every function's frame begins with `stp x29, x30,
[sp, #-16]!` and `mov x29, sp` (`a64fn.entry`), so the x30 it was called with is above the frame pointer. Any other depth is
refused. `mov $0, sp` is `add x9, sp, #0`.

**The check at every function** is written for the native backend too (`emit.header_end`): it is the first instruction of
each function's entry, after the native prologue has taken the whole frame and stored the parameters and the registers it
keeps, which is where LLVM's is too.

### 19.3 What is not the same, and why

The native backend's frames are larger than LLVM's (a slot for each value that has no register, section 17), and two numbers of
11e were sized for LLVM's:

- **The stack ends 4 KiB above the heap's end**, so that a frame of up to 4 KiB taken before its check writes nothing below the
  stack. LLVM's largest frame in cancho-os's kernel is 2,960 bytes (11e). The native kernel has 24 functions whose frame is over
  4 KiB, the largest 12,896 bytes (measured below). So with the native backend the stack ends **16 KiB** above the heap's end.
- **A kernel's answer needs room on the program's stack**, which `@cancho_runs_away` asks before the module's function runs (16
  KiB with LLVM, or the program fails, why 3). Counted over the call graph of the object (each function's frame and the deepest
  of what it calls, a call back into a function on the path counted once; not a bound, since the kernel's code has recursion),
  the deepest answer of cancho-os's kernel takes **5,488 bytes with LLVM and 27,872 with the native backend** (`connect`; then
  `write` 25,696, `cancho_write_bytes` 25,088). So with the native backend the room is **64 KiB**.

Both are written by `syscode.cho` by the backend the module is for. So a program near the end of its stack can fail sooner when
the kernel is built natively; it would have reached the end sooner anyway, its frames being larger. The value it ends with, why
it fails, and that nothing outside its block is written, are the same: what the tests compare.

### 19.4 Tests that can fail

- `tests/probes/bare_runs.cho` has a fifth program, which calls itself and asks the kernel for something (a flush) at every
  call, so that the room for an answer runs out before the stack does; and the kernel prints where the program that reads past a
  string failed. `freestanding.sh` boots it as LLVM built it and, built natively, as an object linked by `ld.lld`, as an ELF
  executable through `tests/native/asm/virt.layout`, and as an object with `--no-registers`: the same line each time
  (`it runs 1 2 42 s 2 3 1 @ s 3 3 2 s 4 3 3 s 5 3 3 s 1 g d`), and the place the program failed is in the same function of the
  probe in LLVM's ELF and in the native one (`nm`). It holds the switch's words as above, and that the native module has no
  `module asm`, the same number of checks of the stack as LLVM's, and its own two numbers of 19.3.
- `native_gen.sh`: a naked function with other assembly, with an instruction that is not assembly, with a jump, with
  assembly that has a value (there is no frame to keep it in), and `llvm.returnaddress` of depth 1, each refused with its line.
- `native_subset.sh` counts the probe's module as the native backend is given it: the new forms are in `tests/native/subset.txt`
  (`asm "mov $0, sp", "=r"`, the switch's string, `intrinsic llvm.returnaddress`, `word define naked`, `word store
  getelementptr`, `word store inbounds`). `module asm` is not: no module for the native backend has it. `lowering.txt` says that
  `llvm.returnaddress` is lowered and run in `freestanding.sh`, since the address it gives is the same in no two builds and
  `tricky.ll` prints what it computes.

### 19.5 What was measured

On Linux x86-64 with clang 18.1.3, `ld.lld` and `qemu-system-aarch64` 8.2.2 as in section 18.6; nothing on an AArch64 machine or
a real board. cancho-os is alpibrusl/cancho-os#71 (8e7665c, 0.0.55, the first with `runs`), cancho-ssh and cancho-tools at the
commits its workflow pins, built from a scratch worktree with its own `build.sh`; the kernel's instructions and frames are those
of `--emit obj` of the same files, counted by `llvm-objdump -d`.

| what | result |
|---|---|
| `tests/probes/bare_runs.cho`, LLVM's build and the native object, the native executable and the native object with `--no-registers` | **the same line on the serial port** (19.4), each of five programs a hundred times; the program that reads past a string failed in the same function of the probe in both ELFs |
| The switch's 25 words | the same in LLVM's object, the native object, clang's object of the native module, the native executable, and cancho-os's two `kernel8.img` (LLVM's and the native one), once each |
| **cancho-os built natively** | `kernel8.img` **1,482,992 bytes** (LLVM: 800,400), `kernel-virt.elf` 1,487,088 (948,616); the layout's limit is 7.5 MB since cancho-os#70. 342,038 instructions in the object (LLVM: 186,359) |
| cancho-os's workflow steps, run for both images with the workflow's own commands (`./test.sh` copied with its forwarded ports moved): the shell, files on a disk, files written, versions and the record, a lent system, a program reads the disk, the tools against the same tools on this machine, a tool writes, a tool renames, directories, long names, **a program that goes wrong ends alone** (`fail trap`, `fail memory`, `fail deep` on the Pi 3's SD card, the record judged by `checklog.py` and the volume by `fsck.fat -n`; then 300 of them typed into one OpenSSH session on `virt`, all 300 answered `FAILED`), the heap, and a program's whole answer over SSH | **the native image passes every one that LLVM's passes.** One line fails for both, the last of "a program reads the disk": `hash BIG.BIN` (300,000 bytes) on the Pi 3's SD card has not answered within the second `test.sh` gives a line in this container; given three seconds more, both answer the hash `sha256sum` gives. Two failed for the native image only while another job loaded the machine (the servos' bus, and the SD card's `hash` of 154,857 bytes in "a tool writes a file"), and passed run again alone |
| What the check at every function costs, on cancho-os#70 (no `runs`), built natively by `main` and by this change | **+1,431 instructions** (338,690 to 340,121: one `bl` in each of the kernel's functions); the image 1,466,608 to 1,474,800 bytes (one more page of the layout's `align 4096`). LLVM has 7,111 calls of the check, one in each copy of a function written into another |
| Frames | the native kernel's largest is 12,896 bytes and 24 are over 4 KiB; LLVM's largest is 2,800 |
| The room a kernel's answer takes on a program's stack (19.3, over the call graph) | 5,488 bytes with LLVM, 27,872 natively |
| `tests/accept` and `examples` (152 files) built for `linux-aarch64` natively, with registers and with `--no-registers`, by `main` and by this change | **300 objects the same bytes**; the 2 that the front end refuses, refused by both |

The tests broken on purpose, each a change to one line of the compiler, built and given `freestanding.sh`:

| the change | what fails |
|---|---|
| the `d` registers of the switch stored one word lower | the switch's words in the native object; the native probe runs its first program again and again (the registers it came back with were not its own) |
| the trap's where read from `[x29]`, not `[x29, #8]` | the function the program failed in (`cancho_sys_dial_check`, not the probe's) |
| no check at every function with the native backend | the count of checks, and all three native boots stop at the fourth program, which calls itself past its stack |
| a function marked `naked` given a frame as any other | the size of the switch only. **The probe still printed its line**: the switch then saves the frame pointer and stack of its own frame, and the caller's frame record below them happens to hold what it would have restored. So the size is checked |
| `mov $0, sp` written as `sp + 16 MiB` | the fifth program built with `--no-registers`: the room is never asked, the kernel's answer overruns the program's stack, the trap is the kernel's, and the machine stops. With registers the answer (a flush) is small enough that the program's own check ends it first, and that boot passes |
| `naked` taken out of `tests/native/subset.txt`; `llvm.returnaddress` out of `lowering.txt` | `native_subset.sh` names the form; `native_gen.sh` names the difference |
| a naked function's assembly allowed a value | `native_gen.sh`: two words written where a refusal was wanted |

### 19.6 Not done

- **The two numbers of 19.3 are not a bound.** The room for an answer is counted over a call graph whose cycles are cut, and no
  test makes a frame of the native backend larger than 4 KiB at the stack's end (cancho-os's 24 are the kernel's, not a
  program's). A program that recursed to just above the room and then asked the kernel to connect could still overrun it if the
  kernel's own recursion goes deeper than the count; the trap would be the kernel's, and the board would reset, as with LLVM.
- The check could be made before the native prologue takes the frame (a compare of `sp` less the frame with the end), which would
  make the 16 KiB unnecessary; it is in `a64fn.entry`, the register allocator's neighbour, and is left for a slice of its own.
- *Added with edition 15:* two more texts are known, the bodies of `@cancho_el0_run` and `@cancho_el0_left` ([`cpu.md`](cpu.md)
  section 7), 56 and 60 instructions (`a64gen.el0_run_text`, `el0_left_text`, and their words from the encoder, `el0_run_words`,
  `el0_left_words`). Unlike the switch they are naked functions for LLVM too, so one module text serves both backends. A pair of
  `q` registers has no form in `a64.load_store_pair`; it is the pair of `d` registers with the size field 10 for 01
  (`a64gen.el0_pair_q`). `freestanding.sh` holds both objects to the 116 words clang's assembler made of the two lists.
- `module asm` stays outside what the native reader takes; a second piece of assembly in a module would want the assembler of
  section 16.3 and a way to place what it makes, as 19.2 says.
- Stage `native` of the gate runs on Linux on AArch64 only, and was not run; nothing it builds is changed (the 300 objects above).
- cancho-os's own workflow (its native row is still allowed to fail) and its `netout.sh`, `keys.sh`, `agents.sh`: not run here.
## 20. Registers a caller keeps, and one end a function (N9 slice 4): the design

Section 18.6 left four things. This section is the design of the two that are done here, written before the code, and what was
measured of each step as it was built is section 20.5; where building showed a claim here wrong it is corrected in place and says so.

### 20.1 What the generator keeps for itself

Slices 2 and 3 give values only `x19` to `x28` and `d8` to `d15`, which a callee keeps, so that nothing changes at a call; the price
is that every function that uses one saves and restores it, and that ten general registers are all there are. To use the others, the
registers the generator writes without asking were found by reading every place it names one (`a64frame.cho`, `a64gen.cho`,
`a64call.cho`, `a64fn.cho`):

| registers | what writes them |
|---|---|
| `x9` to `x15` | the operands, results and addresses of one instruction of the module, free between two |
| `x16`, `x17` | the address of a name and of what an indirect call calls; an offset the immediates do not reach, a constant on its way to a `d` register, the register a cycle of `phi` moves is broken through |
| `d16`, `d17` | floating-point operands; `d17` is also a value on its way through the stack and the cycle's register |
| `x0` to `x7`, `d0` to `d7` | the arguments of a call, the parameters at the entry, the result at a call and at a `ret`: written at those three places and nowhere else |
| `x8` | the address of a result in memory: read at the entry, written before a call that returns one |
| `x18`, `x29`, `x30` | never: the platform's register, the frame pointer and the return address |

So the registers a caller keeps that no instruction of the module writes are `x0` to `x8` and `d0` to `d7`, between the places
above, and `d18` to `d31`, always. The only instruction that writes all of them is a call that calls: a `call` whose callee is
neither inline assembly nor a function of LLVM's (`@llvm.`), which the generator writes inline (section 12.3; nothing else it
writes is a `bl` or a `blr`).

### 20.2 Which interval may have which register

Positions are section 17.3's. A call is at the position of its instruction `p`; its operands are read at `p` and its result is
defined at `p + 1`. For an interval `[a, e]`:

1. **It meets no call** (no call at a position `p` with `a <= p <= e`): any register of its kind. `x0` to `x8`, `d0` to `d7` and
   `d18` to `d31` are tried before the ones a callee keeps, which cost a save and a restore; of them the highest free is taken, so
   that the low ones, which arguments and results are in, are left for the values below.
2. **It meets one call, at its last position `e`, and is an operand of it**: a value that ends where it is passed. If it is an
   argument passed in a register, `x<k>` or `d<k>`, it may have that register and no other a caller keeps: the arguments are moved one
   at a time, and `x<k>` is written only by the argument that goes in it, which is this value, so every other move that reads this
   value (it passed twice, or as the callee's address) still finds it. A value that is only the callee's address or an argument on the
   stack may have none a caller keeps.
3. **It meets a call anywhere else**: it is live after a call, and only the registers a callee keeps hold it.
4. **It begins where the function does** (a parameter, `a` = 0): the parameters are moved from where the caller put them one at a
   time, so of `x0` to `x8` and `d0` to `d7` it may have only the one it arrives in (and the move is no instruction); `d18` to `d31`
   are free. With 2 or 3 this narrows further: a parameter passed on in the same register.

Which argument goes in which register is worked out by the allocator as `a64call.walk` does for scalars: an integer of at most 64 bits
or a pointer takes the next of `x0` to `x7`, a `float` or a `double` the next of `d0` to `d7`; at the first argument (or parameter) of
another type (in parts, or of 128 bits) the counting stops and no later one has a register of its own, which is always right.

A value that is a call's result prefers `x0` (`d0`), where the call leaves it, and one that a `ret` returns prefers the same: when it
is free and allowed, the move is no instruction. When no register the interval may have is free, the active interval of its kind that
holds one it may have and ends last is given back to its slot, if it ends after this one; otherwise this one keeps its slot
(section 17.3's rule, over the registers it may have).

Only the registers a callee keeps are saved at the entry and restored at the end.

The data: four cells more a value (the last call it is an operand of, the register it is passed in there, the register it arrives in,
and the register it is best in), and one a position (how many calls come at or before it, so that whether an interval meets a call,
and how many, is a difference of two cells). *Corrected when it was built:* the design said three, folding the last two into one; but one
is a bound and the other a wish (a call's result is best in `x0` and may have any register; a parameter may have no other of `x0` to
`x8` than its own), so they are two.

What will say it is right: a unit test each for 1 to 4 (a value live across a call in a register a callee keeps, a value passed in
its own argument register, a parameter left where it arrives, a result left in `x0`), each shown able to fail by the allocator broken
to allow what it must not; the random differentials of sections 17.9 and 18.6 with the step on; the 152 programs against LLVM; the
self-build's fixed point.

### 20.3 One end a function

With registers, the first `ret` of a function written is its end as before (the registers a callee keeps restored, the frame given
back, `ret`), and each later `ret`, once its value is in `x0` or `d0`, is a `b` to that end. 2,745 `ret`s in 1,482 functions of
section 18.1's kernel each wrote the end again.

### 20.4 Not in this slice

An `alloca`'s address (an offset from the stack pointer, stored in a slot at the `alloca` and loaded at each use); a call's arguments
moved as one parallel copy (rule 2 keeps only the ones already in place); a call's aggregate arguments and results walked through
`x14`. Section 20.5 says what the first was measured to be worth.

### 20.5 What was measured

At the commit of the slice, on Linux x86-64; AArch64 code under `qemu-aarch64` and `qemu-system-aarch64` 8.2.2 as in section 18.6, on
a machine other work shared (a load of 3 to 9). Nothing below was run on an AArch64 machine or a real board; stage `native` of the
gate and the CI job `native-self-build` were not run for it. cancho-os is at its 0.0.55, built from a scratch worktree with its own
`build.sh` and `BACKEND=native`; its instructions are those of `--emit obj` of the same files, counted by `llvm-objdump -d`, and agree
with `gen_dump`'s words for the module's text.

```sh
cancho test --std compiler/native/{llmod,llread,llbody,lltop,lllayout,llout,a64,a64sys,a64frame,a64call,a64gen,a64fn,mem2reg,regalloc,a64share}.cho tests/native/regalloc_test.cho    # and branch_test.cho
seq 1 100 | xargs -P 3 -I{} sh tests/native/regalloc_random.sh GEN_DUMP {} 50 WORK      # and GEN=share ... {} 20
```

| step | cancho-os's kernel: instructions | its image (`kernel8.img`) |
|---|---|---|
| slice 3 (section 18), for 0.0.55 | 338,690 | 1,466,608 bytes |
| 20.2, registers a caller keeps | 324,490 (-14,200, 4.2 %) | 1,409,264 |
| 20.3, one end a function | **317,597** (-6,893) | **1,384,688** (-81,920 against slice 3) |

What moved, in the kernel's disassembly, slice 3 against this slice: `stp`/`ldp` of `x19` to `x28` 11,891 and 5,166; `str`/`ldr` of
them at the stack pointer 4,286 and 3,034; `ret` 2,811 and 1,509 (at most one in each of the 1,510 functions); register-to-register `mov` 27,539
and 22,858. The `mov`s left are mostly arguments moved into `x0`... from the registers a callee keeps, which rule 2 does not reach
(20.4). *Corrected by section 29.6:* those are mostly values that are still live after the call, or were live across an earlier one, and so
are in a register a callee keeps whatever rule 2 says; making the arguments one parallel copy reached 460 of the compiler's 61,786 such
moves. What reaches them is an interval split at a call (candidate 4 of `native-gap.md`).

| what | result |
|---|---|
| **The natively built compiler building the compiler** (sources to an object, `--backend native --no-registers` in both runs, under qemu, one after the other) | two pairs, at a load of 8 to 13: **300 s with this slice and 313 s with slice 3's generator**, then in the other order **258 s and 287 s**: 4 % and 10 % less, within what the machine's other work moves a run by, so less than slice 3's 23 % and not measured more closely than that. The objects the two wrote are the same bytes, and the same as the x86-64 compiler's with `--no-registers` |
| **The fixed point** | the natively built compiler of this slice building the compiler with registers (281 s) writes the same object, byte for byte, as the x86-64 compiler writes for it: stage 2 and stage 3 have the same code |
| The compiler's own object (`--emit obj --host linux-aarch64`) | `size`'s text 5,315,268 against slice 3's 5,565,004 (4.5 % less) and `--no-registers`' 10,392,276 |
| `tests/native/gen/vars.ll` and `tricky.ll` with registers | 306 words (slice 3: 380) and 931 (1,066); both, linked and run, printed what clang's build prints (`vars.printed`, `tricky.printed`); `vars.s` and `tricky-registers.s` are that code. `--no-registers` writes `vars-no-registers.s` and `tricky.s` as before |
| `tests/accept` and `examples` (152 files), each built natively with registers and by LLVM, run under qemu, output and status compared | **150 the same**, counting `process_group_kill`, whose LLVM build ended by the 20 s limit in the run of three at a time and once in three alone (the native build ended 0 each time: the race of section 17.8); `audio_hello` and `aliasing_in_a_slice_of_references` refused by the front end, as before |
| The same 152, and the compiler's own object, built with `--no-registers` by this compiler and by slice 3's | **the same bytes**, the 2 refused by both |
| The random differentials (100 modules of `regalloc_random.py` of 50 functions, 100 of `share_random.py` of 20), each by clang and by the generator with and without registers | **all the same three ways**, after 20.2 and after 20.3: 293,378 values given registers, 3,952 left in slots (slice 2's run of the same modules: 280,241 and 17,089). With every conditional branch taken to reach eight words (`short`), 30 of each, the same |
| cancho-os's kernel booted | through `board/pi.layout` in QEMU's raspi3b and through `board/virt.layout` in QEMU's virt (a copy of `test.sh` with `-nic none` and its forwarded ports moved, as in section 18.6): `about`, `echo ci`, `ticks`, `heap` answer and `crash` reports the trap and halts as slice 3's image does; on virt `net up` brings the link up, and with a key built into the image OpenSSH logged in and ran `about`, exit status 0 |
| The tests broken on purpose (`native_regalloc`, 10 tests; `native_branch`, 7; the two random differentials, 20 modules each) | a value that meets a call anywhere allowed the registers a caller keeps (rule 3 removed): 1 unit test, 20 and 20 random; the register a value is passed in not required (rule 2 allowing all of them): 1 unit test, 20 and 20; a parameter not held to the register it arrives in (rule 4 removed): 1 unit test, 9 and 1 random; every `ret` writing the end again: 2 unit tests (the code is right, only longer); the jump of a later `ret` one word past the end: the unit test that follows it |
| `alloca`s of the kernel's module that stay `alloca`s | 919 of 13,480 (the rest are promoted); 548 of them are used only as the address of `load`s and `store`s (3,764 uses), whose address would be computed from `sp` in as many words as it is loaded; the 548 `add`/`str` pairs at the `alloca`s are about 1,100 instructions, 0.3 % of the kernel, which is why 20.4 leaves it (counted by a script over the module's text, not kept) |

`scripts/gate.sh --skip native` with the stamped compiler: every stage passes but the command tests that fail in this container on
`main` too (`cli_origin`, `cli_vcs_lock`: no origin for git; `conn_peer_sock`: no IPv6), and `http_server`, which failed once in the
gate's run and passed alone, where slice 3's compiler, run alone just after, failed it twice in another of its tests: the load of the machine.

What is left: a call's arguments moved as one parallel copy, so that a value need not be in a register a callee keeps only to be
passed (the largest share of the `mov`s above; *corrected by section 29.6*, where it was done: the share it reaches is small, since most of
those `mov`s read values live after the call); an interval split at a call rather than kept whole in a register a callee keeps;
the `alloca` addresses of 20.4; a call's aggregates walked through `x14`.

---

## 21. Inlining, and the checks that can be proven away (N10): the design

N10's issue (#851) asks for three things: a small function copied into its caller, an interval for each value of the SSA form, and
the index and overflow checks those intervals prove removed, each counted. This section is the design, written before the code, with
the numbers it starts from; what was measured of each step as it was built is section 21.7, and where building showed a claim here
wrong it is corrected in place and says so.

### 21.1 Where it starts

Counted by a script over the text (`--emit ll --backend native`, the compiler's own sources for `--host linux-aarch64`, and cancho-os
0.0.55's kernel for `--target aarch64-none-elf`, at the commit of section 20); neither script is kept, and the counts the compiler makes
itself (21.5) replace them once it does:

| | the compiler | cancho-os's kernel |
|---|---|---|
| functions; instructions | 4,096; 460,118 | 1,520; 196,654 |
| calls; of them, calls of a function the module defines | 66,977; 57,079 | 25,812; 20,991 |
| of those, the calls of `cancho_trap` (a check's trap) and `cancho_stack_check` | 16,787; 0 | 11,257; 1,434 |
| functions of at most 4, 8, 16, 32, 64 instructions | 800, 844, 1,136, 1,541, 2,303 | 341, 422, 484, 633, 855 |
| the calls of those (a callee counted once a call) | 20,560, 21,189, 25,090, 34,348, 45,727 | 1,122, 1,429, 15,284, 16,368, 18,195 |
| **checks**: a `br` whose first block is `call void @cancho_trap()` and `unreachable` | **16,773** | **11,256** |
| of them, an index (`icmp uge` or `icmp ugt` is the condition) | 6,665 | 5,186 |
| an overflow (`extractvalue ..., 1` of `llvm.{s,u}{add,sub,mul}.with.overflow.i64`) | 9,257 | 4,758 |
| another (a division by zero or of the least number by -1, a shift's amount is not, a float's conversion, ...) | 851 | 1,312 |

The hottest callees of the compiler are `std.buffer`'s (`append`, 4,057 calls; `push`, 1,808; `bytes`, 1,484) and `std.bytes`'s; most
of the tiny ones are the header functions every table of the compiler is read through (`fn h_top() -> [] int { return 0; }`: five
instructions as the front end writes them, an `alloca`-free `ret`). The kernel's step between 8 and 12 instructions is `cancho_trap`
(11,257 calls) and `cancho_stack_check` (1,434): neither is copied, since both have an attribute (`noreturn`, `noinline`). *Corrected when it
was built:* this paragraph first named a callee it had not measured.

### 21.2 Inlining

**What is inlined.** A call `call T @g(args)` is replaced by a copy of `g`'s body when all of these hold:

- `g` is defined in the module, with no attribute (so not `noinline`, `naked`, `noreturn`), no `...` among its parameters, and the
  call names exactly its parameters, none with `align N` and with no explicit function type;
- `g` is not recursive: it is in no cycle of the module's call graph (a function that calls itself, or two that call each other, are
  never copied; a function that calls a recursive one may be);
- `g` has no inline assembly and calls no `llvm.returnaddress` (both mean something about the frame they are in), and an `alloca`
  with a count only of a constant;
- **its size**, the instructions of its body once the calls in it that are inlined are replaced by what they copy, is at most the
  limit. The order is bottom-up over the call graph: a callee's size is known before any caller's. *Added after N10* (21.9): or it is a
  leaf, and its cost, what its copy leaves once `mem2reg` and folding have run, is at most the limit.

**How the table is copied.** As text. The module is read as always; the plan above is made from the reader's table; then the module
is written again by the printer of section 10 (`llprint.cho`), with each inlined call written as the callee's body, and the new text is
read into a new table, which `mem2reg`, the allocation and the code generator are given as they are given any module. So the copy is
a module LLVM can read too: the test of 21.6 gives the inlined text to clang, and a program built from it must do what it did, which
holds the inliner to an implementation it does not share code with. At a call `%r = call T @g(a, b)` in block `B` of the caller:

```
entry:                                   ; the caller's first block
  %c$k.r = alloca T                      ; when T is not void
  %c$k.x = alloca ...                    ; each `alloca` of g, renamed
  ...
B:
  br label %c$k.entry                    ; the callee's first block, renamed
c$k.entry:                               ; g's blocks, each name `x` written `c$k.x`; a parameter written as its argument
  ...
  store T v, ptr %c$k.r                  ; each `ret T v`
  br label %c$k
c$k:                                     ; the rest of B
  %r = load T, ptr %c$k.r
```

`k` counts the inlined calls of the function being written, and a copy inside a copy is named inside its copy's names (`c$2.c$1.x`): no
name the compiler writes has a `$` (counted: none in either module of 21.1), so no name made here can be one the module has. The result
goes through an `alloca` so that `mem2reg` makes the `phi` of the `ret`s (one `ret` is a `store` and a `load` it promotes away). A `phi`
of the caller that names `B` as where it comes from names `c$k` (the last copy's end in `B`) instead, since that is where the jump from
`B` now is. *Corrected when it was built*, twice: the names were first `$k.x`, and the reader takes a `$` at the start of a line for a
sigil, so the text the inliner wrote did not read back (`c$` is the fix, and the test of 21.6 reads every text it writes); and the copy's
`alloca`s were first where the callee had them, in its first block, which in the caller is a block of the loop around the call. The code
generator gives every `alloca` one place in the frame wherever it is, so its code was right; but clang makes an `alloca` outside the first
block anew each time it runs, and the compiler built by clang from its own module inlined at 64 ran out of stack in a loop. Every copy's
`alloca`s (copies of copies too) are now written in the first block of the function being written, so each is made once, as the
generator makes it. A callee's `call void @cancho_stack_check()` is not copied: once copied, its frame is the caller's frame, which the caller's
own check has measured, and the stack pointer does not move after the prologue (section 12), so the copy's check would compare the same
numbers again. The callee itself is still written (it may be called from elsewhere, or have its address taken).

**The limit** is chosen by measurement: the compiler's code and its time to build the compiler, and cancho-os's kernel, at limits 0
(none), 4, 8, 16, 32, 64; the curve is section 21.7 (*as built*, 4 was left out of it, and the default is 16). `--inline N` (not in `--help`, as `--backend roundtrip` is not) sets it for a
build, so that the curve can be measured again; `--no-registers` builds with neither inlining nor what follows, as before.

**What could go wrong, and the answer.** A copy in a loop used its callee's places again each time round, where a call had fresh ones: the
generator gives every `alloca` one place in the frame anyway (section 12.1), the front end stores to every variable before it reads it, and
a cancho reference cannot outlive its callee, so nothing can tell. Frames grow by the
callee's slots; the stack's end has the room of section 19.3, and the larger frames are measured (21.7). A refusal of the code generator
names a line of the module: with inlining, the line would be of a text nobody has seen, so a module the generator refuses after
inlining is generated again without it, and the refusal is the one of the module that was written.

### 21.3 Intervals

After `mem2reg` (section 17.2), for each function, an interval `[lo, hi]` of signed 64-bit numbers for each `i64` value, found by
iterating over the blocks in reverse postorder to a fixed point. Values of other types are not given one; `zext` and `sext` give an
`i64` one from the width they extend.

| value | interval |
|---|---|
| a constant `c` | `[c, c]` |
| `add`, `sub`, `mul` | the exact interval when no two numbers of the operands' intervals can wrap, else every number |
| `extractvalue P, 0` of `P = llvm.sadd/ssub/smul.with.overflow.i64(a, b)` | as `add`, `sub`, `mul` |
| `and a, b` | `[0, hi]` when one operand is `[0, hi]` (the least `hi` when both are) |
| `or`, `xor` | `[0, 2^k - 1]` when both are at least 0 and below `2^k` |
| `urem a, c`, `srem a, c`, `udiv`, `sdiv`, `lshr`, `ashr` by a constant | what the constant bounds: `[0, c - 1]` for `urem`, and so on (the code has each) |
| `zext` from `i1`, `i8`, `i16`, `i32`; `sext` from them | `[0, 2^n - 1]`; `[-2^(n-1), 2^(n-1) - 1]` |
| `select c, a, b`; a `phi` (the module's or `mem2reg`'s) | the hull of the operands' |
| anything else: a `load`, a call's result, a parameter | every number |

**A condition is a fact where it holds.** A block `D` with one predecessor `P`, whose `br i1 %c, %t, %f` goes to `D` on one side only,
knows `c` (if `D` is `t`) or `not c`; when `c` is `icmp PRED x, y` (or `and` of two on the true side, `or` of two on the false), that
is a fact about `x` and `y` in every block `D` dominates. In SSA neither can be another value there: every path to such a block passes
the edge last after their definitions (the argument is in the code's comment). So the interval of `x` *at a block* is its interval
narrowed by the facts of the blocks that dominate it: `x < y` makes `x` at most `hi(y) - 1`; `x <u y` with `y` at least 0 makes `x`
`[0, hi(y) - 1]`; and so on for the others, and the same for `y`. An instruction's operands are taken at its block, a `phi`'s at the
block each comes from. So from `while i < n` with `i` from 0 stepping by one, inside the loop `i` is `[0, MAX - 1]`, `i + 1` cannot
overflow, and the `phi` of `i` is `[0, MAX]`.

**The fixed point.** Every interval starts empty and only grows (each new one is the hull of the old and what the operands give), so the
end is a post-fixed point, which is what makes it sound; a `phi` of the head of a loop (a block that a block it dominates jumps to) that
grows a third time grows to every number on the side it grew, which ends the iteration (a value can do that twice, and every cycle of
values goes through such a `phi` when every loop has one way in). A function the iteration has not ended in 64 passes is given up on: its
checks stay. *Corrected when it was built:* the design widened every value that grew a third time, and so `k & 7` in a loop, which grows
by one each pass until `k`'s `phi` is widened, was widened to every number before the mask could bound it; and a value the iteration
gives no interval (a parameter, a `load`, a call's result) was at first the empty interval rather than every number, which a fact about
it then could not narrow (the first run removed nothing in a loop of `i < len(xs)`, and a program written to see why showed it).

**A sum where its check holds.** *Added when it was built.* `extractvalue P, 0` of an overflow intrinsic whose flag is the condition of a
check, and whose every use is in the block the check goes on to (that block having no other way in), is there the sum itself, not what
wrapped: so its interval is what the operands' ends give, cut to the numbers, even when they could overflow. Without it, `i = i + 1` under
`while i <= n` left `i` with no lower end, and nothing about it could be proven (the mutant of 21.6 that takes `<=` for `<` lived).

**Lengths.** The text does not say which `i64` is a length: a slice is two scalars (`ptr`, `i64`), a parameter's two, or a field of a
struct. So `len(s)` is non-negative only where something shows it: a constant (an array the program wrote), or an interval. The issue's
"from `len(s)`, non-negative" is not taken as an assumption (the issue rules that out), and an index check does not need it: `0 <= i`
and `i < len` together make `i <u len` whatever `len` is.

### 21.4 What counts as a proof, and what is removed

A **check** is a `br i1 %c, label %T, label %O` whose `T` is the block `call void @cancho_trap()` and `unreachable` the front end writes
(`emit.trap_if`). Its kind is the definition of `%c`:

- **index**: `icmp uge a, b` (the check that `a <u b`: an element, a shift's amount, `byte_of`) or `icmp ugt a, b` (that `a <=u b`: the
  ends of a range). Proven when, at the compare's block, `lo(a) >= 0` and either `hi(a) < lo(b)` (`<=` for `ugt`), or a fact there says
  `a < b` (signed or not; `<=` for `ugt`) of these same two values, or for `ugt` `a` is `b` or 0. Two operands are the same value when
  they are one local after `mem2reg`'s replacements, or one constant.
- **overflow**: `extractvalue P, 1` of an overflow intrinsic. Proven when, at the call's block, no two numbers of the operands'
  intervals overflow (signed for `s...`; for `u...` both at least 0 and the result within `[0, MAX]`, or `a >= b` for `usub`).
- **other**: anything else. Counted, never removed.

A proven check's `br` becomes a jump to `O` (an action of `mem2reg`'s side table, `a_jump`, which the allocation reads as no use of
`%c`), its compare is removed when the `br` was its only use, and the trap's call is removed when that edge was the only way to it. For
an overflow check, the call and its two parts are written as before (section 18.4), with the flags left for a branch that is not
written: `adds`, `subs` or the product and its check, and then the jump.
Nothing is assumed: not that a length is non-negative, not that a loop ends, not that a value read from memory is what was stored there.

### 21.5 Counted

`cancho build --backend native --report-checks ...` prints, for the program, each kind's checks, how many were removed and how many are
left. The same counts are kept in the code generator's header for every module, so the tests read them. *As built* (`build`, `run` and
`check`; not in `--help`, which is what `--backend roundtrip` and `--inline N` are not in either):

```
calls inlined: 8590
checks      there  removed  left
index        7608     2337  5271
overflow     9698     1866  7832
other         886        0   886
all         18192     4203 13989
```

`--keep-checks` builds with the analysis off (the counts are still made, and nothing is removed), so that a program that runs wrongly can
be bisected to it as `--no-registers` bisects the registers, and the curve of 21.7 measures inlining alone.

### 21.6 What will say it worked

From the issue, each able to fail:

- **Inlining**: the module after inlining given to clang, for every program of `tests/accept` and `examples` and for the compiler, builds
  programs that print and end as before; the random differentials of sections 17.9 and 18.6 with it on; a unit test each for a callee too
  large, recursive, with an attribute, with assembly, and for a `phi` that names a block a call was in, each shown able to fail by the
  inliner broken to allow it.
- **Soundness**: programs whose checks are needed (an index one past the end in a loop of `i <= n`, an index from a mask one too wide, a
  sum that overflows at the last step, a length from memory) must still trap, with the status they had, built natively; a mutation of
  the analysis that makes an interval wrong (an `and`'s bound one lower, a `<=` taken for `<`, a phi's hull of its first value only, a
  widening that stops early, a fact's sense turned round, a remainder's bound one lower) must be caught by them. *Corrected when it was
  built:* the list first named mutations that make an interval wider (an `and`'s bound one higher, a fact's `- 1` left out), which can
  only prove less; those are caught by the unit tests' counts of what is proven, and the programs are for the ones that prove too much.
- Every program of `tests/accept` expected to trap traps with the same status; the N9 gates pass again (the 152 programs against LLVM,
  the random differentials, the fixed point, cancho-os booted) with the measurements retaken; and the share of index and overflow checks
  removed, for the compiler and for cancho-os, is stated.

### 21.7 What was measured

At the commit of the slice, on Linux x86-64; AArch64 code under `qemu-aarch64` and `qemu-system-aarch64` 8.2.2 as in section 20.5, on a
machine of four cores other work shared at times (the timed runs were made one at a time, at a load of about 1). Nothing below was run on an
AArch64 machine or a real board; stage `native` of the gate and the CI job `native-self-build` were not run for it. cancho-os is its 0.0.56
(the scratch worktree of section 20.5), built with its own `build.sh` and `BACKEND=native`; its instructions are those of `--emit obj` of the
same files, counted by `llvm-objdump -d`.

**The curve** (21.2). Each limit is the compiler built natively with `--inline N --keep-checks` (inlining alone), its code (`size`'s text of
`--emit obj`), the time that compiler takes under qemu to build `gen_dump.cho` and the sixteen files of the code generator to an object (a
frozen copy of them, so that every run builds the same text; twice each), and cancho-os's kernel built with the same flags. Every one of
the natively built compilers wrote the same object for that workload as the x86-64 compiler.

| limit | calls copied (the compiler) | the compiler's code | the workload, two runs | cancho-os: instructions | its image |
|---|---|---|---|---|---|
| 0 (none) | 0 | 5,402,652 | 45.4 s, 45.1 s | 323,010 | 1,409,264 |
| 8 | 4,826 | 5,448,916 (+0.9 %) | 42.5 s, 41.5 s | 326,783 | 1,401,072 |
| **16** | 8,589 | 5,605,252 (+3.7 %) | 37.6 s, 38.7 s | 348,721 | 1,482,992 |
| 32 | 18,329 | 6,502,120 (+20.3 %) | 36.6 s, 38.5 s | 380,820 | 1,593,584 |
| 64 | 26,973 | 7,826,044 (+44.9 %) | 30.0 s, 29.0 s | 492,308 | 1,978,608 |

**Frames** (19.3's stack's end has 16 KiB of room for a frame taken before its check): the kernel's largest at 0 is 12,896 bytes (24 over 4
KiB), at 16 it is 12,272 (26 over 4 KiB), and at 64 it is 25,968, with three over 16 KiB: a kernel built with `--inline 64` that runs
programs in blocks of their own would need that room made larger, which is one more reason 64 is not the default. (Counted from the
`sub sp` of each function of the object; the room a kernel's answer takes, 19.3's 64 KiB, was not counted again.)

**16 is the limit**: it takes 16 % off the workload for 3.7 % more code, and the step to 32 takes nothing more that two runs can tell from
the noise for 16 % more code. 64 takes 22 % more off, for 40 % more code and a kernel image 33 % larger; it stays what `--inline 64`
gives, for a build that wants speed. Why the step from 32 to 64 buys so much more than the one from 16 to 32 was not measured.

**The checks** (21.4), counted by the compiler (`--report-checks`), at the default and with `--inline 0`:

| | the compiler: index | overflow | other | cancho-os's kernel: index | overflow | other |
|---|---|---|---|---|---|---|
| there, `--inline 0` | 6,749 | 9,651 | 882 | 5,185 | 4,758 | 1,309 |
| removed, `--inline 0` | 1,770 (26.2 %) | 1,662 (17.2 %) | 0 | 1,845 (35.6 %) | 1,468 (30.9 %) | 0 |
| there, the default (16) | 7,608 | 9,698 | 886 | 5,188 | 4,806 | 1,672 |
| **removed, the default** | **2,337 (30.7 %)** | **1,866 (19.2 %)** | 0 | **2,015 (38.8 %)** | **1,824 (38.0 %)** | 0 |

With inlining there are more checks, since each copy has its callee's; the share removed is of what is there. The script of 21.1 counted
16,773 and 11,256 on the modules of section 20's commit; the compiler's own counts of today's modules are 17,282 (the compiler has two files
more) and 11,252.

What it bought, apart: removing checks alone (`--inline 0`) takes cancho-os's kernel from 323,010 instructions to 316,439 (2.0 % fewer) and
its image from 1,409,264 bytes to 1,380,592, and the compiler's code from 5,402,652 to 5,375,000 (0.5 %); the workload's time did not move
(45.2 s and 46.3 s against 45.4 s and 45.1 s). The default (both) gives the kernel 341,451 instructions and a 1,454,320-byte image (3.2 %
larger than section 20's 1,409,264, under its layout's 7.5 MB), and the compiler 5,569,400 bytes of code (3.1 % more) and the workload 37.6
s and 38.1 s (16 % less; within two runs, the analysis adds nothing to inlining's time).

| what | result |
|---|---|
| The unit suites | `native_inline` 5 tests, `native_ranges` 14, and the nine `native_*` suites of section 20, all pass |
| `tests/accept` and `examples` (152 files), each built natively (the default) and by LLVM for `linux-aarch64`, run under qemu, output and status compared | **150 the same**, three times; `audio_hello` and `aliasing_in_a_slice_of_references` refused by the front end both ways. `process_group_kill` once differed, by the LLVM build ending by the 20 s limit, and alone five times it did so twice and the native build never: the race of section 17.8. No program there ends by a trap (the three that end other than 0 end 7, both ways) |
| The same 152 with `--backend roundtrip --inline 16`: the text the inliner wrote, built by clang, run here | **150 the same** as LLVM's build of the module as it was written |
| The same 152 and the compiler's own object with `--no-registers`, by this compiler and by section 20's | **the same bytes**, the 2 refused by both |
| `tests/commands/traps.cho`, every program built natively (a wrapper that runs it under qemu) | `ok: traps`: every check that traps with LLVM traps, every program that exits 0 exits 0 |
| `tests/commands/checks_needed.cho`, with LLVM and natively | `ok` both ways: the twelve programs whose checks are needed are killed by the trap, the four whose index checks are each proven (the native build removes all of them) exit 0 |
| The random differentials (100 modules of `regalloc_random.py` of 50 functions, 100 of `share_random.py` of 20) with `INLINE=` at 64: clang, the generator with and without registers, and the inlined text by clang and by the generator | **all the same five ways**; 8,800 and 17,061 calls copied |
| The command tests `native_gen`, `native_subset`, `native_elf`, `native_image`, `freestanding` | their expected outputs, unchanged |
| cancho-os booted (QEMU's raspi3b) | `about`, `heap` answer; on a FAT32 card `fail trap`, `fail memory`, `fail deep` end with `programs.trap`, `programs.memory`, `programs.stack` and the board goes on (`echo` after each); `hash hello.txt` is `4e47996f...b4c8`, which is what `mtype` and `sha256sum` give |
| **The fixed point** | the natively built compiler (the default) building the compiler to an object writes **the same object, byte for byte**, as the x86-64 compiler writes for it (262 s under qemu, while the gate ran beside it: not a time to compare with section 20's) |

The tests broken on purpose. Each mutant of `ranges.cho` was built into the compiler and given `native_ranges` and `checks_needed` (built
natively); each of `inline.cho` and `llprint.cho` given `native_inline`:

| the change | what fails |
|---|---|
| `and` of two numbers at least 0 one below the smaller | 1 unit test; `a_mask_as_wide_as_the_length` exits where it trapped |
| a fact `a <= b` taken for `a < b` in an index's proof | 1 unit test; `one_past_the_end_in_a_loop_of_le`. *Before the sum of 21.3 was added this mutant lived*: `i + 1` under `i <= n` gave `i` no lower end, so nothing in such a loop was proven, mutated or not |
| a new phi's hull of its first value only | 5 unit tests; 6 programs |
| the iteration taken as settled after one pass | 5 unit tests; 6 programs |
| the sense of a fact turned round | 8 unit tests; 1 program |
| `srem` by `c` taken as below `c - 1` | 1 unit test; `a_remainder_as_large_as_the_length` |
| the sum's check proven by the lower ends alone | 3 unit tests; `a_sum_that_overflows_at_its_last_step` |
| `x <u y` narrowing `x` when `y` may be below 0 | 2 unit tests (no program: the front end's lengths are not below 0) |
| a guarded sum taken as exact where its check has not held | 1 unit test (no program: the front end uses a sum only after its check) |
| `and` one above the smaller (proves less) | 1 unit test, no program: as it should be |
| inlining: a cycle of two not taken for recursion; a `phi` not renamed; a parameter not replaced; an attribute allowed; the check of the stack copied; `llvm.returnaddress` allowed; the copy's `alloca`s left where they were | 1, 1, 2, 1, 1, 1 and 2 unit tests |
| inlining: the arguments given to the parameters in the reverse order | 20 of 20 random modules: clang refuses the text |

A program the analysis is not sure of loses nothing: no check that a program here needs was removed, and the counts above are of what was.

`scripts/gate.sh --skip native --jobs 2` with the stamped compiler (40 minutes, with the fixed point's run beside it): stages `fmt`, `files`,
`links`, `seed`, `walk` and `reject` pass (`fmt` once two blank lines were taken out of the new files); of stage `tests`, every test passes
but the three that fail in this container on `main` too (`cli_origin`, `cli_vcs_lock`: no origin for git; `conn_peer_sock`: no IPv6 port
could be used) and `bootstrap`, whose transcript counts the files of the command line's closure, 142 now with `inline.cho` and
`ranges.cho` where it said 140: its expected output is corrected, and run again alone it passes. `duplication`'s count of files walked is
corrected the same way (346), after the copies of `next`, `smaller` and `larger` the new files had were taken out (`llmod.next_record`,
`std.math`).

### 21.8 Not done

- **A limit by heat.** A limit by how often a callee is called, or called in a loop, rather than by its size alone; and what the step of
  the curve from 32 to 64 is made of. Not measured. *Taken up in 21.9*: a leaf is counted by what its copy leaves, which is the heat the text
  shows; a budget by loops was weighed there and not taken.
- **Lengths.** A length the text does not show (a parameter's, a field's, a `load`'s) has no interval; `i < len - 1`, `s[i + 1]` and
  `j < i < len` are not proven (the relational facts are of two values, not of a value and an offset). The `other` checks (a division by
  zero, the least number divided by -1, a float's conversion) are not looked at.
- **A check proven by another check** of a different value (`i < len` from `i + 1 <= len`), and a check moved out of a loop: loop
  transformations are not in N10's scope. *Taken up in section 30*: the index checks of one `x + c` in a stretch with no effect merged into the first; a
  check moved out of a loop weighed there and not done.
- **What is inlined is still written**: a function every call of which was copied stays in the object (its symbol may be called from
  outside, or its address taken); an internal one could go. The kernel's image grows by that. *For a program `--link own` writes, it goes* ([`native-link.md`](native-link.md) section 13): what no
  relocation names is left out, so is such a function; the object (`--emit obj`) keeps it. An image `--layout` writes already left it out by the
  rule of 16.2 (what the image does not reach is not placed), so the sentence before is true of the object and of a kernel the system's linker links.
- Stage `native` of the gate and cancho-os's own workflow (`netout.sh`, `keys.sh`, `agents.sh`) were not run; nor was anything on an AArch64
  machine or a real board.

### 21.9 A leaf counted by what its copy leaves: the design

*Added after N10, for the gap of [`native-wide.md`](native-wide.md) sections 3.2, 3.3 and 10.* The limit of 21.2 counts a function's instructions as
the front end writes them. For the small functions software cryptography is made of, that count is mostly what `mem2reg` and folding take away at once,
so the functions that cost the most time are the ones the limit does not copy. Counted on the TLS bench's module (`tests/programs/tls_prims_bench.cho`,
`--emit ll --backend native`), with `tests/native/inline_dump.cho`'s `costs` (each function's size, cost and mask, as below):

| function | its size (21.2), its own | what the size is made of | checks in it | calls of it in the module |
|---|---|---|---|---|
| `std.crypto.low_mask64(k)` | 22 | a slot, its store and two loads; the branch on `k == 63` and its `ret`; two dead-block jumps; 2 checks of 4 instructions each (`icmp`, `br`, the trap's call, `unreachable`; the overflow check 5) | the shift's amount, `(1 << k) - 1`'s overflow | 1 (`lshr64`) |
| `std.crypto.lshr64(x, n)` | 22, and 46 with `low_mask64` in it | 2 slots, 2 stores, 3 loads; 2 checks; the call | the shift's amount, `64 - n`'s overflow | 3 (`rotr64`, `compress512` twice) |
| `std.crypto.rotr64(x, n)` | 23, and 71 with both | 2 slots, 2 stores, 4 loads; 2 checks; the call | `64 - n`'s overflow, the shift's amount | 10, every one with a number for `n` |
| `std.chacha20.rotl32(x, n)` | 28, and 36 with `m32` (6, copied) | 2 slots, 2 stores, 4 loads; 3 checks | the two shifts' amounts, `32 - n`'s overflow | 4 (`quarter`), each with a number for `n` |
| `std.field25519_51.mac(hi, lo, a, b)` | 54 | 8 slots, 4 stores of the parameters and 4 of the parts, 8 loads; the product, the two carries, 12 `insertvalue`s and `extractvalue`s of the pairs | none | 209 |
| `addw`, `shr51` (the same file) | 34, 20 | the same: slots and pairs | none | |

So none is copied at 16, and none would be at 32. The checks are not the cause in `mac` (it has none) and, in the rotations, the intervals of 21.3
cannot remove them from the function itself, whose `n` is a parameter (every number): they go only in a copy whose `n` is a number, by folding (22.3), not
by the intervals. In a copy with `n` a number, `rotr64` is `ashr`, `and` with a number, `shl` and `or`: 4 instructions. clang copies all of them, folds
`n`, and writes `ror`.

**What was weighed**, measured where it could be (each by `inline_dump` on the module, and the end-to-end numbers of 21.10):

- **(a) Count the size after what `mem2reg` and folding remove, with the arguments a call gives.** Exact per call, but a decision per call: the writer
  (21.2) would need, in each frame of a copy, which of its values are numbers, since a call inside a copy is copied or not by what its caller's call
  gave (`lshr64`'s `n` is a number only inside a copy of `rotr64` whose `n` is). A decision per function is what the plan and the writer share today.
- **(b) A larger budget for a call in a loop.** `rotr64`'s calls are in `compress512`'s loops, but `rotl32`'s are in `quarter`, which has no loop (the
  loop is in its caller), and `mac`'s are in `field25519_51.mul`, straight code: in the text, the heat is one or two calls up. Not taken.
- **(c) Always copy a leaf of at most N instructions**, counted as now: `rotr64` with its two callees is 71 and `mac` 54, so N would be 72, and every
  leaf of the compiler up to 72 instructions would be copied (the compiler's most-called accessors are leaves of 26 to 36 instructions). Not taken alone.
- **(d), what is done: (a) made a decision per function, for leaves (c).** A function is copied when, as before, its size is at most the limit, **or**
  when it is a **leaf** and its **cost** is at most the limit:
  - its **mask**: the parameters every call of it in the module gives a number. A call gives a number when the argument is an integer, `true` or
    `false`, or a value its caller's cost would count as a number (below), where a caller's own parameter counts only when the caller may be copied (no
    attribute, not recursive: its calls are then written in its copies with its arguments in place of its parameters). Found over the call graph from
    every bit down, callers before callees (the walk's order backwards), so one round settles it, and a function no call names has none. It is per
    function, so it is what the worst call gives; a call that gives more is cheaper than counted, never dearer.
  - its **cost**, with its mask's parameters numbers, counted over its text as written, in one pass: nothing for an `alloca`; nothing for a `load` or a
    `store` of a slot that `mem2reg` makes a value (an `alloca` used only as the address of plain loads and stores); nothing for a value that is a number
    once the mask's are (what folding works out, 22.3: the integer operations, comparisons, `select`, `trunc`, `zext`, `sext`, `extractvalue`, an
    overflow check of two numbers, and the load of a slot whose one store stores a number; a slot stored twice, as a loop's variable is, is not);
    nothing for a branch on a number, a jump, `unreachable`, `extractvalue` and `insertvalue` (a pair is taken apart into registers, F1 of
    `native-wide.md`); for the trap of a check, one when the branch before it is on a value that is not a number, else nothing; for a call that is
    copied, the callee's cost; and one for anything else (`ret` included).
  - a **leaf**: once its copies are written, it calls nothing but the trap and `llvm.` intrinsics. The leaf is the heat that the text shows: it is where
    a program's time ends up, and a call's own cost (the arguments moved, the frame, the jump and back) is the largest share of a small one; a function
    that calls something else keeps a call however it is counted.

  `rotr64` costs 8 (`lshr64` 5 with its `n` a number, `low_mask64` 2), `rotl32` 5 (6 with `m32`), `mac` 13, `addw` 6, `shr51` 5: all within 16. The
  limit is the one of 21.2 (`--inline N`, 16 by default), so that `--inline 0` still copies nothing and one number says how far a build copies.

**What can be wrong, and the answer.** The cost is an estimate of the code, and it is optimistic in one place: a caller's parameter is counted a number
for its callee when the caller may be copied, and if the caller turns out too large to be copied, its own body still calls with that parameter, and the
callee copied there is larger than its cost said. It is code size only: a copy is the callee's code, so nothing it computes changes. The plan stays
pure, with no trap on any table (21.2), the stack check is not copied (21.2), and a function with inline assembly, the value barrier's, is still never
copied, so the constant-time mark of 23.2 is counted as before and a copy in a marked function is code of it, as 23.3's row says.

### 21.10 What was measured of the leaf rule

On the machine of 21.7 (Linux x86-64, four cores other work shared at times), at the commit of 21.9's code (`395c116`, then merged with `main` at
`ae9e708`); the compiler before is the one of `b7d7d97`. x86-64 programs run natively; AArch64 programs under `qemu-aarch64`. Nothing was run on an
AArch64 machine or a board.

**The curve, again, on x86-64** (21.7's was AArch64's code under qemu). Each point is the compiler built natively (`--backend native --inline N`, from
the sources of `395c116`, by the clang-built compiler of the rule it measures), its code (`size`'s text), the time that compiler takes to build the
compiler natively (every file of `compiler/cancho.files`, run natively, two runs; four runs, alternated, at 16 and 0), and four primitives of the TLS
bench in instructions one call executes (`scripts/count_prims.py x86`). *All* is 21.9's rule without the leaf: any function by its cost.

| rule | limit | calls copied | the compiler's code | its self-build | SHA-384, 16 KiB | X25519 | ChaCha20-Poly1305 seal, 16 KiB | P-256 verify |
|---|---|---|---|---|---|---|---|---|
| | 0 (none) | 0 | 7,671,950 | 52.1 s, 52.3 s, 53.2 s, 54.1 s | 11,896,569 | 5,793,952 | 13,238,378 | 15,229,983 |
| size (21.2) | 8 | 6,909 | 7,726,770 | 49.4 s, 50.6 s | 11,896,569 | 5,653,113 | 11,856,711 | 14,957,794 |
| size | **16** (before) | 11,313 | 7,985,113 | 48.8 s, 49.9 s, 49.9 s, 51.1 s | 11,896,512 | 5,652,717 | 11,856,669 | 14,601,716 |
| size | 32 | 21,988 | 9,586,827 | 48.3 s, 50.7 s | 8,705,556 | 5,464,162 | 11,771,368 | 13,600,731 |
| size | 64 | 32,270 | 11,325,975 | 44.1 s, 47.0 s | 9,023,391 | 4,835,986 | 9,938,802 | 12,322,885 |
| size, or a leaf by cost | 8 | 9,484 | 8,093,647 | 50.2 s, 50.5 s | 5,432,121 | 5,439,097 | 10,116,410 | 14,217,852 |
| size, or a leaf by cost | **16** (now) | 18,616 | 8,896,035 | 47.8 s, 48.1 s, 48.5 s, 48.8 s | **5,432,064** | **4,835,764** | **9,984,086** | **12,508,232** |
| size, or a leaf by cost | 32 | 33,135 | 10,844,425 | 44.5 s, 44.6 s | 5,432,231 | 4,831,273 | 9,938,799 | 12,327,598 |
| size, or a leaf by cost | 64 | 48,374 | 12,850,950 | 46.0 s, 46.7 s | 5,433,536 | 4,717,181 | 9,796,619 | 12,367,168 |
| size, or any function by cost (*all*) | 16 | 31,790 | 11,184,734 | 45.3 s, 46.6 s | 5,432,064 | 4,835,922 | 9,938,823 | 12,342,486 |
| LLVM (clang -O2) | | | | | 824,475 | 694,512 | 1,630,985 | 2,136,527 |

**16 stays the limit**, with the leaf rule. At 16 it does for the primitives what the old rule did at 64 (SHA-384 better: the size rule at 64 still
does not copy `rotr64` with its callees, 71), for **11.4 % more code** (8,896,035 against 7,985,113), where 64 is 41.8 % more; and the compiler's own
self-build is 3 % faster (the medians, 48.3 s against 49.9 s: the compiler's most-called accessors, `buffer.bytes`, `llmod.cell`, a byte of a slice, are
leaves of cost 12 to 16 that the size rule did not copy). 8 loses X25519 and P-256 (`mac`'s 13 is above it). 32 buys 1 % more of the primitives and
8 % of time for 22 % more code; *all* buys nothing over the leaf rule at 16 for 26 % more code, which is why the leaf is part of the rule. Two runs a
point do not tell 2 or 3 % apart (the four runs at 16 span 2.3 s); what is above that is the rule's.

*Corrected here, of 21.7*: nothing it says is contradicted. 21.7's curve is of AArch64 code under qemu and of the size rule; on x86-64, natively, the
same rule's step from 0 to 16 takes 6 % off (21.7: 16 %) and the step from 32 to 64 is again the larger one.

**The compiler's self-build** (`scripts/build-standalone.sh --backend native`, x86-64, the whole script from a clang-built stage 0): 119 s before, 124 s
after, a fixed point both times (stage 3 is stage 2); stage 2's code 7,970,796 bytes before, 8,896,091 after (+11.6 %). And the compiler built natively
by the size rule and by the leaf rule, from the same sources, write the same object for the compiler, byte for byte.

**The primitives, AArch64** (`count_prims.py a64`, the default limit, the compiler before and after):

| one call of | LLVM | native before | native after | ratio before → after |
|---|---|---|---|---|
| SHA-384, 16 KiB | 659,180 | 7,678,429 | **3,360,928** | 11.6 → **5.1** |
| X25519 shared secret | 521,298 | 2,459,113 | **1,694,631** | 4.7 → **3.3** |
| ChaCha20-Poly1305 seal, 16 KiB | 1,699,354 | 7,011,306 | **5,803,748** | 4.1 → **3.4** |
| ECDSA P-256 verify | 1,661,146 | 6,694,327 | **5,158,601** | 4.0 → **3.1** |
| HKDF-Expand-Label, 48 bytes over SHA-384 | 25,763 | 271,561 | **137,590** | 10.5 → **5.3** |
| HKDF-Expand-Label, 32 bytes over SHA-256 | 3,934 | 23,077 | 22,920 | 5.9 → 5.8 |

and on x86-64 (`count_prims.py x86`): SHA-384 14.4 → **6.6** times LLVM's instructions, X25519 8.1 → **7.0**, the seal 7.3 → **6.1**, P-256 verify 6.8 →
**5.9**, HKDF over SHA-384 12.1 → **6.2** (415,725 → 214,939 against 34,470), over SHA-256 6.8 → 5.0 (208,241 → 151,850 against 30,587).

What is left in SHA-384 is no longer calls: in the copies each rotation is an arithmetic shift, an `and` with its mask, a shift and an `or` (x86-64 writes
the shifts' amounts through `cl`, and the blocks the decided branches leave as jumps to the next instruction), against clang's one `ror`. Lowering the
pattern to `ror` is the second slice the issue names, and is not done (21.11).

**Time** (`scripts/measure-gap.sh --only tls --rounds 3`, each cell native over LLVM, the median of three rounds; the compiler before is `b7d7d97`'s,
after the merged one; 2026-11-30, 22:53 to 23:20 UTC, one run after the other at a load of about 1; the nanoseconds are in the runs' logs, each
operation's line `row: tls ...`). The checksums are LLVM's in every run.

| operation | AArch64 (qemu) before | after | x86-64 before | after |
|---|---|---|---|---|
| X25519 public key | 7.75 | **3.16** | 7.22 | **6.33** |
| X25519 shared secret | 8.00 | **3.00** | 6.94 | **6.25** |
| P-256 public key | 7.92 | **3.36** | 8.29 | **7.81** |
| P-256 shared secret | 6.94 | **3.04** | 7.48 | **7.25** |
| ECDSA P-256 verify | 8.22 | **3.47** | 7.38 | **7.67** |
| the same against the key's table | 7.99 | **3.67** | 7.38 | **7.68** |
| SHA-384, 64 B / 1 KiB / 16 KiB | 16.59 / 23.74 / 23.97 | **6.40 / 6.17 / 5.90** | 15.19 / 16.47 / 16.27 | **11.43 / 13.26 / 12.97** |
| ChaCha20-Poly1305 seal, 64 B / 1 KiB / 16 KiB | 3.68 / 3.55 / 3.63 | **2.98 / 2.68 / 2.65** | 8.37 / 7.51 / 7.92 | **7.96 / 6.87 / 6.37** |
| ChaCha20-Poly1305 open, the same | 3.72 / 3.71 / 3.67 | **2.86 / 2.68 / 2.62** | 8.56 / 7.59 / 7.84 | **7.79 / 6.72 / 6.73** |
| HKDF-Expand-Label over SHA-384 | 16.64 | **5.56** | 16.31 | **12.06** |
| **the 16 in software, geometric mean** | 7.42 (3.55 to 23.97) | **3.56** (2.62 to 6.40) | 9.25 (6.94 to 16.47) | **8.16** (6.25 to 13.26) |
| ECDSA signing (3 operations, with HMAC-SHA-256) | 7.91 | **3.42** | 7.45 | 7.43 |
| the 16 with the processor's AES and SHA-256 where a build has them (not this work's) | 2.34 | 2.27 | 5.97 | 6.08 |

**Under qemu, time moved more than the count; on x86-64, less.** On AArch64 X25519 went from 8.0 to 3.0 times LLVM's time where its instructions went
from 4.7 to 3.3 times: what was taken out is calls and returns, which `qemu-aarch64` runs dearly (a return is a jump to an address it looks up), so qemu
overstates the gain and only an AArch64 machine would say by how much. On x86-64, run on the machine, SHA-384 went from 16.3 to 13.0 where its
instructions went from 14.4 to 6.6, and P-256 verify moved within the noise (7.38 to 7.67) where its instructions fell 14 %: the calls a processor
predicts well cost little, and in the copies the values that were a callee's registers are now the caller's, which keeps more of them in its frame
(`compress512`'s working words are read from slots in every round). What that costs was not measured further; it is the allocator's, not the inliner's.

**Correctness and constant time.**

| what | result |
|---|---|
| `native_inline` (9 tests, 4 new), and `scripts/native_inline_mutants.py`: the rule broken 17 ways (a leaf copied whatever its cost, any function by its cost, a call of an undefined function kept in a leaf, a copied non-leaf kept in one, a copy's cost not counted, a slot stored twice taken for a number, a slot lent to a call made a value, a slot's load a number whatever was stored, `true` and `false` not numbers, `extractvalue` never one, the mask's bits one off, a trap counted after a decided branch, a trap never counted, a caller's parameter a number though it is never copied, a call giving no number not narrowing the mask, an uncalled function given every number, the callees walked first) | **17 of 17 killed** |
| The known answers (`tests/commands/x25519.cho`, `ecdh`, `ecdsa`, `ecdsa_sign`, `p256`, `aead`, `kdf`: SHA-256, -384, -512 and HMAC are `kdf`'s CAVP and Wycheproof files), every program built natively, each machine, with registers, `--no-registers` and `--inline 0`, one at a time, the merged compiler | **42 of 42 `ok`** |
| The random differentials with `INLINE=` at 16 and at 64 (`regalloc_random.sh`: 60 modules with `WIDE=1 CLEAN=1`, 30 without, 30 of `share_random.py`; `x64_random.sh`: 60 with `WIDE=x64`, 30 without). The leaf rule changes what the modules copy at 16 (seed 1: 18 calls before, 32 after) | **all the same**, but seed 59 of `WIDE=`, the overflow check written alone that `native-wide.md` section 9 found before this (since fixed, 22.4, #931) |
| `ct_trace` (`tests/commands/ct_trace.sh`) | its expected output: 11 marked functions, as before (none is copied: each has the barrier's assembly), every section the same for four secrets, the two planted controls seen, the answers of the four secrets the same as before. The sections whose callees are now copied run fewer instructions: X25519's ladder 4,401,026 → 1,955,458, P-256's base multiplication 4,243,546 → 2,124,946, its point multiplication 15,818,651 → 8,273,283, `bigmod` 3,631 → 2,935, Poly1305 5,949 → 4,142 |
| Stage `native` of the gate, x86-64, the merged compiler | passes (123 s) |
| The native self-build of the merged code (`build-standalone.sh --backend native`) | a fixed point: stage 3 is stage 2 |
| `scripts/gate.sh --skip native --jobs 3 --keep-going`, the merged compiler (23 minutes), and stage `reject` alone | `fmt`, `files`, `links`, `seed`, `walk`, `reject` pass; of stage `tests` every test passes but the three that fail in this container on `main` too (`cli_origin`, `cli_vcs_lock`: no origin for git; `conn_peer_sock`: no IPv6 port). No kept object changed: `tests/native/gen`'s are written by the generator without the inliner, and `native_x64gen` and `native_macho` pass as they are |
| A `select` made a branch in a copy | no pass makes one (23.3's table: inlining copies the callee's branches only, and folding decides a branch only on a number); the trace above is what would see one in a marked function |

### 21.11 Not done

- **`ror`.** The rotations are now copies whose code is the shift, mask, shift and `or` of the source; recognising that shape after folding and writing
  `ror` (AArch64) or `ror`/`rol` (x86-64), with encoder tests held to clang's assembler, is the next slice. It is SHA-384's largest share left. *Done*
  (section 33): SHA-384 2.5 times LLVM's instructions on AArch64 (was 3.2) and 3.6 on x86-64 (was 4.7). ChaCha20's 32-bit rotations are not reached:
  the text does not prove their operand below 2^32 (33.1). *Reached* by section 34, where the library cuts the word first.
- **The jumps a decided branch leaves.** x86-64's generator writes a block that is a jump alone as a `jmp` to the next instruction; a copy whose branches
  folding decided leaves several (four to six a rotation). AArch64's writes none (18.3). Not the inliner's.
- **A decision per call** ((a) of 21.9): the cost is the worst call's, so a function some calls give numbers and others do not is counted as if none did.
- **The optimistic mask**: a parameter of a caller that may be copied but is not is counted a number for its callees; how much code that adds was not
  measured apart (it is within the 11.4 % above).
- **cancho-os's kernel** with the leaf rule (its instructions, its image, its largest frame: 21.7's measure) was not built; nor anything on a board.

## 22. The ordinary clean-ups (N11): the design

N11's issue (#852) asks for the small standard set, each only as far as it is cheap: constant folding and propagation, removal of dead
code and of unreachable blocks, common subexpressions within a block and across dominated blocks, moving out of a loop what does not
change in it, and strength reduction of a multiplication or a division by a constant; one pass for each, each switchable off, and each
kept only if it pays for itself in the self-build's time or in cancho-os's kernel. This section is the design, written before the code,
with the numbers it starts from; what was measured of each pass as it was added is section 22.9, and where building showed a claim here
wrong it is corrected in place and says so.

### 22.1 Where it starts

The other implementation is LLVM's `opt` (18), given the module the native backend works on: the text the inliner writes (section 21.2,
`--backend roundtrip --inline 16` for the compiler's sources and `linux-aarch64`; `tests/native/inline_dump.cho` at 16 over cancho-os
0.0.56's kernel, `--target aarch64-none-elf`, whose `--backend roundtrip` refuses a `naked` function), after `opt -passes=mem2reg`, which
is what section 17.2's pass makes of it. Its instructions are counted by a script over the text, and what each of `opt`'s passes would do
by the instructions it leaves or the remarks it writes (`-pass-remarks`; this `opt` has no `-stats`). Neither script is kept: the counts
the compiler makes itself (22.7) replace them once it does.

| | the compiler | cancho-os's kernel |
|---|---|---|
| instructions after `mem2reg` | 295,203 | 139,562 |
| an instruction whose operands are all constants (`mul i64 2, 8`, `icmp eq i64 16, -1`, ...) | 3,959 | 4,762 |
| `instsimplify` (folding and the identities: `mul x, 1`, `and x, 0`, ...) leaves | 280,557 (14,646 fewer) | 125,813 (13,749 fewer) |
| `sccp` (folding and propagation through `phi`s and branches, and the blocks that are then not reached) leaves | 265,228 (29,975 fewer) | 119,395 (20,167 fewer) |
| of the conditional branches, `sccp` decides | 1,659 of 35,588 | 2,745 of 17,521 |
| blocks no jump reaches as the front end writes them (`dead:` after a `return`, which `opt` notes as having no predecessors) | 16,939 | 4,525 |
| `dce` (a value no instruction uses, with no effect) leaves | 294,273 (930 fewer) | 139,350 (212 fewer) |
| `early-cse` (common subexpressions over the dominator tree, loads too) leaves | 273,773 (21,430 fewer) | 120,486 (19,076 fewer) |
| `gvn` (the same, global, and loads through memory) leaves | 256,831 (38,372 fewer) | 113,126 (26,436 fewer) |
| `licm` moves out of a loop (the remarks `hoisting ...`) | 5,426: 1,408 `icmp`, 1,041 `getelementptr`, 1,018 `extractvalue`, 877 `mul`, 462 `call`, 75 `load` | 3,775: 1,217, 724, 645, 650, 247, 18 |
| `mul i64 x, c`, `c` not 0 or 1: by a power of two; by another | 1,691; 6 | 1,072; 20 |
| `mul i64 x, 1` | 1,152 | 1,161 |
| `sdiv i64 x, c`: by a power of two; by another (and `udiv` 1 in the compiler) | 104; 52 | 61; 43 |
| `srem i64 x, c`: by a power of two; by another | 73; 22 | 102; 35 |
| `llvm.*.with.overflow.i64` with a constant second operand (`smul ..., 8` of an index) | 6,583 | 3,544 |

Most of the all-constant instructions are not left by inlining but written by the front end: `xs[2]` of an array of `int` is `mul i64 2,
8` and a `getelementptr` of the product, and `a / 16` is checked by `icmp eq i64 16, 0` and `icmp eq i64 16, -1` before the `sdiv` (before
inlining the compiler's module already has 3,213 of them). How the code generator writes them today (section 18) is the cost: `mul i64 2,
8` is two `mov`s and a `mul`, the `getelementptr` of it a `mov` of the base, a `mov` of 1 and a `madd`; a check of a constant divisor is a
`mov`, a `cmp`, a `cset` and a branch, twice; a block no jump reaches is still written (its `b` or its `udf`, 16,939 words in the compiler).

### 22.2 Where the passes are, and what they change

The passes run in the code generator, per function, after `mem2reg` (so a variable is a value and a constant stored to it is that
constant) and before `ranges.cho` and the allocation, in this order: folding (22.3), strength reduction (22.6), `ranges.decide` (section
21.4), common subexpressions (22.5), moving out of loops (22.6), dead code (22.4). Each is a file of its own under `compiler/native/`;
they share one region of `mem2reg`'s side table, and the dominator tree, the predecessors and the reverse postorder are `mem2reg`'s
(section 17.2), which `ranges.cho` reads too: none is computed again.

What a pass changes is of two kinds, and both are what the code generator already reads:

- **An operand of the function's instructions in the reader's table**: a local that is a constant becomes that constant (kind `o_int`,
  the number, its type as it was), and a local that is another value becomes that local. The table stays a module that means what it
  meant (every instruction computes what it computed), so a function written a second time (section 18.4's long branches) is given the
  same passes again and they find the same; and every part of the generator that knows what to do with a constant operand (the immediates
  of section 18.5, a `store` of a constant, a constant argument) does it with no change. This is the one place the reader's table is
  written after it is read: the code generator is given it mutable (`a64fn.generate` and the others take `&!m`), and nothing reads an
  instruction's operands after its function is written.
- **An action of the side table** (section 17.2): an instruction *replaced* by another value (section 17.2's alias, which costs nothing:
  it has the other's slot and register), or by a constant (a new kind of value, `v_int`, whose number is kept in the pass's region:
  written into its register where it was, for the `phi`s of `mem2reg` that name it); *removed* (an instruction of no use, or of a block no
  jump reaches); a `br` that *goes to its second block* (section 21.4's `a_jump`), or, new, *to its first*.

`--no-registers` gives the generator an empty side table, so none of this runs and the code is the same words as before (section 17.5).

*Corrected when it was built*, in four places. **Strength reduction is not a rewrite of the table** but the code generator's
(`a64gen.reduced`, with `reduce.cho`): `mul x, 2^k` and `udiv x, 2^k` are an `lsl` and an `lsr`, and a signed division or remainder by
a constant 22.6's sequence, written where the instruction is; and a `getelementptr` whose index is scaled by a power of two adds the
index shifted (`add x9, base, i, lsl #k`) where it moved 1, or the size, into `x11` for a `madd`. **A function with nothing to
promote** had no dominator tree: `mem2reg` returned before the renaming that built it (`mem2reg.tree` is now built for every
function), and the walk of 22.5 over such a function's stale cells went round forever; such a function is given the passes too, so
the generator takes it through the side table whenever a pass is on (with none on, exactly as before). **The number of a `v_int`**
is the local's (`mem2reg.number_of(id)`), kept sign-extended from its width, and written zero-extended into a register (section 17.3's
rule: what is in a register is what its slot would give back); written sign-extended at first, an `i1` true was all ones in its
register, which the random differential of 22.9 found and no unit test did. And **two lowerings had to change for folding to pay**:
a call's argument that is a number went through the scratch bytes of the frame (`str` and `ldr`), and a `ret` of a number through
its slot; folding turns many registers into numbers there, and with folding alone (and those two as they were) the compiler's code
was larger than with no pass (5,657,044 bytes against 5,635,780) and the one run of its workload that was made took 44 s against 38.
Both now make the number where it is wanted (`mov` into `x0`...), when folding is on: folding alone is then 5,308,136.

### 22.3 Folding and propagation

Over the blocks in reverse postorder, each instruction that `mem2reg` left, of an integer type of at most 64 bits, whose operands are
constants (of the module, or found so here, or a variable `mem2reg` found a constant stored to): `add`, `sub`, `mul`, `and`, `or`,
`xor`, `shl`, `lshr`, `ashr` (a shift of the width or more is not folded), `icmp`, `select`, `trunc`, `zext`, `sext`, `udiv`, `urem`,
`sdiv`, `srem` (not by 0, and not of the least number by -1, which are the front end's checks' to stop), and `extractvalue` of
`llvm.{s,u}{add,sub,mul}.with.overflow.i64` of two constants, each worked out as LLVM defines it at the instruction's width (a value of
`n` bits is kept sign-extended and cut after each operation); a `phi` whose values are all one constant, or all one value besides
itself. The identities: `x + 0`, `x - 0`, `x * 1`, `x | 0`, `x ^ 0`, `x << 0`, `x >> 0`, `x / 1`, `x & -1` are `x`; `x * 0`, `x & 0`,
`x % 1` are 0; `select c, a, a` is `a`. One pass in that order: a value of a `phi` from a loop's back edge is not known yet when the
`phi` is met, so such a `phi` is not folded (no optimism, as `sccp` has; that is not cheap). A conditional `br` whose condition is now a
constant jumps; the blocks the first then reaches no longer (and those it never reached, 22.1's dead blocks) have every instruction
removed and nothing written but their label.

What is proven: a check of a constant divisor (`icmp eq i64 16, 0`, and `icmp eq i64 16, -1` with its `and`) is false, so its branch is
a jump and the trap is not reached. The checks counted by `--report-checks` (section 21.5) are counted before; the branches this pass
decides are counted apart (22.7). Nothing is assumed that the instructions do not say: a value read from memory is not a constant.

### 22.4 Dead code

After the others: an instruction that defines a value no instruction left uses (an operand of an instruction kept or a module's `phi`, or
a value of `mem2reg`'s new `phi`s), and that has no effect, is removed, and so on until none is: the arithmetic, `icmp`, `select`, the
conversions, `getelementptr`, `extractvalue`, `insertvalue`, a `phi`, a `load` that is neither `volatile` nor `atomic`, and a call of
`llvm.*.with.overflow.*`. A call, a `store`, a check's branch and anything with an effect stay. The blocks no jump reaches are the second
half of this item (22.3 makes more of them); they are this pass's to remove, so `--without dead` keeps them.

**A check's second part removed** (#931, found by seed 59 of the random differential). With registers, an overflow check and the two
`extractvalue`s right after it are written as one (section 18.4), and the generator decides that from the use counts taken before this pass
ran. Folding (22.3) can take away the flag's last use (`or i1 true, %flag`, `and i1 false, %flag`). This pass then removes the flag's
`extractvalue` while the value's stays. The writer of the three as one still wrote the flag. It refused, with no place for a value
that was gone: "an instruction whose operands are not of a type the native backend has code for", on both machines, since the
clean-ups were built. Now a second part that is removed is not written: the check gives its value alone, as it already did when 21.4
proves a check and removes its flag. `tests/native/gen/flag.ll` has the three forms (`or i1 true`, `and i1 false`, and seed 59's chain,
whose first check folds to a constant). It is built with the clean-ups by both generators' tests (`native_gen`, `native_x64gen`). The x86-64 one is run by its test and prints
`flag.run`, what clang's build prints. The AArch64 one was run so under qemu, by `gen_run.sh`'s steps with `registers counts clean`. The
code before this change refuses it on both machines, so both tests fail there. Seed 59 is now the same as clang's on both machines
(`regalloc_random.sh`, `WIDE=1 CLEAN=1`, 150 lines; `x64_random.sh`, `WIDE=x64`).

### 22.5 Common subexpressions

A walk of the dominator tree with a table of the expressions met on the way down (an operation, its flags, its type and its operands,
after 22.3's replacements; the operands of `add`, `mul`, `and`, `or`, `xor` and `icmp eq`/`ne` in one order), whose entries are taken out
again when the walk goes back up: an instruction whose expression is in the table is replaced by the value that is there, which
dominates it. Only what reads no memory and has no effect: the arithmetic, the conversions, `getelementptr`, `extractvalue` of a value
(not of memory), `select`; and of a scalar type, so that the replacement is section 17.2's alias. An `icmp` is not taken: its only use is
nearly always the `br` after it, which reads its flags (section 17.4), and a second use would make the first written as a value too.
Not `load` (memory may have changed between) and not a call.

*As built, measured and taken out* (section 22.9): it found 1,594 expressions again in the compiler and made its code 712 bytes larger,
took 916 instructions (0.3 %) off cancho-os's kernel, and made the natively built compiler's workload slower in each of three interleaved
series (section 22.9): a value found again lives longer, across the calls between, in a register a callee keeps or in its slot. It is in
the commit that measured it (its `cse.cho`, e750874), not in the tree.

### 22.6 Strength reduction, and moving out of loops

**Multiplication and division by a constant.** `mul x, 2^k` is `shl x, k`, `udiv x, 2^k` is `lshr x, k`, `urem x, 2^k` is `and x, 2^k -
1`: each written so in the table (the instruction means the same). `sdiv x, 2^k` and `srem x, 2^k` round toward zero and give the sign
of `x`: the generator writes them `asr`, `add ... lsr`, `asr` (and for the remainder the `sub` of the quotient shifted back), as LLVM
does. A division by any other constant is a multiplication by its magic number and a shift (Granlund and Montgomery; Hacker's Delight,
chapter 10), `smulh` and an `add` of the sign; a remainder is that and a `msub`. Only the division itself changes: the checks before it
stay where 22.3 has not proven them (a constant divisor proves both, which is what makes the rewrite safe to read in isolation: the
divisor is not 0, and it is not -1, so the least number divided by it does not overflow). Held to clang: every 64-bit `sdiv` and `srem` of
every `x` in `[-2048, 2048]` and of the ends of the numbers, by every constant in `[-64, 64]` and the powers of two and their
neighbours, and a few thousand random pairs, the generator's words and clang's run under qemu and the results compared.

**Moving out of loops.** The loops are the back edges of `mem2reg`'s dominator tree (an edge `t -> h` where `h` dominates `t`) and the
blocks that reach `t` without passing `h`; a loop with one predecessor of `h` outside it has that block as its preheader (a loop with
none is left as it is: no block is made). An instruction of the loop of 22.5's kinds, all of whose operands are defined outside the
loop (or are constants, or moved already), and that cannot trap (no division), is moved: the generator writes it at the end of the
preheader, before its last instruction, and not where it was, and the allocation takes its definition to be there. It is the one pass
that needs the generator and the allocator to walk an instruction somewhere else than where it is in the table, and so the one most
likely not to be cheap: it is built last, and measured as the others are.

*As built, measured and taken out* (section 22.9): it moved 638 instructions of the compiler, whose code grew by 17,700 bytes, and
cancho-os's kernel grew by 1,888 instructions; the workload's time with it could not be told from the noise. It is in e750874
(its `hoist.cho`, and the walk of moved instructions by `regalloc.cho` and `a64fn.cho`), not in the tree. Building it found one
thing worth keeping: an operand that is a number by its value may still be read from a register written inside the loop (a `load` that
`mem2reg` replaced by a constant is written where it is), so what is invariant is where the generator reads the operand, not what it is;
the random differential found that, as it found the `v_int` of 22.2.

### 22.7 Switched off, and counted

`--without NAME` (not in `--help`, as `--inline N` and `--keep-checks` are not), once for each of `fold`, `strength` and `dead` (*as built*:
the two passes taken out have no name any more), builds with that pass not run, so that a program that runs wrongly with all of them can be bisected to one; `--no-registers` runs
none. `--report-checks` prints, after the checks, how many instructions each pass folded, replaced, moved or removed, and the branches 22.3
decided. Every pass is run on every function `mem2reg` did not leave as it is. *As built*, after the checks (the compiler's own sources for
`--host linux-aarch64`):

```
folded: 6901
branches decided: 1545
reduced: 5131
removed: 12436
blocks no longer reached: 4913
```

values found to be a number or another value, conditional branches decided, multiplications, divisions and scaled indices written another
way, instructions removed, and blocks a decided branch no longer reaches (the front end's own dead blocks, which `mem2reg` never reached, are
removed too and not counted). For cancho-os's kernel: 9,799, 2,389, 3,941, 12,265 and 4,843.

### 22.8 What will say it worked

From the issue, each able to fail: for each pass a unit suite (`tests/native/opt_test.cho`), each test shown to fail with the pass broken
on purpose; the division by a constant against clang as in 22.6; the random differentials of sections 17.9 and 18.6 and N10's `INLINE=`
with every pass on; the 152 programs of `tests/accept` and `examples` natively against LLVM; `tests/commands/checks_needed.cho`; the
command tests; the fixed point; cancho-os booted, its programs' traps as before and `hash hello.txt`; the gate. And for each pass, as it
is added, what N10 measured (section 21.7): the natively built compiler's code, the time it takes under qemu to build `gen_dump.cho` and
the sixteen files of the code generator (the same frozen copy, two runs at a time when nothing else runs), and cancho-os's kernel's
instructions and image. A pass that takes neither the time down by more than the two runs differ nor the kernel's code down is left out,
with its numbers here.

### 22.9 What was measured

On Linux x86-64; AArch64 code under `qemu-aarch64` and `qemu-system-aarch64` 8.2.2 as in sections 20.5 and 21.7. Nothing was run on an
AArch64 machine or a real board, and stage `native` of the gate and the CI job `native-self-build` were not run. cancho-os is its 0.0.56 (the
scratch worktree of section 21.7, at cecc0b9), built with its own `build.sh` and `BACKEND=native`; its instructions are those of `--emit obj`
of the same files, counted by `llvm-objdump -d`, and its image is `--layout board/pi.layout`. The compiler's code is `size`'s text of its
`--emit obj`. The workload is section 21.7's: the natively built compiler, under qemu, building the frozen `gen_dump.cho` and sixteen files of
the code generator to an object, with the same flags it was built with; every natively built compiler wrote the same object for it as the
x86-64 compiler that built it.

*Corrected when it was measured:* "two runs at a time when nothing else runs" (22.8) did not tell the passes apart. The machine's four
cores are shared with other work this container does not see (nothing else ran in it, and the load was 1.0), and the same compiler took
from 36.5 s to 45.7 s for the same workload within the hour. So the times below are **interleaved series**: every compiler of a series runs
the workload once in turn, six rounds, and the median is given with the least and the most.

**Each pass as it was added** (the five, at e750874; the compiler built with the passes named, `--without` the others):

| passes | the compiler's code | cancho-os: instructions | its image |
|---|---|---|---|
| none | 5,636,576 | 341,451 | 1,454,320 |
| folding | 5,308,136 (-5.8 %) | 333,586 (-2.3 %) | 1,425,648 |
| and dead code | 5,059,276 (-10.2 %) | 283,065 (-17.1 %) | 1,224,944 |
| and strength reduction | 5,032,792 (-10.7 %) | 278,201 (-18.5 %) | 1,208,560 |
| and common subexpressions | 5,033,504 (+712 bytes) | 277,285 (-916) | 1,204,464 |
| strength reduction's and moving out of loops (no common subexpressions) | 5,050,492 (+17,700 bytes) | 280,089 (+1,888) | 1,216,752 |
| all five | 5,043,144 | 278,434 | 1,208,560 |

| series of six rounds: the workload's time, median (least, most) | | | | |
|---|---|---|---|---|
| none 38.4 s (36.5, 42.2) | folding and dead code 40.7 (37.0, 44.1) | and strength 37.3 (35.9, 40.6) | and common subexpressions 40.0 (39.4, 49.4) | all five 37.5 (37.1, 44.3) |
| and strength 37.8 (35.0, 42.6) | and common subexpressions 39.8 (37.7, 42.5) | strength's and moving out of loops 36.6 (35.8, 39.7) | all five 38.0 (37.0, 39.7) | |

Common subexpressions were the slower in both series (and in a first one of four rounds, 43.8 s against 38.2 by the mean) and took 0.3 %
off the kernel: **taken out**. Moving out of loops made both the compiler and the kernel larger, and its 1.2 s off the median is inside the
spread of the series it was measured in (7 s): **taken out**. Both are in e750874 for whoever measures them again.

**What is kept** (9be152c: folding, strength reduction and dead code; built by the stamped compiler):

| | the compiler's code | cancho-os: instructions | its image | the workload, median of six (least, most) |
|---|---|---|---|---|
| no pass (`--without` the three) | 5,617,948 | 341,451 (N10's exactly) | 1,454,320 (N10's exactly) | 40.4 s (37.4, 45.7) |
| **the three** | **5,016,256 (-10.7 %)** | **278,201 (-18.5 %)** | **1,208,560 (-16.9 %)** | **38.8 s (37.3, 48.7)** |
| `--without fold` | 5,456,840 | 320,383 | 1,372,400 | 42.3 s (39.9, 44.1) |
| `--without strength` | 5,042,740 | 283,065 | 1,224,944 | 44.1 s (41.8, 46.4) |
| `--without dead` | 5,263,276 | 328,715 | 1,409,264 | 41.9 s (40.1, 45.1) |

Each of the three pays in N8's numbers, which is what keeps it: folding 42,068 instructions of the kernel (with the dead code it leaves
taken out), dead code 50,514, strength reduction 4,864; and in the compiler's code 440,584, 247,020 and 26,484 bytes. The time is not what
keeps any: the three together have the lower median by 1.6 s (4 %), inside the spread, and the time never fell by the third N9 asked of
its own step. What the workload does is mostly the front end's work, whose code these passes change as they change the rest; why they buy
so little time for so much code was not measured. The passes' own cost is inside the noise too: the x86-64 compiler builds the workload in
1.3 to 1.7 s with them and without.

The kernel's image is 16.9 % smaller than N10's 1,454,320 bytes, and the frames are no larger (the passes add no value to a frame).

The checks (`--report-checks`, the compiler and the kernel): folding decides 1,545 and 2,389 branches, many of them checks of a constant
divisor or a constant index that `ranges.cho` proved before (it now removes 3,367 and 2,423 where N10's 4,203 and 3,839, since what folding
decided is no longer there for it), and the traps left in the objects are 13,698 of the compiler's 14,233 without the passes, and 7,031 of the
kernel's 7,849 (10.4 % fewer).

What says it works, at 440de26 (the stamped compiler of `scripts/build-standalone.sh`, and `tests/native/gen_dump.cho` built by it):

| what | result |
|---|---|
| The unit suites | `native_opt` 11 tests, and the eleven `native_*` suites of section 21, all pass |
| `tests/accept` and `examples` (152 files), each built natively and by LLVM for `linux-aarch64`, run under qemu, output and status compared | **150 the same**; `audio_hello` and `aliasing_in_a_slice_of_references` refused by the front end both ways, as in sections 17.8 and 21.7. No program there ends by a trap (the three that end other than 0 end 7, both ways). Run at 9be152c; the commits after it rename a module and change the code generator only where a sum is removed, which no module the front end writes has (the kernel's and the compiler's objects are the same bytes either side of them) |
| The division by a constant against clang (`tests/native/division_check.sh`: 1,912 functions, `sdiv` and `srem` of 64 bits by 675 divisors and of 32 bits by the 281 of them that fit, each over 7,106 dividends) | **the same 1,912 lines**; 1,904 of the divisions written by 22.6's sequences (the other eight are by 1 and -1: folded, or left a `sdiv`) |
| The random differentials with every pass on (`CLEAN=1`) and N10's `INLINE=` at 64: 100 modules of `regalloc_random.py` of 50 functions, 100 of `share_random.py` of 20; clang, the generator with and without registers, with the passes, and the inlined text by clang, by the generator, and by the generator with the passes | **all the same seven ways**: 62,238 and 4,414 values folded, 97,846 and 5,698 instructions removed. Before they were: an `i1` true written all ones into a register (22.2), an operand moved out of a loop that was written inside it (22.6), and an overflow check written as one with a sum the passes had removed (refused, the share modules) |
| `tests/commands/checks_needed.cho`, with LLVM and natively; `tests/commands/traps.cho` natively | `ok` each: every check a program needs still traps |
| The command tests `freestanding`, `native_gen`, `native_subset`, `native_elf`, `native_image` | their expected outputs, unchanged (they build with `--no-registers` or without the passes) |
| `--no-registers` | the empty side table: no pass runs, and the code is what it was |
| **The fixed point** | the natively built compiler building the compiler to an object writes **the same object, byte for byte**, as the x86-64 compiler writes for it (303 s under qemu, beside other work) |
| cancho-os booted (QEMU's raspi3b), its image 1,208,560 bytes | `about` answers; on a FAT32 card `fail trap`, `fail memory`, `fail deep` end with `programs.trap`, `programs.memory`, `programs.stack` and the board goes on (`echo` after each); `hash hello.txt` is `4e47996f...b4c8`, which `mtype` and `sha256sum` give; `fsck.fat -n` finds nothing wrong |

The tests broken on purpose (`tests/native/opt_test.cho`, then the division check and one random module for what it did not catch):

| the change | what fails |
|---|---|
| a shift by the width folded | 1 unit test |
| the least number divided by -1 folded | 1 unit test |
| `ult` worked out as `slt` | 1 unit test |
| `x * c` taken as `x` | 2 unit tests |
| a phi's values not compared with each other | 1 unit test |
| an overflow of two numbers not seen | 1 unit test |
| a volatile load taken as having no effect | 1 unit test |
| a decided branch's other side still reached | 3 unit tests |
| the magic number one too large | 1 unit test |
| a remainder by 2^k masked one bit short | no unit test; the division check |
| a number of fewer bits not zero-extended in its register | no unit test, nor the division check; the random module |
| a check written as one with a sum that was removed (the fix of 5fd6951 taken out) | 1 unit test |
| a result not cut to its width in `opt.binary` | nothing: every reader cuts again (`opt.resolve`), so the cut there is not needed for what is right. Equivalent, and kept as it is |

`scripts/gate.sh --skip native --jobs 2 --keep-going` with the compiler stamped at 440de26 (46 minutes): stages `fmt`, `files`, `links`,
`seed`, `walk` and `reject` pass; of stage `tests` every test passes but the three that fail in this container on `main` too (`cli_origin`,
`cli_vcs_lock`: no origin for git; `conn_peer_sock`: no IPv6 port could be used) and `duplication`, whose count of files walked is 351 now
with the five new files where it said 346: its expected output is corrected (113f517), and run again alone it passes; `bootstrap`'s count of
the closure of the command line is 147 (it was 142), and it passes once `compiler/cancho.files` is in the closure's order.

### 22.10 Not done

- **Optimism**: a value of a loop's back edge is not known when its phi is met (22.3), so a variable a loop never changes is not folded.
  `sccp` decided 1,659 branches of the compiler where this pass decides 1,545.
- **Why so much code buys so little time** (22.9) was not measured: the passes take 10.7 % off the compiler's code and the workload's time
  does not move outside the noise.
- **Common subexpressions and moving out of loops** were built and taken out (22.5, 22.6); an allocator that splits an interval, or a limit
  on how far a value found again may live, might make the first pay; neither was tried.
- **Algebra beyond the identities** (`(x + 1) + 1`, `x * 3` as a shift and an add, a compare of a sum with a constant) and a `switch` on a
  number are not done.
- Stage `native` of the gate, cancho-os's own workflow (`netout.sh`, `keys.sh`, `agents.sh`), an AArch64 machine and a real board: not run.

## 23. Constant time, kept through every optimisation (N12): the design

N12's issue (#853) asks for four things: the guarantee written down, a mark that says which functions it is for, a rule for each rewrite
of N9 to N11 in a marked function, and a test that can fail, run on both backends. It was to land with N10, not after; **it lands after
N10 (#884) and N11 (#886)**, so from those two merges until this one the native backend's inliner, intervals, folding, dead code and
strength reduction ran over `std`'s constant-time code with no rule at all. What that cost is measured here (23.7): nothing was broken, and
that was luck of the passes' shape, not a property anything checked. This section is the design, written before the code, with the numbers
it starts from; what was measured as it was built is 23.7, and where building showed a claim here wrong it is corrected in place and says so.

### 23.1 The guarantee

**Within a marked function, the native backend introduces no branch, no load and no store whose condition or address depends on a value
that was not already used that way in the text** (the module the front end writes, section 3). A conditional branch of the code is one
of the text's `br`, `switch` or check, on the same condition; an address of a load or a store is one the text computes for a `load`, a
`store` or a call of `llvm.memset`, or a place of the frame (a slot, a spill, a saved register), whose offset is a constant. Nothing is
said of what the text itself does: a marked function that branches on a secret in its source does so in its code too, and it is the
library's to be right (`docs/value-barrier.md` §4, `docs/x25519.md` §3). Not in scope, as the issue says: power, and speculation; nor the
time an instruction takes for its operands (a `udiv` by a secret, a multiplication on a core whose multiplier is not constant-time).

What it is checked by, and so what it means in practice (23.5): for each marked function of `std`, reached as a program reaches it, the
sequence of the addresses of the instructions executed and the sequence of the addresses (and sizes) of the memory read and written are the
same for different secrets.

### 23.2 The mark

**A function is marked when its text calls `value_barrier`** (`call i64 asm "", "=r,0"(i64 x)`, `docs/value-barrier.md` §3), counted
after inlining, on the text the code generator is given. Nothing new is written by the front end, and D1 stays one text: D6 already said
the mark reaches the text as the barrier, and the library's own rule puts a barrier in every function that makes a mask from a secret
(`docs/value-barrier.md` §4: "a mask that hides a secret passes through `value_barrier` once, where it is made"), which is where an
optimiser that knows a value is 0 or -1 has something to turn into a branch (§1 there is the case LLVM made of it).

The other ways were weighed and not taken:

- **An attribute from a marker in the source.** The language has none (no attribute syntax; `docs/editions.md`), so it would be a new
  feature and an edition, for a mark the text already carries. It would be the way if the library's constant-time functions that make no
  mask (the field arithmetic, the ladder) needed the guarantee by name; 23.3 shows no rewrite of N9 to N11 can reach them that would.
- **A module's every function, when one of them calls the barrier.** The text has no module (a function is `@lexs_<node>`, and the
  names of `std` are not in it), and `std.x25519`'s ladder, the module the secret scalar is in, calls no barrier itself.
- **The barrier's callers, up the call graph.** From `x25519.scalarmult` it reaches the TLS handshake and everything above it; the rules
  of 23.3 would then hold back the passes in most of a program, for a guarantee about code that has no mask.

**Counted** at 9541ff3 (a script over `--emit ll`, not kept): `std` has **11** functions that call the barrier (`field25519.cswap` and
`cswap_at`, `field25519_51.cswap`, `p256_kernels.canon_p` and `canon_n`, `p256_pt.comb_multiply` (three barriers) and `select`,
`bigmod.ct_reduce` and `sub`, `chacha20.poly_finish`, `ecdh.select`); the compiler's own module has 2 of its 4,358 functions; the trace
program of 23.5 has all 11 in its module. A function with the barrier is never
copied into its caller today: the inliner copies no function with inline assembly (section 21.2), so the mark cannot be lost by inlining,
and a callee copied into a marked function is code of the marked function from then on.

### 23.3 Each rewrite, in a marked function

What can introduce a branch or an address that depends on a value is a rewrite that turns data into control: a `select` (or an `and`
with a mask known to be 0 or -1) made into a branch, a choice between two values made into a choice between two addresses, a loop
unswitched on a value, a case split on a range. Each pass of N9 to N11, read for that:

| pass | its rewrites | in a marked function |
|---|---|---|
| `mem2reg` (17.2) | a variable's `load`s and `store`s become values; `phi`s on existing edges | allowed: it removes loads and stores of slots (constant offsets), and a `phi`'s moves are on an edge the text has |
| the allocation (17.3, 20) | a value in a register, or spilled to its slot; callee-saved registers saved | allowed: a spill's address is the frame's, a constant offset |
| aggregates sharing a place (18.2) | a copy between two places not written | allowed: removes copies, adds none |
| a jump to the next block, a compare and its branch, the long form (18.3, 18.4) | the text's `br` written as `b.cond`, `cbz`, inverted, or over a `b` | allowed: the same condition, and the same branch |
| constant operands (18.5) | immediates | allowed |
| inlining (21.2) | a callee's body copied | allowed: the callee's branches were the text's, executed by the call; the mark is counted after it, so a copy of a marked function would make its caller marked (none is copied: it has assembly) |
| intervals and the checks they prove (21.3, 21.4) | a check's branch made a jump, its compare and trap removed | allowed: it removes a branch, never adds one; the intervals are used for nothing else. The barrier's result is a call's: every number (21.3's table), so nothing is proven of a mask |
| folding (22.3) | a value found to be a number; a branch on a number made a jump; blocks no longer reached removed | allowed: what is decided is decided for every input. The barrier is a call, so it is not folded, whatever its operand |
| dead code (22.4) | an instruction of no use with no effect removed | allowed: it removes; a call (the barrier) is kept |
| strength reduction (22.6) | a multiplication or division by a constant written as shifts, a multiplication by a magic number | allowed: by a constant only, and the sequence is the same for every operand (it removes a `sdiv`, whose time depends on its operands on many cores) |
| a rotation by a number (33) | `or` of two shifts of one value (and an `and` with its mask) made one `ror`; of 32 bits, an `and` that cuts its operand to 32 bits read past (34) | allowed: by a number only, one instruction for four, the same for every value; no branch and no address is added, and reading past the cut removes an instruction |
| checks merged in a stretch (30.3) | an index check given a constant to add to its index; the checks after it in the stretch removed | allowed: it removes branches and adds none; the constant is the same for every input, and which checks are merged is decided from the text |
| a jump to an empty block's successor (30.4) | a jump of distance 0 left out | allowed: no branch on a value is added or removed |
| the code generator's `select` (12, 18) | of a scalar, `csel` or `fcsel`; **of an aggregate, a `tbz` on the condition over one copy, then the other** | scalar: allowed. **Aggregate: not allowed**: it is a branch on a value the text used as data. In a marked function it is refused (`unsupported-by-backend`), since no branch-free copy is written today; 23.4 counts how often the front end writes one |

So **no rewrite of N9 to N11 is skipped in a marked function**: none turns data into control. The one thing that does is the code
generator's lowering of an aggregate `select`, which is not one of N9 to N11 but of N2, and it is the one place the mark changes the code.
The mark, the rule and the test are what keep the next pass honest: a pass that wants to turn a mask into a branch, or a `select` into
a choice of address (what LLVM did, 23.6), must not do it in a marked function, and the trace test fails if it does.

And everywhere, marked or not, **the barrier stays opaque to every pass**, which is what it promises (`docs/value-barrier.md` §3: no range,
no known bits, no relation to `x`): the generator's comment that "there is no optimiser here" (`a64gen.assembly`) was true at N2 and is not
since N10. Each pass treats an inline-assembly call as a call: the inliner does not copy its function (21.2), the intervals give it every
number, folding does not fold it, dead code keeps it. Each of the four is a unit test (23.5).

### 23.4 Counted

`--report-checks` (section 21.5) prints, after the clean-ups, `constant-time functions: N`, the marked functions of the module. And what
the refusal of 23.3 can meet: in the trace program's module (`--emit ll`) there are 8 `select`s, all of `ptr` or `i1` and all in the runtime's own text
(`malloc`, the arena, the paths of a capability), none in a marked function and none of an aggregate (measured at 9541ff3); a `select` of an
aggregate is written by no front end path that was found.

### 23.5 The test

**A small interpreter of the encoded instructions** (`tests/native/ct_trace.py`), not QEMU. QEMU's user mode here (8.2.2) has no plugins
(`-plugin` and `libexeclog`/`libmem` are not built in the Ubuntu package), so `-d exec,nochain` gives the blocks executed and nothing of
memory; and the gate runs on macOS too, where there is no `qemu-aarch64`. The interpreter is in Python, which the gate already needs
(`native_subset.sh`), and runs anywhere:

- **It links.** The program is `tests/native/ct_trace.cho`, built with `--target aarch64-none-elf --emit obj` (no system, so no libc to
  interpret), and the interpreter lays out the object's sections in a memory of its own, applies its relocations (the six the native
  backend writes, section 13, and the four more clang's objects have), gives `__cancho_heap_start` and `__cancho_heap_end` a heap and the
  stack a top, and runs its C `main`.
- **The machine is three foreign functions**: `ct_word(i)` answers word `i` of the run's secret, `ct_mark(k)` begins section `k` (0
  ends it), `ct_out(v)` takes a word of the answer. Each section is one marked function of `std`, reached through the call a program
  makes (`x25519.scalarmult` for `field25519_51.cswap`, `field25519.pack` for `cswap_at`, `p256_pt.base_multiply` for `comb_multiply`,
  `p256_pt.point_multiply` for `select`, `bigmod`'s `add`, `sub` and `mul` for `ct_reduce` and `sub`, `chacha20.poly1305` for `poly_finish`, `ecdh.public_key` on P-384
  for `ecdh.select`); the program puts the secret in by position and takes the answer out by position, so it branches on no secret itself.
- **Four secrets**: two of random words, all zeros and all ones (the scalars kept in range; a scalar of one, which kept LLVM's P-256
  accumulator at infinity, `docs/ecdh.md` §3, is the zero secret's). Within a section every instruction's address, and every load's and
  store's address and size, are kept; the first secret's two sequences are compared with each other's. A section passes when they are the
  same for all four.
- **The answers** are hashed too, so that the two backends (and a backend and a mutant) are held to the same answers: the interpreter
  is then checked by the programs it runs, and X25519's answer is checked against RFC 7748's ladder in Python.
- **What it refuses**: an instruction it does not know (by its word and the function it is in), a relocation it does not apply, a trap,
  a fault. Each is status 2, not a pass.

The command test is `tests/commands/ct_trace.sh`: the program built natively with every pass on (the default), the test run, and two
controls that must fail, each a copy of a function of `std` with a secret planted in it: a branch on the bit in `cswap` (the instruction
sequences differ) and a table read at the bit's index (the accesses differ). P-384 (section 8) takes 84 million instructions natively,
a minute a secret under this interpreter, so the command test runs the other nine sections and section 8 is run by hand (23.7).

**What says the mark matters** (the issue's acceptance: the test passes for every marked function with N9 to N11 on, and taking the mark
off one function and letting N10 run makes it fail): the mark is the barrier, so taking it off is taking the barrier out of the source.
Measured before any code (23.6): with the barrier taken out of each of the eleven functions in turn, **the native backend's code still
passes**, because no pass of N9 to N11 turns data into control (23.3); the same functions built by LLVM pass too, but one:
`p256_pt.comb_multiply` without its barriers fails. So the acceptance's second half cannot be met by N10 as built: there is no rewrite of
N10 that the mark holds back. What is shown instead (23.7): the test fails on LLVM's code without the barrier, on the two planted
controls, and on a mutant of N10 that does what LLVM did (an `and` with a value whose interval is `[-1, 0]` written as a branch), which
the mark holds back in a marked function and lets through once the barrier is gone.

### 23.6 The LLVM backend's code, as information

The same program built by LLVM (`clang -O2 --target=aarch64-none-elf -mstrict-align`, clang 18), measured at 9541ff3 with an
interpreter that knows the few vector instructions clang writes (`dup`, `movi`, `cmgt`/`cmeq`, `bit`, `bsl`, `not`, `ext`, the
`q` registers):

| | instructions, the native backend | LLVM's | with the barrier as in `std` | the barrier taken out of the function |
|---|---|---|---|---|
| 1 `field25519.cswap` | 712 | 297 | both: the same for 4 secrets | both the same |
| 2 `field25519.pack` (`cswap_at`) | 7,339 | 2,818 | both the same | both the same |
| 3 `field25519_51.cswap` | 183 | 88 | both the same | both the same |
| 4 `x25519.scalarmult` | 6,758,381 | 705,142 | both the same | (through 3) |
| 5 `canon_p`, `canon_n` | 933 | 532 | both the same | both the same, each |
| 6 `p256_pt.base_multiply` (`comb_multiply`) | 6,068,982 | 797,849 | both the same | **native the same; LLVM not**: the loads of `new ^ (old ^ new) & keep` become one load from a `csel` of the two addresses, on `keep`'s sign, which is whether the secret digit is 0 |
| 7 `bigmod` `add`, `sub`, `mul` | 5,239 | 1,302 | both the same | both the same, `ct_reduce` and `sub` each |
| 8 `ecdh.public_key`, P-384 (`ecdh.select`) | 83,691,564 | 24,389,285 | both the same | both the same |
| 9 `chacha20.poly1305` | 7,590 | 1,144 | both the same | both the same |
| 10 `p256_pt.point_multiply` (`select`) | 23,330,807 | 3,191,480 | both the same | both the same |

So with the barriers `std` has, **clang 18 for AArch64 keeps every marked function constant-time** in this sense; without them it breaks
one, as `docs/value-barrier.md` §1 says it broke two on x86-64 (which were `bigmod.ct_reduce` and `ecdh.select` there; on AArch64
both stay branch-free without it, and the one it breaks is another). The native backend's code is 2 to 10 times as many instructions as
LLVM's for the same sections.

*Corrected when it was built:* the first table of this section had `p256_pt.select` reached through `base_multiply`, and so "the same without
its barrier" for it; the generator's comb has its own selection, and `select` is reached only through `point_multiply` (section 10, added),
where it is the same without its barrier too. And row 8 was first run with two secrets and not without the barrier; it is now four, both
ways.

### 23.7 What was measured

On Linux x86-64, at the commits of this slice, with the compiler stamped by `scripts/build-standalone.sh` at 9541ff3 (`main`, the one
before) and the compiler of this slice built by it; AArch64 code under `qemu-aarch64` 8.2.2 and the interpreter of 23.5. Nothing was run on
an AArch64 machine or a real board; stage `native` of the gate and the CI job `native-self-build` were not run.

**As built.** `compiler/native/ct.cho` (the mark, 49 lines); `a64fn.function` asks it of each function before writing it and keeps the
answer in the output's header (`llout.h_ct`, `llout.h_marked`); `a64gen.select` refuses a `select` of an aggregate in a marked function
(`unsupported-by-backend`, reason 31 of `llout.why_text`); `--report-checks` prints `constant-time functions: N` (`llback.Judged.marked`).
The generator's comment that there was no optimiser is corrected in place. Nothing of N9 to N11 is changed.

**What the mark costs: nothing, measured as bytes.** No rewrite is skipped (23.3), so the code is the code of before:

| built by the compiler before and by this one | result |
|---|---|
| each single file of `tests/accept`, `examples` and `examples/*/` (205 builds), `--backend native --host linux-aarch64 --emit obj` | **the same bytes**, 205 of 205 (or refused by both) |
| the compiler's own object (`--backend native --host linux-aarch64`, this slice's sources) | the same bytes (5,023,820 bytes of code) |
| the trace program (`--target aarch64-none-elf`) | the same bytes |
| cancho-os's kernel image (`board/pi.layout`, this slice's compiler sources in it as its program `check`) | the same bytes (3,822,400) |

So the 150 programs of section 22.9 that run the same natively and by LLVM run the same now, by the same bytes; they were not run again
under qemu.

**The marked functions** (`--report-checks`): the trace program 11; the compiler's own module 2; cancho-os's kernel (with cancho-ssh):
4 (cancho-os at ce86299, built with `BACKEND=native`, counted by `check --report-checks` of the same files). In the kernel they are what
cancho-ssh reaches: `field25519_51.cswap` (X25519, its key exchange), `chacha20.poly_finish` (the Poly1305 of `chacha20-poly1305`), and
`field25519.cswap` and `cswap_at` (`std.ed25519`'s, as in the compiler, whose two are those); the `std.aes` and `std.gcm` that cancho-ssh also
imports make no mask with the barrier and are not marked (their audits are `scripts/gcm_branches.py` and `scripts/gcm_ctgrind.sh`, on LLVM's
code). **cancho-ssh signs
with `std.ed25519.sign`, which says itself it is not constant-time** (its header: ordinary branching on the scalar; #290): the host key's
signature is outside anything the mark or this test covers.

**The trace test** (`tests/commands/ct_trace.sh`, 2 minutes here): the five checks pass. The nine sections natively, with every pass:

| the native backend's code built with | result |
|---|---|
| the default (every pass of N9 to N11, inlining at 16) | the same for 4 secrets, every section; P-384 (section 8) by hand: the same for 4 secrets, 83,691,564 instructions, 4 minutes |
| `--no-registers`, `--inline 0`, `--inline 64`, `--keep-checks`, `--without fold`, `--without dead`, `--without strength` | the same for 4 secrets, each (sections 1, 2, 3, 5, 7, 9) |
| the barrier taken out of each of the 11 functions in turn (a copy of its module, called by its section) | the same for 4 secrets, each (23.6's last column) |
| LLVM's, with the barriers | the same for 4 secrets, every section, and the same answers as the native build's |

**The test fails when it should.** The controls of the command test: a branch on the bit planted in a copy of `field25519_51.cswap`
(`NOT the same: secret 1: instruction 40 differs`, at the copy's branch), and `q[bit] = q[bit]` planted (`access 15 differs`, the
instructions the same). LLVM's code without `comb_multiply`'s barriers (23.6). And **the issue's acceptance, with a mutant of the kind
N10 would make**: no rewrite of N9 to N11 turns data into control, so one was written for the purpose and not kept: an `and` one of whose
operands is (through `mem2reg`'s replacements) an `ashr` by 63, a value its interval says is 0 or -1, written as `cbz` on that operand over
a `mov` of the other and a `mov` of zero. That is what LLVM did to `std.ecdh` (`docs/value-barrier.md` §1), here with the knowledge
N10's intervals have. It was built into the compiler twice, held back in a marked function (`!llout.constant_time(o)`) and not:

| the mutant | `std` as it is | `canon_p` without its barrier | `canon_n` without its barrier |
|---|---|---|---|
| held back by the mark | **every section the same** (it writes 3 branches, all in functions that are not marked) | **NOT the same** (section 5) | **NOT the same** (section 5) |
| not held back | **NOT the same**: sections 5 and 10, in `canon_p` and `canon_n`, where `u = v >> 63 & 1` (the borrow of the subtraction from a secret limb) became a branch | | |

So with the mark, the test passes for every marked function of `std`; taking the mark off `canon_p` or `canon_n` (its barrier out of the
source) and letting a rewrite of N10's kind run makes it fail; and the mark, not the barrier, is what held it back (the `and` it rewrote
there is not of the barrier's value: `canon_p` makes its mask from `u` through the barrier, but the borrows before it are plain shifts).
The mutant's code is in this section and not in the tree.

**The unit tests** (`tests/native/ct_test.cho`, `native_ct`, 7), each mutant built into the suite:

| the change | what fails |
|---|---|
| `ct.marked` never true | 2 tests (the mark, the aggregate `select`) |
| any inline assembly taken for the barrier | 1 (the trap's assembly is not the mark) |
| the refusal of an aggregate `select` taken out | 1 |
| the inliner copying a function with assembly | 1 |
| dead code removing a barrier whose value is not used | 1 |
| the intervals giving the barrier its operand's interval | 1 |
| folding taking the barrier for its operand | 3 (folding, and the two that then see through it) |
| the walk of `ct.marked` without its bounds | nothing: a module the reader read always ends a function with its end record. Equivalent, and kept |

**The interpreter is checked** by what it runs: X25519 of the first secret, run on both backends' code, is RFC 7748's ladder in Python; the
two backends give the same answers for every section and secret; and a program it does not understand is status 2. Of the vector instructions it knows
those clang writes for this program (`fmov`, `dup`, `movi`, the compares, the logical ones with `bit` and `bsl`, `not`, `ext`, `add`, `umov`,
`ins`, and the loads and stores of `q` registers); the native backend writes none.

| what | result |
|---|---|
| The unit suites | `native_ct` 7, and the twelve `native_*` suites of section 22, all pass |
| The command tests `freestanding`, `native_gen`, `native_subset`, `native_elf`, `native_image`, `native_asm`, `cli_front`, `ct_trace` | their expected outputs |
| `tests/commands/checks_needed.cho` with LLVM | `ok` (natively: the same bytes as before, above) |
| The random differentials (40 modules of `regalloc_random.py` of 50 functions, 40 of `share_random.py` of 20; `CLEAN=1`, `INLINE=` at 64) | **all the same seven ways** |
| **The fixed point** | the natively built compiler building the compiler to an object writes **the same object, byte for byte**, as the x86-64 compiler writes for it (5 min 16 s under qemu) |
| cancho-os booted (QEMU's raspi3b), its image 3,822,400 bytes | on a FAT32 card `fail trap`, `fail memory`, `fail deep` end with `programs.trap`, `programs.memory`, `programs.stack` and the board goes on (`echo` after each); `about` answers; `hash hello.txt` is `4e47996f...b4c8` |
| `duplication`, `bootstrap` | the files walked are 353 (were 352) and the closure of the command line 148 (was 147), with `ct.cho`: their expected outputs corrected |

`scripts/gate.sh --skip native --jobs 2 --keep-going` with the compiler stamped at 0221bc5 (about 75 minutes, beside the other runs of this
section): stages `fmt`, `files`, `links`, `seed` and `walk` pass, and `reject` alone after it; of stage `tests`, 178 of the 181 pass
(`native_ct` and `ct_trace` among them), and the three that fail are the three that fail in this container on `main` too (`cli_origin`,
`cli_vcs_lock`: no origin for git; `conn_peer_sock`: no IPv6 port could be used).

### 23.8 Not done

- **A branch-free aggregate `select`.** It is refused in a marked function, not written another way; none is in `std`.
- **The functions that make no mask.** `std.x25519`'s ladder, the field arithmetic, `std.aes`, `std.gcm`, the hashes: their code is traced
  where a marked function's section reaches them (X25519, P-256, P-384 whole), and was the same for every secret, but they are not marked,
  so a future pass may do there what 23.3 does not allow in a marked function, and the guarantee does not name them. A mark for them would
  be an attribute of the source (23.2).
- **`std.ed25519.sign`** is not constant-time, and cancho-os signs its SSH host key with it (23.7).
- **The time of an instruction** (a `udiv` or `sdiv` by a secret, a multiplication on a core whose multiplier is not constant-time), power and
  speculation: outside the guarantee, as the issue says.
- **Every clang.** The informational run is clang 18's code for AArch64 without a system; Apple's clang, and code for x86-64, were not run
  (the interpreter is of AArch64). Stage `native` of the gate, an AArch64 machine and a real board: not run.


## 24. The measured gap, and the proposal for each default (N13)

The table, the proposal for each target and the candidate tasks are in [`native-gap.md`](native-gap.md), kept apart so that this document
does not grow past its size; [`scripts/measure-gap.sh`](../scripts/measure-gap.sh) reproduces every number of it, with the machine, the date
and the command. In one line, measured in QEMU on 2026-11-29: where the program's own code is the time, native is 3 to 10 times slower
than clang -O2 (the self-build 5, the cryptography in software 8 to 10) and up to 59 times where LLVM uses the processor's AES or SHA-256
instructions; where something else is the time (cancho-os's console, card and bus; the gate's walk; building) it is at most about a third,
which three rounds do not resolve, or native is the faster. The proposal (O4, for the owner): `aarch64-none-elf` native by default once the native image has booted the real Pi 4, LLVM until
then; `linux-aarch64` LLVM by default with native available; macOS and x86-64 not offered, since nothing writes their code. *Corrected in place:* since N14's steps 2 to 5 (section 25) the native backend writes x86-64's code, every value in memory; the gap there is not measured yet, so the proposal for x86-64 stays until it is.

---

## 25. The second processor: x86-64 (N14)

Kept in its own document, [`native-x64.md`](native-x64.md), since this one is long: the x86-64 encoder, its form table measured against what
clang writes for the compiler on linux-x86_64, held to `llvm-mc`; the code generator with every value in memory (N3 again, for the other
processor), System V calls, x86-64's relocations; stage `native` of the gate and the compiler's self-build on linux-x86_64; and the list of
what D2 got wrong (its section 9): a cell of the code a unit the target says, and the functions of `a64frame.cho`, `a64fn.cho` and
`a64gen.cho` that were any processor's, moved to `llvalue.cho`. The form in memory did not change. Then (its section 14) N9 to N11 for
x86-64: the passes made independent of AArch64's files (section 9's entries 4 to 9: the register sets of sections 17.3 and 20.2 are a description
of the processor, `regs.cho`, that `regalloc.cho` reads), and x86-64's generator with registers and the clean-ups.

---

## 26. The hardware ciphers (after the epic)

Kept in its own document, [`native-ciphers.md`](native-ciphers.md): section 3.3's three files, which this backend left out, given to it on AArch64
(Linux and macOS; x86-64 since its section 13; never to a program for no system, where the builtins that need them are refused for either backend). The
reader takes the vectors there, the generator lowers the 57 forms of the file with every vector in its slot and `v16` to `v18` its own (`a64vec.cho`),
a function with a vector is allocated with a description of the processor that keeps `d18` for the generator, and the twelve instruction forms of
the Cryptographic Extension and of Advanced SIMD it needs are held to clang's assembler (`a64simd.cho`).

---

## 27. The self-build with no linker installed (N16)

Kept in its own document, [`native-link.md`](native-link.md): what the system's linker does today for a hosted program (it adds `crt1.o`'s `_start`, the
name `libc.so.6` and the loader's path, and nothing else a program of ours uses), the 103 functions of the C library the compiler and the 158 programs call,
the three options measured (a program against the installed `libc.so.6`, a static link against `libc.a`, no C library), and the choice, the first: the
compiler writes a position-independent executable from its own one object, with a `_start` of its own, reading no other file. That writer is
`compiler/native/dynexe.cho`, and `cancho build --backend native --link own` calls it on Linux (`compiler/cliown.cho`; `-l`, `-L`, macOS and a program for
no system are refused by `unsupported-by-backend`). Through the driver, the 158 programs behave as the system's linker's builds on x86-64 and on AArch64
under qemu; stage `native` of the gate builds every program with no linker and no C compiler on the `PATH`; and `scripts/build-standalone.sh --backend
native --link own` makes the compiler that makes itself, byte for byte, with none installed, which a CI job does on linux-aarch64 (#917's acceptance;
`native-link.md` section 10 says what only that job shows). `.symtab` is written (section 11 there), and `own` is the default of `--backend native` on
Linux, with the system's linker where `own` cannot honour the build (section 9.5 there).

## 28. Wide arithmetic and the field code (after the epic)

Kept in its own document, [`native-wide.md`](native-wide.md): candidate 2 of [`native-gap.md`](native-gap.md), the cryptography done in software, counted
by instructions per primitive against clang's on both machines. Most of the native code of X25519, P-256 and Poly1305 is one small function, `mac`, and in
it the 128-bit product of two words, kept in memory, and the pairs of words made and taken apart through slots; SHA-384 and ChaCha20 are mostly their
rotations by a constant, which are calls the inliner does not copy. Folding is given the pair taken apart and the overflow check with an identity
operand (both machines), the product as two words (`mul` and `umulh` on AArch64, `mul` of `rcx` on x86-64), and AArch64's `ret` a pair in `x0` and `x1`.

## 29. A call's arguments as one parallel copy (after the epic): the design

Candidate 3 of [`native-gap.md`](native-gap.md), left by 20.4. Written before the code; what was measured is 29.6, and where building showed a claim here
wrong it is corrected in place and says so.

### 29.1 Where it starts

Today a call's arguments are put where the callee expects them one at a time, in their order (`a64gen.call`, `x64gen.direct_call`). That is right only
because the allocator makes it right (20.2, rule 2): a value that ends at a call, and is read there, may have of the registers a caller keeps **only the
one it is passed in**, so no move of an argument writes a register another argument still has to be read from. Every other value read at the call is in a
register a callee keeps or in its slot. The price is the `mov`s of 20.5: a value that is passed in `x1` but could not have `x1` (another value had it while
this one was live, or it is a parameter that arrived in `x0`, rule 4) goes to a register a callee keeps, which is saved at the entry, restored at the end,
and moved into `x1` at the call.

Counted at origin/main (5f2a9e6) in the compiler's own object for linux-aarch64 (`--backend native --emit obj`, `llvm-objdump -d`): 921,394 instructions,
106,340 of them a move between two registers, and 61,814 of those in the run of moves just before a `bl` or `blr` that writes `x0` to `x7` or `d0` to `d7`
(the sources: `x19` 16,786 times, `x20` 12,547, down to `x28` 1,276; `x8` 2,902, `x0` 2,252). How many of those are values that die at the call (which this
change can reach) and how many are live after it (which only an interval split at the call, candidate 4, can) the disassembly does not say; 29.6 says what
the change moved.

### 29.2 The copy

The arguments of a call, in the generator with registers, are put in three steps:

1. **What goes to the stack** (an argument past the registers of its kind, or every one past the named ones of a function of `...` on Apple's
   convention): stored from its register, its slot or a constant, through the generator's own registers (`x15`/`x16`/`d17`; `rax`). These read and write
   no register an argument goes in, so they come first, while every source is still where it was.
2. **The scalars that go in a register**: one move each, from what the argument is (a register, a slot, a constant) into the register it is passed in,
   made **as one parallel copy**: a move is made when no move left reads the register it writes; a move whose source already is its destination is not a
   move at all; when every move left is read by another, they are cycles of registers only (the proof of 17.3: each register is written by one move at most,
   so in-degree and out-degree are both one, and a move that reads a slot or a constant has no move before it, so it is on no cycle), and the register of the
   first is copied to the generator's own register, which the move that read it then reads. An argument passed twice is two moves from one source.
3. **What is read from memory** (an aggregate in parts, a value in a slot the walk reads through `x14` or `r11`): each part into its register, after the
   copy, since these read nothing a move writes and write only their own registers.

The registers each argument is passed in are counted exactly as before (`a64call.walk`, `x64call.arrival`), in one pass that makes step 1 and lists step 2's
moves, and a second that counts again and makes step 3. The callee's address (`x16` on AArch64, `r10` on x86-64), `x8` for a result in memory and `al` on
x86-64 are written after the three, as now.

The temporary of a cycle is `x17` or `d17` on AArch64, which no argument goes in. On x86-64 it is `r10` for the general registers; for the `xmm` ones it
cannot be `xmm1`, the phi copy's, because `xmm0` and `xmm1` are arguments' registers and may already have been written by the copy: an `xmm` register of a
cycle is kept in `rax` (`movq`), which no argument goes in and `al` is written into only after. *Found when it was built:* on x86-64 no cycle of general
registers can happen, since the only one of them the allocator gives that an argument goes in is `rdi` (a cycle needs two); `r10` is there for the rule, and
no test can reach it (29.6). A cycle of `xmm` registers can, and `pcopy.ll` has one.

The moves are the five cells of the phi copy (`llvalue.add_move`, the output's room for them, free during a call), so both generators share the cells and
the test of what a move reads (`lv.read_by`); each has its own `call_copy`, which makes a move in its own instructions.

### 29.3 What the allocator may then do (rule 2, again)

With the copy, rule 2 of 20.2 becomes: **an interval that meets one call, at its last position, and is read there as an argument, may have any register a
caller keeps**, and is best in the one it is passed in (when it was told of no other: a call's result stays best in `x0`, a parameter in the register it
arrives in). The copy puts it where it goes, whichever that is; nothing between its definition and the call writes the register (20.1: only a call that calls,
the entry and a `ret` write them). A value read at the call **as the callee's address** keeps today's rule (none a caller keeps), since the address is
loaded after the copy has written the arguments' registers. Rule 4 is unchanged: a parameter is moved from where it arrives one at a time at the entry, so of
the registers arguments are passed in it may have only its own; a parameter passed on in another position now keeps it, and the copy moves it.

On x86-64 the registers a caller keeps that the allocator gives are only `rdi` and `xmm2` to `xmm15` (`regs.cho`: `rsi`, `rdx`, `rcx`, `r8`, `r9`, `xmm0`
and `xmm1` are the generator's), so there the change can move little but values of floating point; it is made there for the same rule on both machines,
and because the copy, once the rule is relaxed, is what keeps x86-64's arguments right.

### 29.4 Not in this slice

The entry as a parallel copy (rule 4 relaxed: a parameter in any register a caller keeps); a value live after the call split at it (candidate 4: the
callee-saved sources above that are read again after the call); the allocator steered so that a value is *made* in its argument register when that
register is taken by another at its definition but free at the call (it would need the interval cut, which is 4 again).

### 29.5 What will say it is right

- A module of the cases (`tests/native/gen/pcopy.ll`): two arguments swapped, three rotated, a chain in which a move must wait for the one that reads its
  register, an argument passed twice and in a cycle, a parameter passed on in another register, arguments past the registers on the stack whose sources are
  registers the copy writes, `double`s and `float`s swapped and mixed, `i1` and `i8`, an indirect call through a parameter. Its `.run` is what clang's
  build of it prints; the AArch64 code is run under qemu and the x86-64 object natively by the command tests, each against that file.
- Each shown able to fail, on each machine: a cycle broken wrongly (the temporary not read), a move made while another still reads its register (the
  order), a stack argument stored after the copy.
- `tricky.ll`, `vars.ll`, `narrow.ll`, `flag.ll` with registers still print what clang's build prints; the random differentials; the 176 programs against
  LLVM's builds on both machines; the self-build's fixed point with no linker on both.

### 29.6 What was measured

On the machine of `native-gap.md` section 1 (x86-64, 4 cores, Linux 6.18; AArch64 under `qemu-aarch64` 8.2.2), 2026-12-01. "Before" is origin/main
at 5f2a9e6, "after" this change, each the compiler `build-standalone.sh` stamps; every count below is of the **same sources** (the compiler of 5f2a9e6,
and cancho-tools at cc18da9) written by each, so that only the code generator differs. Counted by `llvm-objdump -d` over the objects
(`--backend native --emit obj`); "moves" are `mov` between two general registers and `fmov` between two floating-point ones (AArch64), and `mov`/`movq`
between two registers and `movsd`/`movaps` between two `xmm` (x86-64).

| object | instructions, before → after | register moves, before → after |
|---|---|---|
| the compiler, AArch64 | 921,394 → **916,514** (−4,880, **−0.53 %**) | 106,340 → 107,432 |
| the compiler, x86-64 | 1,482,683 → **1,480,952** (−1,731, **−0.12 %**) | 146,692 → 148,432 |
| `hash`, AArch64 / x86-64 | 48,807 → 48,540 (−0.55 %) / 84,329 → 84,222 (−0.13 %) | 3,684 → 3,699 / 7,182 → 7,203 |
| `seek`, AArch64 / x86-64 | 52,113 → 51,795 (−0.61 %) / 91,824 → 91,720 (−0.11 %) | 3,762 → 3,780 / 7,192 → 7,215 |

Where the AArch64 compiler's instructions went: `stp`/`ldp` of `x19` to `x28` 18,074 → 17,626, and `str`/`ldr` of them at `sp` 7,618 → 5,343 (fewer
registers a callee keeps to save); `mov` from those into `x0` to `x7` 61,786 → 61,028, and into them from `x0` to `x8` 19,458 → 18,960; `mov` between two
of `x0` to `x8` 9,122 → 11,363 (the copy's moves, which used to be a `mov` from a register a callee keeps). Cycles broken through `x17`: 38 → 48 (the 38
are the phi copy's): a call's arguments in a cycle are rare in this code. On x86-64 the saves of `rbx` and `r12` to `r15` to the stack went from 25,434 to
23,558, and no cycle of `xmm` registers was broken through `rax` in the compiler.

**The claim of 29.1, measured.** Of the 61,786 moves from a register a callee keeps into an argument's, the change reached **758**: almost all of them
read a value that is live after the call, or across an earlier one, which is in a register a callee keeps whatever rule 2 says. The guess of
`native-gap.md` (candidate 3: "a few per cent of instructions everywhere") was wrong: it is half a per cent on AArch64 and a tenth of one on x86-64, where the
allocator gives only one general register an argument goes in (29.3). What reaches those moves is candidate 4 (an interval split at a call). Section 20.5's sentence that made the guess is corrected there.

| time | before | after |
|---|---|---|
| **The self-build, x86-64**: the compiler of 5f2a9e6 built natively (`--backend native`, x86-64) by each, building those sources to an object (the same bytes, `3217a985...`), 5 rounds, the order reversed each round; median (least, most) | 78.15 s (77.58, 79.80) | **75.21 s** (73.97, 77.84): −3.8 % |
| **The self-build, AArch64 under qemu**: the same, the compilers built for linux-aarch64; 5 runs before, 4 after (a sixth was stopped by the session's limit), beside other work on the machine | 343.9 s (333.0, 357.4) | 345.9 s (342.5, 352.1): **inside the noise** |
| `hash` of a 128 MiB file, x86-64, 3 rounds | 3.04 s (2.98, 3.25) | 2.86 s (2.85, 2.92) |
| the same, AArch64 under qemu | 8.87 s (8.32, 9.14) | 9.33 s (8.71, 9.50): inside the noise |
| `seek gamma` (matches to a file), x86-64 / AArch64 under qemu | 1.53 s / 7.46 s | 1.49 s / 7.77 s: inside the noise |
| `seek omega` (no match), x86-64 | 0.360 s (0.350, 0.362) | 0.357 s (0.356, 0.393) |
| the same, AArch64 under qemu | 1.64 s (1.56, 1.65) | **1.97 s** (1.94, 2.00): 20 % slower, which is qemu's and not the code's (below) |

`seek omega` under qemu was looked at, since it is the one cell that moved the wrong way: its hot loop (traced with `qemu-aarch64 -d exec,nochain`, 63,268
runs of each block for 300 KB) is **the same 85 instructions** both ways, in the same function, but this change's smaller code before it moved the loop
from `0x1f230` to `0x1ef50`, across a 4 KiB page, and qemu does not chain its translated blocks across a page. With chaining off (`-d nochain`) the two take
the same time (3.76 and 3.80 s, 3.95 and 4.09 s). The x86-64 build of the same code does not move. Every answer was checked: `hash` gave `sha256sum`'s hash,
and each tool's output was the same bytes both ways and on both machines.

Sizes of the compiler built by itself natively: 9,224,328 → 9,207,000 bytes (x86-64), 5,903,624 → 5,884,056 (AArch64).

| check | result |
|---|---|
| `pcopy.ll` with registers (and with the clean-ups), run under qemu (AArch64) and natively (x86-64) | prints `pcopy.run`, which clang's build of it prints on both machines (clang `-O0` on x86-64, `-O1` for AArch64 run under qemu) |
| `tricky.ll`, `vars.ll`, `narrow.ll`, `flag.ll` with registers, both machines | print what clang's build prints; the kept code (`vars.s` 306 → 303 words, `tricky-registers.s` 931 → 928, `tricky-x64-registers.o.hex` 5,473 → 5,444 bytes, `tricky-macho-registers.o.hex`, `ciphers.s` and `ciphers-x64.o.hex`, whose change is the order of two moves) written again |
| The random differentials: 60 modules of `regalloc_random.py` of 50 functions and 30 of `share_random.py` of 20, AArch64 under qemu with `CLEAN=1`, and the same numbers on x86-64 (`x64_random.sh`) | **all the same** (clang, with registers, without; and with the clean-ups on AArch64) |
| The 176 programs of `tests/accept` and `examples`, each built with `--backend native` (no linker: `PATH=/nonexistent`, `--clang /nonexistent`) and with the LLVM backend (clang `-O2`), run with no arguments, `/dev/null` in and 30 s | x86-64: **158 the same**, 0 differ, 18 built by neither (as in `native-link.md` 13.4); AArch64 under qemu: **157 the same**, 1 differs, 18 built by neither: `process_group_kill`, its known race under qemu (section 17.8), which ran out of time in the native build in that run, and then in three runs each passed twice natively and once with LLVM |
| **The self-build with no linker** (`build-standalone.sh --cancho0 C --backend native --link own`, `PATH` the directory of `no-linker.sh`, `C` the stamped compiler after the merge of origin/main) | x86-64: stages 1, 2 and 3 **the same 9,226,280 bytes**, 2 min 49 s |
| the same, AArch64 under qemu (written by the x86-64 stage 3 with `--host linux-aarch64`, then by itself twice, each with `--link own` and the `PATH` of `no-linker.sh`) | the three **the same 5,896,392 bytes** (6 min 18 s and 6 min 2 s under qemu) |

**The tests, each shown able to fail** (the mistake put into the source, the generator built from it by the command test as it always is, the test run,
the source put back):

| the mistake | caught by |
|---|---|
| AArch64: a cycle broken through `x17` but read from `x16` | `native_gen`: `pcopy-registers.s` differs and `pcopy.ll` prints otherwise, with and without the clean-ups (3 steps); `native_regalloc`: the swap test |
| AArch64: a move made while another still reads its register (the order) | `native_gen`, 4 steps; `native_regalloc`, the swap test |
| AArch64: a cycle's `d` register kept in `s17` (its half) | `native_gen`, 3 steps (`fdswap`: a `double` cut) |
| AArch64: an argument that goes to the stack stored after the copy | `native_gen`, 3 steps (`many`: the ninth and tenth are the first and eighth after the copy) |
| the callee's address allowed a register a caller keeps (shared by both machines) | `native_gen`, 4 steps, and `native_regalloc`'s test of it on AArch64; `native_x64gen`: `pcopy-r` prints otherwise (it crashes) |
| x86-64: a cycle of `xmm` registers kept in `xmm1`, the phi copy's | `native_x64gen`: `pcopy-r` prints otherwise (`dswap`: `xmm1` had been given its argument) |
| x86-64: the order | `native_x64gen`, 6 steps: `tricky-x64-registers.o.hex` and every module run with registers |
| x86-64: an argument that goes to the stack stored after the copy | `native_x64gen`: `pcopy-r` prints otherwise |
| x86-64: a cycle of general registers read from `r11` instead of `r10` | **nothing**: no such cycle can happen on x86-64 (29.2) |

`scripts/gate.sh` with the compiler stamped at this change, after the merge of origin/main (fd57c0b): `--only native` passes; `--skip native --jobs 3
--keep-going` (29 minutes) passes every stage but `tests`, where the three command tests that fail in this container on `main` too fail (`cli_origin`,
`cli_vcs_lock`: no origin for git; `conn_peer_sock`: no IPv6 port), and `native_share`, whose `cancho test` had clang refuse the module written for it
under the parallel load and passed alone (2 passed); `--only reject` passes (436 programs).

### 29.7 What is left

- What the moves that are left are: values live after the call. An interval split at a call (candidate 4) is what reaches them.
- The entry as a parallel copy (rule 4 relaxed), and the cases of 29.4.
- Two allocations were tried and measured worse before the one kept, on the same sources: an argument held to its own register, the one it arrives in
  or one no argument goes in (AArch64 920,545 instructions, x86-64 1,482,674: little better than before, and worse than this); and to its own or the one
  it arrives in (920,737; 1,482,674). Steering `choose` to try registers no argument goes in first, before another's, changed nothing measurable
  (916,520; 1,481,030).

## 30. Checks merged in a stretch, and the jump a removed check left (after the epic): the design

Candidate 5 of [`native-gap.md`](native-gap.md), left by 21.8 ("lengths the text does not show, and a check moved out of a loop"). Written before the
code; what was measured is 30.7, and where building showed a claim here wrong it is corrected in place and says so.

### 30.1 Where it starts

Measured at origin/main (f1d8f96), on the machine of `native-gap.md` section 1, with cancho-tools at cc18da9 (cancho-os's `TOOLS_REF`). The tools were
built natively for x86-64 (`--backend native --link own`) and run under `valgrind --tool=callgrind --dump-instr=yes` over the first 4,000,000 bytes of
the 128 MiB corpus `measure-gap.sh` makes. A check's instructions were counted per instruction from that, by a script over `objdump -d`: the conditional
jump that goes to, or over, a `call cancho_trap`, the `cmp` before it, and the length's `mov` from the frame when it ran as often.

| | instructions run | of them a check's | where |
|---|---|---|---|
| `hash` | 1,172 million | **7.1 %** | 99.5 % of the run is one function, SHA-256's `compress`: 18,667 instructions for each 64-byte block |
| `seek gamma` (lines that match, to a file) | 402 million | 4.8 % | spread over ten functions, none above 30 % of the run |
| `seek omega` (no match) | 52.5 million | **20.1 %** | 77.5 % of the run is `horspool`: of the 45 instructions of its loop, 9 are checks |

A second count, found while reading the code: **a check that 21.4 removed still costs a jump.** Its `br` becomes a jump to the block it goes to when
it holds (`a_jump`), and the trap block between, which nothing reaches any more, is written as its label only (22.4). So the jump goes to the next
instruction, and is still written: 18.3 leaves out a jump to *the next block of the table*, and the next block is the empty trap. In `hash` such
jumps are **7.6 %** of the instructions run (89 million; 936 of them in the code), in `seek gamma` 2.0 %, in `seek omega` 1.0 %.

**What removing every index check would buy**, measured before designing anything: a compiler built from f1d8f96 with `index_proven` answering yes
to every index check (unsound; only for this measurement, not kept), `hash` and `seek` built by it and by f1d8f96, each run on the 128 MiB corpus,
the two builds in turn:

| | x86-64, 5 rounds: f1d8f96 | no index check | AArch64 under qemu, 3 rounds: f1d8f96 | no index check |
|---|---|---|---|---|
| `hash` | 3.107 s (2.901, 3.221) | 2.882 s (2.722, 3.309): −7 % | 9.384 s (8.906, 9.471) | **6.481 s** (6.342, 6.545): **−31 %** |
| `seek gamma` | 1.565 s (1.459, 2.090) | 1.615 s (1.459, 1.769) | 7.382 s (7.332, 7.722) | 7.401 s (7.002, 7.672) |
| `seek omega` | 0.376 s (0.368, 0.395) | 0.375 s (0.367, 0.409) | 1.933 s (1.925, 2.125) | **1.404 s** (1.351, 1.405): **−27 %** |

So the guess of `native-gap.md` ("a tenth to a third of their time") is the right size **under qemu** for `hash` and `seek omega`, and is not for
`seek gamma` (nothing), nor on x86-64 (`hash` 7 %, `seek` nothing): a check is a compare and a branch that is always predicted, which a processor that
runs ahead hides and qemu, which ends a translated block at every branch, does not. That is a ceiling, and an unsound one.

**Which checks they are.** In `compress` (`contract/sha.cho` of cancho-tools), for each 64-byte block:

| loop | runs | the index checks of one run | lengths |
|---|---|---|---|
| the message, `w[t] = block[i] << 24 \| ... block[i + 3]` | 16 | 5: `block[i]` to `block[i + 3]`, then `w[t]` | parameters (`block`, `w`) |
| the schedule, `w[t] = ... w[t - 16], s0, w[t - 7], s1` | 48 | 5: `w[t - 15]`, `w[t - 2]`, `w[t - 16]`, `w[t - 7]`, then the store `w[t]` | the parameter `w` |
| the rounds, eight to a run | 8 | 16: `sha256_k[t + 0]`, `w[t + 0]`, ... `sha256_k[t + 7]`, `w[t + 7]` | `w`; `sha256_k`'s is loaded from its global each time |

448 index checks a block in the loops (*corrected when it was measured*: this said 464; and 8 more, of `state`, once a block: 456 run, counted in
30.7), and none can be proven by 21.3: `len(w)` is a parameter, and what the caller passed (80, from `box_slice`) is a field read
from memory. In `horspool` (`tools/seek/seek.cho`) the loop's checks are `text[at + last]`, `table[c]` (`c` a byte, `table` a parameter whose
length is 256 at every call), and three overflows (`at + m`, `at + last`, `at + table[c]`), each once a run.

### 30.2 What is not done, and why

**A check moved out of a loop** (before the loop, once, for every run) is sound only if the trap it makes happens in exactly the cases, and with
nothing observable before it, that the checks in the loop would have: the loop must have no effect at all (no store, no call: a store before the trap
is seen by whatever reads that memory after it, a kernel that lent it to a program for one), it must reach the run whose check fails (no other way
out, no inner loop that might not end), and its runs must be known. Of the three loops of `compress`, only the rounds have no store; and after 30.3 the
rounds have 2 checks a run left, 16 a block. Moving those out would take 16 of the 456 (3.5 %), for a branch made in the block before the loop,
which the reader's table cannot say today. Not done.

**`horspool`'s checks** cannot be removed soundly by anything the text shows: `table[c]` is in bounds because every caller made the table 256 long,
which only a copy of the loop for that case (versioning) could use; `text[at + last]` needs `at` at least 0, and `at` grows by `table[c]`, whose
values are read from memory. `seek omega`'s ceiling above is not reachable by this slice, and is said so.

**Lengths as facts of a value and an offset** (21.8: `i < len - 1` proving `s[i + 1]`): no loop of `hash` or `seek` that runs often needs one; not
done.

### 30.3 Checks merged in a stretch

A **stretch** is a run of blocks the code goes through in one way: from a check's `br`, the block it goes to when the check holds, if no other block
jumps to it; then, from each such block, the same again, through its last instruction when that is another check (of any kind: an index, an
overflow, another), or a plain `br label`. A stretch ends at any other last instruction (a `br` on a condition that is not a check, a `switch`, a
`ret`), at a block with another way in, and **at the first instruction with an effect**: anything but the arithmetic and the conversions (a division
or remainder only by a constant that is neither 0 nor -1), `icmp`, `fcmp`, `select`, a `phi`, `getelementptr`, `extractvalue`, `insertvalue`, a
`load` that is neither `volatile` nor `atomic`, and a call of `llvm.*.with.overflow.*` (22.4's list of what has no effect, without the divisions it
allows). A store, any other call, an atomic or volatile access end it. In a stretch, every path either goes through every block of it or ends in a
trap, and every trap is the same `call void @cancho_trap()`: so a trap *earlier in the stretch* than the one that would have happened is the same
end, with nothing observable lost between them.

An index check `icmp uge X, L` whose `X` is `x + c` (a value `x` and a constant `c`: `x` itself, `add x, c`, `sub x, c`, or the first part of
`llvm.sadd/ssub.with.overflow.i64(x, c)`) is **merged** with the index checks after it in the same stretch that have the same `x` and the same length.
Two lengths are the same when they are one value, or when each is the second part of a `load {ptr, i64}` of the same global, the second load in the
stretch and nothing with an effect from the first load to the first check (no store between the two loads: a static's slice, read again each time,
as `sha256_k` is). The first check of the group (the **anchor**) is made the check of the largest of them: `x + cmax <u L` where it
was `x + cA <u L` (its compare given `cmax - cA` to add to its first operand; the instruction and its operands are as they were), and every other
check of the group is removed as a proven one is (21.4). The conditions, at the anchor's block, by the intervals of 21.3:

- `x`'s least number plus the least `c` of the group is at least 0, so that every index of the group is a number at least 0. Then each index, read
  without its sign as the check reads it, is exactly `x + c`: `x` is at most the largest signed number and every `c` at most 2^40, so no sum reaches
  2^64 and none wraps, whether the front end made it with a plain `add` or with `llvm.sadd.with.overflow` (whose check, which stays, traps first when
  the signed sum overflows). So `x + cmax <u L`, which the anchor computes in 64 bits with no wrap, says `x + c <u L` for every `c` of the group;
- `cmax - cA` is at most 4,095 (one `add` of an immediate on AArch64, one `add` on x86-64), and every `c` at most 2^40 either way;
- the anchor's compare has no other use than its `br` (it means something else now).

*Corrected when it was built*, in three places. The first draft asked that `x + cmax` not overflow as a signed number; that is not needed (the first
condition above says why) and it left out every loop of `i < len(xs)`, whose `i` may be as large as the largest number less one. The first length
load was asked to be in the anchor's own block; in `compress` it is in the block before the overflow check of `t + 0`, so it may be in any block the
stretch walked backwards reaches (each the only way into the next, through a check that holds or a jump). And `x + c` is found through a chain of
them (eight at most), so that `x + 1` and `(x + 1) - 1` are of one `x`.

Why it is sound. If the anchor's new check holds, every check of the group would have held: each is removed and the program does what it did. If it
does not hold, the original would have reached the check of the largest `c` (or another trap before it) with nothing observable done between,
since that is the stretch; it traps there, and the anchor traps now, the same trap, earlier. And nothing that runs only after the anchor runs any
more where it did not: the anchor only traps more, and only where the program was going to trap anyway.

In `compress`: the message's 5 checks become 2 (`block[i + 3]` at `block[i]`; `w[t]`), the schedule's 5 become 1 (`w[t]` at `w[t - 15]`:
`t` is 16 to 63, so `t - 16` is at least 0), the rounds' 16 become 2. 448 a block become 96 (measured, 30.7: 456 run become 104, with the 8 of
`state`). `horspool` has no group: no change.

**Where it is.** `compiler/native/widen.cho`, run after `ranges.decide` (whose intervals and facts it reads) in both code generators, with the counts
of 21.5: a check merged is counted as removed. `--without widen` builds without it, as `--without fold` builds without folding (22.7), and
`--keep-checks` without it and without 21.4. The amount the anchor's compare adds is kept in the `icmp`'s flags in the reader's table (bits from
32: an `icmp` has no other flag), written by the pass and read by `compare` and `condition` of both generators; the pass clears it on every
function it is given first, so a function written a second time (18.4's long branches) is decided again from nothing.

### 30.4 The jump a removed check left

When 18.3 decides whether a block's last jump goes to the next block, the next block is the next one **that writes something**: a block every
instruction of which was removed (22.4: the trap of a removed check, a block no jump reaches) and with no `phi` of `mem2reg`'s is written as its
label alone, at the address of what follows it, so a jump to what follows it goes to the next instruction and is left out. The same in both
generators (`begin_block` of `a64fn.cho` and `x64fn.cho`), the same rule (`mem2reg.writes_nothing`). It changes no instruction's meaning: it leaves
out jumps whose distance is 0 words (AArch64) or bytes (x86-64).

### 30.5 Not in this slice

A check moved out of a loop, `horspool`'s checks and the facts of a value and an offset (30.2); a group whose lengths are two loads of one field of a
structure (no hot loop here has one); the `ugt` checks of a range's ends, which could be merged the same way.

### 30.6 What will say it is right

- A module of the cases (`tests/native/gen/merge.ll`) run by both generators' command tests against what clang's build of it prints: a group
  merged in a loop that ends by its condition; a group whose largest index fails at the last run, after output was written each run before it (the
  trap at that run, after that output, with the trap's status); groups that must not be merged, each a check that must stay: a store between, a
  call between, a block with another way in, a `br` on a condition between, a least index that may be below 0, two different lengths, a length
  loaded again after a store, and a compare used again; and a group whose `x` may be as large as the largest number, which is merged.
- Unit tests of the pass (`native_ranges`) counting what is merged and what is kept in each case, each shown able to fail by the mistake put in:
  a store taken as having no effect, a call taken so, a block with two ways in taken as one, the lower end not asked for, the anchor given
  `cmax - cA - 1` (one too few), two loads of one global taken as one length across a store.
- `tests/commands/checks_needed.cho` and `traps.cho`, natively, as at 21.7: every program that must trap traps, with its status.
- The 176 programs against LLVM's builds on both machines, the random differentials, the self-build's fixed point with no linker on both.

### 30.7 What was measured

On the machine of `native-gap.md` section 1 (x86-64, 4 cores, Linux 6.18; AArch64 under `qemu-aarch64` 8.2.2), 2026-12-02. "Before" is origin/main at
f1d8f96, "after" this change, each the compiler `build-standalone.sh` stamps. Every count is of the **same sources**: the compiler of f1d8f96, and
cancho-tools at cc18da9, written by each, so that only the code generator differs. Instructions are counted by `llvm-objdump -d` over the objects
(`--backend native --emit obj`); "a jump to the next" is a `b` or `jmp` whose target is the instruction after it. Instructions *run* are callgrind's,
of the tools built natively for x86-64 (`--link own`), over the first 4,000,000 bytes of the corpus of 30.1.

| | before | after |
|---|---|---|
| index checks removed, the compiler (`--report-checks`, both machines) | 4,194 of 15,713 | **4,220** (26 merged) |
| the same, `hash` / `seek` | 176 of 720 / 149 of 536 | **210** (34 merged) / **153** (4 merged) |
| the compiler's instructions, AArch64 / x86-64 | 919,068 / 1,484,711 | **891,010 (−3.05 %)** / **1,456,600 (−1.89 %)** |
| of them a jump to the next, AArch64 / x86-64 | 29,802 / 29,800 | 1,855 / 1,858 |
| `hash`'s instructions, AArch64 / x86-64 | 48,540 / 84,222 | 47,491 / 83,078 |
| `seek`'s instructions, AArch64 / x86-64 | 51,795 / 91,720 | 51,127 / 91,050 |
| **`hash`, instructions run** | 1,172,228,618 | **995,211,324 (−15.1 %)** |
| of them a check's / a jump to the next | 83,005,410 / 89,003,121 | **20,004,773** / 25 |
| index checks run in `compress`, each 64-byte block | 456 | **104** |
| `seek gamma`, instructions run | 381,901,226 | 374,084,209 (−2.0 %) |
| `seek omega`, instructions run | 48,413,869 | 48,146,265 (−0.6 %): its loop's checks are not of a group (30.2) |

The 26 checks merged in the compiler are few, as the compiler's loops read a few elements each and are bounded by lengths 21.3 already proves:
almost all of its gain is the jumps (30.4), 27,947 of them on AArch64.

| time (median, least, most) | before | after |
|---|---|---|
| **`hash` of the 128 MiB corpus, x86-64**, 5 rounds, the two in turn | 2.925 s (2.829, 3.011) | **2.248 s** (2.199, 2.355): **−23 %** |
| `seek gamma`, x86-64 | 1.547 s (1.435, 1.680) | 1.480 s (1.374, 1.573): inside the noise |
| `seek omega`, x86-64 | 0.357 s (0.352, 0.378) | 0.358 s (0.357, 0.369): the same |
| **`hash`, AArch64 under qemu**, 3 rounds | 9.040 s (8.946, 9.319) | **4.803 s** (4.693, 5.571): **−47 %** |
| `seek gamma`, AArch64 under qemu | 8.277 s (7.535, 8.423) | 7.432 s (7.190, 7.771): −10 % |
| `seek omega`, AArch64 under qemu | 1.920 s (1.920, 2.005) | 1.541 s (1.527, 1.562): −20 %, but see below |
| **the self-build, x86-64**: the compiler of f1d8f96 built natively by each, building those sources to an object (the same bytes, `7c8572ec...`), 5 rounds | 74.43 s (73.78, 75.78) | **65.71 s** (64.45, 66.87): **−11.7 %** |
| the self-build, AArch64 under qemu, 3 rounds (the first before a restart of the machine, which stopped that series; two more after it; the same object both ways, `9216cfcd...`) | 290.67 s (289.62, 326.26) | 288.09 s (283.33, 317.60): **inside the noise** |

Each answer was checked: `hash` gave the hash `sha256sum` gives on both machines, and each tool's output was the same bytes before and after.

**qemu, as 29.6 warns.** With block chaining off (`-d nochain`, two runs each), `seek omega` is 4.00 s and 4.26 s before, 3.70 s and 4.48 s after:
inside the noise, so its 20 % above is not claimed. `hash` is 10.5 s against 2.2 s there: a jump to the next instruction ends one of qemu's translated
blocks, so under qemu it costs far more than an instruction, which is why `hash` gains twice as much there as on x86-64.

**The ceiling, against what was taken.** 30.1's unsound compiler, with no index check at all, made `hash` 7 % faster on x86-64 and 31 % under qemu.
This change, sound, makes it 23 % and 47 % faster: more than the ceiling, because the larger part was not the checks that fail to be proven but the
jumps the proven ones left (30.4). Measured apart, on a compiler with only 30.4 and one with an earlier build of 30.3 (before `x + c` was found through a chain; the machine less quiet): `hash` on x86-64 from 3.244 s to
2.454 s, under qemu from 9.431 s to 6.858 s; 30.3 then took qemu's to 5.295 s and left x86-64's where it was (2.465 s). So on x86-64 the merging
buys nothing that five rounds can see: a processor that runs ahead hides an always-predicted compare and branch, as 30.1 found.

Sizes of the compiler of f1d8f96 built natively by each: 9,226,280 → 9,087,096 bytes (x86-64), 5,896,392 → 5,785,240 (AArch64).

| check | result |
|---|---|
| `native_widen` (8 tests) and `native_ranges`, `native_opt`, `native_branch`, `native_regalloc`, `native_mem2reg`, `native_x64reg`, `native_gen`, `native_share`, `native_ct`, `native_wide`, `native_macho` | pass |
| `native_gen` and `native_x64gen` (`merge.ll`): 7 checks left on AArch64 (10 when none is merged), no jump to the next; run under qemu and natively | print `merge.run`, which clang's build prints (the trap's line and status 3 included) |
| `checks_needed`, with LLVM and natively (the wrapper of stage native: `--backend native --link own`) | `ok` both ways, the five new programs included |
| The 176 programs of `tests/accept` and `examples`, each built with `--backend native` (no linker: `PATH=/nonexistent`, `--clang /nonexistent`) and with the LLVM backend (clang `-O2`), run with no arguments, `/dev/null` in and 30 s | x86-64: **158 the same**, 0 differ, 18 built by neither; AArch64 under qemu: **158 the same**, 0 differ, 18 built by neither |
| **The self-build with no linker** (`build-standalone.sh --cancho0 C --backend native --link own`, `PATH` the directory of `no-linker.sh`, `C` the stamped compiler) | x86-64: stages 1, 2 and 3 **the same 9,129,552 bytes**, 2 min 34 s |
| the same, AArch64 under qemu (written by the x86-64 stage 3 with `--host linux-aarch64`, then by itself twice, each with `--link own` and that `PATH`) | the three **the same 5,807,536 bytes** (8 min 51 s and 5 min 48 s under qemu, the first beside the gate) |

**The tests, each shown able to fail** (the mistake put into the source; for the unit tests, `cancho test` given the mutated `widen.cho`; for the
programs, a compiler built from the mutated sources, given `checks_needed` natively; for the code, the command tests run with the generator mutated):

| the mistake | caught by |
|---|---|
| a store taken as having no effect | `native_widen`: 2 tests (an effect between; a length loaded again after a store) |
| any call taken as having no effect | `native_widen`, 1 test; `checks_needed`: `a_write_between_two_checks_keeps_the_second` wrote one line, not two |
| a division by a value taken as having no effect | `native_widen`, 1 test |
| a block with two ways in taken as one | `native_widen`, 1 test |
| a branch on a condition that is not a check gone through | `native_widen`, 1 test (a branch that may leave before the second check). *Found when it was measured:* the first test of it lived, since its blocks joined again and the join had two ways in; the branch to a `ret` was added |
| the lower end not asked for | `native_widen`, 1 test; `checks_needed`: `a_group_with_an_index_below_zero` exits where it trapped. *Found when it was measured:* that program first bounded its loop by the length, so `xs[i]` was proven and there was no group; its bound is now another argument |
| the anchor given one too few | `native_widen`, 4 tests; `checks_needed`: `a_merged_group_traps_in_its_run_after_its_output` wrote four lines, not three |
| the anchor given one too many | `checks_needed`: the same program wrote two lines, and `every_merged_group_in_bounds` trapped |
| two loads of a global taken as one length across a store | `native_widen`, 1 test |
| two different lengths taken as one | `native_widen`, 1 test |
| a compare used again changed | `native_widen`, 1 test |
| AArch64: the compare's addition not written | `native_gen`: the words, `merge-registers.s`, and what `merge.ll` printed under qemu |
| x86-64: the compare's addition not written | `native_x64gen`: the bytes, and what `merge-r` printed |
| 30.4 undone (the next block the table's next) | `native_gen`: 5 jumps to the next instruction, 206 words; `native_x64gen`: 1,050 bytes where 1,025 |

`scripts/gate.sh` with the compiler stamped at this change: `--only native` passes; `--skip native --jobs 3 --keep-going` passes every stage but
`tests`, where the three command tests that fail in this container on `main` too fail (`cli_origin`, `cli_vcs_lock`: no origin for git;
`conn_peer_sock`: no IPv6 port), and five more: `project` and `directory_rename_new`, which fail here alone with f1d8f96's compiler too (git's
`bad config line 1 in file /dev/null`; the rename's second case), and `vcs_remote`, `cli_vcs_log`, `vcs_roundtrip`, which pass alone with both
compilers; none builds with the native backend. `--only reject` passes (436 programs).

### 30.8 What is left

- A check moved out of a loop, `horspool`'s checks and the facts of a value and an offset (30.2): `seek omega`'s ceiling (27 % under qemu, nothing on
  x86-64) is not reached.
- 1,855 jumps to the next instruction are left in the compiler, and one in `seek omega`'s loop (232,547 runs for 4 MB), after a block that ends the
  function. What they are was not looked at; a block that writes only its jump, or an empty one with a `phi` of `mem2reg`'s, still writes something
  by 30.4's rule, and is a guess.
- The groups of a constant index (`state[0]` to `state[7]`, which `compress` reads once a block) and of the `ugt` checks of a range's ends.
- cancho-os's kernel and the real board were not measured.

## 31. The part of a value before its first call, in the register it was passed in (after the epic): the design

Candidate 4 of [`native-gap.md`](native-gap.md) ("an interval split at a call, rather than a value kept whole in a register a callee keeps"), left by
20.5, 22.10 and 29.7. Written before the code; what was measured is 31.6, and where building showed a claim here wrong it is corrected in place and says so.

### 31.1 Where it starts: what a split could reach, counted first

Counted at origin/main (a2a8f7b) on the compiler's own sources at that commit, for AArch64 (`--backend native --emit obj --host linux-aarch64`,
`llvm-objdump -d`) and for x86-64 (`--host linux`), by the scripts `a64count.py` and `x64count.py` of 31.6:

| the compiler's object | AArch64 | x86-64 |
|---|---|---|
| instructions | 896,554 | 1,466,142 |
| moves between two registers | 108,495 | 150,165 |
| calls (`bl`, `blr`; `call`) | 59,797 | 59,797 |
| moves from a register a callee keeps into an argument's, in the run of moves before a call | 47,346 | |
| **a copy back**: `mov xK, xR` where `xR` was set by `mov xR, xK` before it, in the same straight line (no label, no call, neither register written between) | **2,055** | **379** (`rdi` only) |
| the same, letting the copy flow across labels (unsound; a ceiling) | 2,471 | |

The moves 29.6 left (a value passed to a call and live after it) are **not** what a split reaches. A value live after a call must be somewhere the call
does not write, a register a callee keeps or its slot, and it is passed in a register the call does: one move per call is the least, whatever the
allocator does, unless the value is made again. clang pays it too: the same module (`--emit ll`) built by clang `-O2` for AArch64 has 49,625 such moves
for 32,782 calls (1.51 a call, inlining having removed calls), where the native code has 47,346 for 59,797 (0.79). So candidate 4's premise, as
`native-gap.md` and 29.6 put it, is wrong: those moves are the price of the values, not of the allocation.

What a split *does* reach is the copy back of the table: a value that is **made in a register an argument goes in** (a parameter, which arrives in one; a
call's result, which is left in `x0` or `d0`), is moved into a register a callee keeps because it is live across a later call, and is then passed, at
the first call after it is made, **in the register it was made in**. The first move is needed (the value must survive that call); the second moves it
back to where it still is. In the code of a function such as

```
mov x19, x0        // s, a parameter, kept for after the call
mov x20, x1
mov x0, x19        // the copy back
mov x1, x20        // the copy back
bl  ...
```

the two last moves are no work. That is 0.23 % of the compiler's instructions on AArch64 and 0.03 % on x86-64, where the only general register an
argument goes in that the allocator gives is `rdi` (29.3). Run, it is more, since such functions are small and called often: the natively built
x86-64 compiler building `tests/native/gen_dump.cho` and the generator's 28 modules (to an object, under `valgrind --tool=callgrind`, 56.8 billion
instructions) runs a copy back for **0.14 %** of its instructions. *Corrected when it was measured again:* this table first said 2,058 and 1,199 and the
run 0.53 %; the x86-64 script took `mov rax, rdi` followed by `mov edi, eax` (a value narrowed to 32 bits through `rax`) for a copy back, and both
scripts took a move of 32 bits for one. Counted as moves of 64 bits into a register a callee keeps and back, they are the numbers above. For comparison, in the same run the saves and restores of `rbx` and `r12` to `r15`
are 8.3 % (3.96 % and 4.31 %): the cost of a register a callee keeps is in the entry and the end of small functions, which a split at a call does
not change (it would take values out of those registers only by storing them around a call instead, which costs more where the call runs; on x86-64 the
cause is that the allocator has one register a caller keeps to give, `rdi`, which is the generator's choice of registers, not the allocation's).

So the guess of `native-gap.md` (a few per cent of time in call-heavy code) is **wrong before anything is built**: the ceiling of what a split at a
call can take off the compiler is about a quarter of a per cent of its instructions on AArch64 and three hundredths of one on x86-64, a seventh of a
per cent of the instructions run on x86-64. What is built below is the smallest change that takes that part, since it is cheap and sound; nothing larger is.

### 31.2 The copy

A value `v` of a function gets, beside its interval `[a, e]` and the register (or slot) the allocation gives it, a **copy**: a second interval
`[a, c]`, in one fixed register `R`, when all of these hold:

1. `v` is **made in `R`**: it is a parameter that arrives in `R` (20.2, rule 4), or it is the result of a call that calls at position `c0` (20.1),
   which leaves it in `R`, the register a result of its kind is left in (`x0`, `d0`; on x86-64 `rax` and `xmm0` are the generator's, so only a
   parameter in `rdi` or in `xmm2` to `xmm7` can have one);
2. `c` is **the first call that calls after `v` is made, on a straight line**: for a parameter, the first call of the function; for a result, the
   next call after `c0`, with no call between; and every block from `v`'s to `c`'s is **the only way into the next** (the next has one
   predecessor, the one before it). So every way to `c` comes through `v`'s definition and no call: no join, no back edge (a block with an edge back
   into it has two predecessors) and no other way in, and nothing else writes `R` there (20.1: only a call that calls, the entry and a `ret` write the
   registers an argument goes in; what else may have `R` is the allocator's to give). *Corrected when it was built:* this said "in the same block".
   The inliner (21.2) puts a callee's body in blocks of its own, so the first call of a function is often in the second or third block of a straight
   line: the same block took 2,271 of AArch64's instructions off the compiler, the straight line 3,061;
3. `v` is **read at `c` as an argument passed in `R`** (not only as the callee's address);
4. `v` is a whole register's worth: an integer of 64 bits, a pointer or a `double`. A narrower value is held zero-extended in its register (17.3), and
   the register it was made in need not be (a parameter's or a result's bits above its width are the caller's or the callee's), so a copy of it could
   be another number;
5. `R` is free over `[a, c]` when the copy's interval is met in the order of 17.3's scan. A copy never takes a register from another interval: when
   `R` is taken, there is no copy. *Corrected when it was measured:* a copy then held `R` against every interval after it, and on x86-64, where `rdi`
   is the only register a caller keeps that a value may have, values that would have had `rdi` went to a register a callee keeps or to their slot:
   the compiler's accesses to memory grew by 408. So an interval that would otherwise have a register a callee keeps, or none, **takes `R` from a
   copy** (the copy that ends first), which then has none; the accesses to memory then went down (31.6);
6. *Found by the self-build, and added:* on x86-64 a function whose result is written to memory is given the address to write it to in `rdi`, and
   its parameters one register later than the allocator counts them (20.2's count, which rule 4 had never needed to be exact: the entry moves each from
   where the generator knows it is). Such a function's parameters have no copy, nor do the arguments of such a call. On AArch64 that address is in
   `x8` and nothing moves. The first build of this slice gave the compiler's function that returns three words a copy of its first parameter in `rdi`,
   passed the address in its place, and the compiler built by it trapped building itself.

The copy's interval holds `R` from `a` to `c` inclusive, so no other value is given `R` there; `v` itself, which is live after `c`, is given a
register a callee keeps or its slot as before (it meets `c`). Nothing in the generator changes but one thing: **at the call `c`, an argument that is `v`
is read from `R`** instead of from `v`'s register or slot. When it is passed in `R`, which rule 3 asks, the parallel copy of 29.2 has no move for it
(`add_argument` leaves out a move into the register it is from). The move that put `v` in its own register at the entry or after `c0` is still made, as
before: `R` is not written by it.

It is a split of `v`'s interval at `c` (the part before `c` in `R`, the whole after it where it was), made in the one case where it costs no move: the
value is already in `R` when it is made and is wanted there at `c`. A split that moved `v` into a register a callee keeps *at* `c` rather than at its
definition would take the same moves and need the generator to read `v` from two places by where an instruction is; the copy needs neither.

### 31.3 Where it is

- `regalloc.cho`: the arrays of a value are made twice as long; the copy of value `v` is the interval `u + v` (`u` the values), which the scan meets
  in its order like any other, with the one register it may have. While the intervals are walked, a call records its arguments that are copies (1 to 6,
  by the register each is passed in, counted as `call_at` does), and the copy's call is kept as the record of the call; each block keeps what its end
  leaves to a block whose only predecessor it is (whether a call has come, and the value the last call made: two cells a block). `copy_register(s, id)`
  and `copy_call(s, id)` answer for a local (an alias answers for the value it is). `mem2reg.alloc_room` grows to match `need`. `regs.cho` says of a
  processor whether the address of a result in memory comes first (`result_first`, condition 6).
- `llout.cho`: two cells more for each local, the copy's register and its call; `a64fn.cho` and `x64fn.cho` fill them where they fill `reg`.
- `llvalue.cho`: `argument_register(m, o, at, rec)`, the register an argument at the call `rec` is read from; `a64gen.arguments_copied` and
  `x64gen.direct_call` read the arguments of the parallel copy through it. Nothing else reads a copy.

### 31.4 Not in this slice

- A copy across a join (a value made before a branch whose first call is after the join, with no call on any way there): a copy would need every
  predecessor's end to agree. 31.1's ceiling that lets copies flow across every label is 416 moves above the count in straight lines; what is left of
  it after 31.2's straight lines was not counted.
- A spill around a call (a value in a register a caller keeps between calls, stored before one and loaded after): it trades a save at the entry and a
  restore at the end, which run once a call of the function, for a store and a load at each call the value crosses, so it pays only for a call that
  runs less often than the function; without a measure of which calls those are it is a guess, and was not built.
- 22.5 (common subexpressions): what made it lose (22.9) is a value found again living across the calls between its two places, which this slice does
  not make cheaper (31.1: a value live across a call costs a move per call either way). It is not tried again here.
- On x86-64, more registers a caller keeps to give (the generator works in seven of the nine): the 8.3 % of 31.1 is there, not in the allocation (section 32 gives three of them).

### 31.5 What will say it is right

- Unit tests (`native_regalloc`): a parameter passed at the first call in its own register and live after it has a copy and a register a callee keeps;
  a call's result passed in `x0` at the next call and live after it has one; none for a value whose first call is in a loop the entry jumps to (a back
  edge), none past a join, none across a call between (the result of the first call passed at the third), none for a value passed in another register,
  none for an `i32`, none when another interval has the register; and on x86-64 the parameter in `rdi`.
- A module of the cases (`tests/native/gen/copies.ll`) whose `.run` is what clang's build of it prints, run under qemu by `native_gen` and natively by
  `native_x64gen`: each case of the unit tests as a program that prints what it was passed, so that a copy read where the register no longer holds the
  value prints another number.
- Each shown able to fail, on each machine where the case exists: the copy allowed across a call between (a register a caller keeps assumed to survive
  a call); the copy allowed in any block (a back edge, a join); the copy not holding its register (another value given `R` before `c`); the copy read at
  every call that passes the value, not only `c`; the copy given to an `i32`. This design has no reload (the value is never stored and loaded back
  around a call), so "a value not reloaded" and "reloaded from the wrong slot" have no code to break; that is said where they would be.
- `tricky.ll`, `vars.ll`, `pcopy.ll`, `merge.ll` still print what clang's build prints; the random differentials of 17.9 and 18.6 on both machines; the
  176 programs against LLVM's builds on both machines; the self-build's fixed point with no linker on both.

### 31.6 What was measured

On the machine of `native-gap.md` section 1 (x86-64, 4 cores, Linux 6.18; AArch64 under `qemu-aarch64` 8.2.2), 2026-12-02. "Before" is origin/main at
a2a8f7b, "after" this change (before the merge of origin/main), each the compiler `build-standalone.sh` stamps; every count is of the **same sources**,
the compiler of a2a8f7b and cancho-tools at cc18da9, written by each, so that only the code generator differs. Counted by `llvm-objdump -d` over the
objects (`--backend native --emit obj`) with two scripts kept beside the measurements, not in the tree: "moves" as in 29.6; "loads and stores" every
`ld*`/`st*` on AArch64, and on x86-64 every instruction with an operand in memory; "a copy back" as in 31.1 (64-bit moves only).

| | before | after |
|---|---|---|
| the compiler, AArch64: instructions | 896,554 | **893,493 (−3,061, −0.34 %)** |
| moves / loads and stores / copies back | 108,495 / 317,412 / 2,055 | 106,252 / 317,003 / 75 |
| moves from a register a callee keeps into an argument's before a call | 47,346 | 45,366 |
| saves and restores of `x19` to `x28` (`stp`/`ldp`) | 28,031 | 28,031 |
| the compiler, x86-64: instructions | 1,466,142 | **1,465,560 (−582, −0.04 %)** |
| moves / accesses to memory / copies back | 150,165 / 897,065 / 379 | 149,818 / 896,830 / 33 |
| `hash`, AArch64 / x86-64: instructions | 47,491 / 83,075 | 47,427 / 83,069 |
| `seek`, AArch64 / x86-64: instructions | 51,127 / 91,047 | 51,060 / 91,041 |
| **instructions run**, the x86-64 compiler of a2a8f7b's sources (built natively by each) building `gen_dump.cho` and the generator's 28 modules of a2a8f7b to an object, `callgrind` | 56,799,797,306 | **56,715,670,144 (−0.15 %)**; copies back run 78,677,108 → 172,663; the same object |

The loads and stores AArch64 lost (409) are of values whose own place is their slot: an argument read from a copy needs no load. The saves did not
move: a value with a copy is still live after its call, in the register a callee keeps it had.

| time (median, least, most) | before | after |
|---|---|---|
| the self-build, x86-64: the compiler of a2a8f7b built natively by each, building those sources to an object (the same bytes), 5 rounds, the two in turn | 49.87 s (46.80, 52.08) | 50.26 s (46.86, 53.89): **inside the noise** |
| the self-build, AArch64 under qemu, 3 rounds (the same object both ways) | 287.7 s (261.9, 292.9) | 276.8 s (268.6, 287.1): inside the noise (the second of each pair was the slower in every round) |
| `hash` of the 128 MiB corpus of 30.1, x86-64, 5 rounds | 1.711 s (1.680, 1.779) | 1.781 s (1.729, 1.895) |
| `seek gamma` / `seek omega`, x86-64 | 1.162 s / 0.286 s | 1.108 s / 0.280 s |
| `hash`, AArch64 under qemu, 3 rounds | 3.180 s (3.021, 3.182) | 3.359 s (3.087, 3.603) |
| `seek gamma` / `seek omega`, AArch64 under qemu | 4.701 s / 1.085 s | 5.115 s / 1.122 s |

None of the tools' rows is the code's. `hash` on x86-64 lost six instructions, each a `mov rdi, rbx` outside `compress`; everything else of it is the
same instructions at addresses a few bytes lower. Under qemu, with chaining off (`-d nochain`, two runs each), `seek gamma` is 10.10 s and 11.71 s
before, 11.29 s and 11.29 s after; `hash` 6.40 s and 6.38 s, 6.59 s and 6.06 s; `seek omega` 2.97 s and 2.61 s, 2.98 s and 2.87 s: the same, so the
rows above are 29.6's page and chaining artefact. Each answer was checked: `hash` gave `sha256sum`'s hash, and each tool's output was the same bytes
before and after and on both machines.

Sizes of the compiler of a2a8f7b built natively by each: 9,129,504 → 9,127,136 bytes (x86-64), 5,807,488 → 5,795,312 (AArch64).

**The guess, measured.** `native-gap.md` guessed "a few per cent of time in call-heavy code (the compiler)". It is wrong by more than ten: the most a
split at a call could take off was counted before anything was built (31.1), a quarter of a per cent of AArch64's instructions and a twentieth of
x86-64's, and what was built takes a third of a per cent and four hundredths, 0.15 % of the instructions run on x86-64; no time moved outside the noise.
The moves 29.6 attributed to candidate 4 are a value's price, paid by clang too (31.1).

| check | result |
|---|---|
| `native_regalloc` (19 tests: 5 new), `native_gen`, `native_x64gen` (`copies.ll`) | pass |
| `copies.ll` with registers, AArch64 under qemu and x86-64 natively | prints `copies.run`, which clang's build of it prints (clang `-O0` on x86-64, `-O1` for AArch64 under qemu); 469 → 461 words on AArch64, 2,159 → 2,144 bytes on x86-64 |
| `tricky.ll`, `vars.ll`, `pcopy.ll`, `merge.ll`, `narrow.ll`, `flag.ll` | the same code as before, and what clang's build prints |
| The random differentials: 60 modules of `regalloc_random.py` of 50 functions and 30 of `share_random.py` of 20, on AArch64 under qemu and on x86-64 (`x64_random.sh`) | **all the same** (clang, with registers, without); the copies change a module of 50 functions by about five words |
| The 176 programs of `tests/accept` and `examples`, built with `--backend native` (no linker) and with the LLVM backend, run with no arguments, `/dev/null` in and 30 s | x86-64: **158 the same**, 0 differ, 18 built by neither; AArch64 under qemu: **157 the same**, 1 differs, 18 built by neither: `process_group_kill`, its race under qemu (17.8), which ran out of time natively in that run and then, in three runs each, passed three times natively and once with LLVM |
| **The self-build with no linker** (`build-standalone.sh --cancho0 C --backend native --link own`, `PATH` the directory of `no-linker.sh`) | x86-64: stages 1, 2 and 3 **the same 9,138,216 bytes**, 2 min 4 s |
| the same, AArch64 under qemu (written by the x86-64 stage with `--host linux-aarch64`, then by itself twice, each with `--link own` and that `PATH`) | the three **the same 5,801,464 bytes** (290 s and 273 s under qemu) |

**The tests, each shown able to fail** (the mistake put into a copy of the sources; `native_regalloc` run with `cancho test` on it, and the command
tests `native_gen` and `native_x64gen` given the base compiler, which builds the generator from those sources as it always does):

| the mistake | caught by |
|---|---|
| a register a caller keeps assumed to survive a call: the value a call made kept as "made" past the next call | `native_regalloc` (no copy across a call); `native_gen`: `copies.ll`'s words, its assembly, and what it printed (`between`: x0 is `clob`'s result). On x86-64 no result has a copy, and nothing changes |
| the same for a parameter: "a call has come" not set | `native_regalloc` (a parameter after a call); `native_gen` and `native_x64gen`: the code and what `copies.ll` printed (`late`) |
| a block with more ways in taken as a straight line (a back edge, a join) | `native_regalloc`; both command tests: the code and what was printed (`looped`, `joined`) |
| the copy not holding its register (another value given `R` before the call) | `native_regalloc` (the copy's register taken by a value that would have none); both: what was printed (`crowded`) |
| the copy read at every call that passes the value, not only at its own | both command tests: the code and what was printed (`twice`) |
| an `i32` given a copy | `native_regalloc`; both command tests: the code (it prints the same here: the caller's bits above the `i32` happened to be zeros) |
| on x86-64, the address of a result in memory not counted (condition 6) | `native_regalloc`; `native_x64gen`: the bytes and what was printed (`inmem`: the address passed for the parameter) |
| a copy in a register other than the one the value was made in | `native_regalloc`; `native_gen` (`pcopy.ll`'s code and what it printed, `copies.ll`'s code); `native_x64gen`: the bytes |
| the copy never read (the generator's half undone) | both command tests: the code (the right answer, longer) |
| a value not reloaded after a call; reloaded from the wrong slot | **nothing to break**: this design stores and loads nothing around a call (31.2) |

`scripts/gate.sh` with the compiler stamped at this change after the merge of origin/main (58e9d33): `--only native` passes (30 command tests);
`--skip native --jobs 3 --keep-going` (26 minutes) passes every stage but `tests`, where the three command tests that fail in this container on `main`
too fail (`cli_origin`, `cli_vcs_lock`: no origin for git; `conn_peer_sock`: no IPv6 port); `--only reject` passes (436 programs).

### 31.7 What is left

- A copy across a join, and a spill around a call that runs less often than its function (31.4): the second needs to know which calls those are.
- On x86-64 the saves and restores of the registers a callee keeps run for 8.3 % of the compiler's instructions; their cause is that the generator works
  in seven of the nine registers a caller keeps, which no allocation can change (section 32 moves it to five).
- 22.5 and 22.6 stay out: this slice does not make a value live across a call any cheaper, which is what made them lose.

## 32. The registers x86-64's generator works in, and the ones it can give (after the epic): the design

A new candidate of [`native-gap.md`](native-gap.md) (11), left by 31.1, 31.4 and 31.7 and by section 14.5 of [`native-x64.md`](native-x64.md): on x86-64 the saves
and restores of the registers a callee keeps are 8.3 % of the compiler's instructions run (31.1), because the generator works in seven of the nine registers a
caller keeps and the allocator has one, `rdi`, to give a value that meets no call. Written before the code; what was measured is 32.6, and where building
showed a claim here wrong it is corrected in place and says so.

### 32.1 Where it starts: what the generator works in, counted

`regs.of_x86_64` takes `rax`, `rcx`, `rdx`, `rsi`, `r8`, `r9`, `r10`, `r11` and `xmm0`, `xmm1` out of everything the allocator gives; AArch64's generator works
in `x9` to `x17` and leaves `x0` to `x8` to give. Read for every place it names a general register (`x64frame.cho`'s roles `ra rc rd dst src piece counter
keeper`, the encoder's fixed operands, `x64call.cho`'s argument registers), the generator of 16232b4 needs, at once:

| what is lowered | registers at once (16232b4) | fixed by the instruction |
|---|---|---|
| an instruction of the module: its operands, its result | `rax`, `rcx`; `rdx` too for a division, a product's high half, `sdiv`/`srem` by a constant (`reduce.magic`), a `select`'s condition, `ctlz`/`cttz`/`ctpop` | `rax:rdx` of `div`, `idiv`, `mul`; `cl` of a variable shift; `rax` of `cmpxchg` |
| a `load`, `store`, `atomicrmw`, `cmpxchg` through a pointer that is in no register | `r11` and the above | |
| `memset` | `r11`, `rax`, `rcx` | |
| a copy of bytes (`x64frame.copy`: a `load` or `store` of a value in parts, `extractvalue`, a `phi` in memory, a `ret` of parts, a call's staged argument) | `r10`, `r11`, the piece in **`r9`**; one of more than 128 bytes counts in **`r8`** | |
| the same of a local's bytes, or zeros, at an offset inside a constant (`store_value`), more than 128 bytes | those, and **`rsi`**, which keeps `r11` across the loop that moves it | |
| `mul` of 128 bits (`x64gen.wide`) | `rax`, `rcx`, `rdx`, **`r9`** | `rdx:rax` |
| `sub` of 128 bits, `insertelement` of two words (`x64vec.cho`) | `rax`, `rcx`, `rdx`, **`r8`** | |
| a name's address with an addend of 2^31 or more (`address_of`) | the register asked for, and **`r9`** | |
| a cycle of a parallel copy (a block's `phi`s, 18; a call's arguments, 29.2) | `r10` (or `xmm1`; a call's `xmm` cycle `rax`) | |
| an indirect call's callee; `cpuid` | `r10` (`cpuid` keeps `rbx` there) | `eax`..`edx` of `cpuid` |
| a call's arguments, the entry's parameters | `rdi rsi rdx rcx r8 r9`, written only there | the convention's |

So **no path needs more than five general registers of the generator's at once** (a long copy of a local's bytes inside a constant: `r10`, `r11`, `r9`, `r8`,
`rsi`), and every register an instruction is fixed to is `rax`, `rcx` or `rdx`. `rsi`, `r8` and `r9` are the generator's only for a copy's piece, a
long copy's count, `r11` kept, a fourth register of two instructions of 128 bits and a large addend; none of those needs a register that cannot be one of
`rax`, `rcx`, `rdx`, `r10`, `r11` instead:

- a copy loads and stores its pieces with nothing else live in `rax` or `rcx`: every caller sets `r10` and `r11` and calls it last, or calls `store_value`,
  which itself works in `rax` for every part that is a scalar, so no caller can be holding `rax` across it. The piece goes in `rax`, the count in `rcx`;
- `r11` need not be kept: a long copy moves it by exactly `to` plus the pieces it copied, which are numbers when the code is written, so one `lea` puts it
  back (`moved`), with no register and no flag;
- `mul` and `sub` of 128 bits and `insertelement` read their operands from slots and write the result to a slot: `r10` is free in each, and takes the fourth;
- the large addend is added through `rax` (or `rcx` when `rax` is the register asked for), pushed and popped around it, so that the register keeps what
  it held: `address_of` is also reached in the middle of a parallel copy (18; 29.2), where every register but the one being written may hold a value.

Counted in the compiler's own object for x86-64 (the sources of 16232b4 built by the stamped compiler of 16232b4, `--backend native --emit obj --host linux`,
`objdump -d -M intel`; script `regnames.py`, kept beside the measurements): 1,475,121 instructions, of which **324,461 name `r9` as a copy's piece** (22 %
of all), 2,180 `r8` as a long copy's count, 222 `rsi` keeping `r11`; the other 16,772 that name `r8` and 38,752 that name `rsi` are arguments and
parameters. `rdi` is named by 167,891, the one register a caller keeps a value may have.

### 32.2 The design: the generator works in five, and `rsi`, `r8`, `r9` are given

1. `x64frame.cho`: a copy's piece is `rax` and its count `rcx` (`piece()` and `counter()` name them); `keeper()` is gone, `store_value` puts `r11` back by
   `moved` bytes; `address_of`'s large addend goes through `rax` or `rcx`, kept with `push`/`pop`.
2. `x64gen.wide` and `x64vec.cho` take `r10` as their fourth register.
3. `regs.of_x86_64`: the generator works in `rax`, `rcx`, `rdx`, `r10`, `r11`, `xmm0`, `xmm1`; the registers a caller keeps that it writes only at a call, the
   entry and a `ret` are `rdi`, **`rsi`, `r8`, `r9`**, `xmm2` to `xmm15`. Nothing else in the allocator changes: `rsi`, `r8`, `r9` are given exactly as
   `rdi` is (20.2 and 29.3): to a value that meets no call, or whose one call is at its end and passes it; a parameter that arrives in one may stay there
   (rule 4); a value passed at a call in the register it is in is no move of the call's copy (29.2); and a parameter in one has a copy (31.2) as one in
   `rdi` has.

**The fixed registers.** The task asked whether a register an instruction is fixed to should be given to values and the instruction described to the
allocator as clobbering it, as a call clobbers the registers a caller keeps. It is not done: every fixed register is `rax`, `rcx` or `rdx`, which every
instruction of the module is worked out in (its two operands, and `rdx` the high half), so giving them would mean a second way of lowering each instruction
around a value already there, not a clobber. And `rsi`, `r8`, `r9` are not given as clobbered by the instructions that used them: the copies come from
nine kinds of instruction (a value in parts loaded, stored, taken apart, put together, a `phi`'s, a `ret`'s, a staged argument, a `select` of parts, a
`bitcast` through memory) and from the walk of a constant's parts; describing which ones copy, and how long, to the allocator would be a second account of the
generator that can drift from it without a test failing. Moving the generator's uses out of the three registers costs no instruction (a piece in `rax` is
the same `mov`, of the same length: *corrected when it was built*, this said one byte shorter for a piece of four bytes or fewer, but the address in `r10`
or `r11` needs the REX prefix either way, and `tricky.ll`'s object with every value in memory is 7,623 bytes before and after), and leaves the allocator's
contract as it was: no instruction writes a register a value may have, but a call, the entry and a `ret`.

**A function whose result is in memory.** Its parameters arrive one register later than the allocator counts them (31.2, condition 6), so with `rsi`
given, parameter `k` may be given the register parameter `k − 1` really arrives in (the one the allocator thinks is `k`'s). That is safe as the entry is
written: it stores `rdi` (the address of the result) first, then moves the parameters in their order, and each move writes only the register an earlier
parameter arrived in, which was read already. With `rdi` alone it was the same thing for parameter 0. A test holds it (32.4); counting them exactly is not
needed for it and is left.

**`r10` and `r11` stay the generator's.** `r11` is the address of every access through a pointer that is in no register and of every copy and walk; `r10` a
copy's source, a cycle's register, an indirect callee, `cpuid`'s keeper of `rbx` and the fourth register above. Each of `r10`'s could be moved (a copy's
source to `rdx`, the callee and `cpuid` to `r11`), but a value in `r10` could not arrive in it or be passed in it, so it would only be one more register for a
value that meets no call; it is left for a measure of what the three give first.

### 32.3 Where it is

`regs.cho` (the row), `x64frame.cho` (`piece`, `counter`, `moved`, `back`, `address_of`), `x64gen.cho` (`wide`, and comments of the call's copy), `x64vec.cho`
(`r10` for `r8`). Nothing of AArch64's: `regs.of_aarch64` and every `a64*.cho` are as they were, and AArch64's code must be the same bytes.

### 32.4 What will say it is right

- `native_regalloc`: x86-64's row is exactly the five and two the generator works in and `rsi rdi r8 r9` a caller keeps; the allocations of a function for
  x86-64 give only those and the ones a callee keeps; a copy's register is taken by the fourth of nine values that meet no call (three take `r9`, `r8`,
  `rsi` first).
- A module of the cases (`tests/native/gen/scratch.ll`) whose `.run` is what clang's build of it prints, run natively by `native_x64gen` with registers: each
  path of 32.1 that changed, taken while values the allocation put in `rsi`, `r8` and `r9` are live across it, and printed after: a long copy of a local's
  bytes inside a constant, at an offset, followed by a part stored after it (`r11` put back); a long zeroing inside a constant; a `mul` of 128 bits; a
  name's address with a large addend inside a parallel copy; the six parameters of a function (`rsi`, `r8`, `r9` kept where they arrive) and of one whose
  result is in memory (32.2); `phi`s that swap values among those registers.
- Each shown able to fail: the piece left in `r9`, the count in `r8`, `r11` kept in `rsi` (each the old line with the new row); `r11` put back by the wrong
  distance (the offset left out); `mul` of 128 bits with `r9`; `x64vec` with `r8`; the large addend through `r9`, and through `rax` without the `push`; the row
  with `r10` given, or `rdx`; the entry's parameters moved in the reverse order. *Corrected when it was built:* the last is a rewrite of the entry's
  walk, not a mistake one line makes; rule 4 left out (a parameter given any register a caller keeps, not only the one it arrives in) is the mistake that
  order guards against, and was planted in its place (32.6).
- `tricky.ll`, `vars.ll`, `narrow.ll`, `pcopy.ll`, `merge.ll`, `copies.ll` print what clang's build prints (their objects change, and the kept ones,
  `tricky-x64.o.hex` and `tricky-x64-registers.o.hex`, are written again after they ran); `native_x64reg`; the random differentials of `x64_random.sh` (60
  modules of `regalloc_random.py`, 30 of `share_random.py`); the 176 programs against LLVM's builds on x86-64; the self-build's fixed point with no linker
  on x86-64; AArch64's object of the compiler the same bytes.

### 32.5 Not in this slice

- `r10` given to values (32.2), and `rcx`, `rdx` as arguments' registers a parameter could stay in (they are every instruction's).
- The exact count of the parameters of a function whose result is in memory (32.2).

### 32.6 What was measured

On the machine of `native-gap.md` section 1 (x86-64, 4 cores, Linux 6.18), 2026-12-02. "Before" is 16232b4 (PR #950's head), "after" this change (9f38137),
each the compiler `build-standalone.sh` stamps; every count is of the **same sources**, the compiler of 16232b4 and cancho-tools at cc18da9, written by each,
so that only the code generator differs. Static counts by `objdump -d -M intel` over the objects (`--backend native --emit obj --host linux`) with the scripts
of 31.6 (`x64count.py`, `x64dyn.py`) and `regnames.py` of 32.1, kept beside the measurements, not in the tree.

| the compiler's object, x86-64 | before | after |
|---|---|---|
| instructions | 1,475,121 | **1,457,646 (−17,475, −1.18 %)** |
| moves between two registers | 151,043 | 153,630 |
| accesses to memory (of which at `rsp`/`rbp`) | 902,219 (403,919) | 882,064 (387,489) |
| `rbx`, `r12` to `r15` stored at `rsp` / loaded from it (the saves and restores, and the few loads of a value of theirs) | 23,877 / 22,531 | 21,169 / 17,210 |
| instructions that name `rdi` / `rsi` / `r8` / `r9` | 167,891 / 38,974 / 18,952 / 329,483 | 52,439 / 42,479 / 52,382 / 143,050 |
| `hash` / `seek`: instructions | 83,069 / 91,041 | 81,779 / 89,780 |
| the compiler of 16232b4 built natively, `hash`, `seek` (`--link own`): bytes | 9,179,760, 390,944, 426,416 | 9,089,808, 386,624, 422,592 |
| AArch64: the compiler's object, `hash`'s and `seek`'s | | **the same bytes** |

| instructions run (`callgrind`), the x86-64 compiler of 16232b4's sources built natively by each, building `gen_dump.cho` and the generator's 28 modules of 16232b4 to an object (the same object) | before | after |
|---|---|---|
| all | 58,850,055,078 | **55,286,815,579 (−6.05 %)** |
| the saves of `rbx`, `r12` to `r15` / their restores (`x64dyn.py`, of the code's own instructions) | 2,364,556,582 / 2,566,024,324: **8.38 %** | 1,473,081,716 / 1,643,191,186: **5.64 %** |
| accesses to memory | 16,830,034,904 | 13,701,275,249 |
| register moves | 12,086,854,467 | 11,622,635,081 |

So the three registers took a third of the 8.3 % of 31.1 (1.81 billion of 4.93 billion saves and restores), and 1.32 billion other accesses to memory (values
that were left in their slots and now have a register); what is left of the saves is the values that live across a call, which must be in a register a
callee keeps or in memory whatever the generator works in.

| time (median, least, most) | before | after |
|---|---|---|
| the self-build, x86-64: the compiler of 16232b4 built natively by each, building those sources to an object (the same bytes), ten rounds, the two in turn | 49.76 s (46.81, 52.88) | 49.34 s (46.10, 50.88): **inside the noise** |
| `hash` of the 128 MiB corpus of 30.1, five rounds | 1.882 s (1.819, 2.129) | 1.796 s (1.784, 2.284) |
| `seek gamma` / `seek omega` | 1.212 s (1.006, 1.371) / 0.288 s (0.258, 0.308) | 1.001 s (0.975, 1.208) / 0.266 s (0.257, 0.294) |

None of the times is outside the noise: 6 % fewer instructions run is not 6 % less time here, since a save or a restore is a store or a load of a line the
cache has, which the processor overlaps with the rest. Each answer was checked: `hash` gave `sha256sum`'s hash, each tool's output was the same bytes before
and after, and the self-build's object the same.

| check | result |
|---|---|
| `native_regalloc` (19 tests: 2 changed), `native_x64reg` (11), `native_x64gen` (one block new: `scratch.ll`), `native_ciphers`, `native_dynexe` | pass; the kept objects written again (`tricky-x64.o.hex`, `tricky-x64-registers.o.hex` 5,444 → 5,217 bytes of code, `ciphers-x64.o.hex` 34,043 → 33,574, `ciphers-x64-no-registers.o.hex` the same size), each run where it was run before and printing what it printed |
| `scratch.ll` with registers | prints `scratch.run`, which clang's build (`-O0`) prints; 2,284 → 1,991 bytes, values given registers 92 → 99 |
| the cipher drivers built natively for x86-64 (`crypto_builtins.sh`, `sha256_builtins.sh` given a compiler that adds `--backend native --link own`) | every recorded case |
| The random differentials, natively (`x64_random.sh`): 60 modules of `regalloc_random.py` of 50 functions with their inlined copies (`INLINE=`), 30 of `share_random.py` of 20, 20 of `vector_random.py` of 20 | **all the same** (clang, with registers, without); over the 60, values given registers 120,300 → 125,888 and left in their slots 11,755 → 6,167, code 2,448,217 → 2,304,783 bytes |
| The 176 programs of `tests/accept` and `examples`, built with `--backend native` (no linker) and with the LLVM backend, run with no arguments, `/dev/null` in and 30 s | **158 the same**, 0 differ, 18 built by neither |
| **The self-build with no linker** (`build-standalone.sh --cancho0 C --backend native --link own`, `PATH` the directory of `no-linker.sh`) | stages 1, 2 and 3 **the same 9,088,504 bytes**, 1 min 47 s |

**The tests, each shown able to fail** (the mistake put into a copy of the sources; `native_regalloc` and `native_x64reg` run with `cancho test` on it, and
`native_x64gen` given the compiler of 16232b4, which builds the generator from those sources as it always does):

| the mistake | caught by |
|---|---|
| a copy's piece left in `r9` | `native_x64gen`: the bytes of both kept objects, and what `tricky`, `merge`, `copies` and `scratch` printed with registers |
| a long copy's count left in `r8` | `native_x64gen`: `scratch.ll`'s code and what it printed |
| `r11` kept in `rsi` across a long copy or zeroing (the old lines) | `native_x64gen`: the bytes of both kept objects, `copies.ll`'s and `scratch.ll`'s code, and what `scratch` printed |
| `r11` put back by the wrong distance (the offset left out) | `native_x64gen`: what `scratch` printed (the part after the zeros written 8 bytes early) |
| the `mul` of 128 bits with `r9` for its fourth register | `native_x64gen`: the bytes of the kept object, and what `scratch` printed |
| `x64vec.cho`'s fourth register left `r8` | `native_ciphers`: the bytes of both cipher objects; and the random differential of `vector_random.py` (11 of 20 modules differ). The cipher drivers built natively still answer every case: no value is in `r8` where the cipher module uses it, so the bytes and the random modules are what hold it |
| the large addend through `r9` | `native_x64gen`: `scratch.ll`'s code and what it printed (the loop's counter, in `r9`, overwritten) |
| the large addend through `rax` with no `push` and `pop` | `native_x64gen`: `scratch.ll`'s code and what it printed (the first operand, in `rax`, overwritten) |
| the row with `r10` given | `native_regalloc` (2 tests), `native_x64reg` (the swap through `r10`), `native_x64gen`: refusals, the bytes, and what was printed |
| the row with `rdx` given (a fixed register) | `native_regalloc` (2 tests), `native_x64gen`: the bytes and what `tricky`, `narrow`, `scratch` printed |
| rule 4 left out (a parameter given any register a caller keeps) | `native_x64gen`: the bytes, and what `pcopy` and `scratch` printed (32.4: in place of the entry's order) |

### 32.7 What is left

- On x86-64 the saves and restores of the registers a callee keeps are still 5.6 % of the compiler's instructions run: the values live across a call. A
  spill around a call that runs less often than its function (31.4) is what reaches them, and needs to know which calls those are.
- `r10` given to values (32.5): one more register for a value that meets no call, after copies' sources, cycles, callees and `cpuid` move to `rdx` and `r11`.
- The time: the instructions run fell by 6 % and the self-build by nothing this machine resolves; a machine that measures cycles (`perf`) would say where
  the saves cost.

## 33. A rotation by a number as one instruction (after the epic): the design

The second part of row 2 of [`native-gap.md`](native-gap.md), left by 21.11 ("**`ror`.** ... It is SHA-384's largest share left") and by
[`native-wide.md`](native-wide.md) (P7, section 9). The language has no rotate (`docs/crypto.md` §2): a program writes one as two shifts and an `or`,
and since 21.9 the inliner copies `std.crypto.rotr64` and its callees into every call with `n` a number, so what is left in SHA-384's compression is a
shift, a mask, a shift and an `or` (and on x86-64 both shifts through `cl`) where clang writes one `ror`. Written before the code; what was measured is
33.6, and where building shows a claim here wrong it is corrected in place and says so.

### 33.1 Where it starts: the rotations, counted

`rotr64(x, n)` is `lshr64(x, n) | x << 64 - n` and `lshr64(x, n)` is `x >> n & low_mask64(64 - n)`. Copied with `n` a number `k` and folded, it is

```
%a = ashr i64 %x, k
%m = and i64 %a, 2^(64-k) - 1      ; low_mask64(64 - k), whose branch on `== 63` folding decides
%l = shl i64 %x, 64 - k
%r = or i64 %m, %l
```

with one thing the text does not show: the mask is the result of a copied function with two `return`s, so it reaches the `and` as a variable stored on
both sides of the branch on `64 - k == 63`, which `mem2reg` makes a phi of the two numbers. Folding decides the branch (22.3) but a phi is a number for it
only when all its values are, whatever edge they come on; dead code then removes the block not reached, and the phi is left with the one value, which the
generator moves into a register (`movabs` and an `and` of two registers on x86-64). So the mask is a number only on the edges that can still be taken,
which is known once dead code has marked the blocks reached.

The 32-bit spellings are `m32(x << n | x >> 32 - n)` (`std.chacha20.rotl32`, the compiler's `sha1.rotl`) and `mask32(x >> n | x << 32 - n)`
(`std.crypto.rotr32`, the compiler's `blake3.rotr`), each `and (or (shl x, a), (ashr x, 32 - a)), 0xffffffff` once folded. That is a rotation of `x`'s low
32 bits **only when `x`'s bits from 32 up are zero**: the right shift brings bits 32 to 63 − a of `x` down into the low 32, where they are `or`ed into the
result. Every one of these functions is written for a word in `[0, 2^32)` (the comments say so), but that is not in the text: `rotl32(x[d] ^ x[a], 16)`
rotates a value loaded from memory, and nothing the backend knows says a load is below 2^32.

Counted with a copy of the pass that only counts (each program's module, `cancho check --backend native --report-checks`, the count put where the pass
of strength reduction counts, with that pass left out; at bdbda34, every number of every program below):

| program | of 64 bits | of 32 bits, `x` proven below 2^32 | of 32 bits, not proven | AES's `x >> 8 \| m32(x << 24)` |
|---|---|---|---|---|
| the TLS bench (`tests/programs/tls_prims_bench.cho`) | **10** (`compress512`'s ten `rotr64`) | 0 | 14 (ChaCha20's 4 `rotl32` in `quarter`, SHA-256's 10 `rotr32` in `compress`) | 28 |
| the compiler (`compiler/cancho.files`) | 10 (the same, `std.crypto` is in it) | **2** (the second two of BLAKE3's `g`, whose operand is a rotation and a masked sum) | 5 (BLAKE3's first two, SHA-1's three) | 0 |
| cancho-tools' `hash` (cc18da9) | 10 (its SHA-512's `rotr64`) | 0 | 0: its SHA-256 rotates a word written twice, `x << 32 \| x`, with one shift | 0 |
| `seek` | 0 | 0 | 0 | 0 |
| `tests/accept`, `examples` | `ed25519*` (3 programs) and `sha512`: 10 each | 0 | `sha256`: 10 | 0 |

And clang does no better with the 32-bit ones: the bench built by the LLVM backend has 12 rotations on x86-64, ten of a 64-bit register (`compress512`'s,
one `ror` and nine `rol`) and two `rol` of a 16-bit one by 8 (a swap of two bytes), and on AArch64 `ror x` 4 times and `eor ..., ror #n` 6 times; none of
a 32-bit register on either. So **the premise for ChaCha20 is wrong**: its `rotl32` is not a rotation the
text proves, for either compiler, and `native-wide.md` section 3.3 ("ChaCha20's `rotl32(x, n)` is the same in 32 bits") is corrected there. What this
slice reaches is SHA-384 (and SHA-512, HKDF and HMAC over it, Ed25519's hash) and, in the compiler, two of BLAKE3's four rotations. *Since section
34* the library's helpers cut the word to 32 bits before they rotate it, which the text then proves: the 14, AES's 16 of `mix_columns` and the
compiler's 5 are one `ror` each (34.7).

### 33.2 The design

A pass, `rotate.cho`, over each function `mem2reg` was given, **after dead code** (`passes.after`), rewrites the reader's record of the `or` (or the
`and`) as one of two instructions the reader never gives, as `wide.cho` makes `umulh` (op 48):

- **`op_rotr` (49)**, `x` rotated right by the number `k`, for an `or` of `shl x, c` and the logical shift right of the same local `x` by `64 - c`, the
  operands either way round, `0 < c < 64`. The logical shift right is `lshr x, k`, or `and` of `ashr x, k` (or `lshr`) and the number `2^(64-k) − 1`,
  either way round. It is sound: `lshr x, k` has `x`'s bits `k..63` at `0..63−k` and zeros above, `shl x, 64 − k` has bits `0..k−1` at `64−k..63`
  and zeros below, so their `or` is `x` rotated right by `k`; and `and (ashr x, k), 2^(64-k) − 1` is `lshr x, k` exactly, since the mask clears the `k`
  bits `ashr` copied the sign into and keeps the rest. Only that mask: one bit shorter clears a bit of `x`, one bit longer keeps a copy of the sign.
- **`op_rotr32` (50)**, `x`'s low 32 bits rotated right by `k`, the bits above zero, for an `and` of the number `0xffffffff` and the `or` of `shl x, a`
  and `ashr x, 32 − a` (or `lshr`) of the same local, `0 < a < 32`, **when `x`'s bits from 32 up are proven zero** by how `x` is made: a number below
  2^32; `zext` of 32 bits or fewer; `and` with such a value; `or` and `xor` of two; `lshr` of such a value, or by 32 or more; a 32-bit rotation this
  pass made (walked at most six deep, no phi). Without the `and` of `0xffffffff` the `shl` leaves bits above 32 and it is no 32-bit rotation either.
- **A number** is an integer the operand is written as, a local folding found to be one, or a phi of `mem2reg` whose values on every edge that may be
  taken are the same number: the edge from a block dead code marked reached, whose branch, if folding or the intervals decided it, goes to the phi's
  block. That is why the pass runs after dead code's mark; dead code is run again after it, when it made a rotation, for the shifts and the mask it
  leaves unused (a shift used elsewhere too stays for that use).
- **Amounts of 0 and of the width are not rotations here**: `shl x, 64` and `lshr x, 64` are LLVM's poison, and cancho's own shift traps on an amount of
  64 or more before it is made, so `0 < c < 64` and `0 < a < 32` are required, not assumed.
- **`xor` and `add` of the two halves** are the same bits (they are disjoint), so taking them would be sound; they are not taken, because no program
  writes them: every rotation in `std`, `compiler` and cancho-tools is written with `|`. A shape no program asks for is a shape to keep tested for nothing.
- **One direction.** A rotation left by `c` is a rotation right by `64 − c`, so one instruction, right, says both, with the amount the code has: the
  table holds `k`, the shift right's amount. x86-64's `rol` by `w − k` is the same as its `ror` by `k`, so only `ror` is written there too.

**The code** of both, from the operand `x` (its register, or a scratch register it is loaded into) into the result's register:

- AArch64: `ror` is `extr` of one register (C6.2.104, `extr Xd, Xn, Xn, #k`), `a64.extr` already in the encoder (section 11's row of `extr`, held to
  clang by `tests/native/a64.vectors`); of `x` registers for 64 bits, of `w` for 32, whose write clears the bits above.
- x86-64: `ror r64, imm8` (`REX.W c1 /1 ib`, `d1 /1` by one), and `ror r32, imm8` for 32 bits, whose write clears the bits above: `x64.shift_ri`
  with operation 1, already in the encoder, worked out in the result's register when it has one (as `x64gen.binary`'s operations of two registers).

Each generator refuses a rotation whose amount is out of range (`out.why_operand`, the backend's refusal, `unsupported-by-backend`), which the pass never
makes: it is the invariant between them written as a refusal rather than a trap.

**`--without rotate`** leaves the pass out (bit 16 of the passes, set to leave out, as `--without widen` is bit 8), so that what it buys can be measured
and its tests can see the shifts it replaces.

**Constant time** (23.3): the rewrite makes one instruction of four, the same instruction for every value; it adds no branch and no address, so it is
allowed in a marked function, and a row says so in 23.3's table.

### 33.3 Where it is

`compiler/native/rotate.cho` (new: the shapes, the proof of the 32-bit one, the rewrite), `passes.cho` (run after dead code, and dead code again),
`opt.cho` (`defined_by`, moved out of `wide.cho`, which both use; `p_no_rotate`), `a64gen.cho` and `x64gen.cho` (the two instructions), `clibase.cho`
(`--without rotate`). The file lists that name `wide.cho` name `rotate.cho` after it. *Corrected when it was built*: `compiler/cancho.files` is the
sorted import closure, so `rotate.cho` is in its sorted place there; and `rotate.cho` asks a label's block with `dead.target` (made public), since a copy
of it is a body duplicated across files, which the gate's `duplication` refuses.

### 33.4 What will say it is right

- `native_rotate` (`tests/native/rotate_test.cho`): each shape of 33.2 made one rotation with the right amount, the shifts gone and one `ror` of the
  right width in AArch64's words; the mask of an inlined copy (a phi whose branch folding decides) and not when the branch is not decided; every shape
  that is not a rotation left (two values, amounts that do not add up, a mask a bit short and a bit long, `ashr` unmasked, amounts of 0 and 64, `xor`,
  `add`, an amount not a number; for 32 bits a value that may have bits above 32, a 33-bit mask, an `or` with a parameter, `lshr` by 31, not cut to 32
  bits, cut with another mask, two values, amounts of 0 and 32); x86-64's `ror` of each width; `--without rotate` and `--without fold`; no truncation of
  a module reaches a trap on either machine.
- `tests/native/gen/rotate.ll`, every shape above with values whose top bits are set, printing what clang's build of it prints
  (`tests/native/gen/rotate.run`): run under qemu by `native_gen` with the pass and without it, its AArch64 code kept (`rotate-registers.s`, nine
  rotations), and natively by `native_x64gen` (nine `ror`s).
- The encoder's vectors: `ror` of both widths by every amount, as clang assembles the alias (`a64.vectors`) and `ror` of a 32-bit and a 64-bit register by
  every amount (`x64.vectors`), appended after the others so that no line before them changes.
- Each shown able to fail, the mistake planted in a copy of the sources: the rotation left instead of right (AArch64 and x86-64 each); the amount `c`
  where `k` is meant; the 32-bit shape taken without its `and` of `0xffffffff`; taken without the proof; the two shifts of different values; amounts of
  0 and of the width allowed; the wrong register width (each machine); the mask not checked; a phi's value on an edge not taken counted. *Corrected
  when it was tried* (33.6): two of these survived the tests as first written, the amounts of 0 and of the width (folding makes a shift by 0 the value
  itself, so no test reached the bound) and the edge a decided branch leaves from a block that is reached; a test was added for each.
- The random differentials (`regalloc_random.sh` under qemu, `x64_random.sh` natively), whose generator is given rotations to make; the 176 programs
  against LLVM's builds on both machines; the self-build with no linker on both; the cryptography's recorded cases.

### 33.5 Not in this slice

- **The 32-bit rotations of ChaCha20 and SHA-256** (33.1): not provable from the text. `rotl32(m32(x), n)` in the library would make them provable for
  one `and` more, and is the library's change, not the backend's; clang would gain from it too. *Done* (section 34): with the `and` read past, for no
  instruction more; clang gains on x86-64 only.
- **AES's `x >> 8 | m32(x << 24)`** (`std.aes.rotr8`, `rotr16`, the software AES): the same proof, the other way round; not counted further. *Done*
  (section 34), by writing them as the others are.
- **A rotation folded into the instruction that uses it**: clang's AArch64 code for SHA-384 is `eor x, y, z, ror #n` (the logical operations take a
  rotated register), one instruction where this slice leaves two. That is a shifted operand, which the generator writes for none of the shifts either.
- **x86-64's shifts by a number through `cl`** (21.10): every `shl`, `ashr` and `lshr` by a number is still `mov ecx, n` and a shift by `cl`; the rotation
  takes two of them out where it applies, the rest stay.

### 33.6 What was measured

On the machine of `native-gap.md` section 1 (x86-64, 4 cores, Linux 6.18), 2026-12-02. "Before" is bdbda34 (PR #951's head), "after" this change
(281a7b4, the code of 33.2), each the compiler `build-standalone.sh` stamps. x86-64 programs run natively, AArch64 programs under `qemu-aarch64`; nothing
was run on an AArch64 machine or a board.

**Instructions one call executes** (`scripts/count_prims.py`, the TLS bench, the same sources built by each compiler):

| one call of | LLVM | native before | native after | native / LLVM, before → after |
|---|---|---|---|---|
| AArch64: SHA-384, 16 KiB | 659,180 | 2,087,117 | **1,655,653** (−20.7 %) | 3.17 → **2.51** |
| AArch64: HKDF-Expand-Label, 48 bytes over SHA-384 | 25,763 | 95,143 | **81,767** | 3.69 → **3.17** |
| AArch64: ChaCha20-Poly1305 seal, 16 KiB | 1,699,354 | 4,745,032 | 4,745,032 | 2.79 → 2.79 |
| x86-64: SHA-384, 16 KiB | 824,475 | 3,899,278 | **2,929,295** (−24.9 %) | 4.73 → **3.55** |
| x86-64: HKDF-Expand-Label, 48 bytes over SHA-384 | 34,470 | 162,593 | **132,513** | 4.72 → **3.84** |
| x86-64: ChaCha20-Poly1305 seal, 16 KiB | 1,630,910 | 8,135,357 | 8,135,357 | 4.99 → 4.99 |

A message of 16 KiB is 129 blocks of 736 rotations (64 rounds of the schedule with four, 80 with six), 94,944 rotations: **4.5 instructions fewer each on
AArch64** (the `asr`, the `and`, the `lsl`, the `orr` and a move, for one `ror`) **and 10.2 on x86-64** (there the two shifts were each a `mov ecx` and a
shift by `cl`, with `movabs` of the mask and the moves around `rax` and `rcx`). The seal does not move: ChaCha20's rotations are the 32-bit shape the text
does not prove (33.1). What is left of SHA-384 against clang is what 33.5 lists: clang's AArch64 code rotates inside the `eor` that uses the rotation, and
x86-64's other shifts by a number (`lshr64`'s `x >> 7` and `>> 6`, the schedule's) still go through `cl`.

**Code** (static: `llvm-objdump -d`, `objdump -d`; the sources of bdbda34 built by each compiler, `--backend native --emit obj`):

| | before | after |
|---|---|---|
| the compiler's object, AArch64: instructions, `ror`s | 898,585, 0 | 898,534, 12 |
| the compiler's object, x86-64: instructions, `ror`s | 1,456,955, 0 | 1,456,823, 12 |
| cancho-tools' `hash` (cc18da9), x86-64: instructions, `ror`s | 96,400, 0 | 96,287, 10 |
| `seek` | 106,112 | the same |
| cancho-os (ac74c63, `BACKEND=native ./build.sh`, cancho-ssh e2e8386): `kernel8.img`, its words that are not zero, `ror`s | 1,184,000 bytes, 286,248, 0 | 1,184,000 bytes, 286,158, 20 |

The compiler's twelve are SHA-512's ten (`std.crypto` is in it) and BLAKE3's two; it runs neither while it builds, so its self-build was not timed: 51
and 132 instructions of 0.9 and 1.5 million are not a change any timing here resolves. In cancho-os the twenty are SHA-512's, which Ed25519 hashes with:
the SSH login signs with the host key and checks the client's. Its time in QEMU was not measured: `native-gap.md` section 2c found the login there to be
OpenSSH's and QEMU's time, not the kernel's, and `sum` is SHA-256, which this does not touch.

**Time.** `scripts/measure-gap.sh --only tls`, each cell native over LLVM, the median of the rounds (the nanoseconds are in the runs' logs). x86-64,
three rounds, 11:43 to 11:49 (before) and 12:01 to 12:07 UTC (after):

| x86-64 | before | after |
|---|---|---|
| SHA-384, 64 B / 1 KiB / 16 KiB | 4.82 / 3.92 / 3.80 | **3.38 / 2.79 / 2.70** |
| HKDF-Expand-Label over SHA-384 | 4.55 | **3.87** |
| the 12 others in software (X25519, P-256, ChaCha20-Poly1305), geometric mean | 5.42 | 5.19 |
| **the 16 in software, geometric mean** | 5.10 | **4.58** |

The twelve operations this does not touch moved by 4 %, which is this machine's noise for three rounds (each of them moved by up to 15 % either way);
SHA-384 moved by 29 % at every size, in line with its instructions. Under qemu the same table does not resolve it: five rounds of each, one after the
other with nothing else running, give SHA-384 at 64 B / 1 KiB / 16 KiB 13.03 / 4.39 / 2.67 before and 3.81 / 3.29 / 4.24 after, and the twelve others
2.91 and 2.89; the three rounds before them gave 16 KiB 2.66 and 2.57. `qemu-aarch64`'s time for the same code moves by more than this change, so on
AArch64 the instructions above are the measure.

`hash --algo sha512` (cancho-tools' `hash`, built natively with `--link own`; LLVM's build by clang `-O2`), its answer `sha512sum`'s every time:

| | before | after | LLVM |
|---|---|---|---|
| x86-64, the 128 MiB corpus of 30.1, five rounds, median (least, most) | 1.598 s (1.329, 2.229) | **0.991 s** (0.915, 1.093) | 0.452 s |
| AArch64 under qemu, its first 32 MiB, three rounds | 1.138 s (0.912, 1.187) | **0.922 s** (0.888, 0.937) | 0.465 s |

So SHA-512 by `hash` went from 3.5 to 2.2 times LLVM's time on x86-64, and from 2.4 to 2.0 under qemu.

**Correctness.**

| what | result |
|---|---|
| `native_rotate` (10 tests, new); `native_gen` and `native_x64gen` (a block new each: `rotate.ll` with nine rotations, its AArch64 code kept as `rotate-registers.s`, 223 words where it is 253 without the pass) | pass; `rotate.ll` prints `rotate.run`, clang's (`-O0`) output, with the pass and without it under qemu, and natively on x86-64 |
| the encoders' vectors (`a64_vectors.py`, `x64_vectors.py`, `--check`): 94 `ror` lines each, appended | clang assembles `ror` of both widths by every amount to the words of `a64.extr` with `rn` = `rm`, and `ror{l,q} $k` to `x64.shift_ri` of operation 1 |
| The random differentials (`ROTATE=1`, new: 749 rotations made in the 60 modules, and the shapes a step from one left): `x64_random.sh` 60 modules of 50 functions, 30 of `share_random.py`, 60 with `WIDE=x64`; `regalloc_random.sh` under qemu with `CLEAN=1`, 60 with `ROTATE=1`, 30 of `share_random.py`, 60 with `WIDE=1` | **all the same** (clang, with registers, without, with the clean-ups) |
| The 176 programs of `tests/accept` and `examples`, built with `--backend native` (no linker) and with the LLVM backend, run with no arguments, `/dev/null` in and 30 s, each machine | **158 the same** on each, 0 differ, 18 built by neither |
| **The self-build with no linker**: x86-64 by `build-standalone.sh --cancho0 C --backend native --link own` with `PATH` the directory of `no-linker.sh`; AArch64 by the compiler that wrote, built for `linux-aarch64` with `--link own`, run under qemu twice | x86-64: stages 1, 2 and 3 the same 9,106,600 bytes; AArch64: the three the same 5,833,608 bytes |
| The cryptography's recorded cases: `kdf` (SHA-256, -384, -512 and HMAC over the CAVP and Wycheproof files) with the native backend and no linker on each machine; `crypto_builtins.sh` and `sha256_builtins.sh` on x86-64 | every case |
| `tls_prims_bench`'s checksum, every run, each machine | LLVM's |

**The tests, each shown able to fail** (the mistake put into a copy of the sources; `native_rotate` run with `cancho test` on it, `native_gen` and
`native_x64gen` given the compiler of bdbda34, which builds the generator from those sources, and ten `ROTATE=1` modules on each machine; script
`mutrun.py`, kept beside the measurements):

| the mistake | caught by |
|---|---|
| the rotation left instead of right, AArch64 (`extr` by `w − k`) | `native_rotate` (3 tests), `native_gen` (the code, and what `rotate` printed), the random modules (10 of 10) |
| the same, x86-64 (`rol`) | `native_rotate`, `native_x64gen` (what `rotate-r` printed), the random modules (10 of 10) |
| the shift left's amount `c` where `k` is meant, 64 bits | `native_rotate` (4 tests), `native_gen`, `native_x64gen`, the random modules (20 of 20) |
| the same, 32 bits | `native_rotate` (2), `native_gen`, `native_x64gen`, the random modules (18 of 20) |
| the 32-bit `or` taken without its `and` of `0xffffffff` | `native_rotate`, `native_gen`, `native_x64gen` (what was printed), the random modules (2) |
| the 32-bit shape with any number for its mask | `native_rotate`, the random modules (2) |
| the 32-bit shape taken without the proof | `native_rotate`, `native_gen`, `native_x64gen` (what was printed), the random modules (4) |
| `or` and `xor` proven by one side | `native_rotate` |
| the two shifts of different values, 64 bits | `native_rotate`, `native_gen`, `native_x64gen`, the random modules (6) |
| the same, 32 bits | `native_rotate` |
| amounts of 0 and of the width allowed, 64 bits, and 32 bits | `native_rotate` (`test_amounts_of_0_and_of_the_width_are_no_rotation`). *Corrected when it was tried*: this mistake survived the tests first written, because folding makes a shift by 0 the value itself before the pass sees it; the test reaches the bound through a phi folding does not see through, the one way a program could |
| the wrong register width: AArch64 `x` for 32 bits, `w` for 64 | `native_rotate`, `native_gen` (`w` for 64: the generator's refusal; `x` for 32: what was printed), the random modules (9 and 10 of 10) |
| the same, x86-64: 64 bits for 32, 32 for 64 | `native_rotate`, `native_x64gen`, the random modules (9 and 10 of 10) |
| the 64-bit mask not checked | `native_rotate`, `native_gen`, `native_x64gen`, the random modules (2) |
| a phi's value counted on an edge from a block not reached | `native_rotate`, `native_gen` and `native_x64gen` (eight rotations, not nine) |
| a phi's value counted on an edge a decided branch no longer takes | `native_rotate`. *Corrected when it was tried*: it survived the first tests, whose edge not taken came from a block not reached, which the mark of dead code already leaves out; the test now has one from the entry, which is reached |
| a phi whose values differ taken for one of them | `native_rotate` |

### 33.7 What is left

- The 32-bit rotations of ChaCha20 and SHA-256 (33.5): the text does not prove their operand below 2^32, for this backend or for clang. *Done*
  (section 34): the library cuts the word first; ChaCha20-Poly1305's seal 5 % fewer instructions on AArch64 and 14 % on x86-64, SHA-256 27 % on
  x86-64.
- A rotation inside the operation that uses it, AArch64's `eor x, y, z, ror #n` (clang's SHA-384), and x86-64's shifts by a number through `cl`: what is
  left of SHA-384 against LLVM (2.5 times its instructions on AArch64, 3.6 on x86-64).
- Time on an AArch64 machine: under qemu this change is below what the timing resolves; only the instructions say it there.

## 34. The 32-bit rotations of the library, proven (after the epic): the design

What 33.5 and 33.7 left: the 32-bit rotations of ChaCha20, SHA-256 and the software AES, and three of the compiler's (BLAKE3's first two, SHA-1's
three), have the shape `rotate.cho` takes, but the text does not prove their operand below 2^32, and without that the shape is no rotation (33.1).
Written before the code; what was measured is 34.7, and where building shows a claim here wrong it is corrected in place and says so.

### 34.1 Where it starts

33.1's counts, at bdbda34 and the same at 461ca6a (#965's head): in the TLS bench, 0 rotations of 32 bits proven and 14 not (ChaCha20's 4 `rotl32` in
`quarter`, SHA-256's 10 `rotr32` in `compress`), and 28 of AES's other spelling, `x >> 8 | m32(x << 24)` (`std.aes.rotr8`, `rotr16`), which the pass does
not take at all; in the compiler 2 proven (the second two of BLAKE3's `g`) and 5 not. The native code of the bench has no `ror` of a 32-bit register on
either machine, and neither does clang's (33.1). Each helper is written for a word in `[0, 2^32)`, and says so in a comment; what the proof sees is
what the word is made of:

| helper | its calls | the word |
|---|---|---|
| `std.chacha20.rotl32(x, n)`, `m32(x << n \| x >> 32 - n)` | 4 in `quarter` | `x[d] ^ x[a]`: two loads from the working copy |
| `std.crypto.rotr32(x, n)`, `mask32(x >> n \| x << 32 - n)` | 10 in `compress` | `state[74 + t - 15]` and `[74 + t - 2]` (loads), `we` and `wa` (the loop's variables: phis, which the walk does not enter) |
| `std.aes.rotr8(x)`, `rotr16(x)`, `x >> 8 \| m32(x << 24)` | 16 in `mix_columns` | `q[i]` (loads) and `q0 ^ r0` (a load and a rotation of it) |
| the compiler's `blake3.rotr`, `sha1.rotl` | 4 in `g` (2 proven), 3 in `compress` | `wd ^ wa` with `wd` loaded; the schedule's loads, `a` and `bb` (phis) |

### 34.2 What was weighed

- **(a) The library says it: the helper cuts its word to 32 bits before it rotates it.** `rotl32(x, n)` becomes `let w = m32(x); return m32(w << n |
  w >> 32 - n);`, and the same for the others. The proof of 33.2 then holds as it is (`and` with a number below 2^32). It costs an `and` where the
  rotation is made, unless the pass reads past it, which it may: `op_rotr32` reads only the low 32 bits of its operand (`ror` of a `w` register, of a
  32-bit register), and `y` and `y & 0xffffffff` have the same low 32 bits, so a rotation of the cut is a rotation of `y`, and the cut is dead code's
  when nothing else uses it. Then the change costs nothing where it proves the rotation. Where a helper is not copied with a number for `n` (no call
  of these does that), the cut is one instruction more. Bounding the words where they are loaded instead puts the cut at every load (eight in
  `quarter`, two and the two variables in `compress`, sixteen in `mix_columns`) rather than in one place, for the same proof.
- **(b) The proof learns more.** "A load from a slice every store to which was masked" needs every store to that slice, and the slice is a parameter
  (`quarter`'s `x` is written by `block_into` and by `quarter` itself, called from another function): the pass sees one function, so within it the
  fact is unsound (a store from elsewhere), and across functions it is an analysis of what may alias, much larger than the rest of the pass. Rejected.
  Walking into phis (each incoming value proven, a cycle cut by the depth) is sound, but reaches only SHA-256's and SHA-1's loop variables, not one
  load: not taken.
- **(c) A rotation in the language** (`rotr32`, `rotl32` as builtins): a builtin in the checked-in tables (`scripts/builtin_tables.py`), the amount out of
  range to refuse with a rule or to trap on, both backends (LLVM's `fshr` of `i32` between a `trunc` and a `zext`), the interpreter, an edition if a
  name it takes is a program's (the library's own helpers have these names), and `docs/crypto.md` §2's "the language has no rotate" reversed. Larger
  by far, for what (a) buys. Rejected while (a) works.

**What is done: (a), and the pass reads past the cut.** It is the smallest change, and it puts the fact where it is true: the comment that says every
word is below 2^32 becomes text the compiler reads. clang can read it too (34.7 measures whether it does).

### 34.3 The design

- **The library**: `std.chacha20.rotl32`, `std.crypto.rotr32` and `std.aes.rotr8` and `rotr16` each cut the word first (`let w = m32(x)`, or
  `mask32`), and rotate `w`; AES's two take the spelling of the others, the mask around the `or` (`m32(w >> 8 | w << 24)`), which is the same value for a
  word below 2^32. The compiler's `blake3.rotr` and `sha1.rotl` the same, with their `mask()`. `compiler/stdsource.cho`, the library's text in the
  compiler, is written again by `compiler/regen.cho`, not by hand.
- **The output is the same**: for a word in `[0, 2^32)` the cut is the word, so each helper returns what it returned. And every call gives such a
  word: ChaCha20's working copy holds the key's and nonce's `le32`, the constants, the counter (`block` and `xor` refuse one above `0xffffffff`), and
  results of `m32` and of `rotl32`; SHA-256's schedule is `load256`'s four bytes and `mask32` of sums, its variables `mask32` of sums; AES's bitsliced
  words are made of `le32`, `swap32`, `ortho`'s masked swaps, the round keys (masked the same way) by `xor`, and `shift_rows`'s masks of 32 bits; BLAKE3's
  and SHA-1's words are masked sums and loads of bytes. A word that were not below 2^32 (no call gives one) would now have its low 32 bits rotated,
  which is what a 32-bit rotation is; before, bits from above it came down into the result.
- **The pass**: once 33.2's proof holds for the operand `x` of a 32-bit rotation, when `x` is made by a kept `and y, 0xffffffff` (either way round, 64
  bits, `y` a local), the rotation is made of `y`. Only that mask: a cut of fewer bits (`0xffff`) proves the rotation too, but clears bits the rotation
  reads, so the rotation stays of the cut. Dead code, run again after the pass when it made a rotation (33.2), removes the cut if nothing else uses it.
- **The inliner**: a copy of `rotl32` costs one more (the cut is not a number), 7 of the limit's 16 (21.9): still copied. *Corrected when it was
  measured* (`inline_dump ... costs` on the bench's module): two more, 6 to 8, for `rotl32`, `rotr32`, `rotr8` and `rotr16` alike; still copied.
- **Constant time** (23.3): the cut is an `and` with a number, the same instruction for every value, and reading past it removes an instruction; no
  branch and no address is added. 23.3's row of the rotation says so.

### 34.4 Where it is

`std/chacha20.cho`, `std/crypto.cho`, `std/aes.cho` (the helpers), `compiler/stdsource.cho` (written by `regen`), `compiler/blake3.cho`,
`compiler/sha1.cho`, `compiler/native/rotate.cho` (`low_of`).

### 34.5 What will say it is right

- `native_rotate`: a cut of `0xffffffff` read past and removed, either way round and of an `xor` of two values nothing bounds; a cut used again stays
  and the rotation is made all the same; a cut of 16 bits, and of `0xfffffffe`, stays the rotation's operand.
- `tests/native/gen/rotate.ll`: two functions more (a cut of an `xor`, a cut of 16 bits), with values whose top bits are set, printing what clang's
  build prints, under qemu and natively (`native_gen`, `native_x64gen`).
- `native_rot32` (new, `tests/commands/native_rot32.sh`): `tests/programs/rotations32.cho`, which reaches each helper once with a published answer
  (RFC 8439 §2.3.2, FIPS 180-4's "abc", FIPS-197 C.1, BLAKE3's hash of nothing), built natively for both machines: its rotations of a 32-bit register
  counted, and none with `--without rotate`; run on Linux on x86-64, its answers the published ones. It is the test that sees a helper that stopped
  cutting its word: nothing else would, since the output is the same. *Corrected when it was tried* (34.7): FIPS-197's one block leaves the second
  lane of AES's bitsliced pair zero, and a cut of 31 bits planted in `rotr16` answered it all the same; the AES case is four blocks of SP 800-38A F.5.1
  (CTR-AES128) in counter mode, which use both lanes. SHA-256 there is the processor's where it has the instructions, so its software rotations are run
  by the recorded cases under valgrind (34.7), not by this test.
- The cryptography's recorded cases on both machines and both backends; the constant-time trace; the random differentials; the 176 programs; the
  self-build with no linker.
- Each shown able to fail: the cut dropped from each helper; a cut of the wrong width in a helper; the pass reading past any `and`; reading past
  without the proof; the proof taking a load as below 2^32.

### 34.6 Not in this slice

- **AES's key schedule**, `m32(tmp << 24) | tmp >> 8` in `expand` and `round_keys`: once per key, left as it is.
- **cancho-ssh's SHA-256** (`ssh_sha256.rotr32`), which cancho-os's `sum` and SSH's hashes use: its own copy, changed there or not at all. cancho-tools'
  `hash` rotates its SHA-256 another way (33.1).
- **A rotation inside the operation that uses it**, and x86-64's shifts through `cl` (33.5).

### 34.7 What was measured

On the machine of 33.6 (x86-64, 4 cores, Linux 6.18), 2026-12-02. "Before" is 461ca6a (#965's head), "after" this change, each the compiler
`build-standalone.sh` stamps from its own sources (so each builds with its own library). x86-64 programs run natively, AArch64 programs under
`qemu-aarch64`; nothing was run on an AArch64 machine or a board.

**Code** (static, `llvm-objdump -d`, `objdump -d`):

| | before | after |
|---|---|---|
| the TLS bench, native, AArch64: instructions, `ror` of a `w` register | 48,738, 0 | 48,630, **30** (ChaCha20 4, SHA-256 10, AES 16) |
| the TLS bench, native, x86-64: instructions, `ror` of a 32-bit register | 72,400, 0 | 72,007, **30** |
| the TLS bench, LLVM, AArch64: instructions, 32-bit rotations | 36,827, 0 | 36,833, 0 (`lsl` and `bfxil` for each, as many instructions as before) |
| the TLS bench, LLVM, x86-64: instructions, `rol` of a 32-bit register | 40,414, 0 | 40,304, **31** |
| the compiler's object (this change's sources, built by each), AArch64: instructions, `ror w` | 902,317, 7 (the cut kept) | 902,310, 7 |
| the same, x86-64 | 1,462,575, 7 | 1,462,548, 7 |
| cancho-tools' `hash` (cc18da9), both machines | | the same bytes: its SHA-256 is its own (34.6) |
| cancho-os (ac74c63, `BACKEND=native ./build.sh`, cancho-ssh e2e8386): `kernel8.img`'s words that are not zero, `ror` of a `w` register | 286,158, 0 | 286,081, **20** (ChaCha20's, SSH's cipher) |

clang reads the cut too, but only on x86-64: there it writes a `rol` of a 32-bit register for every one of them; its AArch64 code is `lsl` of a `w`
register and `bfxil`, two instructions as before (`orr` with a shifted operand), so LLVM's AArch64 numbers below do not move. In the compiler the 7 are
BLAKE3's 4 and SHA-1's 3; at 461ca6a, from its own sources, it had BLAKE3's 2. In cancho-os the twenty are ChaCha20's (SSH's cipher); its `sum`
and SSH's hashes are cancho-ssh's own SHA-256, which this does not touch.

**Instructions one call executes** (`scripts/count_prims.py`; SHA-256 and HMAC on x86-64 run under valgrind, whose processor has no SHA-256
instructions, so they are the software path; under qemu they are the processor's and do not move, 178,090 before and after):

| one call of | LLVM before → after | native before → after | native / LLVM, before → after |
|---|---|---|---|
| AArch64: ChaCha20-Poly1305 seal, 16 KiB | 1,699,354 → 1,637,674 | 4,745,032 → **4,498,312** (−5.2 %) | 2.79 → 2.75 |
| x86-64: ChaCha20-Poly1305 seal, 16 KiB | 1,630,910 → 1,322,585 | 8,135,357 → **6,983,997** (−14.2 %) | 4.99 → 5.28 |
| x86-64: SHA-256, 16 KiB (software) | 1,732,814 → 1,354,510 | 6,525,765 → **4,749,381** (−27.2 %) | 3.77 → 3.51 |
| x86-64: HMAC-SHA-256, 16 KiB (software) | 1,754,783 → 1,372,063 | 6,611,373 → **4,814,253** | 3.77 → 3.51 |
| SHA-384, 16 KiB, either machine (the control) | the same | the same | |

and of a program that calls the rest (the bench reaches AES only through the processor's instructions, and not BLAKE3 or SHA-1): software AES-128
in counter mode (`std.aes.ctr32`), BLAKE3 and SHA-1 of 4 KiB:

| one call of | LLVM before → after | native before → after |
|---|---|---|
| AArch64: AES-128-CTR | 913,807 → 916,111 | 1,868,457 → **1,792,425** (−4.1 %) |
| x86-64: AES-128-CTR | 1,179,563 → 1,104,683 | 3,229,717 → **2,982,037** (−7.7 %) |
| AArch64: BLAKE3 | 833,201 → 833,201 | 1,738,307 → **1,715,795** (−1.3 %) |
| x86-64: BLAKE3 | 935,878 → 909,614 | 2,633,890 → **2,528,834** (−4.0 %) |
| AArch64: SHA-1 | 475,573 → 475,573 | 1,031,609 → **987,929** (−4.2 %) |
| x86-64: SHA-1 | 544,342 → 500,662 | 1,751,543 → **1,578,903** (−9.9 %) |

A seal of 16 KiB is 257 blocks of 320 rotations, 82,240: **3.0 instructions fewer each on AArch64** (the `lsl`, the `asr`, the `orr` and the `and`
for one `ror`, the cut read past) and 14.0 on x86-64, where each shift by a number goes through `cl` (33.5). SHA-256's 16 KiB is 257 blocks of 576,
148,032 rotations: 12.0 fewer each on x86-64. On x86-64 clang gains as much from the cut as the native backend does, so the ratio of the seal goes the
other way (4.99 to 5.28) while both get faster; on AArch64 clang does not see the rotation and the ratio closes a little.

**Time**, x86-64. `scripts/measure-gap.sh --only tls`, three rounds each, did not resolve this change: X25519, which it does not touch, moved by 27 %
between the two runs. The four builds of the bench were instead run in turn, ten times, and the least time of each taken (nanoseconds a call):

| x86-64 | LLVM before → after | native before → after | native / LLVM, before → after |
|---|---|---|---|
| ChaCha20-Poly1305 seal, 16 KiB | 77,392 → 73,730 | 364,257 → **293,945** (−19 %) | 4.71 → **3.99** |
| ChaCha20-Poly1305 open, 16 KiB | 77,636 → 71,289 | 357,421 → **293,945** (−18 %) | 4.60 → **4.12** |
| X25519 shared secret (the control) | 38,208 → 38,940 | 211,425 → 211,425 | |

SHA-256 in software is not timed on this machine: its processor has the instructions, which the library uses. Under qemu, five turns of the seal gave
1.36 ms before and 1.33 ms after at best, with turns of the same build from 1.36 to 2.64 ms: as in 33.6, qemu's time does not resolve it, and the
instructions are the measure there. `hash` (sha256, its default) was not timed: its code is the same bytes before and after.

**Correctness.**

| what | result |
|---|---|
| `native_rotate` (11 tests, one new and one with a loaded word added); `native_gen` and `native_x64gen` (`rotate.ll` with two functions more, eleven rotations; `rotate-registers.s` 253 words) | pass; `rotate.ll` prints `rotate.run`, clang's (`-O0`) output, with the pass and without it under qemu, and natively on x86-64 |
| `native_rot32` (new): `rotations32.cho`'s rotations and answers | 39 rotations of a 32-bit register on each machine, none without the pass; every published answer |
| The recorded cases of ChaCha20-Poly1305 (`aead`: RFC 8439 and every Wycheproof case) and of SHA-2, HMAC and HKDF (`kdf`: the CAVP files, Wycheproof), each built natively with no linker for x86-64 and for AArch64 (run under qemu), and by LLVM; `kdf` again natively under valgrind, so that SHA-256 is the software path | every case |
| Software AES-128-CTR (4,099 bytes, three calls), BLAKE3 and SHA-1 (5,000 bytes, twice): the program of the instruction counts, built by each compiler, natively and by LLVM, for each machine | the same three answers from all eight builds |
| The random differentials, the generator's 32-bit rotations now cut to 32 bits, to 16, to `0xfffffffe` or not at all: `regalloc_random.sh` under qemu with `CLEAN=1`, 60 modules of 50 functions with `ROTATE=1`, 30 of `share_random.py`, 60 with `WIDE=1`; `x64_random.sh` natively, the same with `WIDE=x64` | **all the same** (clang, with registers, without, with the clean-ups) |
| The 176 programs of `tests/accept` and `examples`, built with `--backend native` (no linker) and with the LLVM backend, run with no arguments, `/dev/null` in and 30 s, each machine | **158 the same** on each, 0 differ, 18 built by neither |
| **The self-build with no linker**: x86-64 by `build-standalone.sh --cancho0 C --backend native --link own` with `PATH` a directory with no linker; AArch64 by the compiler that wrote, built for `linux-aarch64` with `--link own`, run under qemu twice | x86-64: stages 2 and 3 the same 9,121,648 bytes; AArch64: the three the same 5,846,544 bytes |
| `tls_prims_bench`'s checksum, every run, each machine | LLVM's |
| The answers that hash `std` (`docs/gate.md` section 7) | on 461ca6a, with its compiler, `cli_check`, `cli_vcs_sync` and `cli_project` reproduce every recorded answer; with this change's, only these move and are re-recorded: the 31 `--std` ids of `tests/vectors/cli/ids.txt`, the 10 `ids --std` of `cli_project.expected`, and in `cli_vcs_sync.expected` the 8 operation files of the 4 declarations changed (`rotl32`, `rotr32`, `rotr8`, `rotr16`; the count of declarations is the same). `authority_reports` does not move |

**The tests, each shown able to fail** (the mistake put into a copy of the sources; `native_rotate` run with `cancho test` on it, `native_gen` and
`native_x64gen` given the compiler of this change, which builds the generator from those sources, `native_rot32` with the copy's library
(`--std-dir std`) and its `blake3.cho` and `sha1.cho`, and for a mistake of the pass ten `ROTATE=1` modules on each machine; script `mutrun.py`, kept
beside the measurements):

| the mistake | caught by |
|---|---|
| the cut dropped from `std.chacha20.rotl32` | `native_rot32` (35 rotations, not 39, each machine) |
| the same, `std.crypto.rotr32` | `native_rot32` (29) |
| the same, `std.aes.rotr8` | `native_rot32` (30) |
| the same, `blake3.rotr`, `sha1.rotl` | `native_rot32` (37, 36) |
| a cut of 16 bits in `rotl32` (a rotation all the same, of the wrong bits) | `native_rot32` (ChaCha20's block) |
| a cut of 33 bits in `rotr32` (no proof, the same answers) | `native_rot32` (29) |
| a cut of 31 bits in `rotr16` | `native_rot32` (AES). *Corrected when it was tried*: it survived the test as first written, whose AES case was FIPS-197's one block, which leaves the second lane of the bitsliced pair zero (so bit 31 of every word); the case is now four blocks in counter mode |
| the pass reading past an `and` with any number | `native_rotate`, `native_gen` and `native_x64gen` (the code, and what `rotate` printed), the random modules (4 of 10 on each machine) |
| the proof taking any `and` | `native_rotate` (the 33-bit mask) |
| the proof taking a load as below 2^32 | `native_rotate` (the loaded word, added for it: no other test has a load under a rotation) |

**The guard of `tls-performance.md` §6.** CI's `tls-perf` (ubuntu-latest, valgrind) failed on this change's first run, as the guard is meant to:
nine rows were cheaper than 1/1.3 of the `linux-x86_64` baseline (`sha256` 0.70 to 0.72, `hmac_sha256` 0.70 to 0.73, three `hkdf` rows 0.74),
and ChaCha20-Poly1305's six moved 0.81 to 0.82, inside. Those fifteen rows of `benches/tls_baseline.json` were re-recorded from that run's own
log (§6: "re-recorded from the runner's own log in the same PR"), so that neither improvement can drift back; the other 21 rows (SHA-384's and
`hkdf_expand_label_48`, which hashes with it, at 0.94 to 0.95, are not this change's) and the `linux-aarch64` entry, whose SHA-256 is the
processor's, were not. The time quotients were not re-recorded: the guard uses them only where there is no valgrind.

### 34.8 What is left

- cancho-ssh's SHA-256 (cancho-os's `sum`, SSH's hashes) and AES's key schedule (34.6).
- clang's AArch64 code does not rotate the library's 32-bit words, cut or not (two instructions each); x86-64's does.
- A rotation inside the operation that uses it, and x86-64's shifts by a number through `cl` (33.7): on x86-64 the seal is still 5.3 times LLVM's
  instructions, since clang gained as much as the native backend did.
