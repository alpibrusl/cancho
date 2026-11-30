# The measured gap, and a proposal for each default (N13)

> **Status: measured on one machine, on one day (2026-11-29), in QEMU only; no default is changed** (issue #854 of the epic #840;
> [`native-backend.md`](native-backend.md) section 24 points here). The owner decides the defaults (O4, [`native-backend.md`](native-backend.md)
> section 7). This document is the table they decide from, the proposal for each target, and the work that would close what is left.

Every number below was produced by one run of [`scripts/measure-gap.sh`](../scripts/measure-gap.sh) (with its helper
[`scripts/measure_gap_os.py`](../scripts/measure_gap_os.py)), which prints the machine, the date and every command it runs, and
then a `row:` line for each figure. The run that made this table:

```sh
sh scripts/build-standalone.sh --out /tmp/cancho-n13X --rev $(git rev-parse HEAD)          # the compiler, clang -O2, at 93fabb2
sh scripts/measure-gap.sh --cancho /tmp/cancho-n13X/cancho --os /tmp/cos-runs --ssh /home/user/alpibrusl/cancho-ssh \
   --tools /home/user/alpibrusl/cancho-tools --rounds 3 --size 256 --work /tmp/n13/mg      # checkouts of the three at the commits of 1.
```

It took **51 min 32 s** (the self-build 19 minutes of it, stage walk 16, the compilers 4, the TLS primitives, the tools and cancho-os
about 5 each).

## 1. Where, when, and how much to trust it

