# The third system: macOS on AArch64 (N15)

> **Status: built; the objects are written, read and linked on Linux, and have not yet run on a Mac.** Epic #840, issue #856. The native backend
> (`native-backend.md`) writes a Mach-O relocatable object for AArch64 in place of clang's, with Apple's variant of the AArch64 calling convention, and the
> system's linker links it as it links clang's. Everything here was measured on linux-x86_64 with clang 18.1.3, `llvm-otool`, `llvm-objdump` and
> `ld64.lld` 18 as the other implementations, at the commit that adds the section it is in. **No program this backend wrote for macOS has been run on a
> Mac** when this is written: the first run is CI's (`gate-native` and `native-self-build` for darwin-aarch64), and section 7 says what it must show.

The goal of the task, from the issue: the developer's machine. The compiler's first host is darwin-aarch64, and until this task the native backend could
be tried there only for the bare target. Not in scope: linking without `ld`, and x86-64 on macOS.

---

## 1. Where it starts

What macOS needs that Linux on AArch64 does not is two things, and only two: **the convention** (Apple's variant of AAPCS64, section 2) and **the file**
(Mach-O, section 4). The instructions are the same processor's, so the encoder, the generator, the allocator and every pass are as they were. The front
end already writes the text for macOS (`--host darwin`: the names of the C library, `@__error`, `@__stdoutp`, the runtime's `*_darwin.ll` files), and
`nativert.cho` already takes the vectors and the cipher instructions out of it for this backend, as it does on Linux. So the task is:

| piece | what changes | where |
|---|---|---|
| the convention | a cell of the generator's header says which system the code is for; the walk over a call's arguments reads it | `llout.h_system`, `a64call.cho` |
| the driver | `--host darwin` is a machine of the backend's: AArch64's code for Apple's convention, and the Mach-O writer | `llback.cho` |
| the file | a Mach-O object of four sections, with the symbols, relocations and load commands an object has | `compiler/native/macho.cho`, new; `elf.cho` shares the layout of the sections (`elf.place`) |

N14 made the code's unit, the relocation kinds and the register sets descriptions of a target (`native-x64.md` section 9). This follows it: Apple's
convention is a variant the generator is told once, in one cell, and **one file reads it** (`a64call.cho`); nothing else of `a64*.cho` asks which system
it writes for, beyond the line of `a64gen.call` and of `a64gen.call_stack` that tells the walk which argument it is at.

---

## 2. Apple's convention against AAPCS64, and where each difference is handled

From Apple's "Writing ARM64 code for Apple platforms", checked against what clang 18 writes for `-target arm64-apple-macos11` (section 3), since the code
this meets (the C library) was compiled by clang.

| | AAPCS64 (Linux) | Apple (macOS) | handled |
|---|---|---|---|
| **arguments past the named ones** of a function of `...` (`printf`, `open`, `fcntl`, `ioctl`) | where a named one of their type would go: `x1`.., `d0`.. | **on the stack, eight bytes each**, in order from `[sp]`, whatever registers are free; a `float` is made a `double` by C before the call | `a64call.argument_begins`: from the first argument past the named ones (the call's explicit function type says how many, `call i32 (ptr, ...) @printf(...)`), every register of both kinds is taken, and the walk gives eight bytes each. A `float` there is refused (`unsupported-by-backend`, the code generator's reason): the text never has one, and LLVM would convert it |
| **an argument on the stack** (a ninth integer, a ninth `double`) | eight bytes each | **its own size, at a multiple of it**: a ninth `i32` at `[sp]`, a tenth `i8` at `[sp, #4]`, an eleventh `i64` at `[sp, #8]` (clang's object, section 3) | `a64call.stack_place`: the place and the size of the store; the callee's parameters are read from the same places, so a function of the program called from the C library (a callback) reads what clang wrote |
| **`x18`** | a temporary a program may use | **the platform's: never written** | nothing to change: the generator works in `x9` to `x17`, and no set of `regs.cho` the allocator gives from has `x18`, for either system. `regs.platform()` names it; a unit test holds every set to it, and the command test reads the disassembly of every object for `x18`/`w18` |
| **small integers** (`i1`, `i8`, `i16`) as arguments | the bits above the type are unspecified | the caller extends them to 32 bits (`signext`/`zeroext` in clang's own text) | nothing to change. The text has no `signext` or `zeroext` (the reader refuses an argument's attribute other than `align`), so LLVM itself extends nothing; and this generator holds every value of fewer than 64 bits zero-extended in its register and loads it so from memory (`a64frame.held`). Zero is the right extension for an unsigned parameter and for a signed one that is not negative: the one parameter of fewer than 32 bits the runtime passes to the C library on macOS is `posix_spawnattr_setflags`'s `short`, whose flags are small and positive |
| **a result of fewer than 32 bits** | unspecified above | extended by the callee | nothing to change: a result is stored at its width, the bits above are not read |
| **the frame** | `x29` a frame pointer by convention | `x29` must always hold a valid frame record | as it was: every function of this backend begins `stp x29, x30, [sp, #-16]!; mov x29, sp` (a naked function is only for no system) |
| **the stack's alignment** | 16 at a call | 16 at a call | as it was |
| **a red zone** | none | 128 bytes below `sp` | nothing: the generator writes nothing below `sp` |
| **an argument in memory**, a result in memory | `x8` the address of a large result | the same | as it was |
| **symbols** | the name | **a leading underscore**: `@main` is `_main`, `@printf` is `_printf` | `macho.symbol` |
| **thread-local storage** | | `__thread_vars` and TLVP relocations | none: the text has no `thread_local` |

So two rows change code, and both are in `a64call.cho`; the others are true of the code as it is, and the tests say so (section 6).

---

## 3. What clang's object does (the oracle)

`clang -target arm64-apple-macos11 -O1 -c` of a module that calls `printf`, an external `@__stderrp`, a function of eleven arguments `@many(i64 x 8, i32,
i8, i64)` and reads a constant at an offset from a name of the module (`/tmp`, not kept: the module is section 6's `macho_test.sample`):

| what | clang's object |
|---|---|
| a call of the C library (`printf`, `write`) | **`bl _printf` with ARM64_RELOC_BRANCH26 to the undefined symbol `_printf`**, nothing else: the object has no stub and no GOT entry for it. The linker makes the stub (`ld64.lld` linked it as `bl 0x100000690 ; symbol stub for: _printf`) |
| the arguments past `printf`'s format | `stp x9, x8, [sp]`: the `i32` 7 in eight bytes at `[sp]`, the pointer at `[sp, #8]` |
| `many`'s ninth to eleventh | `str w8, [sp]`, `strb w9, [sp, #4]`, `str x8, [sp, #8]` |
| an external datum (`@__stderrp`) | `adrp x8, ___stderrp@GOTPAGE; ldr x8, [x8, ___stderrp@GOTPAGEOFF]`: ARM64_RELOC_GOT_LOAD_PAGE21 and GOT_LOAD_PAGEOFF12 |
| the address of a function of another object, taken (`ret ptr @foo`) | the same pair, GOT_LOAD_* |
| a name of the module | `adrp; add`: ARM64_RELOC_PAGE21 and PAGEOFF12, each naming the symbol (`r_extern` 1), with the instruction's field zero |
| a name of the module and 8 | the same, **each preceded by an ARM64_RELOC_ADDEND** of the same address whose symbol number is the 8 |
| an address in a value (`@tab = global [2 x ptr] [ptr @g, ptr getelementptr (i8, ptr @g, i64 16)]`) | ARM64_RELOC_UNSIGNED of 8 bytes naming `_g`, **the 16 in the place** (`__DATA,__data` holds `10 00 00 00 00 00 00 00`) |
| a private constant (`@.str = private`) | in `__TEXT,__const` (or `__cstring`), named `l_.str`, a local symbol |
| the header | `MH_SUBSECTIONS_VIA_SYMBOLS`; LC_SEGMENT_64, LC_BUILD_VERSION (platform 1, minos the target's, no SDK), LC_SYMTAB, LC_DYSYMTAB (and LC_LINKER_OPTIMIZATION_HINT at `-O1`) |
| symbols | locals first (with `ltmp0`.. at the start of each section), then the external ones, then the undefined ones, each of the last two sorted by name |

**The compiler's own module**, `--emit ll --host darwin` (33.9 MB) through `clang -O2 -target arm64-apple-macos11 -c`, 5,638,168 bytes:

| | clang's object |
|---|---|
| relocations of `__TEXT,__text` | 42,824: BRANCH26 24,529; PAGE21 8,794; PAGEOFF12 8,875; GOT_LOAD_PAGE21 290 and GOT_LOAD_PAGEOFF12 290 (`___stdoutp` 284 of them, `___stdinp`, and two of the program's own common symbols); ADDEND 46 |
| of the data | 21 UNSIGNED, in `__DATA,__const` |
| and of the tables of unwinding | `__LD,__compact_unwind` 3,298; `__TEXT,__eh_frame` 4,184 |
| symbols | 4,616 functions defined that others see; 86 undefined, every one of the C library |

---

## 4. The file

`macho.cho`, pure as `elf.cho` is. Four sections, always the same ones in the same order, which are ELF's four (`elf.place` lays out the functions and
the values for both writers, so they agree on what goes where):

| section | holds | ELF's |
|---|---|---|
| `__TEXT,__text` | the functions, one block, aligned to 4; `S_ATTR_PURE_INSTRUCTIONS` and `S_ATTR_SOME_INSTRUCTIONS` | `.text` |
| `__TEXT,__const` | the constants in which no address is written | `.rodata` |
| `__DATA,__data` | the other values | `.data` |
| `__DATA,__bss` | the values that are all zero (`S_ZEROFILL`, no bytes in the file) | `.bss` |

The header (`MH_MAGIC_64`, `CPU_TYPE_ARM64`, `MH_OBJECT`), then four load commands: LC_SEGMENT_64 with the four sections, LC_BUILD_VERSION (macOS,
minimum 11.0, no SDK, no tool), LC_SYMTAB, LC_DYSYMTAB (the three ranges and nothing of a library's). Then the sections' bytes at their addresses from
one base, the relocations of the code and of the data, the symbols (16 bytes each) and their names. The relocations, from the generator's kinds:

| the generator's | ELF | Mach-O |
|---|---|---|
| `r_call` (`bl`) | `R_AARCH64_CALL26` | ARM64_RELOC_BRANCH26, relative |
| `r_page`, `r_lo12` (`adrp; add` to a name of the module) | `ADR_PREL_PG_HI21`, `ADD_ABS_LO12_NC` | PAGE21 (relative), PAGEOFF12; with an addend, each after an ARM64_RELOC_ADDEND that holds it (24 bits with a sign: more is refused) |
| `r_got_page`, `r_got_lo12` (another object's) | `ADR_GOT_PAGE`, `LD64_GOT_LO12_NC` | GOT_LOAD_PAGE21 (relative), GOT_LOAD_PAGEOFF12; an addend is refused (the generator writes none) |
| an address in a value | `R_AARCH64_ABS64`, the addend in the relocation | ARM64_RELOC_UNSIGNED of 8 bytes, the addend in the place (`elf.value_for` with the kind 0) |
| x86-64's three kinds | | refused: no relocation of another processor's |

Every relocation names a symbol (`r_extern`), as clang's do, so every name of the module the code reaches is one: a name of this object alone is a
local symbol (`N_SECT`), one others see is external (`N_SECT | N_EXT`), one another object defines is undefined (`N_UNDF | N_EXT`), and the three ranges
are in that order, the last two sorted by name (a merge sort of the names' bytes).

**Decisions**, each with what would overturn it:

| | decision | why | overturned by |
|---|---|---|---|
| M1 | **No `MH_SUBSECTIONS_VIA_SYMBOLS`**: the code is one block | ELF's `.text` is one section (`native-backend.md` 13.1): nothing has been checked against a linker that splits and reorders functions, and a block is what every assembler wrote before the flag | wanting `-dead_strip` to drop the functions a program does not reach, as N7's image does for no system |
| M2 | **No unwinding tables** (`__compact_unwind`, `__eh_frame`) | ELF's objects have none either (13.5); the C library unwinds nothing of ours; a debugger and a crash report see the symbols | a crash report that needs a backtrace through the program |
| M3 | **A private name is `_NAME`, a local symbol**, not clang's `l_NAME` | one rule for every name; a local symbol is never seen by another object | a linker that keeps `_NAME` where it drops `l_NAME` and that matters (size of the symbol table) |
| M4 | **minimum 11.0, no SDK** | the first macOS on AArch64, so no linker finds the object newer than what it links for (it warns for that) | a linker that wants an SDK named |
| M5 | **every constant in `__TEXT,__const`**, none in `__cstring` | `__cstring` asks for strings ending in a zero, which the linker merges; one section is what ELF's `.rodata` is | measured size |

---

## 5. The tests

- **`tests/native/macho_test.cho`** (`native_macho` in `tests/cancho-tests.txt`, 6 tests, 10 s): a module with `printf`, `many` and an address at an
  offset (`sample`); Apple's code stores what clang stores where clang stores it (`str w15, [sp]`, `strb w15, [sp, #4]`, `str x15, [sp, #8]`, `str d17,
  [sp, #8]`), and Linux's code for the same module has none of them but the third; the header, the build version, the three ranges of symbols with their
  underscores and their order; every ARM64_RELOC_ADDEND just before the relocation of the same word that it adds to; the addend of an address in its
  place; no set of `regs.cho` with `x18` and no argument in it; refusals (code of x86-64, a module not read, a variadic `float`, which Linux takes); no
  truncation of the module reaches a trap.
- **`tests/commands/native_macho.sh`** (10 s here), with `tests/native/macho_object.cho`, which is `x64_object.cho` for this writer: the objects of
  `tests/native/gen/tricky.ll` kept as bytes (`tricky-macho.o.hex`, 7,960 bytes; `tricky-macho-registers.o.hex`, with registers and the clean-ups) and
  written again; one instruction changed is other bytes; `llvm-otool -l` and `llvm-objdump --macho -dr` (or a Mac's own) read every object with nothing on
  their error stream and no `x18` in any instruction; `show`'s variadic argument stored at `[sp]` and not loaded into `x1`; three programs of the compiler
  (`arithmetic`, `sha256` and the example `hello`) built for macOS from any machine with a `--clang` that does not exist, read, and leaving to the linker only
  names with the underscore and none of the program or of LLVM; clang's object of `tricky.ll` for macOS calls the same functions (but `memset`, which this
  backend writes as a loop) and defines and leaves the same names (with `l_` read as `_`, M3); `ld64.lld` links each object against a libSystem that is
  a `.tbd` listing the names the objects leave; and **on a Mac on AArch64**, the three modules linked by the system's linker and run, each printing what
  clang's build of it prints (`tests/native/gen/*.run`), and the changed module printing something else. A check whose tool is not on the machine is
  passed over: the bytes are then the test.
- **Mistakes put in one at a time**, each run against both (`/tmp`, not kept):

  | the mistake | `native_macho` | `native_macho.sh` |
  |---|---|---|
  | the ARM64_RELOC_ADDEND written after the relocation it adds to | caught | missed: no relocation of `tricky.ll` adds |
  | PAGEOFF12 written as PAGE21 | caught | caught (the kept bytes) |
  | the symbols with no underscore | caught | caught |
  | the arguments past the named ones in registers (AAPCS64's place) | caught | caught (the kept bytes, and what the writer says) |
  | every argument on the stack eight bytes (AAPCS64's size) | caught | caught |
  | `x18` among the registers the generator works in | caught | missed: `tricky.ll` never needs that many |
  | the addend of an address in a value not written in the place | caught | missed: `tricky.ll` has no address in a value |
  | the undefined names not sorted | caught | missed: `tricky.ll` leaves one |

  Each is caught by one of the two; the kept bytes catch the four that `tricky.ll` reaches.

---

## 6. What was measured (on Linux)

| what | result |
|---|---|
| `tests/accept` and `examples` with `--backend native --host darwin --emit obj` | **154 objects**, every program that builds alone for Linux on AArch64. `llvm-otool -l` and `llvm-objdump --macho -dr` read each with nothing on their error stream; no instruction of any names `x18` or `w18`; **`ld64.lld` 18 links every one** (`-platform_version macos 13.0 13.0`, a `.tbd` of the names they leave) |
| **The compiler's own object for macOS** (`--backend native --host darwin --emit obj`, by the clang-built compiler) | 16 s, 6,158,840 bytes (clang's at `-O2`: 5,638,168). Read with no complaint; no `x18`. Relocations of the code 74,486: BRANCH26 53,936, PAGE21 10,242, PAGEOFF12 10,242, GOT_LOAD_PAGE21 and PAGEOFF12 7 each (`___stdoutp` 4, `___stdinp` 3), ADDEND 52; of the data 62 UNSIGNED. 82 names left to the linker, clang's 86 less `bzero`, `fputc`, `memcpy`, `memset`, which clang's optimiser calls and this backend writes as loops. **`ld64.lld` links it** into a 5,734,400-byte executable |
| **What macOS's text needed of the generator** | one thing. `signals_darwin.ll` (the runtime's, written by hand from clang's output) clears a structure with `call void @llvm.memset.p0.i64(ptr align 8 %none, ...)`, the only call of an intrinsic in any runtime file with an `align` on an argument; the generator read the intrinsic's arguments by their place among the operands, counted the `align` as one, and refused `signals_claim` ("a constant the native backend cannot work out"). Both generators now read an intrinsic's arguments with `llvalue.argument_operand`, which does not count it; a module with no such `align` is the same code |
| `tricky.ll`'s object against clang's for macOS (`-O0`) | the same functions called, the same names defined and left; `_show` stores the `i64` past `printf`'s format at `[sp]`, `_showd` the `double` (`str d17, [sp]`), as clang's code does |
| **AArch64 on Linux and no system, and x86-64, after every change** | the same bytes (`md5sum`), built from the same sources by the base compiler and by this one: the 154 objects of `tests/accept` and `examples` for `linux-aarch64`, the 154 for `linux` (x86-64), the compiler's own object for each with and without registers, and cancho-os's `kernel8.img` built natively (`5fa0f5dc...`) |

What only a Mac shows, and so is not shown yet: that the system's linker (`ld`, Apple's) takes the objects as `ld64.lld` does; that what they do is what
clang's build does, which on Linux was the definition of right (D4); and that the compiler built by this backend builds itself there. The CI jobs of
section 7 are where that is first seen. Every row above is a structural check, not a run.

---

## 7. The gate and CI

- **Stage `native`** of `scripts/gate.sh` runs on `Darwin arm64` as on Linux (the walk of `tests/accept` and `examples`, the `cancho test` runs and the
  command tests of `tests/native/commands.txt`, every program built with `--backend native`). macOS has no `timeout`, so there a command test has no
  limit of its own but the job's.
- **CI** (`.github/workflows/ci.yml`): `gate-native` and `native-self-build` each have a third machine, `darwin-aarch64` on `macos-latest`. The time is
  a guess until it runs: on Linux on AArch64 the stage took 9 minutes at N5 and the self-build's walk 52 minutes at N6 with every value in memory; with
  registers both are less, and a Mac runner is about as fast, so **10 to 20 minutes for the stage and 20 to 40 for the self-build and its walk** are
  expected. That is inside the jobs' 90 minutes; if it is not, the times printed by the first run are what this section is corrected with.
- `tests/commands/native_macho.sh` is in stage `tests` on both machines of the gate; on the Mac it is where the three modules are linked by Apple's linker
  and run.

---

## 8. What is refused, and the rule's fixture

With macOS a machine of the backend's, **every machine the compiler builds for has its code** (`--host` is `linux`, `linux-aarch64` or `darwin`, and
`--target aarch64-none-elf`), so `unsupported-by-backend` no longer has a program that reaches it alone: `tests/reject/backend_native_not_built.cho`
asked for `--host darwin` and is removed, and `tests/commands/corpus.sh` lists the rule with the others no single fixture can reach. What it refuses now
is a module outside its subset (the reader's and the generator's reasons, `native_reader` and `native_gen`, and the census of `native_subset.sh`), a
variadic `float` or an addend past 24 bits on macOS (section 2 and 4: neither is written by the front end), and a layout of an image it cannot read,
which `native_subset.sh` now uses to show the rule and that nothing is written. `llout.why_machine` stays, for a target number the driver does not know.

---

## 9. Not done

- **A run on a Mac.** Section 7: the first is CI's.
- **The register allocator's view of a variadic argument.** It still believes the argument goes in the register AAPCS64 would put it in, so it may give
  the value that register; the argument is then stored from it to the stack, which no argument before it writes (they are in lower registers). It
  changes nothing that runs, and nothing of Linux's code, so it was left.
- **Dead stripping** (M1), **unwinding tables** (M2), **`__cstring`** (M5).
- **A linker of our own for macOS**, and x86-64 on macOS: not in the task.
