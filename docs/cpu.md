# The processor's own registers: `Cpu`

> **Status: built** (edition 14: the capability `Cpu`, the `cpu` field of `Split`, three builtins, the label `cpu`; edition 15: a
> fourth builtin, `cpu_run_el0`, the way down to a program, section 7). The asker is
> [cancho-os](https://github.com/alpibrusl/cancho-os) again. After [`mmio.md`](mmio.md) its drivers reached memory through
> capabilities, and five foreign functions were left, in assembly: read a system register, write one, `wfi`, flush the TLB, and a table
> of addresses. A program that calls foreign code is reported `UNBOUNDED`, so the kernel was. Every number below was produced by the
> command next to it, on darwin-aarch64, at the commit that adds this file.

---

## 1. What was in the way

A system register is not memory: `mrs x0, midr_el1` names the register in the instruction, and there is no address to bound. The
kernel had one foreign function that took a number and compared it against a list, one `mrs` or `msr` a line.

So the timer, the MMU switch and the fault report all went through `Ffi("board")`, the report named five symbols and said that what
they do is the linked library's, and nothing in a signature said that the function reading the clock could not also turn the MMU off.

## 2. What it is now

```
edition 14;

fn uptime[&c](cpu: &c Cpu) -> [cpu("cntfrq_el0"), cpu("cntvct_el0")] int {
    return cpu_read(cpu, "cntvct_el0") / cpu_read(cpu, "cntfrq_el0");
}
```

- `Cpu` is a capability, given whole to `main` by `split` and lent from there. It is not narrowed.
- The register is a **string literal at the call**, and it is the argument of the label: a function's row lists every register and
  instruction it reaches, one `cpu("...")` each.
- Nothing is foreign. `cancho authority` lists the registers, and a program that reaches hardware only this way and through `Mmio` is
  bounded.

## 3. The three builtins

| | signature | the code |
|---|---|---|
| `cpu_read(cpu, "reg")` | `(&Cpu, literal) -> int` | `mrs x, reg` |
| `cpu_write(cpu, "reg", v)` | `(&!Cpu, literal, int) -> int` (0) | `msr reg, x` and `isb` |
| `cpu_do(cpu, "what")` | `(&!Cpu, literal) -> int` (0) | `wfi`; `isb`; or, for `tlbi_vmalle1`, `tlbi vmalle1`, `dsb nsh`, `isb` |

- **The name is one of a table.** It is written into the assembly of the instruction, so it must be a register: one of the 171
  `compiler/bare.cho` lists, in three lists, read and written (113), read only (50) and written only (8). Anything but a string
  literal, a name that is not in the table (`"midr_el9"`), a write of a read-only register (`"midr_el1"`) and a read of a
  write-only one are refused (`capability-misused`), where they are written. *(Corrected: until this table the name was held only
  to its letters, and whether it existed was the assembler's word, section 8.)*
- **`cpu_do` performs one of three instructions**, none of which leaves the function. There is no `svc` and no `brk`, and `cpu_do`
  has no `eret` (`tests/reject/cpu_instruction_unknown.cho`). *(Corrected: this said there was no `eret` at all. Since edition 15
  there is one, inside `cpu_run_el0`, section 7: it is not an instruction a program writes, but the middle of a call that comes
  back.)*
- **A write is followed by `isb`**, so that it holds for the next statement. A sequence that wants several writes and one barrier
  pays for the others; the kernel has one such sequence, of four writes, run once.
- **On any target but a bare AArch64 the access traps**, and none of the assembly is in the module. *(A fifth builtin, `cpu_id`, is x86-64's `cpuid`, and the
  other way round: it traps on any target but x86-64 with no system, [`x86-bare.md`](x86-bare.md) section 3.)* `Split` has the field on every
  target, because its shape belongs to the edition; a hosted program releases it.

## 4. The row is exact

A call performs `cpu("<the name>")`. The row is held to it in both directions, by the same check `mmio` has
([`mmio.md`](mmio.md) section 5, `effects.mmio_inexact` with the label's number): every name a body reached, itself or by the row of a
function it calls, is in its row, and every `cpu("...")` of the row was performed. A function that owns a `World` or the `Cpu` needs no
label.

This is where the bound is. The capability is one for the whole processor, and what holds a function to "the timer and nothing
else" is its row: `fn tick(cpu: &!Cpu) -> [cpu("cntv_cval_el0")]` cannot write `sctlr_el1`, and a caller reading that signature knows
it.

**Why not narrow it, as `Mmio` is?** It could be: a `Cpu("cntfrq_el0,cntvct_el0")` whose type is the set. Then the set would be in the
type *and* in the row, and every function between `main` and a driver would carry the union twice. The row already says it, exactly;
the type would add that two drivers cannot share a register, which for memory is the point (a device has one driver) and for system
registers is not what a kernel wants (the counter is read everywhere).

## 5. Edition 14

`Cpu`, the sixteenth field of `Split` and the three builtins are absent before edition 14 ([`editions.md`](editions.md) section 5:
an addition). An older file compiles unchanged.

## 6. Measured on the kernel

cancho-os at the commit that moves it to `Cpu`, against the one before, built with this compiler:

| | before | after |
|---|---:|---:|
| foreign functions the kernel calls (`nm -u build/kernel.o`, less the two symbols of the heap) | 5 | **0** |
| `cancho authority` | `UNBOUNDED`, 5 symbols under "unbounded by" | **bounded**; "never touches ... foreign code" |
| system registers and instructions named in the report | 0 | 15 |
| the image (`kernel8.img`) | 65,608 bytes | 64,080 bytes |

The table of addresses went a different way: the two the kernel needs from the link are two words at a fixed place in its image,
read through the `Mmio` it already holds over its code, and the note of which vector a fault took is one word of memory with a
capability of its own. The fault report reads `esr_el1`, `elr_el1` and `far_el1` itself, so the assembly no longer saves them.

The kernel boots in QEMU as both boards and every command answers as before: the timer ticks (`cntv_*`), `uptime` counts
(`cntvct_el0`), the MMU comes on (`mair_el1`, `tcr_el1`, `ttbr0_el1`, `tlbi_vmalle1`, `sctlr_el1`) and the three faults are reported
with the registers read through the capability.

## 7. The way down to a program: `cpu_run_el0` (edition 15)

The asker is cancho-os once more: a program built with `--program` ([`program-target.md`](program-target.md)) asks its system by
`svc`, so the kernel has to run it at EL0 and be entered again at an exception. That is an `eret` with the program's registers
loaded, and a way back that stores them, and neither can be written with the three builtins: both run with no register to spare.

```
edition 15;

fn down[&c, &r](cpu: &!c Cpu, regs: &!r [int]) -> [cpu("el0")] int {
    return cpu_run_el0(cpu, "el0", regs);
}
```

### 7.1 The builtin

`cpu_run_el0(cpu, "el0", regs)` has the signature `(&!Cpu, literal, &![int]) -> int`. The second argument is the string literal
`"el0"` and nothing else (`capability-misused`, `tests/reject/cpu_run_el0_names_el0.cho`); it is the argument of the label, so
the row of a function that goes down says `cpu("el0")`, by the check of section 4, and `cancho authority` lists it.

It loads the program's state from `regs`, returns to EL0, and comes back when the kernel's vector for an exception from EL0
branches to `cancho_el0_left` (7.3), with the program's state stored in `regs` again. Its value is the reason the vector gave.

In the code it is a check that `regs` has at least 102 words (a trap otherwise) and one call, `call i64 @cancho_el0_run(ptr
<regs>)`. On any target but a bare AArch64 it traps, as the other three do, and neither function is in the module.

### 7.2 `regs`

102 words of 8 bytes:

| words | what |
|---|---|
| 0 to 30 | x0 to x30 |
| 31 | the program's stack pointer (`sp_el0`) |
| 32 | the program counter (`elr_el1`): where it starts, and after an exception where it left |
| 33 | the flags (`spsr_el1`) |
| 34 | `esr_el1`: what the exception was (stored on the way back; not read on the way down) |
| 35 | `far_el1`: the address of a fault (the same) |
| 36 | `fpcr` |
| 37 | `fpsr` |
| 38 to 101 | q0 to q31, two words each, the low one first |

On the way down only the top four bits of word 33 are used (N, Z, C, V: `and x1, x1, #0xf0000000`). The rest of `spsr_el1` is
zero, which is EL0, AArch64, and no interrupt masked: whatever the slice holds, the program is entered at EL0. On the way back
word 33 is the whole register as the processor saved it.

### 7.3 The two functions

Both are written by hand, once, in a module that calls the builtin (`syscode.el0_functions`), as naked functions whose body is
one string of inline assembly, for either backend: the form `@cancho_svc` has ([`program-target.md`](program-target.md)).

- **`@cancho_el0_run(ptr %regs)`**, 56 instructions. It takes 176 bytes of the kernel's stack and stores there what a call must
  keep (x19 to x30, d8 to d15) and the address of `regs`; writes `sp_el0`, `elr_el1`, `spsr_el1`, `fpcr` and `fpsr` from `regs`;
  loads q0 to q31 and x0 to x30; `eret`.
- **`@cancho_el0_left()`**, 60 instructions, not `internal`, since what branches to it is not in the module. It finds `regs`
  above the two words the vector pushed, stores x2 to x30, then the two pushed words as x0 and x1, then `sp_el0`, `elr_el1`,
  `spsr_el1`, `esr_el1`, `far_el1`, `fpcr`, `fpsr` and q0 to q31; loads the kernel's x19 to x30 and d8 to d15, gives the 176
  bytes back, and returns. That return is the return of `@cancho_el0_run`, and x0, which the vector set, is its value.

**What a kernel's vector entry must do.** The table (`vbar_el1`) is the kernel's own assembly; the compiler does not write it. Each
of its four entries for an exception from a lower level in AArch64 (offsets 0x400, 0x480, 0x500, 0x580), running on the kernel's
stack, which is where `@cancho_el0_run` left it:

```
    sub     sp, sp, #16
    str     x0, [sp]
    str     x1, [sp, #8]
    mov     x0, #REASON
    b       cancho_el0_left
```

Nothing else may be pushed and no other register changed. REASON is the kernel's to choose; `tests/native/asm/virt_el0.S` uses 0
for a synchronous exception, 1 for an interrupt, 2 for a fast interrupt and 3 for a system error.

### 7.4 What it does not do

- **No translation tables.** The call changes no `ttbr`, `tcr` or `sctlr_el1`. What the program can reach is whatever the tables
  the kernel has set say EL0 can reach; with the MMU off, as in the test, that is every address.
- **No check of what the program is.** Word 32 is jumped to. Whether there are instructions there, and whose, is the kernel's.
- **No vector table**, and no check that one is set: an exception from the program goes wherever `vbar_el1` points.
- **One program at a time.** The way back finds `regs` on the kernel's stack, at the depth the way down left it, so the vector
  must branch with the stack as the way down left it less the 16 bytes. Going down again before the first call has returned
  was not tried.
- **A program that never leaves is not taken back by anything here.** Interrupts are not masked at EL0, so an interrupt the
  kernel has armed would enter the table at 0x480; no test does that, and the probe's last instruction, `b .`, is never run.
- **One architecture**, and one exception level to go down to.

### 7.5 What was run

`tests/probes/bare_el0.cho` writes seven instructions at 0x48000000 (`mov x0, #42`, `mov x8, #7`, `fmov d1, x0`, `svc #0`, `add
x0, x0, #1`, `svc #0`, `b .`), runs them with `cpu_run_el0`, and runs them again with `regs` untouched. Booted in QEMU's `virt`
(`-cpu cortex-a72`, EL1, MMU off) behind `tests/native/asm/virt_el0.S`, built by the LLVM backend, by the native backend as an
object, and by the native backend as an executable with its own boot page (`--layout`), it prints the same three lines:

```
0 42 7 21 16 42 7 9
0 43 7 21 24 42 7 9
d
```

Each line is the reason, x0, x8, the exception class (`esr_el1 >> 26`; 21 is `svc` from AArch64), the program counter less the
program's start, and three words of the vector registers: the low one of q1, which the program wrote, and the low one of q0 and
the high one of q31, which the kernel set and the program left alone. The second `svc` replaced by a word that is no instruction
gives `0 43 7 0 20 42 7 9` on the second line, which the test holds too.

The 116 words of the two functions are the same in the object of each backend, and are the words clang's assembler made of the
two lists (`tests/commands/freestanding.sh` holds them as bytes, and compares the two disassemblies line for line).

## 8. What this does not do

- **The table is not the architecture.** *(Corrected: this said that whether a register exists was the assembler's word, and that a
  wrong name failed in `clang` with no rule tag. The table of section 3 closes that.)* It has the registers of a plain ARMv8-A core
  at the three exception levels, the generic timer, the performance monitors and the system-register interface of the interrupt
  controller: 171 names. A register that is real and not listed (pointer authentication keys, SVE, the debug breakpoints, anything
  after ARMv8.0) is refused like one that does not exist, and is added by a line in `compiler/bare.cho`; a test builds a read or a
  write of every name listed, so a name clang does not have cannot be added.
- **One architecture.** The names are AArch64's. Another target gets the trap until it has its own instructions. *(x86-64 with no system has one since,
  `cpu_id`, [`x86-bare.md`](x86-bare.md) section 3; `rdtsc`, `cr3` and the model-specific registers are its later pieces.)*
- **Nothing proves a value is a sane one.** `cpu_write(cpu, "sctlr_el1", 0)` is the MMU off, and the row says exactly that it may.
- **Not every instruction.** `cpu_do` knows three. The system-instruction forms of cache maintenance and the other `tlbi` variants
  are not here; no program has asked. *(Corrected: exception return was in this list. It is built as `cpu_run_el0`, section 7,
  and only as that: a return to EL0 that the kernel is entered from again.)*
- **Boot and exception entry are still assembly.** They run before `main`, or instead of it, on no stack. cancho-os keeps a page of
  it; that it calls nothing in the other direction is what makes the kernel bounded. *(Since edition 15 one entry branches to a
  function the compiler writes, `cancho_el0_left`, section 7.3; the table itself is still the kernel's.)*

## 9. Where it is

| | |
|---|---|
| the tables: type 68, `Split` 69, builtins 194 to 197 | `compiler/tables.cho`, `builtins.cho`, `signatures.cho` |
| the name, and the label | `atoms.cpu_builtin`, `bare.register`, `effects.note_cpu` |
| the code | `wordcode.cpu`, `wordcode.cpu_run` |
| the two functions of section 7 | `syscode.el0_run_text`, `el0_left_text`, `el0_functions`; `native/a64gen.cho`, `el0_run_words`, `el0_left_words` |
| the row | `effects.mmio_inexact`, label 9 |
| tests | `tests/commands/cpu.sh`, `tests/probes/cpu.cho`, `cpu_registers.cho`, twelve `tests/reject/cpu_*.cho`; for section 7, `tests/commands/freestanding.sh` (the last two), `tests/probes/bare_el0.cho`, `tests/native/asm/virt_el0.S` |
