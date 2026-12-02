# The hardware ciphers through the native backend

> **Status: built for AArch64 (Linux run under qemu; macOS objects written, not run), measured in QEMU; built for x86-64 and measured natively (sections 13
> and 14)** (the first task
> after epic #840, its candidate 1 of [`native-gap.md`](native-gap.md) section 5; [`native-backend.md`](native-backend.md) section 26 points here).
> Sections 1 to 9 are the design, written before the code, with the numbers it starts from; sections 10 and 11 are what was measured of the code. In one
> line: the 16 operations LLVM runs with the processor's instructions went from **16.1 to 2.32 times** LLVM's time natively (AES-GCM of 16 KiB 60.6 to
> 3.07, SHA-256 of 16 KiB 11.8 to 1.37), every answer the same as LLVM's, and every other object the same bytes. On x86-64, run natively with no emulator, the
> same 16 went from **86.4 to 6.03 times** (AES-GCM of 16 KiB 498 to 7.49, SHA-256 of 16 KiB 65.0 to 3.19). Every number was produced on linux-x86_64 (4 cores
> of an Intel Xeon at 2.1 to 2.3 GHz, clang 18.1.3, `qemu-aarch64` 8.2.2) at the commit that adds the section it is in, by the command next to it.

The native backend left `compiler/runtime/crypto_*.ll` out by design ([`native-backend.md`](native-backend.md) 3.3): those files are the only text the
compiler gives LLVM that holds vectors, and the first code generator had none. A program built natively answered `hw_aes_gcm()` and `hw_sha256()` with
"no", and `std.gcm`, `std.crypto` and everything above them (HMAC, HKDF, TLS's record layer) took their software paths. N13 measured what that costs, and
it is the largest single gap of the backend: AES-GCM 33 to 59 times as long as LLVM's build, SHA-256 12 times. This task gives the native backend that file.

---

## 1. Where it starts

`scripts/measure-gap.sh --cancho /tmp/cancho-hw0/cancho --only tls --rounds 3 --work /tmp/hw/mg0` (the compiler of `cc3c002`, built by
`scripts/build-standalone.sh`; 2026-11-30, about 20 minutes): each figure the median of three rounds, every program for `linux-aarch64` run under
`qemu-aarch64`. The rows N13 grouped as "LLVM uses the processor's instructions":

| operation | LLVM | native | native / LLVM |
|---|---|---|---|
| AES-128-GCM seal, 64 B / 1 KiB / 16 KiB | 1.11 / 7.14 / 109 µs | 36.5 / 369 / 6,625 µs | 32.9 / 51.7 / **60.6** |
| AES-128-GCM open, the same | 1.16 / 7.63 / 106 µs | 36.7 / 369 / 5,766 µs | 31.8 / 48.4 / 54.2 |
| `aes128gcm_prepare` (the key and the table of powers of H) | 10.7 µs | 21.9 µs | 2.05 |
| SHA-256, 64 B / 1 KiB / 16 KiB | 2.47 / 16.9 / 248 µs | 26.2 / 198 / 2,922 µs | 10.6 / 11.7 / **11.8** |
| HMAC-SHA-256, the same | 6.65 / 21.8 / 260 µs | 64.5 / 235 / 2,938 µs | 9.7 / 10.8 / 11.3 |
| HKDF over SHA-256 (extract, expand a label, a prepared label) | 5.91 / 6.38 / 3.38 µs | 53.2 / 56.3 / 28.7 µs | 9.0 / 8.8 / 8.5 |
| **the 16, geometric mean** | | | **16.1** (least 2.05, most 60.6) |
| for comparison, the 16 that are software both ways | | | 8.2 (3.6 ChaCha20-Poly1305 to 25.4 SHA-384) |

This is N13's table again on another day (it had 16.7, and 58.9 for the seal of 16 KiB). The checksum of the bench's answers differs by 28, the
first byte of the hardware path's table that a native build does not make, as N13 found. On x86-64 (N14, [`native-x64.md`](native-x64.md) 14.4) the same
16 were 106 times, since there both run natively and the processor's AES takes nanoseconds.

What the emulator hides: `qemu-aarch64` runs `aese` and `pmull` as helper functions of C, so an instruction of the cipher costs it tens of host
instructions, where a Cortex-A72 or an Apple core spends one cycle or a few. The ratios here are of two programs in one emulator; on an AArch64 machine
the gap left by software is larger, not smaller (x86-64's 106 against 16 is the size of that effect), and what the hardware path gains is larger too.

## 2. What the module is

Three files, kept by hand since the Rust generator was deleted (`compiler/runtime/crypto_x86_64.ll`, `crypto_aarch64_darwin.ll`,
`crypto_aarch64_linux.ll`; 4,498 lines). The two for AArch64 are the same but for the question asked of the system (below). Linux's, counted by
`scripts/ll-census.cho` and by reading it:

- **21 functions**: the two questions (`cancho_hw_aes_gcm`, `cancho_hw_sha256`); AES of one block and of eight (`cancho_aes1`, `cancho_aes8`, the second
  returning eight vectors), a block (`aes_encrypt_block`) and counter mode (`aes_ctr32`, eight blocks at a time and a tail); GHASH (`gh_reduce`, `gh_mul1`,
  `gh_agg1/2/4/8`, `gh_absorb`, `ghash_powers`, `ghash_update`); the tag (`gcm_tag_value`, `gcm_tag`, `gcm_tag_diff`); SHA-256 (`sha256_rounds`, `sha256_blocks`,
  `sha256_block_words`). Nine are marked `alwaysinline`, eight `noinline`; all are `internal`.
- **The intrinsics**: `llvm.aarch64.crypto.aese` (18 calls), `aesmc` (9), `sha256h`, `sha256h2` (16 each), `sha256su0`, `sha256su1` (12 each),
  `llvm.aarch64.neon.pmull64` (96), `llvm.bswap.v4i32` (20).
- **The types**: `<16 x i8>`, `<4 x i32>`, `<2 x i64>` (16 bytes); `<8 x i32>`, `<8 x i64>`, `<16 x i32>`, `<16 x i64>` (the state of SHA-256 and its block, which
  the library keeps as `int`s); `i96` (the nonce), `i128` (GHASH's doubling of H); a struct of eight vectors and one of two.
- **75 forms** (an instruction with the kind of type it is of), **57 of them on a vector, `i96` or `i128`**: `add` (`<4 x i32>`), `and`/`sub`/`shl`/`lshr`/`xor`
  of `i128`, `shl`/`lshr`/`xor` of `<2 x i64>`, `bitcast` among the 16-byte types, `extractelement` (194) and `insertelement` with constant indices, 11 masks of
  `shufflevector` (21 of them the reversal of 16 bytes), `trunc`/`zext` of `<8 x i64>`, `<16 x i64>`, `<8 x i32>`, `zext i96 to i128`, `load`/`store` of every
  vector type (a `store volatile` of zeros wipes the key stream), `phi` of vectors, `insertvalue`/`extractvalue` of the two structs, calls with vectors as
  arguments and results, and the constants `<...>`, `zeroinitializer`, `undef`, `poison` and one integer too large for 64 bits
  (`257870231182273679343338569694386847745`, `0xC2000000000000000000000000000001`). The rest is the scalar code the backend already writes, and
  `load atomic`/`store atomic ... monotonic` of a byte (the cached answer).

**How it is chosen today, by LLVM, and what this task keeps.** At build time the driver (`compiler/driver.cho`) writes the file for the target when the
program calls one of the ten `hw_*`, `aes_*`, `ghash_*`, `gcm_*`, `sha256_*` builtins (feature bit 4): Darwin's for target 1, Linux on AArch64's for 2, x86-64's
for 0. For target 3 (no system, cancho-os) none is written: those builtins are refused there by `unsupported-on-target` ([`freestanding.md`](freestanding.md)
section 5), so a kernel hashes and encrypts in software with either backend. *(Corrected by [`freestanding.md`](freestanding.md) section 9: they are not
refused there any more, and the module carries `ciphers()` below, the two questions answering no, for either backend. That a kernel hashes and encrypts
in software is unchanged; before, a kernel that imported the library's hash or AES-GCM did not build at all.)* At run time the program asks once and keeps the answer
(`@cancho_hw_cache`, `@cancho_hw_sha_cache`): on Linux `getauxval(AT_HWCAP)` with `HWCAP_AES | HWCAP_PMULL` (bits 3 and 4) for AES-GCM and `HWCAP_SHA2`
(bit 6) for SHA-256; on macOS `sysctlbyname` of `hw.optional.arm.FEAT_AES`, `FEAT_PMULL`, `FEAT_SHA256`; on x86-64 `cpuid`. A processor without the
instructions takes the software paths, which are the library's own and the same code with either backend. **The native backend is given the same file and
asks the same question**, so it keeps that behaviour exactly: what changes is that a native build on a processor that answers yes now uses the instructions.

**Which machines answer yes** (from the processors' and the boards' documentation, not measured here: no AArch64 machine and no board is attached to this
one). Every Apple processor, and AArch64 servers and CI runners (Neoverse, Graviton, Ampere), have the Cryptographic Extension. The Raspberry Pis do not,
except the 5: the Cortex-A53 and A72 make the extension optional, and Broadcom's BCM2837 (Pi 3) and BCM2711 (Pi 4) leave it out (their
`/proc/cpuinfo` lists `fp asimd evtstrm crc32 cpuid`, with no `aes`, `pmull` or `sha2`), while the Pi 5's BCM2712 (Cortex-A76) has it. So Linux on a Pi 3 or 4
takes the software path with either backend, and the hardware path is for the Pi 5, a Mac, and AArch64 servers. cancho-os is not concerned either way: it
is built for target 3, where the module is never written (*corrected:* where `ciphers()` is written instead, [`freestanding.md`](freestanding.md) section 9). *(The task's statement that the Pi 4's A72 has the extension was checked against this and is
corrected here.)*

## 3. Two ways, and the one taken

**(a) The vectors of that file in the reader and the generator.** The reader already reads them (it round-trips every module, vectors included; only
`--backend native` refused them, by `h_strict`). The generator needs the 57 forms above. **(b) As N8 did for the switch between two stacks**
([`native-backend.md`](native-backend.md) 19.2): the functions written a second time, for the native backend only, as naked functions of assembly whose
instructions the encoder knows. Measured to choose:

| | (a) | (b) |
|---|---|---|
| what is written by hand | the lowering of 57 forms, and 12 instruction forms of the encoder (section 5) | the 21 functions again in assembly: clang's object of the file (`-O2`, every function kept) is **2,046 instructions of 56 mnemonics**; a hand-written one with loops would be several hundred lines |
| the text the backend reads | **the file LLVM reads** (D1: one text) | a second implementation of AES-GCM and SHA-256, which nothing but tests keeps equal to the first |
| what can be wrong without a test seeing it | a form lowered wrongly: the random differential and the known answers see it (section 8) | a path of the assembly the known answers do not reach |
| speed | every vector in its slot (as D5 had every value): a load or two and a store around each instruction | clang's, nearly |

N8 took (b) because the switch is 25 instructions with no source of its own in LLVM's text. Here the source exists, is 1,589 lines and is what LLVM
compiles; writing it twice is the thing D1 was decided against. **(a) is taken**, with vectors in memory first. If the time of a vector's load and store
turns out to be what is left, the next step is the one D5 led to for scalars: vectors in registers (section 9).

## 4. The design

**The reader.** `--backend native` reads with `h_strict` 0 for AArch64, so a vector is read wherever it is, and the line of each function's first vector is
kept (`func + 12`, as the round trip already did). x86-64's generator has no vectors, so it keeps the strict reading. A vector form the generator does not
lower is refused by the generator with its line (`a vector, which the native backend has no code for`), as before.

**The driver.** For the native backend on targets 1 and 2 the driver writes `runtime.crypto_text(target)`, the very file LLVM gets; on target 0 it still
writes `nativert.ciphers()`. Nothing else in a module changes, so a program that calls none of the builtins is the same object byte for byte.
*Corrected when built:* that last sentence was false. Every program built with `--std` sets the feature bit (the library's `std.gcm` and `std.crypto` call the
builtins, whether the program reaches them or not), and `prune.cho`, which leaves out the functions nothing reaches, keeps the support code whatever calls it.
LLVM then drops the cipher functions nobody calls; the native backend writes every function it is given (`native-gap.md` candidate 7). So the first build
changed 151 of the 152 objects for `linux-aarch64`, each by the 21 functions, about 20 KB of code nobody calls. The driver now gives the pruned module to
`nativert.settle`, which puts `nativert.ciphers()` back in place of the file when no function that is left calls one of the ten functions of the file the
builtins call; and the 151 are the bytes they were (section 10).

**Where a vector lives: its slot.** A value of a vector type has a slot of its size, aligned to its size up to 16 (`lllayout`), and nothing else: `regalloc.class_of`
gives no class to a vector, an `i96` or an `i128`, so none is ever in a register between two instructions. An instruction of the module on 16-byte values loads
them into `v16`, `v17` (and `v18` for SHA-256's three operands) with `ldr q`, works on them, and stores the result with `str q`; larger vectors are worked a
lane at a time through `x9`. A `phi`, a `load`/`store` of a larger vector, `insertvalue`/`extractvalue`, a `select` and a constant go through the paths that
already copy a value in parts as bytes (`a64frame.store_value` takes a constant vector as an array of its lanes).

**The aliasing of `v` and `d` (D2).** On AArch64 `d<n>` is the low half of `v<n>`, and the allocator gives `d` registers to `double` and `float` values. Writing
`q16` or `q17` changes `d16`, `d17`, which are the generator's own already (never a value's). `v18` is not: `d18` to `d31` are given to values that do not
live across a call. So a function that has a vector is allocated with another description of the processor, `regs.aarch64_vectors()`, whose registers the
generator works in are those of AArch64 and `d18`: the allocator then gives `d18` to no value of that function (it takes the generator's registers out of
every set, `regalloc.usable`), and the allocator's code is not changed. No vector is ever in `v8` to `v15`, whose upper halves a callee does not keep (AAPCS64
6.1.2), since no vector is in a register across anything.

**Calls.** AAPCS64 passes a vector of 16 bytes in the next of `v0`..`v7` (a short vector, 5.4.2), counted with the floating-point arguments, and returns it in
`v0`; a struct of up to eight such vectors is returned in `v0`.. as LLVM does (the struct of eight that `cancho_aes8` returns comes back in `q0`..`q7`). The
walk over the parts of a type (`a64call.walk`) does that for a vector part, with `ldr q`/`str q`; `a64call.registers` counts it as one floating-point
register, so `in_memory`, the stack the call takes and the allocator's count of the registers arguments arrive in (`regalloc.passed_in`, which stops
counting at a type of no class) stay right. Every call in the module is between its own functions, but the convention is AAPCS64's so that a test may call
them from code clang built.

**The lowering, form by form** (`compiler/native/a64vec.cho`):

| form | code |
|---|---|
| `xor`, `and`, `or` of 16 bytes (a vector or `i128`) | `eor`/`and`/`orr v16.16b, v16.16b, v17.16b` |
| `add`, `sub` of `<4 x i32>` (or another lane size) | `add`/`sub v16.4s` |
| `shl`, `lshr` of a vector by a constant the same in every lane | `shl`/`ushr v16.2d, v16.2d, #n` |
| `sub`, `shl`, `lshr` of `i128` (what `a64gen.wide` does not have) | two general registers: `subs`/`sbc`; `extr` and a shift |
| `bitcast` between 16-byte types | `ldr q`, `str q` |
| `trunc`, `zext` of a vector | a lane at a time, a load of the narrower size and a store of the result's |
| `zext i96 to i128`; `load i96` | eight bytes and four, and zeros above: no byte past the nonce is read |
| `extractelement`, `insertelement` at a constant index | a load or store of the lane in the slot |
| `shufflevector` with a constant mask | the bytes of 16 reversed: `rev64` and `ext #8`; any other mask a lane at a time (an `undef` lane left, a lane of a `zeroinitializer` operand zero) |
| `load`, `store` of 16 bytes | `ldr q`/`str q` through the pointer |
| `aese`, `aesmc`; `sha256h`, `sha256h2`, `sha256su0`, `sha256su1`; `bswap.v4i32` | the instruction, on `v16`.. |
| `pmull64(i64, i64)` | `fmov d16, x`; `fmov d17, x`; `pmull v16.1q, v16.1d, v17.1d` |
| the `i128` constant too large for a cell (`o_big`) | read from its text, written to the scratch bytes as two words |

Anything else of a vector (a compare, a `select` of vectors, a variable index, a mask that is not a constant, another intrinsic) is refused with its line.

**What does not change.** The passes (folding, dead code, the checks that cannot fail, `mem2reg`, inlining) already leave a type that is not a scalar
alone: folding works on integers of at most 64 bits, `mem2reg` promotes scalars, and the inliner copies no function with a vector (`inline.cho`: "no
vector"). So in a function with vectors the scalar values get registers and the clean-ups as anywhere else, and the vectors stay in their slots.

## 5. The encoder

Twelve forms, in a file of their own (`compiler/native/a64simd.cho`, the instructions of this task; `a64.cho` stays the general ones), each held to
clang's assembler as N2's are: `tests/native/a64_vectors.py` writes their vectors after the existing ones (whose lines it leaves as they were) and
`tests/native/a64_check.cho` checks every one:

`q_load_store` (`ldr`/`str q` at an index), `q_load_store_offset` (`ldur`/`stur q`, and the two that move the base), `aes` (`aese aesd aesmc aesimc`),
`sha3` (`sha256h sha256h2 sha256su1`), `sha2` (`sha256su0`), `pmull` (`pmull`, `pmull2`), `vector_logic` (`and bic orr orn eor` of `.16b`), `vector_add`
(`add`, `sub` of four lane sizes), `vector_shift` (`shl`, `ushr` of four lane sizes), `vector_rev` (`rev64 rev32 rev16`), `vector_ext`, `carry` (`adc sbc adcs sbcs`).

## 6. Constant time

The guarantee of [`native-backend.md`](native-backend.md) 23 is about functions marked with `value_barrier`. The cipher module has no mark, and the trace
test (`tests/native/ct_trace.cho`) is built for no system, where the module is never written: **the trace does not reach it, and this task does not
make it**. What holds instead: the AES, PMULL and SHA-256 instructions are table-free, and Arm lists them among those whose timing does not depend on
their data when `PSTATE.DIT` is set (FEAT_DIT; [`crypto-builtins.md`](crypto-builtins.md) section 6 is the library's account of it); the
lowering of section 4 adds no branch and no address that depends on a value (every vector form is straight-line code at fixed offsets of the frame,
and an index into a vector is a constant); so the branches and the addresses of the native code are those of the module's own `br`s and
`getelementptr`s, which depend on lengths and counters only, as LLVM's do. The test of section 8 counts the conditional branches of the native code of
the module's functions against the module's conditional `br`s and loops, so that a lowering that branched would be seen. *Measured:* 17 conditional
branches in the code, with registers and without, and 17 conditional `br`s in the module (`tests/commands/native_ciphers.sh` holds the three numbers).

## 7. Other targets

- **macOS on AArch64** (N15): the same lowering, and Darwin's file differs only in its question (`sysctlbyname`). Its objects are written and checked
  here as N15's are; nothing runs on a Mac from here, so it is built, not run.
- **No system** (cancho-os): unchanged, the module is never written there (section 2). Its `kernel8.img` is the same bytes. *(Since
  [`freestanding.md`](freestanding.md) section 9 a program for that target that calls the builtins gets `ciphers()`, with either backend.)*
- **x86-64**: there is a hardware file for it (`crypto_x86_64.ll`: AES-NI, `pclmulqdq`, the SHA extensions, `pshufb`, and `cpuid` as inline assembly), and this
  machine has all of them, so it is the one target where the gain could be measured without an emulator. It is **the next step, not this one**: it needs
  x86-64's own encodings (VEX-free SSE forms with their prefixes), an inline assembly the generator does not have (`cpuid` with four results), and
  `sha256rnds2`'s operand fixed in `xmm0`, which is a register of x86-64's allocation. The reader keeps refusing vectors for it, and `nativert.ciphers()` stays.
  *Corrected by section 13:* `xmm0` is not a register of x86-64's allocation: it and `xmm1` are the registers x86-64's generator works in, in every
  function ([`native-x64.md`](native-x64.md) section 14.2), so `sha256rnds2`'s operand clashes with no value. And the file has no `pshufb`: that is LLVM's
  instruction for its `shufflevector`s and `llvm.bswap.v4i32`, which the file writes.

## 8. What will say it worked

- **Known answers**: `tests/commands/crypto_builtins.sh` (FIPS 197, NIST's GCM case, 2,080 recorded cases and 1,226 tag comparisons) and
  `sha256_builtins.sh` (FIPS 180-4, 805 cases) built natively for `linux-aarch64` and run under `qemu-aarch64 -cpu max`, with registers, with
  `--no-registers`, and without inlining: the recorded answers, and `hw_aes_gcm()` and `hw_sha256()` answering 1.
- **TLS**: the TLS command tests built the same way, and `tls_prims_bench`'s checksum now the same as LLVM's (no 28 to take off).
- **Byte for byte, everything else**: the 152 programs of `tests/accept` and `examples`, natively for `linux-aarch64` and for `linux`, and the compiler's own
  object for each, before and after: the same `md5sum`. cancho-os's `kernel8.img` built natively: the same.
- **The encoder**: the new vectors of clang's assembler, every one; and each form broken in turn fails them.
- **A test of the lowering that runs in the gate** (stage `tests`, on x86-64, where nothing AArch64 runs): the native object of a module of the cipher
  file's forms is written again and compared with the code that was run under qemu, as `native_gen.sh` does for `tricky.ll`; mutants of `a64vec.cho` each
  fail it or the known answers.
- **The speed**: `scripts/measure-gap.sh --only tls`, before (section 1) and after.

## 9. Not done, by design

- **Vectors in registers.** A register class `v` in `regs.cho` (the description's sets of 64 bits have room: the `v` registers are the `d` registers' bits,
  and a value of a vector class would take the bit of its `d` register, so the aliasing is one set), given only from the registers a caller keeps (`v16`
  to `v31` less the generator's), since a callee keeps only the low half of `v8` to `v15`. Left until section 10 says whether the loads and stores are
  what is left. *Section 10 says they are*: the native code is 2.4 times clang's in instructions, and the operations about three times as long in qemu.
- **`alwaysinline`.** The native inliner copies no function with a vector, so the nine always-inlined functions are calls. Each is called once a block
  of 16 or 128 bytes, or once a call of the builtin, so the call is a small part. *Counted:* 30 calls in the file, 13 of them `gh_reduce`'s (once a GHASH
  multiplication or aggregate of up to eight blocks), 2 of `aes8` (once 128 bytes of counter mode), 2 of `sha256_rounds` (once 64 bytes); the exception is
  `ghash_powers`, of section 10.
- **x86-64** (section 7). *Done since:* section 13.

---

## 10. What was measured

On the machine of section 1, with the compiler of the code commit built by `scripts/build-standalone.sh` (`/tmp/cancho-hw1`). Everything AArch64 ran under
`qemu-aarch64` 8.2.2 user mode (`-cpu max`, which has the Cryptographic Extension); nothing ran on an AArch64 machine or a board.

**The speed.** `scripts/measure-gap.sh --cancho /tmp/cancho-hw1/cancho --only tls --rounds 3 --work /tmp/hw/mg1` (2026-11-30, from 10:11 UTC), against
section 1's run of the commit before:

| operation | LLVM | native, before | native, after | native / LLVM, before → after |
|---|---|---|---|---|
| AES-128-GCM seal, 64 B / 1 KiB / 16 KiB | 1.08 / 7.06 / 105 µs | 36.5 / 369 / 6,625 µs | 3.27 / 21.1 / 324 µs | 32.9 / 51.7 / 60.6 → **3.03 / 2.99 / 3.07** |
| AES-128-GCM open, the same | 1.08 / 7.23 / 110 µs | 36.7 / 369 / 5,766 µs | 3.31 / 22.0 / 326 µs | 31.8 / 48.4 / 54.2 → **3.07 / 3.05 / 2.96** |
| `aes128gcm_prepare` | 10.7 µs | 21.9 µs | 36.0 µs | 2.05 → **3.36** (slower: below) |
| SHA-256, 64 B / 1 KiB / 16 KiB | 2.41 / 17.1 / 247 µs | 26.2 / 198 / 2,922 µs | 5.71 / 26.2 / 339 µs | 10.6 / 11.7 / 11.8 → **2.37 / 1.53 / 1.37** |
| HMAC-SHA-256, the same | 6.85 / 21.5 / 260 µs | 64.5 / 235 / 2,938 µs | 13.8 / 33.3 / 342 µs | 9.7 / 10.8 / 11.3 → **2.01 / 1.55 / 1.31** |
| HKDF over SHA-256 (extract, expand a label, a prepared label) | 5.81 / 6.47 / 3.33 µs | 53.2 / 56.3 / 28.7 µs | 12.7 / 14.8 / 9.00 µs | 9.0 / 8.8 / 8.5 → **2.19 / 2.28 / 2.71** |
| **the 16, geometric mean** | | | | **16.1 → 2.32** (least 1.31, most 3.36) |
| ECDSA signing (3 operations; its HMAC-SHA-256 now the instructions too) | | | | 9.69 → 9.26 |
| the 16 in software both ways (unchanged code; the spread of two days) | | | | 8.20 → 8.61 |

The checksum of the bench's answers is now LLVM's exactly (3,697,382,124 for four calls of each operation; the 28 of the hardware table are in both).
The bench is 508,792 bytes natively (466,374 of code), 20,528 more than before: the 21 functions. `measure-gap.sh` now compares each build's checksum less
its own hardware table's, so it holds for x86-64, where the native build still has none.

Under the emulator the ratio left is about three for AES-GCM and well under two for long hashes; that is the cost of every vector in memory (section 4),
a load or two and a store around each instruction: the native code of the file is **4,861 instructions with registers, 7,056 without, against clang's
2,046** (`-O2`, the same 21 functions). Section 1 says why an AArch64 machine would show it differently: there the cipher instructions are one cycle where
qemu spends tens of host instructions, so the loads and stores weigh more and the ratio is likely higher; and the software paths weigh more too, so the
gain over section 1 is likely larger. Neither was measured. `aes128gcm_prepare` is the one row that is slower than the native build's software path
(36.0 against 21.9 µs): it computes eight powers of H, each four `pmull`s and a reduction that is a call (`gh_reduce`, always-inlined by LLVM, a call here,
section 9) with its operands in memory, against the software path's table, which the library builds lazily. It is paid once a key.

**The answers** (each run under `qemu-aarch64 -cpu max`, the programs built by `--backend native --host linux-aarch64`):

| what | result |
|---|---|
| `tests/commands/crypto_builtins.sh` (FIPS 197 C.1 and C.3, NIST GCM case 2, 2,080 recorded cases, 1,226 tag comparisons, 20 wrong lengths, counters or round counts that must trap) and `sha256_builtins.sh` (FIPS 180-4, 805 cases, 11 wrong lengths that must trap and 4 right ones), built natively by a wrapper of the compiler that runs each program it builds under qemu | **pass**, with registers, with `--no-registers` and with `--inline 0`; `hw_aes_gcm()` and `hw_sha256()` answer 1 |
| the TLS command tests, the same way: `tls`, `tls_auth`, `tls_client_auth`, `tls_echo`, `tls_echo_fixed`, `tls_fuzz`, `tls_pool`, `tls_server` | **pass** (each against its recorded output) |
| random modules of the file's forms (`GEN=vector tests/native/regalloc_random.sh`, `tests/native/vector_random.py`): 120 of 20 functions each (seeds 1 to 60 at the code before section 11, 101 to 160 after), each built by clang `-O0` and by the generator with registers, without, with the clean-ups (`CLEAN=1`) and through the inliner (`INLINE=`), run on three inputs | **all the same** (60 lines printed each, five builds) |
| the code of the file written again (`tests/commands/native_ciphers.sh`, stage `tests` of the gate): with registers, without, and Darwin's file the same code but for its two questions | the same words as the code that ran |
| `tests/commands/gcm.cho`, `aead.cho`, `kdf.cho` (the ciphers' command tests of stage `native`, `tests/native/commands.txt`), every program they build made natively for `linux-aarch64` and run under qemu | **pass** |

**The mutants** (`scripts/native_ciphers_mutants.py`, 23 lines changed one at a time): the six of the encoder (an opcode, `pmull2`'s bit, `ushr`'s
amount, `ext`'s index, `ldr q`'s bit, `sbc`'s bit) each fail clang's words; fifteen of the seventeen of the lowering fail the random modules (5 or 6 seeds of
6 each: the reversal's `ext #8`, `xor` as `orr`, `sub` as `add`, the shifts of 128 bits by `extr` and by an arithmetic shift, `sbc` as `adc`, the halves of
the constant of 128 bits, the lane of an `extractelement` and of an `insertelement`, the lane size of a `zext`, `sha256h2` as `sha256h`, `pmull` of one
operand twice, a shuffle's lanes of `b` from `a`, a vector argument in the wrong register, a shift by a lane's amount not read). **Two survive, and both are
equivalent in what they print**: the high part of an `i96` loaded as eight bytes instead of four (the `zext` reads four of them, so only a nonce at the very
end of a page could tell, by a fault), and a `bitcast` given its operand's place when the operand has other uses (a `bitcast` writes nothing, so that
is sound as long as the operand is no `phi`; rule 1 keeps one use, as for `insertvalue`). A unit test of `native_regalloc` holds `d18` out of a function with
a vector (thirty-one doubles live at once take it with AArch64's own description, and do not with `regs.aarch64_vectors()`), which no random module can.

**Everything else is the same bytes** (`md5sum`, built from the same sources by the compiler of `cc3c002` and by this one): the objects of the 152 programs of
`tests/accept` and `examples` for `linux-aarch64` and for `linux` (150 of each; `aliasing_in_a_slice_of_references` and `audio_hello` are refused by the
front end, by both compilers), but one:
`tests/accept/sha256.cho` for `linux-aarch64`, which hashes and now has the instructions. The compiler's own object (the tree of `cc3c002`, so that the
sources are the same) for both machines, with registers and without. cancho-os (`3fb9d6e`, its `main`) built natively by its `build.sh` with each compiler:
`kernel8.img` `e78c5934...` and `kernel-virt.elf` `913d2f84...` both times; its programs are built for no system, where the file is never written.

The encoder's 1,800 new vectors (150 of each form; `a64_vectors.py` now passes `-march=armv8-a+aes+sha2`) are all its words, and the 6,144 vectors before
them are the same lines. The gate: section 12.

## 11. A `bitcast` in place

The first build copied every `bitcast` between 16-byte values (`ldr q`, `str q`): 215 of the file's instructions are `bitcast`s, two of every round of AES.
`share.cho`'s rule 1 (a chain, [`native-backend.md`](native-backend.md) 18.2) gives `%b = insertvalue %a, ...` the place of `%a` when `%a` has no other use;
the same reasoning holds for `%b = bitcast %a` between two values of sixteen bytes that live in memory (vectors and `i128`): `%a` is never read after `%b`,
and the bytes are the same. So rule 1 takes those too, and `a64vec.convert` writes nothing when the two places are one. The file's code went from 5,239 to
4,861 instructions with registers (`--no-registers` runs no sharing, and is unchanged); in one run each, on a loaded machine, AES-GCM of 16 KiB from about
396 to 320 µs. It changes nothing else: no other module has a vector, and an `i128` is `bitcast` nowhere else.

## 12. The gate

With the stamped compiler of the code commit, on this machine (x86-64): `scripts/gate.sh --only native` **passes** (5 min 32 s: the fixtures, the 28
`cancho test` runs and the 30 command tests, built by the native backend for x86-64, which this task leaves as it was). `scripts/gate.sh --skip native --jobs 3
--keep-going` (53 min) passed stages `fmt`, `files`, `links`, `seed`, `walk` and 183 of the 188 tests of stage `tests`; of the five that failed, four fail in this
container at `cc3c002` too (`cli_origin` and `cli_vcs_lock`: no origin for git; `conn_peer_sock`: no IPv6; `http_server`'s held connection, run again alone with
the compiler of `cc3c002`: the same failure), and the fifth was this task's: `duplication` found `a64vec.place` the same body as `a64gen.result_place`, which
now calls it. At the commit with that change (`6e98e67`, its stamped compiler): stages `fmt`, `files`, `links`, `reject` and `native` **pass**; so do
`duplication`, `bootstrap`, the fifteen `native_*`, `ct_trace` and `freestanding` command tests and the sixteen `native_*` runs of `tests/cancho-tests.txt`;
the 300 objects, the compiler's four and cancho-os's two images are again the bytes of section 10 (only `sha256.cho` for `linux-aarch64` differs), and the
two known-answer scripts pass natively under qemu. The rest of stage `tests` was not run again: the change is one function's body moved to another file.

---

## 13. x86-64

The second half of section 7's next step: `compiler/runtime/crypto_x86_64.ll` given to the native backend for Linux on x86-64 as it is given to LLVM, the
same way (D1: one text). Written before the code, with the numbers it starts from; section 14 is what was measured of the code.

### 13.1 Where it starts

`scripts/measure-gap.sh --cancho /tmp/cancho-x64c0/cancho --machine x86-64 --only tls --rounds 3 --work /tmp/x64c/mg0` (the compiler of `18388a7`, built by
`scripts/build-standalone.sh`; 2026-11-30 from 15:40 UTC; Linux on x86-64, 4 cores of an Intel Xeon at 2.3 GHz with `aes`, `pclmulqdq`, `sha_ni`,
`ssse3` and `sse4_1`, clang 18.1.3), every program run natively, the median of three rounds. The native build answers `hw_aes_gcm()` and `hw_sha256()`
with "no" (it is given `nativert.ciphers()`), so its rows are the library's software paths against LLVM's instructions:

| operation | LLVM | native | native / LLVM |
|---|---|---|---|
| AES-128-GCM seal, 64 B / 1 KiB / 16 KiB | 50 / 197 / 2,792 ns | 9,887 / 93,750 / 1,390,625 ns | 198 / 476 / **498** |
| AES-128-GCM open, the same | 45 / 201 / 2,784 ns | 9,765 / 96,191 / 1,406,250 ns | 217 / 479 / **505** |
| `aes128gcm_prepare` | 1,506 ns | 5,203 ns | 3.45 |
| SHA-256, 64 B / 1 KiB / 16 KiB | 115 / 629 / 8,926 ns | 4,714 / 37,475 / 580,078 ns | 41.0 / 59.6 / **65.0** |
| HMAC-SHA-256, the same | 289 / 814 / 9,185 ns | 12,512 / 46,264 / 587,890 ns | 43.3 / 56.8 / 64.0 |
| HKDF over SHA-256 (extract, expand a label, a prepared label) | 290 / 304 / 173 ns | 10,772 / 11,260 / 5,752 ns | 37.1 / 37.0 / 33.3 |
| **the 16, geometric mean** | | | **86.4** (least 3.45, most 505) |
| for comparison, the 16 that are software both ways | | | 11.3 (8.2 ChaCha20-Poly1305 to 17.6 SHA-384) |

[`native-x64.md`](native-x64.md) 14.4 had 106 for the 16 on another day. On real hardware the gap is far wider than section 1's under qemu (86 against
16), as section 1 foresaw: an AES round is a few cycles here, not tens of emulated instructions, so LLVM's build is a hundred times quicker than software.

### 13.2 What the file is

The same 21 functions as AArch64's (section 2), with x86-64's instructions: `llvm.x86.aesni.aesenc` (9 calls), `aesenclast` (9), `llvm.x86.pclmulqdq`
(96, its third operand a constant of eight bits: 0, 1, 16, 17), `llvm.x86.sha256rnds2` (32), `sha256msg1`, `sha256msg2` (12 each), `llvm.bswap.v4i32` (20),
and the question asked with `cpuid` as inline assembly of four results, `call { i32, i32, i32, i32 } asm sideeffect "cpuid",
"={ax},={bx},={cx},={dx},{ax},{cx}"(i32 leaf, i32 0)` (4 calls: leaf 1 for AES-NI, PCLMULQDQ and SSSE3, leaves 0, 1 and 7 for SHA). The other forms are
section 2's, fewer: no `aese`/`aesmc` pairs (an AES round is one instruction), no `extractelement` before a carry-less product (`pclmulqdq` takes whole
registers and says which halves), and `shufflevector`s of SHA-256's own: 46 of `<4 x i32>`, `<2, 3, 0, 0>` of one operand (the second pair of round
constants for `sha256rnds2`) and `<1, 2, 3, 4>` of two (the message schedule), and in `gh_reduce` four of `<2 x i64>` with a zero (`<2, 0>`, `<1, 2>`).
Like AArch64's, the file has 17 conditional `br`s, which depend on lengths and counters only.

### 13.3 The design

Section 4's, with x86-64's registers and encodings:

- **The driver** writes `runtime.crypto_text(0)` for the native backend too, and `settled` gives the pruned module to `nativert.settle` for every hosted
  target, so a program that reaches none of the ten functions gets `nativert.ciphers()` back, as on AArch64 (section 4's correction): its object is the
  bytes it was. **The reader** reads vectors for every target (`llback.through` no longer asks x86-64's reading to be strict); x86-64's generator refuses
  any vector form it does not lower with its line, as AArch64's does.
- **A vector lives in its slot** and is worked in `xmm0`, `xmm1`, `xmm2`, loaded and stored with `movdqu`, which asks no alignment of the address (the
  slots are aligned to sixteen, but a load of the module through a pointer is not). `xmm0` and `xmm1` are the generator's in every function already
  (`regs.cho`: neither is ever given to a value), so **`sha256rnds2`'s third operand, fixed in `xmm0`, is a register no value is in**: section 7's clash is
  not there. `sha256rnds2 a, b, k` is `xmm0` = k, `xmm1` = a, `xmm2` = b, `sha256rnds2 xmm1, xmm2`, the result `xmm1`. `xmm2` is taken out of what the
  allocator may give in a function that has a vector, with another description of the processor, `regs.x86_64_vectors()` (x86-64's, and `xmm2` and
  `xmm3` the generator's: `xmm3` is where a value of sixteen bytes is joined, 13.4), as `regs.aarch64_vectors()` keeps `d18` on AArch64. Its arguments are
  where x86-64's are (`regs.argument`). No vector is in a register across anything, so no vector is in a register a call may change.
- **The integers of 128 bits** are worked in general registers the generator owns: `sub` is `sub` and `sbb` (`rax:rdx` less `rcx:r8`); `shl` by less than 64
  is `shld` and `shl`, `lshr` `shrd` and `shr`, by 64 or more one move and a shift; `and`, `or`, `xor` are `pand`, `por`, `pxor` in `xmm0`. `zext i96`
  and `load i96` read eight bytes and four, never past the nonce.
- **Calls** (System V AMD64 ABI 3.2.3: a vector of sixteen bytes is of class SSE): a vector argument takes the next of `xmm0` to `xmm7`, counted with the
  floating-point ones (`x64call.registers`, `vector_part`); a vector result is in `xmm0`, a struct of two in `xmm0` and `xmm1`; a struct of more is
  written where the hidden first argument says, as x86-64's generator already does for a result of more than two floating-point registers (`cancho_aes8`'s
  eight). LLVM returns up to four vectors in `xmm0` to `xmm3`; the file returns two or eight, and every call of the file is between its own functions, so
  the difference for three or four is refused nowhere and met nowhere. **The entry** of a function with a vector stores every parameter to its slot
  before any is loaded into a register (`x64fn.vector_entry`): the allocator knows where a parameter arrives only up to the first vector
  (`regalloc.passed_in` stops at a type of no class), so a parameter moved straight into its register could write one a later parameter still arrives in.
- **`cpuid`** (`x64gen.cpuid`) puts the leaf in `eax` and `ecx`, and its four answers at the result's place, `{ i32, i32, i32, i32 }`. It writes `rbx`,
  which a callee keeps and the allocator gives; `rbx` is kept in `r10` around it (`r10` is never a value's).

| form | code |
|---|---|
| `xor`, `and`, `or` of 16 bytes (a vector or `i128`) | `pxor`, `pand`, `por xmm0, xmm1` |
| `add`, `sub` of a vector of 8, 16, 32 or 64-bit lanes | `padd`/`psub` `b`, `w`, `d`, `q` |
| `shl`, `lshr` of lanes of 16, 32, 64 bits by a constant the same in every lane | `psll`/`psrl` `w`, `d`, `q` by the immediate (lanes of 8 bits have no such instruction, and the file none: refused) |
| `sub`, `shl`, `lshr` of `i128` | `sub`/`sbb`; `shld`/`shrd` and a shift |
| `bitcast` between 16-byte types | `movdqu` in, `movdqu` out |
| `trunc`, `zext` of a vector | a lane at a time |
| `extractelement` at a constant index | a load of the lane |
| `insertelement`, a `shufflevector` of sixteen bytes | the two words of the result in `rax` and `rdx`, a lane at a time, joined (13.4) |
| `shufflevector` `<a, b, c, d>` of one `<4 x i32>`; `<k, k+1, k+2, k+3>` of two; `<2, 0>`, `<1, 2>` of a `<2 x i64>` and a zero | `pshufd`; `palignr` by `4k`; `pslldq`, `psrldq` by 8 |
| the bytes of sixteen reversed; `bswap.v4i32` | each word `bswap`ped in a general register (and turned by 32 bits for the lanes), joined (13.4) |
| `load`, `store` of 16 bytes | `movdqu` through the pointer |
| `aesenc`, `aesenclast`, `pclmulqdq` (its immediate), `sha256msg1`, `sha256msg2`, `sha256rnds2` | the instruction on `xmm0`, `xmm1` (`xmm2` and `xmm0` for `sha256rnds2`) |
| a constant of sixteen bytes (a vector of numbers, an `i128`, the one too large for a cell) | its two words made in `rax`, joined in the register (13.4) |
| a copy of a value that holds vectors (a `phi`, an `extractvalue` or `insertvalue` of a struct of vectors, a result written where the hidden argument says) | sixteen bytes at a time with `movdqu` (`x64frame.copy_wide`) |

No `pshufb`: its mask would be a constant of sixteen bytes in memory, which the generator has no place for; the two shuffles LLVM writes it for are
`bswap`s in general registers instead.

### 13.4 Every sixteen bytes one store

A load of sixteen bytes that follows stores of fewer to the same bytes cannot take its value from the stores still in the processor's store buffer
(Intel's optimization manual, "store forwarding": a load is forwarded from one store that covers it); it waits until they have reached the cache, a dozen
cycles or more. With every vector in its slot, a vector written a lane or a word at a time and then read whole is that every time. So every value of
sixteen bytes the lowering writes is one `movdqu` store: what is made of lanes or words (an `insertelement`, a shuffle of lanes, the reversal, a
constant, the halves of an `i128`) is put together in general registers a word at a time (`x64vec.word_of`: a lane loaded, shifted into place, `or`ed),
the two words moved to `xmm0` and `xmm3` with `movq` and joined with `punpcklqdq` (`x64vec.build`); and a copy of a value that holds vectors moves sixteen
bytes at a time. A load of eight bytes of a store of sixteen is forwarded, so reading a word or a lane of a vector needs nothing.

### 13.5 The encoder

Nine forms in a file of their own, `compiler/native/x64simd.cho` (`x64.cho`'s `put`, `regs` and `memory` are public now, and write them), each the legacy SSE
encoding with no VEX prefix: the mandatory prefix (`66`, `f3`, or none for the SHA instructions) before REX, then `0f`, then `38` or `3a` for the
three-byte opcodes:

`vector_move` (`movdqu` load and store), `vector_rr` (`pand pandn por pxor`, `padd`/`psub` of four lane sizes, `movdqa`, `punpcklqdq`), `vector_shift`
(`psll`/`psrl` of `w`, `d`, `q` and `pslldq`/`psrldq`), `crypto` (`aesenc aesenclast aesdec aesdeclast aesimc sha256rnds2 sha256msg1 sha256msg2`), `clmul`
(`pclmulqdq`), `vector_imm` (`pshufd`, `palignr`), `bswap` (32 and 64 bits), `double_shift` (`shld`, `shrd` by an immediate) and `cpuid`. Each is held to
LLVM's assembler as the 45 before them are: `tests/native/x64_vectors.py` writes 150 vectors a form (one for `cpuid`) after the existing ones, whose lines
it leaves as they were, `tests/native/x64_check.cho` checks every one (`tests/commands/native_x64.sh`), and `native_x64` holds each form's edges.

### 13.6 Constant time

As section 6: the AES-NI and `pclmulqdq` instructions are table-free and their time does not depend on their data (Intel lists them among the instructions
with data-operand-independent timing); `sha256rnds2`, `sha256msg1` and `sha256msg2` are table-free too. The lowering adds no branch and no address that
depends on a value: every vector form is straight-line code at fixed offsets of the frame (`cmov`, `setcc` and the word-by-word joining of 13.4 are no
branches), so the conditional jumps of the native code are the file's 17 `br`s. `tests/commands/native_ciphers.sh` counts them in a disassembly of the
code (`llvm-objdump` or `objdump`, where there is one) with registers and without, against the 17 of the file, as it counts AArch64's.

### 13.7 What will say it worked

- **Known answers**: `tests/commands/crypto_builtins.sh` and `sha256_builtins.sh` built natively for Linux on x86-64 and run on this machine, with registers,
  with `--no-registers` and with `--inline 0`: the recorded answers, and `hw_aes_gcm()` and `hw_sha256()` answering 1 (the scripts require it of a
  processor that has the instructions). **TLS**: the eight TLS command tests the same three ways, and `tls_prims_bench`'s checksum LLVM's.
- **Random modules**: `tests/native/vector_random.py` writes x86-64's intrinsics with `VECTOR_ARCH=x86_64` (its AArch64 modules are the same bytes as before
  for every seed), and `tests/native/x64_random.sh` builds them by clang `-O0` and by the generator with registers and without, and through the inliner
  (`INLINE=`), and runs them natively.
- **The code that ran written again**: `tests/commands/native_ciphers.sh` keeps the objects x86-64's generator writes for the file, with registers and without
  (`tests/native/gen/ciphers-x64.o.hex`, `ciphers-x64-no-registers.o.hex`), checks that the drivers' objects hold `aesenc` and `sha256rnds2`, and that
  a byte-lane shift is refused with its line.
- **Mutants** (`scripts/native_ciphers_mutants.py`, the X mutants): the encoder's against its vectors, the lowering's against six random modules, `cpuid`'s
  against the known answers.
- **Byte for byte, everything else**: the 150 programs of `tests/accept` and `examples` for `linux` and `linux-aarch64`, and the compiler's own object for both
  machines with registers and without, from the same sources by the compiler of `18388a7` and by this one.
- **The speed**: `scripts/measure-gap.sh --machine x86-64 --only tls`, before (13.1) and after.

## 14. What was measured on x86-64

On the machine of 13.1, with the compiler of the code commit built by `scripts/build-standalone.sh` (`/tmp/cancho-x64c1`, then `/tmp/cancho-x64c2` at
the same sources once two test lists were mended), every program run natively.

**The speed.** `scripts/measure-gap.sh --cancho /tmp/cancho-x64c1/cancho --machine x86-64 --only tls --rounds 3 --work /tmp/x64c/mg1` (2026-11-30, from 16:31
UTC), against 13.1's run of the commit before:

| operation | LLVM | native, before | native, after | native / LLVM, before → after |
|---|---|---|---|---|
| AES-128-GCM seal, 64 B / 1 KiB / 16 KiB | 49 / 195 / 2,738 ns | 9,887 / 93,750 / 1,390,625 ns | 372 / 1,480 / 20,507 ns | 198 / 476 / 498 → **7.59 / 7.59 / 7.49** |
| AES-128-GCM open, the same | 43 / 195 / 2,700 ns | 9,765 / 96,191 / 1,406,250 ns | 373 / 1,529 / 21,118 ns | 217 / 479 / 505 → **8.67 / 7.84 / 7.82** |
| `aes128gcm_prepare` | 1,537 ns | 5,203 ns | 7,965 ns | 3.45 → **5.18** (slower, as on AArch64: section 10) |
| SHA-256, 64 B / 1 KiB / 16 KiB | 112 / 610 / 8,834 ns | 4,714 / 37,475 / 580,078 ns | 713 / 2,311 / 28,137 ns | 41.0 / 59.6 / 65.0 → **6.37 / 3.79 / 3.19** |
| HMAC-SHA-256, the same | 274 / 776 / 8,850 ns | 12,512 / 46,264 / 587,890 ns | 1,724 / 3,356 / 28,930 ns | 43.3 / 56.8 / 64.0 → **6.29 / 4.32 / 3.27** |
| HKDF over SHA-256 (extract, expand a label, a prepared label) | 275 / 304 / 174 ns | 10,772 / 11,260 / 5,752 ns | 1,819 / 2,220 / 1,358 ns | 37.1 / 37.0 / 33.3 → **6.61 / 7.30 / 7.80** |
| **the 16, geometric mean** | | | | **86.4 → 6.03** (least 3.19, most 8.67) |
| ECDSA signing (3 operations; its HMAC-SHA-256 now the instructions too) | | | | 11.83 → 11.37 |
| the 16 in software both ways (unchanged code; the spread of two runs) | | | | 11.34 → 11.02 |

The checksum of the bench's answers is LLVM's exactly (3,697,382,124, the hardware table's 28 in both builds now). The bench is 647,912 bytes natively
(603,368 of code), 33,288 more than before: the 21 functions. Without 13.4 (every vector write one store), on a build of the code before that change, AES-GCM
of 16 KiB took about 57 µs (20 times LLVM's) and SHA-256 of 16 KiB 95 µs (11 times): a vector written a lane or a word at a time and read whole stalled each
time, which is what 13.4 found and changed (one run each of the bench, `tls_prims_bench 300 3`, not `measure-gap.sh`).

What is left is the cost of every vector in its slot (section 9): the native code of the file is **5,589 instructions with registers, 6,391 without, against
clang's 2,956** (`-O2`, every function kept), and on a real processor an AES round that is a load, the instruction and a store, with the round's value
reaching the next through memory, is several times the instruction's few cycles. Section 9's next step, vectors in registers, is where the rest is.

**The answers**:

| what | result |
|---|---|
| `tests/commands/crypto_builtins.sh` and `sha256_builtins.sh` (section 10's cases), every program built by `--backend native` for Linux on x86-64 (a wrapper of the compiler, as stage `native` of the gate makes) and run here | **pass**, with registers, with `--no-registers` and with `--inline 0`; `hw_aes_gcm()` answers 1 and `hw_sha256()` what `/proc/cpuinfo` says (1); the drivers' objects hold `aesenc` and `sha256rnds2` |
| the TLS command tests, the same three ways: `tls`, `tls_auth`, `tls_client_auth`, `tls_echo`, `tls_echo_fixed`, `tls_fuzz`, `tls_pool`, `tls_server` | **pass** (each against its recorded output) |
| random modules for x86-64 (`GEN=vector tests/native/x64_random.sh`, `VECTOR_ARCH=x86_64 tests/native/vector_random.py`): 120 of 20 functions each (seeds 1 to 120), each built by clang `-O0` and by the generator with registers, without, and through the inliner (`INLINE=`) with registers, run natively on three inputs; then 40 more (1 to 40) once the file's own masks were added to the generator | **all the same** (60 lines printed each, five builds) |
| `tests/native/gen/cpuid.ll` (values in `rbx` across calls of functions that ask `cpuid`), with registers and without | prints what clang's build prints on this processor |
| `tests/commands/native_ciphers.sh` (stage `tests`) | the objects of the file written again, with registers and without; 17 conditional jumps in each, for the file's 17 `br`s; the refusals |
| the gate's stage `native` (13.7, section 15) | **passes**: the fixtures, the 28 `cancho test` runs and the 30 command tests (`gcm`, `aead`, `kdf` among them) built natively with the ciphers in |

**The mutants** (`scripts/native_ciphers_mutants.py CANCHO WORK X`, 36 lines changed one at a time): the ten of the encoder (`movdqu`'s, `aesenc`'s and
`palignr`'s opcodes, `punpcklqdq` as `punpckhqdq`, a shift's `/digit`, a prefix on the SHA instructions, `pclmulqdq`'s and `pshufd`'s and `shld`'s operands
swapped, `bswap`'s REX.W as REX.R) each fail LLVM's bytes; of the twenty-four of the lowering, twenty-one fail the random modules and three survive
them (below); of the two of `cpuid`, `rbx` not kept fails `cpuid.ll` and the answers put in the wrong place fail the known answers. The first run had
three more survivors, each now killed, which is what changed the tests: `palignr` by the wrong amount and `pslldq` as `psrldq` (the random masks seldom
ran on from one operand into the next or put a zero beside a lane: the generator now writes the file's masks and their neighbours too), and `rbx` not
kept (the known answers' callers kept nothing in `rbx` across the question: `cpuid.ll` was written for it). **Survivors**: an `i96` loaded as eight bytes
instead of four is equivalent in what it prints, as on AArch64 (section 10); `xmm2` and `xmm3` given to values is not seen by modules that have no
floating-point values (none of the file's or the random ones do), and `native_regalloc`'s unit test of 13.3's description fails with it (run by hand); and the
parameters of a function with a vector moved into their registers before all are stored (`x64fn.vector_entry` bypassed) is equivalent with this
allocator, which gives floating-point registers from `xmm15` down, so the first parameters never take a register a later one arrives in
(a module of seven doubles after a vector, tried by hand, prints the same either way): `vector_entry` is kept so that this holds
whatever order the allocator takes.

**Everything else is the same bytes** (`md5sum`, built by the compiler of `18388a7` and by this one): the native objects of the 150 programs of `tests/accept`
and `examples` for `linux` and for `linux-aarch64` (148 of each: `aliasing_in_a_slice_of_references` and `audio_hello` are refused by the front end, by both compilers), but one: `tests/accept/sha256.cho`
for `linux`, which hashes and now has the instructions. The compiler's own object (the tree of `18388a7`) for both machines, with registers and without.
The encoder's 1,201 new vectors (150 a form, one for `cpuid`) are all its bytes, and the 10,630 before them are the same lines.

So 33 of the 36 are killed by the script's judges at the last code commit (`/tmp/x64c/mut3`, the stamped compiler of that commit), one more by a unit test,
and two are equivalent.

## 15. The gate on x86-64's change

With the stamped compiler of the code commit (`/tmp/cancho-x64c3`, at the commit of section 14, whose compiler sources are the code commit's): `scripts/gate.sh
--only native` **passes** (4 min 16 s). `scripts/gate.sh --skip native --jobs 3 --keep-going` (38 min) passed stages `fmt`, `files`, `links`, `seed`, `walk`
and 185 of the 188 tests of stage `tests`; the three that failed fail in this container at `18388a7` too (`cli_origin` and `cli_vcs_lock`: no origin for
git; `conn_peer_sock`: no IPv6); stage `reject`, which that run does not reach after a failed stage, passes alone. An earlier run, at the first code commit,
found three of this task's own: `native_x64`'s new test still refused the operation `punpcklqdq` had since taken (built by LLVM it had passed only before that
form was added; built natively stage `native` ran it), `native_x64reg`'s list of files lacked `llvector.cho`, and `duplication` found `x64simd.digit` the same
body as `x64.digit` and `x64vec.base_of` as `x64gen.base_of`: the first two tests were mended, `digit` is `x64.cho`'s and `base_of` `x64frame.cho`'s now, and
the code they write is the same bytes (`native_ciphers.sh`'s kept objects). `native_elf`'s check that x86-64's module had no vectors says now that it asks
the processor as LLVM's does.

