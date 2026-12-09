# A program with no system under it

> **Status: built** (`--target aarch64-none-elf`, `--emit ll`, `compiler/runtime/bare.ll`). The asker is
> [cancho-os](https://github.com/alpibrusl/cancho-os), a kernel for the Raspberry Pi written in cancho: it built with a wrapper around
> `clang` that stole the module, a `sed` over the trap instruction, and 27 lines of C standing in for a libc. With this slice it builds
> with one command and has no C. Every number below was produced by the command next to it, on darwin-aarch64, at the commit that adds
> this file.

---

## 1. What was in the way

A kernel is a cancho program like another: `main` takes the `World`, and the hardware is a foreign library, so `cancho authority`
lists what it touches. Three things in the compiler assumed a system all the same.

| | what | how cancho-os got round it |
|---|---|---|
| 1 | `--target` took the triple of the machine the compiler runs on and nothing else | `--clang WRAPPER`, where the wrapper copied the `.ll` it was handed and the build compiled that copy for `aarch64-none-elf` |
| 2 | the trap follows the machine the compiler runs on: `ud2` on x86-64 | `sed` over the module (the module is otherwise the same on every host) |
| 3 | the module carries the hosted runtime, and a region takes its chunks from `malloc` through three `pthread` calls | `--gc-sections` at the link, and `malloc`, `free`, `calloc`, `memset`, `memcpy`, `memmove`, `pthread_key_create`, `pthread_getspecific`, `pthread_setspecific` and `abort` written in C |

Measured on the kernel (`src/kernel.cho` of cancho-os at `c9af55f`, 490 lines), built with the compiler before this slice and its
module compiled for `aarch64-none-elf`: `nm -u` on the object lists **51** symbols. 11 are the kernel's own foreign functions and
2 would be the heap; **38 are a libc** (`fopen`, `posix_spawn`, `waitpid`, ...), none of them reached by `main`. With this slice the
same command lists **13**: the 11 and the 2.

## 2. What is built

```sh
cancho build kernel.cho --target aarch64-none-elf --emit obj -o kernel.o   # an ELF object for AArch64, to be linked by the program's own script
cancho build kernel.cho --target aarch64-none-elf --emit ll  -o kernel.ll  # the module, and no clang
cancho build program.cho --emit ll                                         # the module for this machine: `--emit ll` is not tied to the target
```

- **`--target aarch64-none-elf`** is target 3 of the driver (0 Linux on x86-64, 1 Darwin, 2 Linux on aarch64). *(Target 4, `x86_64-none-elf`, is the
  same on x86-64, with no red zone, no vector register and so no floating point: [`x86-bare.md`](x86-bare.md).)* It is accepted by
  `build` and `check`; `run` refuses it, as it refuses any triple that is not the machine's, since there is nothing to run it on.
- **It makes an object or a module, never an executable.** Where the image is loaded, what comes first in it and where the heap is
  are the program's decisions, written in its link script. `build` without `--emit obj` or `--emit ll` is a usage error (status 2)
  that says so.
- **`--emit ll`** writes the module to `-o` (default: the stem and `.ll`) and does not run clang. It exists for every target: a tool
  that wants the module no longer needs a wrapper.
- **The trap is the target's**, as it already was for the two aarch64 targets: `udf #0xc11f`.
- **clang is called with** `--target=aarch64-none-elf -mstrict-align -ffunction-sections -fdata-sections`. See §3.

## 3. `-mstrict-align`, and how it was found

Before a kernel turns its MMU on, the processor treats every address as device memory, and an access that is not aligned to its own
size is a fault. clang at `-O2` joins two 8-byte stores into one 16-byte store wherever it can. The first region the kernel opened
(`alloc_slice[r](16, 0)`) was filled that way, at an address aligned to 8: a data abort with fault status `0x21` (alignment), before
the first byte reached the UART. `-mstrict-align` is what a kernel is built with for this reason, and it costs nothing a kernel
measures. The two section flags let `--gc-sections` drop a function the program does not reach.

## 4. The runtime: `compiler/runtime/bare.ll`

For target 3 the driver writes **none** of the hosted support (`runtime.ll`, `os_*.ll`: files, processes, `errno`), not the
`cancho_write_bytes` that calls `fwrite`, not `region_*.ll`, and none of the modules a hosted program gets for what it uses
(directories, sockets, signals, processes, serial ports, the camera, the hardware AES: section 9 says what is written in its place). *(Corrected, the day it was written: the
last group was first left in. A program built with `--std` got the directory and socket support because the library mentions
them, 45 undefined functions of a libc, though the program called none. cancho-os found it on its first `import std.math`; the
probe of the test is built with `--std` since.)* It writes the two globals the C `main` stores its arguments in, and
`bare.ll`:

- **Regions.** A chunk is 64 KiB, as everywhere. `cancho_region_take` answers one that was given back, or the next of the memory
  between two symbols the link provides, `__cancho_heap_start` and `__cancho_heap_end`; past the end it traps. `cancho_region_give`
  clears what was used and keeps the chunk in a list threaded through the chunks themselves. There is one thread, so no key and no
  per-thread stack: `cancho_region_init` is empty. (The C stub this replaces never gave a chunk back: a shell that opens a region
  per command would have walked through the RAM.)
- **`memset`, `memcpy`, `memmove`, `memchr`.** LLVM calls the first three for a fill or a copy it does not write in line, on every
  target, whether or not the program names them; `memchr` is what the byte search calls. Each is a loop, marked `"no-builtins"`:
  without that the loop of `memset` is recognised as a fill and compiled into a call of `memset`.
- **`malloc`, `free`, `calloc`.** *(Corrected: this item said `calloc` was defined for statics only and the other two not at
  all. There is a heap since section 8.)* A `static` is made once, before `main`, in zeroed memory that is never given back;
  `std.math` has some. That is `calloc`, which is `malloc` and a fill.
- **The arena's own trap says nothing.** On a hosted target a region that is full writes a sentence on the standard error before it
  traps. There is no standard error here; it traps.

The link script of the program names the heap:

```
__cancho_heap_start = ALIGN(4096);
__cancho_heap_end = 0x3c000000;
```

## 5. What a program for this target may use

What is checked is the language: ownership, regions, effects, bounds, overflow. All of it compiles for target 3, because none of it
calls a system.

What needs a system does not, and **is refused by a rule** (`unsupported-on-target`), where the call is written: a builtin whose
code calls the hosted runtime (`putchar`, `write_bytes`, the files, the sockets, the processes, the clock, `spawn`). `bare.needs_system`
says which, by the builtin's number: of the 198, 63 do not need one (the capabilities, the slices, the bits, the arithmetic, the
floats, `Mmio`, `Cpu`, since section 8 the five of the heap: `box`, `unbox`, `contents`, `box_slice`, `unbox_slice`, and since
section 9 the ten hardware cipher and hash builtins). *(Corrected by section 9: this said the ciphers and hashes were refused too,
"whose support is not written for this target", and 53. That refused every program that hashes with `std.crypto` or seals with
`std.gcm`, `packages/tls` among them, although the library asks the question first and only the answer was missing.)*

