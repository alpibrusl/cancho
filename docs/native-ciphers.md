# The hardware ciphers through the native backend

> **Status: designed** (the first task after epic #840, its candidate 1 of [`native-gap.md`](native-gap.md) section 5;
> [`native-backend.md`](native-backend.md) section 26 points here). Sections 1 to 9 are the design, written before the code, with the numbers it starts
> from; what was measured of the code is added below them when it is there. Every number was produced on linux-x86_64 (4 cores of an Intel Xeon at
> 2.1 GHz, clang 18.1.3, `qemu-aarch64` 8.2.2) at the commit that adds the section it is in, by the command next to it.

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
section 5), so a kernel hashes and encrypts in software with either backend. At run time the program asks once and keeps the answer
(`@cancho_hw_cache`, `@cancho_hw_sha_cache`): on Linux `getauxval(AT_HWCAP)` with `HWCAP_AES | HWCAP_PMULL` (bits 3 and 4) for AES-GCM and `HWCAP_SHA2`
(bit 6) for SHA-256; on macOS `sysctlbyname` of `hw.optional.arm.FEAT_AES`, `FEAT_PMULL`, `FEAT_SHA256`; on x86-64 `cpuid`. A processor without the
instructions takes the software paths, which are the library's own and the same code with either backend. **The native backend is given the same file and
asks the same question**, so it keeps that behaviour exactly: what changes is that a native build on a processor that answers yes now uses the instructions.

**Which machines answer yes** (from the processors' and the boards' documentation, not measured here: no AArch64 machine and no board is attached to this
one). Every Apple processor, and AArch64 servers and CI runners (Neoverse, Graviton, Ampere), have the Cryptographic Extension. The Raspberry Pis do not,
except the 5: the Cortex-A53 and A72 make the extension optional, and Broadcom's BCM2837 (Pi 3) and BCM2711 (Pi 4) leave it out (their
`/proc/cpuinfo` lists `fp asimd evtstrm crc32 cpuid`, with no `aes`, `pmull` or `sha2`), while the Pi 5's BCM2712 (Cortex-A76) has it. So Linux on a Pi 3 or 4
takes the software path with either backend, and the hardware path is for the Pi 5, a Mac, and AArch64 servers. cancho-os is not concerned either way: it
is built for target 3, where the module is never written. *(The task's statement that the Pi 4's A72 has the extension was checked against this and is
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
the module's functions against the module's conditional `br`s and loops, so that a lowering that branched would be seen.

## 7. Other targets

- **macOS on AArch64** (N15): the same lowering, and Darwin's file differs only in its question (`sysctlbyname`). Its objects are written and checked
  here as N15's are; nothing runs on a Mac from here, so it is built, not run.
- **No system** (cancho-os): unchanged, the module is never written there (section 2). Its `kernel8.img` is the same bytes.
- **x86-64**: there is a hardware file for it (`crypto_x86_64.ll`: AES-NI, `pclmulqdq`, the SHA extensions, `pshufb`, and `cpuid` as inline assembly), and this
  machine has all of them, so it is the one target where the gain could be measured without an emulator. It is **the next step, not this one**: it needs
  x86-64's own encodings (VEX-free SSE forms with their prefixes), an inline assembly the generator does not have (`cpuid` with four results), and
  `sha256rnds2`'s operand fixed in `xmm0`, which is a register of x86-64's allocation. The reader keeps refusing vectors for it, and `nativert.ciphers()` stays.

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
  what is left.
- **`alwaysinline`.** The native inliner copies no function with a vector, so the nine always-inlined functions are calls. Each is called once a block
  of 16 or 128 bytes, or once a call of the builtin, so the call is a small part; counted in section 10.
- **x86-64** (section 7).
