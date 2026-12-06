# A program for a system that keeps it apart: `--program`

Written 2026-11-30, before any code for it; built the same day (sections 2 to 4 say what was built, and what changed). The compiler's half of slice 1 of cancho-os's
[`docs/loaded-programs.md`](https://github.com/alpibrusl/cancho-os/blob/main/docs/loaded-programs.md): a program built on any machine,
copied to the card, and run by the kernel at EL0 with its own translation table, asking the kernel for everything by `svc`.

## 1. What there is

On the target with no system (`--target aarch64-none-elf`, [`freestanding.md`](freestanding.md)) a builtin that needs a system is
refused (`unsupported-on-target`), unless the module has a `system` block ([`bare-system.md`](bare-system.md)): then the compiler
writes, for each builtin the block's module answers (`bare.served`), a function with the hosted runtime's exact name and signature
(`@cancho_fd_read`, ...) that passes the call to the program's own function (`syscode.system_glue`, `system_files`). That is how
cancho-os's kernel runs the tools today: compiled *into* the kernel, at EL1, trusted because the compiler checked them with it.

A program the kernel did not build with itself must not run at EL1. So it needs the same calls answered across a boundary the
processor keeps: `svc`.

## 2. The shape (as built, 2026-11-30)

```sh
cancho build prog.cho --std --target aarch64-none-elf --program --emit obj -o prog.o     # either backend
ld.lld -T program.ld prog.o -o PROG.ELF                                                   # the system's link script
```

- **`--program`** is accepted only with `--target aarch64-none-elf` (else a usage error, status 2). A `system` block in such a program
  is refused (`unsupported-on-target`): a program does not lend a system, it asks one.
- **The functions of the runtime are a lent system's, with the same code around the call** (`syscode.system_files`,
  `system_glue`): a path held to its capability's prefix before anything is asked, the three numbers a directory call answers,
  the argument's buffer. Only the call in the middle changes: where a lent system calls the program's own function, a program
  calls **`@cancho_svc(i64 OP, args...)`**, OP the operation's number in `syscode`'s list (1 `out`, 2 `err`, 3 `in`, 4 `flush`,
  5 `arg`, 6 `folder` ... 34 `cut`, 35 `peer`, 36 `nonblocking` (the last two added by [`bare-system.md`](bare-system.md) 11j), 37 `random` (11k); a listing closed asks as `close`, 12, and a directory kept as `sync`, 18, as a lent system's
  module answers them). That list is the system call table: the kernel answers OP with the function its `ksys` already has for it,
  given the same arguments, less what was lent. *Corrected while built:* this said N would be the builtin's number; the operation's
  is the one both sides already share, and a call's arguments are then exactly what the kernel's function takes.
- **`@cancho_svc` is the one function that leaves the program**, marked `naked`: `mov x8, x0`, the arguments down by one register
  (`mov x0, x1` ... `mov x6, x7`), `svc #0`, `ret`. Its call is variadic, `call i64 (i64, ...)`: on AArch64 with no system (AAPCS64,
  not Apple's variant) a variadic argument is passed where a named one is, so one function serves every operation, up to seven
  arguments (rename, the longest, has six). The kernel finds OP in x8, the arguments in x0 to x6, and answers in x0.
- **Nothing waits here.** A lent system's functions answer "later" and the block waits (`bare-system.md` 11f, 11g); a program's are
  stopped by the processor until the system answers, so the system makes them wait, and the code has no "later" in it.
- **The entry** is `@cancho_program_start`: `@cancho_svc(1001)` (how many arguments there are), `main(count, null)`, then
  `@cancho_svc(1000, value)` (the program has ended), which does not come back; if it did, the trap.
- **The heap** is the runtime's (`bare.ll`), between `__cancho_heap_start` and `__cancho_heap_end`; **the stack** is set by whoever
  starts the program (SP_EL0). Both come from the system's link script, which also places every program at one virtual address: each
  program has a translation table of its own, so no program is moved and nothing is relocated.
- **The trap** stays `udf #0xc11f`: at EL0 an undefined instruction, which the system takes as the program's failure.

## 3. What changed, and where

| piece | change |
|---|---|
| `cliprog.cho` | the flag; bit 128 of the target, as the native backend's is 64 |
| `driver.cho` | the bit into the state (`syscode.program_bit`); after the runtime, `syscode.program_functions` |
| `syscode.cho` | `program_functions` (the globals, `@cancho_svc`, the entry, every operation's function); in program mode `system_open` lends nothing, `system_asks` calls `@cancho_svc` with the operation's number, `system_later_at` waits for nothing |
| `body.cho` | a `system` block in a program refused |
| `native/lltop.cho` | `...` after a definition's parameters read, in a function marked `naked` only (whose parameters nothing reads) |
| `native/a64gen.cho` | `@cancho_svc`'s text known (`svc_text`), and its ten words (`mov` as `orr` with the zero register, then `svc`, `ret`) |
| LLVM | nothing: a naked function with inline assembly, and a variadic call, are LLVM's own |
| `authority` | unchanged: `--program` changes how the calls are made, not what they are |

## 4. Tests that can fail (`tests/commands/freestanding.sh`, the last three)

1. **Every operation's number**: `tests/probes/bare_program.cho` built with `--program`; the module defines all it calls; `@cancho_svc`
   is defined once with its text; each of 34 functions of the runtime (32 until 11j added `peer` and `nonblocking`; `random`, 37, added by 11k, is asked only by a program that draws, so `bare_program.cho` does not list it: `tests/commands/random.sh` holds it to 37) asks with its operation's number, written out in the test (not
   read from the compiler); the entry asks 1001 and ends with 1000; nothing reads `@cancho_sys_on`. A compiler whose stubs ask with
   the number plus one fails it 32 times.
2. **Both backends**: the program as an object by each, linked by `ld.lld` at 0x400000; `@cancho_svc` disassembled is the same ten
   instructions both ways, and the entry is the function after it.
3. **The refusals**: `--program` without the target (status 2, its sentence) and a program with a `system` block (status 1, the
   rule), nothing written.

And **nothing else moves**: cancho-os's `kernel8.img` and `kernel-virt.elf` (0.0.65), built by the compiler before and after this,
are the same bytes, with each backend (2026-11-30, on a Mac).

**How a kernel enters such a program** (added with edition 15): `cpu_run_el0(cpu, "el0", regs)`, [`cpu.md`](cpu.md) section 7.
It loads the program's registers and returns to EL0; the program's `svc` enters the kernel's vector table, whose entry branches to
`cancho_el0_left`, and the call comes back with the program's registers stored, the operation's number in word 8 and its
arguments in words 0 to 6. Translation tables, and loading the program, are the kernel's and are not part of it.

Not built yet: `--emit exe` with `--layout` for a program (the native backend writing the ELF itself, as it does a kernel image);
objects are linked by `ld.lld` for now, by either backend.

## 5. Not here

The signature and the row beside the file (cancho-os's slice 4); x86-64 or a hosted system answering the same numbers; a program
larger than one block.