- **Only a call the program reaches is refused.** The checker writes every function of every module the program imports, so a
  library with one function that prints would refuse every program that imports it. Instead the call leaves a line in the function
  being written (`; needs-system FROM TO`, the place in the source); `prune.cho` then leaves out the functions nothing calls, lines
  and all, and a line still in the module is the refusal. `build` and `check` both say it, since `check` writes the code too.
- **Measured.** Every single-file program of `tests/probes`, `tests/accept` and `examples` (158), built with
  `--std --target aarch64-none-elf --emit obj` by the compiler at this commit: 138 refused by the rule, 14 built with no undefined
  function, 3 built and call a foreign function of their own, 3 do not build for this machine either. None reaches clang with a name
  it does not define. Before the rule the 138 were clang's (`use of undefined value '@cancho_open'`, status 3).

*(Corrected: this section said the rule was not raised, and that the failure was a located error from the wrong tool.)*

The entry is still `main(world)`, called by the C `main(argc, argv)` the driver writes; a boot stub calls `main(0, 0)`. The
`World` is whole: `split` hands out an `Io` and an `Fs` that nothing can be done with. A `World` that says what the machine has
(no `Fs`, a hardware root) is the capability design of MMIO and is not this slice (§7).

## 6. The test

`tests/commands/freestanding.sh` (four checks) builds `tests/probes/freestanding.cho`, a region, a slice and one foreign function:

