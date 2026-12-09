# x86-64 with no system under it: `--target x86_64-none-elf`, and `cpu_id`

> **Status: built** (issue #1023: target 4 of the driver on both backends, and the builtin `cpu_id`, edition 17). The asker is
> [cancho-os](https://github.com/alpibrusl/cancho-os), whose x86-64 port (its `docs/x86.md`, epic cancho-os#205, decided 2026-12-09)
> boots first from a USB stick on a laptop and on QEMU's `q35` with edk2, and reads the machine without writing anything. Its first
> piece needs two things here: a bare x86-64 target, the counterpart of `aarch64-none-elf` ([`freestanding.md`](freestanding.md)),
> and `cpuid` as a capability, as `cpu("cntvct_el0")` is on AArch64 ([`cpu.md`](cpu.md)). Every number below was produced by the
> command next to it, on darwin-aarch64, at the commit that adds this file.

---

## 1. What was in the way

| | what | where |
|---|---|---|
| 1 | `--target` took `aarch64-none-elf` and the machine's own triple, nothing else | `cliprog.cho`, `clifront.cho` |
| 2 | "no system under the program" was spelled `st[61] == 3` (or `host == 3`), and 3 is also "AArch64": the trap `udf #0xc11f`, the register names of `cpu_read` | 21 places in `driver.cho`, `emit.cho`, `body.cho`, `atoms.cho` and `bare.cho`, and the command line |
| 3 | the native backend writes x86-64 for Linux only (target 0, [`native-x64.md`](native-x64.md) section 13: "x86-64 with no system, not in this task") | `native/llback.cho` |
| 4 | the processor's identity, `cpuid`, is asked by the hosted runtime of x86-64 for its ciphers, and by no program | `runtime/crypto_x86_64.ll` |

## 2. The decisions

1. **Target 4.** The driver's targets are 0 Linux on x86-64, 1 Darwin, 2 Linux on AArch64, 3 AArch64 with no system; `x86_64-none-elf`
   is **4**. It fits the three bits the driver keeps the target in (`target % 8`, `driver.run_many`). Every question that was
   "is there no system?" becomes `emit.bare(st)` (3 or 4), and the questions that were "is this AArch64 with no system?" stay
   `== 3`: the trap's instruction, the register names of `cpu_read`, `cpu_write` and `cpu_do`, `cpu_run_el0`, `--program` and `--layout`.
2. **Everything a bare target has, x86-64 has**, from the same text: the runtime `bare.ll` (it has no assembly), regions and the heap
   from the two symbols the link names, the refusal of what needs a system (`unsupported-on-target`), `Mmio` and its checks, the
   `system` block that lends and its discharge ([`bare-system.md`](bare-system.md) section 12), the stack check every function makes
   first. The trap is `ud2`, as on Linux on x86-64. A block that *runs* on a stack of its own (`bare-system.md` 11e) switches stacks by
   AArch64's assembly, so on target 4 it is refused (`unsupported-on-target`), as it already was on every target but 3.
3. **No red zone.** An interrupt on x86-64 pushes its frame on the stack the processor is on, so the 128 bytes below `rsp` that the
   System V convention lets a leaf function use are written over by any interrupt the kernel takes. clang is called with
   `-mno-red-zone`. The native backend never uses it: its frame is `push rbp; mov rbp, rsp; sub rsp, N`, every slot at a positive
   offset from `rsp` (`x64fn.cho`, [`native-x64.md`](native-x64.md) section 10), and nothing it writes is below `rsp`.
4. **No vector registers.** A kernel's interrupt entry saves the general registers; if generated code kept values in `xmm`, every
   interrupt would have to save the 512 bytes of `fxsave` as well, and before the kernel enables SSE an `xmm` instruction is a fault.
   clang is called with `-mgeneral-regs-only`: a copy or a fill LLVM writes in line uses no `xmm` (measured, section 5: a 64-byte
   `memcpy` is 8 `xmm` instructions without it, 0 with it). The native backend writes no vector instruction where there is no system
   (`nativert.bit()`, as on AArch64), and its integer code uses only the general registers (section 10 of `native-x64.md`).
5. **So no floating point.** With no `xmm` and no x87, an operation on a `float` is a call of compiler-rt's soft-float functions
   (`__adddf3`, `__floatdidf`: measured, clang 23, `-mgeneral-regs-only`), which nothing on a bare machine defines. Rather than a link
   that fails naming a function the program never wrote, **a float literal, an operation on floats and the thirteen float builtins
   are refused** on this target (`unsupported-on-target`), where they are written, by the same line `bare.note` already leaves for a
   call that needs a system: only what the program reaches is refused, so a library with floats (`std.math`) can be imported. The
   kernel's first piece uses none (cancho-os `src/` has floats only in the robot arm's code, which is the Pi's). *If a kernel wants
   floating point later, it is a decision of its own: SSE enabled at boot, `fxsave` at every interrupt, and this refusal lifted.*
6. **The code model is LLVM's `small`, not `kernel`.** LLVM's `kernel` model is for a kernel linked in the top 2 GB of the address
   space (Linux's `0xffffffff80000000`); cancho-os is linked at **16 MB** (`0x1000000`), its addresses identity-mapped, where the
   `small` model is the one that holds: every address of the program fits in 31 bits, so an absolute address is a 32-bit field
   (`R_X86_64_32`, `R_X86_64_32S`) and a call or a jump is relative. clang is called with `-mcmodel=small -fno-pic`, as `ld.lld`
   links a kernel with no dynamic section. *(Corrected against cancho-os `docs/x86.md` section 4, which says "a kernel code model":
   the model a kernel at 16 MB needs is `small`, with no position independence; `kernel` would not link there.)* The native
   backend's objects are position-independent (`R_X86_64_PC32`, `PLT32`, `GOTPCREL`, [`native-x64.md`](native-x64.md) section 11),
   which `ld.lld` links at any address, 16 MB among them.
7. **ELF objects, linked by `ld.lld`.** As on AArch64 the target makes an object or a module, never an executable: where the image is
   loaded and where the heap is are the program's link script's. `build` without `--emit obj` or `--emit ll` is a usage error.
   `--layout` (the native backend's own image, [`native-backend.md`](native-backend.md) section 16) and `--program`
   ([`program-target.md`](program-target.md)) stay AArch64's: an image's boot page and a program's `svc` are that processor's.
8. **`cpu_id` is a fifth `Cpu` builtin, not a new capability.** The capability for the processor's own state is `Cpu` on every
   target; what differs by processor is the instructions behind it. `cpuid` changes nothing, so it takes a shared `&Cpu`.

## 3. `cpu_id`

```
edition 17;

fn vendor[&c, &r](cpu: &c Cpu, out: &!r [int]) -> [cpu("cpuid")] int {
    return cpu_id(cpu, "cpuid", 0, 0, out);
}
```

- **Signature** `cpu_id(cpu: &Cpu, "cpuid", leaf: int, subleaf: int, out: &![int]) -> int` (0). The second argument is the string
  literal `"cpuid"` and nothing else (`capability-misused`), as `cpu_run_el0` takes `"el0"` ([`cpu.md`](cpu.md) section 7.1); it is the
  argument of the label, so a row says `cpu("cpuid")` by the check of `cpu.md` section 4, and `cancho authority` lists it.
- **What it does**: `eax` = leaf, `ecx` = subleaf, `cpuid`, and the four answers written to `out[0]` (`eax`), `out[1]` (`ebx`),
  `out[2]` (`ecx`), `out[3]` (`edx`), each a number from 0 to 2^32 - 1.
- **Traps**: `out` shorter than four words; a leaf or a subleaf outside 0 to 2^32 - 1 (the instruction reads 32 bits, and nothing is
  cut off silently, as for `mmio_write32`, [`mmio.md`](mmio.md) section 4).
- **In the module**: the checks, then the same `call { i32, i32, i32, i32 } asm sideeffect "cpuid", "={ax},={bx},={cx},={dx},{ax},{cx}"`
  the hosted runtime of x86-64 already writes, which the native backend already lowers (`x64gen.cpuid`, keeping `rbx` around it), then
  four `extractvalue`s, widened and stored.
- **On any target but x86-64 with no system it traps**, as the other four do on any target but AArch64 with no system, and no `cpuid`
  is in the module. Edition 17 adds the name and nothing else ([`editions.md`](editions.md)).

## 4. What the command line takes

```sh
cancho build kernel.cho --target x86_64-none-elf --emit obj -o kernel.o                  # LLVM: an ELF object for x86-64 (machine 62)
cancho build kernel.cho --target x86_64-none-elf --backend native --emit obj -o kernel.o # the compiler's own backend, no clang
cancho build kernel.cho --target x86_64-none-elf --emit ll -o kernel.ll                  # the module, and no clang
cancho check kernel.cho --target x86_64-none-elf
cancho authority kernel.cho --target x86_64-none-elf
ld.lld -T kernel.ld kernel.o -o kernel.elf                                                # the program's own link script
```

clang is called with `--target=x86_64-none-elf -mno-red-zone -mgeneral-regs-only -mcmodel=small -fno-pic -ffunction-sections
-fdata-sections` (the last two as on AArch64: `--gc-sections` drops what nothing reaches).

## 5. What was measured

On darwin-aarch64: Apple clang 21.0.0 (the `--clang` a build uses by default), Homebrew clang and LLD 23.1.2, the system's `objdump` and `nm`
(LLVM's). The probe is `tests/probes/x86_kernel.cho` (section 6).

| what | result |
|---|---|
| a 64-byte `llvm.memcpy`, clang 23 `--target=x86_64-none-elf -O2`, `xmm` instructions in the object | 8 without `-mgeneral-regs-only`, **0** with it |
| `fadd double` with `-mgeneral-regs-only` | a call of `__adddf3`: why floats are refused (decision 5) |
| the probe's module through clang with this target's flags, less `-mgeneral-regs-only` | **26** `xmm` instructions (the copies and fills of the regions and the heap); with it, 0. The test fails without the flag |
| the probe's object, LLVM backend | 11,864 bytes, 1,033 instructions, 3 `cpuid`, 0 `xmm`, nothing addressed below `rsp`; undefined: the two heap symbols |
| the probe's object, native backend | 11,880 bytes, 1,851 instructions, 3 `cpuid`, 0 `xmm`, nothing addressed below `rsp`; undefined: the two heap symbols |
| each linked by `ld.lld --gc-sections -T tests/native/asm/x86_kernel.ld` | links; `main` at `0x1000880` (LLVM) and `0x1000dc6` (native), nothing undefined |
| `cancho authority --target x86_64-none-elf` | `cpu("cpuid")`, `heap` and the three `mmio("...")` bounds; never touches the console, the filesystem, the network, the command line, signals, other programs or foreign code |
| a float literal or a float builtin reached, `x86_64-none-elf` | refused, `unsupported-on-target`, on its line; the same program builds for `aarch64-none-elf`; a float nothing reaches is not refused |

**What the test does not catch.** Removing `-mno-red-zone` changes nothing in this probe's object (measured: no access below `rsp` with or
without it), because none of its leaf functions keeps a local on the stack; the flag is there for the kernel's that will, and the check of
section 6 holds the invariant, not the flag.

## 6. Tests that can fail

`tests/commands/x86_bare.sh` builds `tests/probes/x86_kernel.cho`, a kernel-shaped program (regions, the heap, a `system`-free `main`,
three `Mmio` ranges and `cpu_id`), for `x86_64-none-elf`:

- by each backend, an ELF object for machine 62 (`3e00` at offset 18), with no `xmm`, `ymm` or x87 register in its disassembly, nothing
  addressed below `rsp`, its three `cpuid`, and `ud2` as its trap (the disassembly where there is an `objdump` that reads x86-64);
- each object linked by `ld.lld` with `tests/native/asm/x86_kernel.ld`, which puts the text at `0x1000000` (16 MB) and names the heap:
  the link succeeds with no undefined symbol, and `main` is at 16 MB or above (where there is an `ld.lld`: CI's Linux runners install it);
- the LLVM module holds one `cpuid` call, after the checks of the slice's length and the leaf's and subleaf's range;
- `cancho authority --target x86_64-none-elf` lists the three `mmio("...")` bounds and `cpu("cpuid")`, and says the program is bounded;
- the same program for this machine, and for `aarch64-none-elf`, has no `cpuid` in its module (the call traps there);
- a float literal and a float builtin are refused with `unsupported-on-target` for this target and built for `aarch64-none-elf`;
- `--layout` and `--program` with `x86_64-none-elf` answer 2.

Two fixtures in `tests/reject`: `cpu_id_names_cpuid.cho` (the literal must be `"cpuid"`) and `cpu_id_is_edition_seventeen.cho`.

## 7. What this does not do

- **Nothing runs here.** The object is linked, not booted: the boot, from UEFI to the kernel's `main` at 16 MB, is cancho-os's
  assembly (its `board/x86/efi.S`), and the run in QEMU `q35` with edk2 is cancho-os's CI.
- **`rdtsc`, `cr3`, the model-specific registers and `--program` with `syscall`** are the later pieces of cancho-os's design, each
  its own issue when it starts. Port I/O is [`x86-ports.md`](x86-ports.md).
- **No floating point** on this target (decision 5).
- **`cpu_read`, `cpu_write`, `cpu_do` and `cpu_run_el0` trap** on this target: their names are AArch64's.
- **The native backend's image** (`--layout`, `--emit image`) is AArch64's.
- **A `system` block that runs** on its own stack is AArch64's (decision 2).

## 8. Where it is

| | |
|---|---|
| the target on the command line | `cliprog.cho`, `clifront.cho`, `commandtree.cho` |
| "no system": 3 or 4 | `emit.bare`, `emit.x86` |
| the trap | `driver.cho` (`ud2` for 0 and 4) |
| the clang flags | `cliprog.make_through` |
| floats refused | `bare.note_float`, called from `binops.cho`, `exprs.cho` and `bare.note` (builtins 39 `float_of` to 51 `int_of_f32`) |
| the native backend | `native/llback.cho` (target 4 takes target 0's generator) |
| `cpu_id`: tables, builtin 199 | `tables.cho`, `builtins.cho`, `signatures.cho`, `codes.mmio_code`, `atoms.cpu_builtin`, `wordcode.cpu_id` |
| tests | `tests/commands/x86_bare.sh`, `tests/probes/x86_kernel.cho`, `tests/native/asm/x86_kernel.ld`, two `tests/reject/cpu_id_*.cho` |