| | |
|---|---|
| **machine** | Linux 6.18 on x86-64, 4 cores of an Intel Xeon at 2.10 GHz, shared with other work this container does not see (the load was about 1.0 throughout) |
| **date** | 2026-11-29, 15:59 to 16:51 UTC |
| **tools** | clang 18.1.3 (`-O2`, the LLVM backend's), `qemu-aarch64` and `qemu-system-aarch64` 8.2.2 |
| **commits** | cancho 93fabb2 (main with N12, which changes no object); cancho-os a936551 (0.0.58); cancho-ssh e2e8386 and cancho-tools cc18da9, the commits cancho-os's workflow pins |
| **what runs where** | the native backend writes AArch64 only, so **every program is built for `linux-aarch64` by both backends** and run under `qemu-aarch64` user mode (the same emulator for both); cancho-os is booted in `qemu-system-aarch64` (raspi3b and virt). The x86-64 build of the same work (clang -O2, run natively) is given in a column of its own: it says how far the emulator is from the machine, and is not a comparison of backends |
| **rounds** | 3. In each round the two backends run in turn, the order reversed every other round; each cell is the **median, with the least and the most** |

Emulation does not cost every program the same: at N6 (section 15.1 of the backend's document) the natively built compiler was 10.6 times
slower than the clang-built one under qemu and **24 times slower on a real AArch64 machine** (the CI runner): qemu costs optimised code
more than it costs this code. So the hosted ratios below are probably **lower than a real machine's**, not higher. Nothing here ran on an
AArch64 machine or a board (section 3).

## 2. The table

Ratio is native over LLVM: above 1, the native backend is slower or larger. "Inside the noise" means the two ranges overlap.

| what | LLVM (clang -O2) | native | ratio | x86-64, clang -O2 (not emulated) | part of the script |
|---|---|---|---|---|---|
| **The compiler: build time**, sources to a linked compiler for linux-aarch64, by the x86-64 compiler with each backend (not emulated) | 63.8 s (59.7, 68.3) | **13.3 s** (13.3, 15.1) | **0.21**: native is 4.8 times faster, since clang -O2 over the whole module is not paid | | `compilers` |
| **The compiler: self-build**, each compiler for linux-aarch64 building the compiler to an object (`--backend native --emit obj`: the same work, the same object byte for byte, only the compiler's own code differs) | 61.3 s (57.0, 64.2) | 307.5 s (298.8, 309.9) | **5.0** (N6: 10.6) | 17.0 s (one run) | `self` |
| **The gate: stage walk** (`tests/run.cho` over 437 refusals, the accepted fixtures and 16 examples), every program built for linux-aarch64 by one backend and run under qemu | 179.9 s (175.4, 204.9) | **138.0 s** (127.9, 160.1) | **0.77**: the stage is mostly building, and the native build is the quicker | stage walk of the serial gate on x86-64: 165 s, [`gate.md`](gate.md) 6.1 (another day) | `walk` |
| the same, what failed | `exec_spawn_under`, `exec_spawn_detached_under` (both ways: they run themselves again by name, which under this script is the emulator's wrapper); `process_group_kill` with LLVM only (its known race under qemu, the backend's 17.8) | | | | |
| **TLS primitives** (`tests/programs/tls_prims_bench.cho`, what `tls-perf` guards; each the least of 3 runs of at least 300 ms, then the median of the rounds), both in software: X25519, P-256, ECDSA verify, SHA-384, ChaCha20-Poly1305, HKDF over SHA-384 (16 operations) | | | **8.3**, geometric mean (least 3.5 ChaCha20-Poly1305, most 24.5 SHA-384) | | `tls` |
| the same, ECDSA signing (arithmetic and HMAC-SHA-256; 3 operations) | | | **9.7** (9.2, 10.1) | | `tls` |
| the same, where **LLVM uses the processor's AES and SHA-256 instructions** and native the software paths (`compiler/runtime/crypto_aarch64_linux.ll` is left out of native builds, the backend's 3.3; 16 operations) | | | **16.7** (least 1.9 GCM's key set-up, most 58.9 AES-GCM of 1 KiB). *Since [`native-ciphers.md`](native-ciphers.md) the native build has the instructions too: 2.32 (1.31 to 3.36), measured 2026-11-30* | | `tls` |
| for example: X25519 shared secret | 0.250 ms | 2.71 ms | 10.9 | 0.051 ms | |
| ECDSA P-256 verify | 0.830 ms | 8.44 ms | 10.2 | 0.138 ms | |
| ChaCha20-Poly1305 seal, 16 KiB | 0.883 ms | 3.43 ms | 3.9 | 0.086 ms | |
| AES-128-GCM seal, 16 KiB | 0.134 ms | 7.89 ms | 58.9 | 0.0036 ms | |
| SHA-256, 16 KiB | 0.308 ms | 3.80 ms | 12.3 | 0.011 ms | |
| **cancho-tools' `hash`**, 256 MiB (SHA-256 of `contract/sha.cho`: software both ways) | 5.31 s (4.95, 5.45): 48 MiB/s | 16.28 s (16.24, 18.31): 16 MiB/s | **3.1** | 1.57 s: 163 MiB/s | `tools` |
| **`seek gamma`**, 256 MiB, 3,345,362 matching lines of 7,245,663, the answer to a file | 8.01 s (7.82, 8.60) | 14.00 s (13.97, 15.05) | **1.75** | 1.10 s | `tools` |
| **`seek omega`**, the same file, no match | 2.80 s (2.79, 2.94) | 3.01 s (2.91, 3.71) | 1.08, **inside the noise** | 0.56 s | `tools` |
| **cancho-os in QEMU: one SSH login** (OpenSSH's client, `ssh ... about`, from its start to its exit; virt) | the first: 0.183 s (0.182, 0.295); again: 0.201 s (0.174, 0.208) | the first: 0.262 s (0.228, 0.287); again: 0.192 s (0.188, 0.217) | the first 1.43 by the medians, again 0.96: **the ranges overlap** (but see below the table) | | `os` |
| **cancho-os: SHA-256 throughput, `sum` of 2 MiB** (`hash` in the kernel, software both ways), on virt's virtio disk | 0.746 s (0.696, 0.849) | 1.018 s (0.952, 1.079) | **1.36** | | `os` |
| the same on the Pi 3's SD card (raspi3b) | 2.009 s (1.656, 2.108) | 1.964 s (1.926, 2.045) | **inside the noise**: the card's emulated transfers are the time | | `os` |
| **cancho-os: `arm pose`** (raspi3b, the simulated servos of `sim/servos.cho`; the kinematics are floating point) | 0.015 s (0.015, 0.026) | 0.020 s (0.020, 0.025) | **inside the noise**, and below what timing a console resolves: the bus's answers are the time, not the arithmetic | | `os` |
| **on the real Raspberry Pi 4** (4 GB, Cortex-A72; 2026-11-30, cancho-os 0.0.62 at 96cbf0f, both images built on a Mac from cancho at dd9aa60; cancho-os's `board/measure.py`, three rounds, each an `ssh` through the jump host the board sits behind, timed from its start to its exit): **one SSH login** (`about`) | 0.600 s (0.579, 0.642) | 0.714 s (0.667, 0.725) | **1.19** | | board |
| the same board: **`sum` of 2.2 MiB on its SD card** (`S4COPY.ELF`, 2,228,224 bytes; the same SHA-256 both ways) | 1.214 s (1.163, 1.540) | 1.813 s (1.716, 1.822) | **1.49** | | board |
| the same board: **`arm pose`**, the two real SO-101 arms read through the second board (`servo via`) and the kinematics | 0.666 s (0.617, 0.766) | 0.777 s (0.733, 0.794) | **1.17**, the same pose both ways | | board |
| the same board: **`kernel8.img`** | 3,438,904 bytes | 3,941,184 bytes | 1.15 | | board |
| **Sizes**: the compiler for linux-aarch64 | 4,648,920 bytes (text 4,482,973) | 5,515,592 (text 5,036,016) | 1.19 (text 1.12) | 4,764,240 | `compilers` |
| cancho-os `kernel8.img` / `kernel-virt.elf` | 3,299,048 / 3,558,400 | 3,834,688 / 3,838,784 | 1.16 / 1.08; the layout's limit is 7.5 MB | | `os` |
| `hash` / `seek` | 166,632 / 180,352 | 483,600 / 496,560 | **2.9 / 2.8** | 201,304 / 214,040 | `tools` |
| `tls_prims_bench` | 312,000 (text 280,452) | 488,264 (text 446,414) | 1.56 (text 1.59) | 341,352 | `tls` |

Every answer was checked, not only timed: the two compilers for linux-aarch64 wrote the same object, and the x86-64 compiler the same
again; `hash` gave the hash `sha256sum` gives and the two `seek`s the same stream; the kernel's `sum` gave the hash `hashlib` gives, its
`about` answered over SSH and `arm pose` printed the gripper's place; the TLS checksums of four calls of every operation are the same but
for 28, which is `aes128gcm_prepare` adding the first byte of the hardware path's table that a native build does not make (the script
checks exactly that).

**Not resolved is not equal.** One more round of `--only os --rounds 1`, just after (16:52 to 16:56 UTC, `--work /tmp/n13/mg-os`), had the
native kernel slower in each of the cells the table calls inside the noise: the first login 0.275 s against 0.191, again 0.266 against
0.179, the card's `sum` 2.39 s against 1.76; `arm pose` 0.020 both. So for cancho-os, three rounds on this machine do not separate the two
backends, and the gap, where there is one, is of the order of a third, not of the factors of the hosted rows.

**What the table says.** Where the program's own code is the time, native is 1.75 to 10 times slower (`seek` with matches 1.75, `hash` 3, the self-build 5, the
cryptography in software 8 to 10, SHA-384 24), and up to 59 times where LLVM uses an instruction the native backend does not have. Where
something else is the time (a pipe, a disk, a bus, a network, clang) the gap is a third at most, inside the noise of three rounds, or reversed: cancho-os's numbers are of
that kind, and so are the gate's walk and the time to build. A natively built program is 1.1 to 1.2 times larger when it is large (the
compiler, the kernel), and nearly 3 times when it is small (`hash`, `seek`), because every function of the program is in it (section 5, candidate 7).

## 3. What was not measured, and how it would be

- **The board (measured 2026-11-30, the rows "on the real Raspberry Pi 4" above).** The native image booted the owner's Pi 4, logged in
  over SSH, read its card, wrote it (its own image, sent with `board/put.sh`, kept and read back) and restarted into itself, the record's
  140 lines following after: N8's last acceptance holds. The times are whole `ssh` commands through a jump host, so they include two SSH
  handshakes and the network; a login costs the native image 0.11 s more. The Pi 3 rows and the first and second login apart were not
  taken on the board. What follows is what this section said before the board was attached.
- **The board, before.** Every cancho-os cell is QEMU's; the owner's Pi was not attached. `measure_gap_os.py` types the lines on QEMU's console
  and times the prompt's return; on the board the same lines go over the serial link of [`load.md`](https://github.com/alpibrusl/cancho-os/blob/main/docs/load.md)
  (cancho-os's `board/send.py` to send each image, `board/put.sh` and `restart` to switch), with OpenSSH against the board's address for
  the login. That is a second driver, not written here, since nothing could have run it. N8's last acceptance (the native image on the
  real Pi 4) is still open, and the proposal for `aarch64-none-elf` waits on it.
- **An AArch64 machine.** CI's `ubuntu-24.04-arm` runner cannot be given an ad-hoc job from here. The script runs there as it is: on Linux on
  AArch64 it sets no emulator and links with the machine's own clang, so `sh scripts/measure-gap.sh --cancho C --rounds 3` (with
  `--os`, `--ssh`, `--tools`) gives the same table without qemu-aarch64 (cancho-os still boots in `qemu-system-aarch64`). Its numbers would
  replace the emulated ones.
- **The whole gate, both ways.** Only stage walk was measured both ways. The gate of the LLVM backend on x86-64 is
  [`gate.md`](gate.md) 6.1 (another day: stage tests 5,176 s serially, the other stages a few minutes). The native backend's own share is
  two CI jobs on linux-aarch64: `gate-native` (stage native: the fixtures, the `cancho test` runs and the command tests built natively) and
  `native-self-build` (stages 2 and 3, with `time`, and stage walk run by the natively built compiler; 52 minutes at N6). Their times on
  PR #889's run, and every recent one, are in the Actions tab of alpibrusl/cancho, per job; they were not read from here.
- **Instructions instead of time.** `tls-perf` counts instructions under valgrind on x86-64; valgrind does not run AArch64 code here, and
  this machine's `qemu-aarch64` has no plugin support (`-plugin` is refused), so no count was taken. The backend's 23.6 has counts of the
  same primitives by an interpreter: the native code is 2 to 10 times as many instructions as LLVM's, the order of the times above.
- cancho-os's own workflow (`netout.sh`, `keys.sh`, `agents.sh`), and x86-64 or macOS with the native backend, which does not exist (4).

## 4. The proposal, per target (O4)

Three choices for each: **default native**, **default LLVM with native available**, or **native not offered**. Nothing here changes one.

| target | proposal | why |
|---|---|---|
| `aarch64-none-elf` (cancho-os) | **Default native, once the native image has booted the real Pi 4** (N8's last step; it has, 2026-11-30, section 3. The owner decided the same day: cancho-os's `build.sh` builds natively by default, alpibrusl/cancho-os#81; the compiler's own default for the target is unchanged). Until then, LLVM by default with native available, which is what cancho-os's CI already does: it builds and requires both | The user's numbers are close. The image is 16 % larger and well inside its 7.5 MB; a login, `arm pose` and `sum` on the card are not separated by three rounds, and at most about a third slower; `sum` on a fast disk is 1.36 times. The kernel's time is mostly not its own code. What native buys is what the epic is for: no clang, no LLVM and no linker between the kernel's sources and its image (D1, D3, N7), the only road to a kernel that rebuilds itself on its board; and the constant-time guarantee of the backend's section 23, held by a test of the code that is written, where LLVM's is held by `std`'s barriers and by clang 18 happening to keep them (23.6, where clang without a barrier turned a select of P-256's comb into a choice of address). The risk is the board, and only the board answers it: every number here is QEMU's |
| `linux-aarch64` (hosted) | **Default LLVM, with native available** (as today: `--backend native`) | The gap a hosted user sees is large: the compiler built natively is 5 times slower at the self-build (24 times on a real machine at N6; not measured since), TLS's arithmetic 8 to 10 times, its AES-GCM and SHA-256 12 to 59 times for want of the instructions, `hash` 3 times. Where native wins, the time to build (4.8 times faster) and stage walk, is clang's `-O2` not being paid, which a user of a release does not pay either. O4's other condition, a release with the self-build in CI and no difference found, is not met yet |
| `darwin-aarch64` | **Native not offered** | The backend writes no Mach-O and no Darwin calling convention, and refuses the machine by `unsupported-by-backend` (checked: `--backend native --host darwin`); N15. *Corrected at N15:* it writes both ([`native-macho.md`](native-macho.md)); offered as on Linux on AArch64 (`--backend native`) once CI has run it on a Mac, which is the first place it runs |
| `linux-x86_64`, any x86-64 | **Native not offered** | No encoder, no calling convention, no code (`--host linux` is refused the same way); N14 |

The seed (O3) stays LLVM text built by clang; nothing here changes its reason. `--backend llvm` stays wherever native becomes the default, for as
long as the differential tests compare with it (D4).

## 5. What would close the rest: candidate tasks

Not done here. Each is from a section of [`native-backend.md`](native-backend.md) that left it, with a guess of what it buys; the guesses are
guesses, and the order is by what they would buy the users above.

| # | task | where it was left | what it would buy (a guess) |
|---|---|---|---|
| 1 | **The hardware ciphers**: vectors in the reader and the generator, so that `crypto_aarch64_linux.ll` (AES, GHASH, SHA-256) is built natively too | 3.3, 12.7 | the AES-GCM rows from 33-59 times to near 1, SHA-256 and HMAC from 12 to near the software rows of LLVM or better; the TLS record layer. The largest single item for TLS, nothing for the kernel or the tools (they hash in software). *Done for AArch64* ([`native-ciphers.md`](native-ciphers.md)): the 16 operations from 16.1 to 2.32 times in qemu, AES-GCM about 3, SHA-256 of 16 KiB 1.37, with every vector in memory; x86-64 is next |
| 2 | **Wide arithmetic and the field code**: what the native code does with the 64-by-64 multiplications, carries and rotations of `field25519`, `p256`, `bigmod` and SHA-384, found by counting instructions per primitive against clang's (23.6 has the means) | not looked at (22.10: "why so much code buys so little time" was not measured) | most of the 8 to 24 times of the cryptography in software, which is the SSH login on the board. *Measured* ([`native-wide.md`](native-wide.md)): the guess named the code but not the cause. Counted in instructions, most of X25519, P-256 and Poly1305 is one small function, `mac` (56 instructions natively on AArch64, 124 on x86-64, against clang's 4 inlined), and in it not the multiplication but the 128-bit value and the pairs of words around it kept in memory and the call itself; SHA-384 and ChaCha20 are mostly rotations by a constant that are calls of functions with checks, which the inliner's limit does not copy. *Done for the first part, both machines*: `mac` 14 instructions on AArch64 and 51 on x86-64; X25519 8.4 times LLVM's time in qemu (was 10.8) and 7.0 on x86-64 (was 11.8), the 16 software operations 7.54 and 9.30 (were 8.62 and 11.10); SHA-384 and ChaCha20's rotations, the inliner's, are left |
| 3 | **A call's arguments as one parallel copy** | 20.4, 20.5 ("the largest share of the `mov`s"; 22,858 register moves in the kernel then) | a few per cent of instructions everywhere; the compiler, which is mostly calls, the most |
| 4 | **An interval split at a call**, rather than a value kept whole in a register a callee keeps | 20.5, 22.10 (it may make common subexpressions pay, which were taken out) | a few per cent of time in call-heavy code (the compiler), more if it brings back 22.5 and 22.6 |
| 5 | **Lengths the text does not show**, and a check moved out of a loop | 21.8 | the inner loops of `hash` and `seek` (a check per byte), perhaps a tenth to a third of their time |
| 6 | **An inline limit by heat** (how often a callee is called, or called in a loop) | 21.8 | unknown; a few per cent of the compiler's time is the guess |
| 7 | **Leave out what no call reaches** in a hosted object (one section per function for the linker, or the image writer's reachability of 16.2; and an internal function every call of which was copied, 21.8) | 16.2, 21.8 | size: `hash` has 1,107 defined symbols natively and 375 with LLVM, so 2.9 times towards about 1.3; nothing for speed |
| 8 | **Optimism in folding** (SCCP: a loop's back edge) | 22.10 (1,659 branches decided against 1,545) | under 1 % |
| 9 | **An `alloca`'s address from `sp`** | 20.4, 20.5 (0.3 % of the kernel) | under 1 % |
| 10 | **Scheduling** for an in-order core (the Pi 3's Cortex-A53) | not designed | nothing QEMU can show (it models no pipeline); 0 to 10 % on the A53, less on the Pi 4's A72: to be measured on the board or not at all |

## 6. Not done

- The board, an AArch64 machine, the whole gate both ways, instruction counts: section 3.
- Why the cryptography in software is 8 to 24 times and the compiler 5: candidate 2 is that question.
- No default changed; no candidate of section 5 started.