- the module for target 3, built with `--std` and calling `math.cos`, calls and does not define exactly `probe_out`; it has one `udf #0xc11f`, the external heap symbol and its
  own `memset`;
- **the same program for this machine calls `malloc`**, so the first check is one that can fail: it reads a list that is a libc
  when the runtime is the hosted one;
- the object is an ELF (magic `7f454c46`) for machine 183 (`b700` at offset 18), read with `od`, since the `nm` of a Linux x86-64
  machine does not read an AArch64 object;
- `build` without `--emit`, and `run`, answer 2.

No check runs the program: the gate has no AArch64 machine without a system. The program that runs is the asker. cancho-os builds
with this target in its own CI and boots in `qemu-system-aarch64 -M raspi3b`, where a scripted shell session checks the timer, the
MMU and a trap; on the day this was written it also booted on `-M raspi4b`, from the same image.

## 7. What this does not do

- **A foreign function is not looked at.** *(Corrected: this item said there was no rule for a hosted builtin on this target; there is, §5.)* An `extern fn` is the program's own, and whether the link has it is the link's.
- **No heap.** *(Corrected: there is one, section 8. This item said `box`, `box_slice` and `std.buffer` call `malloc`, that a
  kernel that wants them needs an allocator over the same memory as the regions, and that no program had asked. cancho-os
  asked: every tool of cancho-tools writes its answer through `std.json`, which grows a `std.buffer`.)*
- **No interrupt entry.** *(Corrected again: system registers are built too, [`cpu.md`](cpu.md), edition 14, and cancho-os calls no
  foreign function.)* What follows is the earlier state. *(Corrected: memory by address is built since, [`mmio.md`](mmio.md), edition 13: a
  capability whose type names the address ranges, so that `authority` lists what a driver touches.)* cancho-os reached the hardware
  through eleven foreign functions of one or two instructions, written in assembly; the six that took an address are gone and five
  remain (the system registers, `wfi`, the TLB).
- **One triple.** `x86_64-unknown-uefi` (a second asker: the same kernel on a laptop) needs a PE/COFF object and another trap; the
  driver's target number is the place for it.
- **No `--entry`.** The C `main` is what a boot stub calls. Naming another entry would save two instructions and add an option.
- **The seed is not changed.** A compiler built from the seed alone (`scripts/seed-build.sh`) does not have the target until the
  next reseed; `scripts/build-standalone.sh` builds one that does.

*A program for a system that keeps it apart* (2026-11-30): `--program` builds one whose calls of a system are `svc`s, for a kernel that
runs it at EL0 with a table of its own: [`program-target.md`](program-target.md).

## 8. The heap

A program for this target may use the heap: `box`, `box_slice`, and so `std.buffer`, `std.vec`, `std.map` and `std.json`, which
are made of them. Nothing changed in the language or in the code a call compiles to: it calls `malloc`, `free` and `calloc` as on
every target. What changed is who defines them. Here it is `bare.ll`, over the same memory as the regions.

- **A block is 32 bytes times a power of two.** 16 of them are a header that holds which power; the rest is the caller's, aligned
  to 16. `malloc` rounds what was asked for, and the header, up to the next such size.
