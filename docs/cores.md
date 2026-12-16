# The other cores of a kernel (edition 17)

The asker is cancho-os ([its docs/cores.md](https://github.com/alpibrusl/cancho-os/blob/main/docs/cores.md)): the kernel stays on core 0, and
programs run on cores 1 to 3, asking the kernel by messages. For that, cancho code has to run on a second core while core 0 runs, and until
this edition it could not: a kernel built with `--target aarch64-none-elf` kept the state of its run in single variables of the image, one copy
for every core.

## 1. What was in the way

`compiler/runtime/bare.ll` and `compiler/syscode.cho` keep, for the whole image:

- the allocator's record (`@cancho_bare_own`, reached through `@cancho_bare_arena`), which every `box`, region and static uses;
- where the stack ends (`@cancho_stack_end`), which every function checks first: 0 for the kernel, a block's end while core 0 runs a program
  in a block (docs/bare-system.md 11e);
- why the last trap was taken (`@cancho_sys_why`), and what a trap does (`@cancho_sys_on`, `@cancho_runs_hook`).

A second core running cancho code shares all of them. Two failures follow. While core 0 runs a block, core 1's next call compares its stack
with the block's end and traps. And core 1 allocates from inside the block.

## 2. A record per core

On cores 1 to 3 `tpidr_el1` holds the address of the core's record: 64 words in `@cancho_core_records`, one record for each core.

| words | what |
|---|---|
| 0 to 51 | what the allocator keeps; 50 and 51 are both 16, so the allocator has no memory and anything that would allocate traps |
| 52 | where the core's stack ends, for the check every function makes |
| 53 | why the core's last trap was taken |
| 54 | whether the core was started |
| 55 | the function it runs |
| 56 | where its stack begins |

On core 0 `tpidr_el1` is 0, which means the module's own variables, as before. A kernel's `main` sets it to 0 first, since a processor
starts with that register undefined.

Three functions read the register: the check every function makes (`@cancho_stack_check`), the allocator's record (`@cancho_bare_state`) and
where why a trap was taken is written (`@cancho_why_at`). For that, the compiler writes these three after `bare.ll`
(`syscode.core_runtime`). That costs core 0 an `mrs` and a comparison in each check. A trap on a core other than core 0 never calls core 0's
program hook: there it is the `udf` alone.

A program built with `--program` runs at EL0, where `tpidr_el1` cannot be read. It keeps the three functions as they were.

## 3. Starting a core: `cpu_core_start`

```
edition 17;

fn work(cpu: Cpu, word: Mmio("0x47000000..0x47000100")) -> [] int { ... }

    cpu_core_start(p, "core", 1, work, one);
```

`cpu_core_start(cpu, "core", n, f, m)`, where `cpu` is `&!Cpu`, starts core `n` (1 to 3). Core `n` runs `f(its own Cpu, m)`, and core 0 goes
on. The checks:
- `f` is a function's own name, not a value that holds one, so the function a core runs is known where it is started. Its row is counted
  there, as a spawned function's is.
- `f` takes a `Cpu` and an `Mmio` of the same bound as `m`.
- `m` is moved to it: it is the only thing the core is given besides its own processor.
- The literal is the word `core`, the argument of the label the start performs: `cpu("core")`.

The code is one call of `@cancho_core_go(n, f)`. That function:
- writes the record of section 2;
- cleans it out of core 0's caches, to where a core whose caches are off reads it;
- writes the word that says "started" last, cleans that too, then `dsb sy` and `sev`.

A second start of the same core traps, as a number that is not 1 to 3 does. Core `n`'s stack is the `n`th 64 KB above `__cancho_core_stacks`,
which the link provides; the check keeps 16 KB of it in hand.

The kernel's own start, its assembly, powers the core on: PSCI's `CPU_ON` on QEMU's `virt`, the spin table on a Raspberry Pi. It gives the
core a stack (the top of the core's own 64 KB) and branches to `@cancho_core_wait(n)`. That function is not `internal`, since the kernel's
assembly names it. It waits with `wfe` until the record says "started", then goes into `@cancho_core_enter`, a naked function of seven
instructions:
- it takes the core's stack;
- puts the record in `tpidr_el1`;
- calls the function;
- if the function returns, waits with `wfe` for ever.

Both backends write it, as they write `@cancho_el0_run`.

## 4. A piece two cores hold: `share`

`share(m)` makes two capabilities with `m`'s bound out of the `Mmio` `m`. They are nothing in the code. It is the one exception to "no two
capabilities hold an address" (docs/mmio.md 3), for what two cores both read and write: a mailbox, with one holder on each side. The `Mmio` of
`split`, every address, cannot be shared; what is shared is a piece `main` cut for it (`capability-misused`).

## 5. The instructions for it

`cpu_do` performs three more: `wfe`, `sev` and `dmb_ish`, the barrier after which what a core wrote is seen by the others before what it writes
next. A mailbox is written behind one: the data, `dmb_ish`, then the word that says it is there. It is read the other way.

Two more are for instructions one core writes and another runs, such as a program's code that core 0 reads from a card and core 1 runs. On
these processors fetching instructions does not see the data caches, so the writer cleans each line it wrote, `cpu_write(cpu, "dc_cvau",
address)` (`dc cvau`, a 64-byte line out to the point where instructions are fetched), and the core that runs them drops its own instruction
cache first, `cpu_do(cpu, "ic_iallu")` (`dsb ish`, so the cleaning is complete; `ic iallu`; `dsb ish`; `isb`, so the next instruction is
fetched anew). `tests/probes/bare_cores.cho` does both.

And one for running a program on such a core. `cpu_run_el0(cpu, "el0", regs)` takes the program's 102 words in a slice, and a core but the
first has no allocator to make one (section 6). `cpu_run_el0_in(cpu, "el0", m, at)` takes them in the memory of an `Mmio` instead, at the
address `at`: it traps unless `at` is a multiple of 8 and the 816 bytes at it are inside the bound of `m`, then goes down as `cpu_run_el0`
does (`docs/cpu.md` 7) and stores the registers back there. It performs `cpu("el0")` and `mmio` with `m`'s bound. A core's mailbox is where
its program's registers are, so core 0 reads and writes the same words. `tests/probes/bare_el0_in.cho` is `bare_el0.cho` with its registers
so, booted with the same result; given an address 8 bytes too far, it traps before the program runs.

## 6. What this does not do

- No lock. Nothing in a kernel built this way is written by two cores at once unless it shares a piece, and over a shared piece the barriers
  order the hand-over; deciding who writes which word is the kernel's.
- Cores are started once and do not come back. A function that returns leaves its core waiting for ever.
- A core allocates nothing. Its function gets no `Heap`, and the record gives the allocator no memory: what it keeps is in the memory of
  the piece it was given (a program's registers too, `cpu_run_el0_in`).

## 7. Where it is

| | |
|---|---|
| the record and the three functions | `syscode.core_runtime`, `core_functions`, `core_enter_text`; `driver.cho` (the trap, `main`'s `tpidr_el1`) |
| the two builtins | `corecode.share_call`, `corecode.core_call` (called by `exprs.call_expr`); `wordcode.core_go` |
| the instructions | `atoms.cpu_builtin`, `wordcode.cpu`; `native/a64gen.cho` (`assembly`, `core_enter_words`) |
| `cpu_run_el0_in` | `atoms.cpu_builtin_in`, `wordcode.cpu_run_in` (its bound checked as `mmio`'s, `wordcode.outside`) |
| tests | `tests/probes/bare_el0_in.cho`, booted as `bare_el0.cho`; `tests/probes/bare_cores.cho`, booted on four processors with `tests/native/asm/virt_cores.S` (`tests/commands/freestanding.sh`); six `tests/reject/cpu_core_start_*.cho` and `share_*.cho` |
