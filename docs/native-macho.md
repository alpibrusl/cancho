# The third system: macOS on AArch64 (N15)

> **Status: designed; the objects are written, read and linked on Linux, and have not yet run on a Mac.** Epic #840, issue #856. The native backend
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
| the file | a Mach-O object of four sections, with the symbols, relocations and load commands an object has | `macho.cho`, new; `elf.cho` shares the layout of the sections |

N14 made the code's unit, the relocation kinds and the register sets descriptions of a target (`native-x64.md` section 9). This follows it: Apple's
convention is a variant the generator is told once, in one cell, and **one file reads it** (`a64call.cho`); nothing else of `a64*.cho` asks which system
it writes for, beyond the one line of `a64gen.call` that tells the walk which argument it is at.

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

## 5. The tests, as designed

- `tests/native/macho_test.cho` (`native_macho`, a `cancho test` run of the gate): a module with `printf`, `many` and an address at an offset; Apple's
  code stores what clang stores where clang stores it (the four stores of section 3), Linux's code for the same module does not; the header, the build
  version, the three ranges of symbols with their underscores and their order; every ARM64_RELOC_ADDEND just before the relocation it adds to; the
  addend of an address in its place; no set of `regs.cho` with `x18`; refusals (code of x86-64, a module not read, a variadic `float`); no truncation of
  the module reaches a trap.
- `tests/commands/native_macho.sh`: the object of `tests/native/gen/tricky.ll` kept as bytes, with and without registers, and written again; one
  instruction changed is other bytes; `llvm-otool -l` and `llvm-objdump --macho -dr` read every object with nothing on their error stream and no `x18`;
  the variadic argument of `tricky.ll`'s `show` stored at `[sp]`, not passed in `x1`; three programs of the compiler built for macOS from any machine;
  clang's object of the same module calls the same functions and defines the same names; `ld64.lld` links each object against a libSystem that is the
  list of the names the objects leave; and on a Mac on AArch64, the three modules linked by the system's linker and run, printing what clang's build
  prints.
- Mistakes put in one at a time (a relocation pair in the wrong order, a wrong kind in a pair, a missing underscore, the variadic arguments in
  registers, every stack argument eight bytes, `x18` given to the generator), each to be caught by one of the two.
- Stage `native` of the gate on `Darwin arm64` and the self-build on darwin-aarch64 in CI.