- **A block that is given back is the next of its size to be handed out.** There is a list for each size, threaded through the
  free blocks themselves. When a size has none, the smallest free larger block is split in halves, the upper half of each split
  kept free at its size, down to the size asked for; only when no larger one is free is new memory taken. Blocks are never
  joined. So `free` is a few instructions and `malloc` at most a walk of the 48 sizes; at most half of a block is not what was
  asked for; and memory that has been one size can become smaller sizes but never a larger one: a program that makes many small
  blocks, frees them, and then wants one large one finds none of that memory. (Until 2026-12-01 a block was never split either:
  the compiler building cancho-os's kernel on its board then needed 1,360 MB where it needs 850, its front end's state of
  294 MB being of no use to its back end's tables of 157 and 189: cancho-os's docs/build.md.)
- **New blocks come from where the regions' chunks come from**, the memory between `__cancho_heap_start` and `__cancho_heap_end`,
  and like a chunk are never returned to it. One counter serves both, so neither can take what the other has.
- **No memory left is a trap**, as it is for a region. The code of `box` already traps when `malloc` answers null; this `malloc`
  does not answer null.
- **`free` of what `malloc` did not make is a trap if the header names no size**, and undetected otherwise. The language is what
  prevents it: a box is given back once, by whoever owns it.
- **One thread.** There is no lock, as there is none on the regions of this target.
- **A `static` costs more than it did**: its memory has a header and a size that is a power of two now, where it was the bytes
  rounded to 16. `std.math`'s tables are small.

Measured, in the program that asked. cancho-os with a `heap` command, built with this compiler for `aarch64-none-elf`, in
`qemu-system-aarch64` as a Raspberry Pi 3 and as QEMU's `virt` machine, the command run twice on each:

| what | result |
|---|---|
| an object of four members made with `std.json` and printed | `{"type":"hash","path":"TEST.TXT","bytes":45,"ok":true}` |
| 600 buffers, begun at sizes from 1 byte to 300,000, each grown a byte at a time to as many as 3,087 and read back, three alive at a time and given back in another order than they were made | no byte wrong |
| a buffer of 64 KiB made and given back 100,000 times, in 1 GiB of memory | done: 6 GiB would have been needed if nothing were used again |
| the same again without a restart | the same |

`tests/commands/freestanding.sh` has the check a machine without AArch64 can make: `tests/probes/bare_heap.cho` (a box, and a
`std.json` object) builds for this target into a module that defines `malloc`, `free` and `calloc`, declares none of them as
somebody else's, calls nothing it does not define, and has no call that needs a system; and the same program for the machine the
gate runs on answers 9, the length of the object it made.

What it does not do: join free blocks; give memory back to the regions; say how much is left; more than one thread. And the gate
still runs no program for this target: that the allocator works is measured by cancho-os, not here.

## 9. The hardware ciphers and hashes

`std.crypto` and `std.gcm` ask the processor before they use its instructions: `hw_sha256()` before `sha256_blocks` and
`sha256_block_words` (`compress_bytes` and `compress_block`, [`sha256-builtin.md`](sha256-builtin.md) section 5), `hw_aes_gcm()` before
`aes_encrypt_block`, `aes_ctr32`, `ghash_update`, `ghash_powers`, `gcm_tag` and `gcm_tag_diff` ([`crypto-builtins.md`](crypto-builtins.md)
sections 4 and 5). Until this section all ten were refused here (section 5, corrected), so a program that hashes or seals with the
library did not build for this target, whichever path it would have taken.

**The asker.** cancho-os wants the pure-cancho TLS client (`packages/tls` and `packages/x509`) in its kernel, for a connection out. The
probe that measures it calls `tls.open`, `trust`, `seed`, `start`, `take`, `feed`, `send`, `recv` and `close`. Built by the compiler
before this section with `--std --target aarch64-none-elf`: refused by `unsupported-on-target` at `packages/tls/server.cho:605`
(`gcm.prepare` behind it asks `hw_aes_gcm()`), and behind that `std/crypto.cho` at its two calls of `hw_sha256()`.

### 9.1 What is decided: the answer is no, and the instructions trap

On this target `hw_sha256()` and `hw_aes_gcm()` answer **false**, always, and the eight builtins behind them **trap** if called, which no
caller in the library does, since each branches on the question first. It is what a hosted processor without the instructions does
with the native backend today, and what Cranelift and WebAssembly did (`crypto-builtins.md` section 5): the library takes its own
software paths, the same code with either backend. Concretely:

- the ten builtins leave `bare.needs_system`, so no `; needs-system` line is written for them and nothing is refused;
- the module carries `nativert.ciphers()`, the text the native backend is given on a hosted target when nothing reaches the hardware
  ([`native-ciphers.md`](native-ciphers.md) sections 4 and 13): `@cancho_hw_aes_gcm` and `@cancho_hw_sha256` return 0, the other eight
  call `@cancho_trap`. It is written when the program calls one of the ten (feature bit 4), for either backend, in place of the
  hardware file a hosted target gets. The call sites (`cryptocode.cho`: the length checks, then the call) are unchanged.

So nothing of a hosted target changes: the hardware files of targets 0, 1 and 2, their run-time question (`getauxval`, `sysctlbyname`,
`cpuid`) and the native backend's `settle` are as they were.

### 9.2 Why not ask the processor

An AArch64 processor says whether it has the instructions in `ID_AA64ISAR0_EL1` (bits 7:4 AES and PMULL, 15:12 SHA-2), and a kernel at EL1
may read it: `cpu_read(cpu, "id_aa64isar0_el1")` is already a register of the `Cpu` ([`cpu.md`](cpu.md)). The Pi 5's Cortex-A76 has the
Cryptographic Extension, so asking would let a kernel there take the hardware path. It is not done now, for four reasons:

1. **The boards asked for have no instructions.** The Pi 3's BCM2837 and the Pi 4's BCM2711 leave the extension out (documented,
   `native-ciphers.md` section 2: their Linux lists no `aes`, `pmull` or `sha2`). Asking would answer no on every board cancho-os runs on,
   at the cost of a register read and a cache.
2. **QEMU answers otherwise than the board, so the test would run the path the board does not.** Measured with a probe that reads the
   register through a `Cpu` and prints its low three bytes, booted with `qemu-system-aarch64` 8.2.2 as `virt`: `-cpu cortex-a72` and
   `-cpu cortex-a53` answer `0x011120` (AES and PMULL 2, SHA-1 1, SHA-2 1), `-cpu cortex-a76` `0x211120`. QEMU's `raspi3b` and `raspi4b`
   use those two models. cancho-os's CI boots in QEMU; with the question asked, CI would hash on the instructions and the real Pi 4 in
   software, and the code the board runs would be the code no test ran. With the constant, the two run the same code.
3. **It would be authority the report does not show.** `hw_sha256()` performs nothing: its row is empty. A read of a system register is
   a `cpu("...")` label everywhere else in a program for this target, which is how `cancho authority` lists what a kernel touches
   ([`cpu.md`](cpu.md) section 2). A library function that read one behind an empty row would be the one hole in that list.
4. **Not every program for this target runs at EL1.** A program built with `--program` ([`program-target.md`](program-target.md)) runs
   at EL0, where reading an ID register is undefined unless the kernel traps and emulates it (Linux does; cancho-os does not). The
   constant is right at either level.

The later option, for when a board with the instructions asks (a Pi 5 with its console seen, cancho-os's `docs/pi5.md`): the
hardware file written for this target, with the instructions and the answer given by the program, not read by the library. The
kernel reads `id_aa64isar0_el1` through its `Cpu`, where the row says so, and tells the runtime once, before the first hash; until
told, the answer is no. That keeps points 2 to 4 (QEMU's answer reaches only a kernel that chose to ask, and the read is in a row);
it also needs the FP and SIMD unit on (`CPACR_EL1.FPEN`), which the boot code of the probes below sets and which a kernel that never
used a float might not. Not built: no board asked for it.

### 9.3 How it is checked

`tests/commands/bare_crypto.sh` (three checks):

- the TLS probe of the asker (`tests/probes/bare_tls.cho`) checks with nothing refused and builds with `--std --target aarch64-none-elf`,
  as a module and as an object, by both backends; the module calls nothing it does not define, and its two questions are `ret i8 0`;
- `tests/probes/bare_crypto.cho`, the library's SHA-256 (FIPS 180-4's one- and two-block examples, and 1,000 bytes that `compress_bytes`
  takes fifteen blocks at a time, whole and in pieces) and AES-GCM (a 16- and a 32-byte key, 20 bytes of aad, 200 of text: sealed, opened,
  and opened with a bit changed), the vectors Python's `hashlib` and `cryptography`'s: for this target its module answers no to both
  questions, keeps no answer and calls nothing but the boot page's function; for this machine its module has the hardware file's two
  kept answers and no constant question, with either backend;
- the same probe, built for this target by each backend, linked with `tests/native/asm/virt.S` and booted with `qemu-system-aarch64 -M
  virt -cpu cortex-a72`, a model that has the instructions: it prints no, no, and no byte wrong in any vector. The same module with
  `@cancho_hw_sha256` answering 1, compiled by clang, prints the two answers and stops (`sha256_blocks` traps): the check can fail.

`sha256_builtins.sh` and `crypto_builtins.sh` still hold `hw_sha256()` and `hw_aes_gcm()` to what the CPU of this machine says.

### 9.4 Measured

On linux-x86_64 (a processor with SHA-NI, AES-NI and `pclmulqdq`), by the compiler of the commit that builds this section:

| | before | after |
|---|---|---|
| `check` of the TLS probe for this target | refused, `unsupported-on-target` at `packages/tls/server.cho:605` | nothing refused |
| its object, LLVM (`size`: text) | none | 473,312 bytes |
| its object, the backend of cancho's own | none | 680,648 bytes |
| what either object leaves to the link (`nm -u`) | | `__cancho_heap_start`, `__cancho_heap_end` |
| `bare_crypto.cho` booted in QEMU, either backend | refused | `00 00`, then no byte wrong in 4 hashes and 2 x 2 AES-GCM vectors, the changed bit refused |

The ten functions cost little: the same probe with the questions written `false` and the calls `0` in a copy of the library made 80 bytes
less text with LLVM, 1,228 less with the native backend.

Nothing else in the way. The sources of `packages/tls`, `packages/x509` and the 21 modules of `std` they import (`aes`, `bigmod`,
`bignum`, `bytes`, `chacha20`, `crypto`, `ecdh`, `ecdsa`, `ecdsa_sign`, `ed25519`, `field25519_51`, `gcm`, `hkdf`, `hmac`, `p256`,
`p256_comb`, `p256_kernels`, `p256_pt`, `p256_vf`, `rsa`, `x25519`), comments left out, call no builtin that `bare.needs_system` still says
needs a system. The clock and the random bytes are the caller's arguments (`tls.start` takes the time, `tls.seed` the seed), which is what
a kernel has to give.

Planted, each caught (the compiler rebuilt with the mistake, the script run against it):

| mistake | caught by |
|---|---|
| the change missing (the compiler before it) | all three checks: `unsupported-on-target` at `server.cho:605` and at the probe |
| `bare.needs_system` changed, the driver not writing `ciphers()` | LLVM: the module calls the hardware file's functions (eight for the TLS probe) and defines none, clang refuses it; the native backend refuses the module (`unsupported-by-backend`) |
| `ciphers()` written for every target and the hardware file for none | the module for this machine has constant questions and no kept answer, with either backend; and `sha256_builtins.sh` (`hw_sha256()` 0 where the CPU says 1), `crypto_builtins.sh` (status 132) |
| the question answering yes on this target | the booted probe stops after `01 00` (the check in the script itself) |
| SHA-256's first round constant changed, in a copy of `std` (`--std-dir`) | the booted probe: 32, 32, 31 and 31 bytes wrong |
| AES-GCM's software seal starting its counter at 3, in a copy of `std` (native backend) | the booted probe: 216 bytes wrong in each seal, and the opened text wrong |
