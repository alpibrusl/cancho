# The measured gap, and a proposal for each default (N13)

> **Status: measured on one machine, on one day (2026-11-29), in QEMU only; section 2b adds a real AArch64 machine (macOS on an Apple
> M4 Max, 2026-11-30); no default is changed** (issue #854 of the epic #840;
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
compiler, the kernel), and nearly 3 times when it is small (`hash`, `seek`), because every function of the program is in it (section 5, candidate 7; since [`native-link.md`](native-link.md) section 13, only what `main` reaches is, and `hash` is 1.28 times on AArch64).

## 2b. On a real AArch64 machine: macOS on an Apple M4 Max (2026-11-30)

The table above was taken under `qemu-aarch64`, which section 1 warns costs optimised code more than this backend's. These rows are the
first of the hosted ones **on a real AArch64 processor**, with no emulator, made possible by N15 (macOS objects, #913). The same parts
(`compilers`, `self`, `tls`, `tools`) by [`scripts/measure_gap_macos.sh`](../scripts/measure_gap_macos.sh), whose output is the source of
every number here:

```sh
sh scripts/build-standalone.sh --seed --out /tmp/gap-llvm --rev $(git rev-parse HEAD)                    # 78 s: the compiler, clang -O2
sh scripts/build-standalone.sh --seed --out /tmp/gap-native --rev $(git rev-parse HEAD) --backend native  # 67 s: stages 2 and 3 by the native backend
sh scripts/measure_gap_macos.sh /tmp/gap-llvm/cancho /tmp/gap-native/cancho /path/to/cancho-tools /tmp/gap-work 3        # 587 s
```

| | |
|---|---|
| **machine** | Apple M4 Max, macOS 26.2; the machine's own work went on beside it (an editor, a browser), so the least of each cell is the best guide |
| **date** | 2026-11-30, 18:10 UTC |
| **tools** | Apple clang 21.0.0 (`-O2`, the LLVM backend's), Apple's `ld` for both backends |
| **commits** | cancho 3f48eb5 (main, with N15 and #914); cancho-tools cc18da9 (cancho-os's TOOLS_REF) |
| **rounds** | 3, the backends in turn and the order reversed every other round; median, with the least and the most |

| what | LLVM (clang -O2) | native | ratio | under qemu (section 2) |
|---|---|---|---|---|
| **The compiler: build time**, sources to a linked compiler for macOS, by the clang-built compiler with each backend | 22.16 s (22.10, 22.26) | **8.11 s** (8.09, 8.21) | **0.37**: native is 2.7 times faster | 0.21 |
| **The compiler: self-build**, each compiler building the compiler to an object (`--backend native --emit obj`: the same object, 6,192,072 bytes, byte for byte) | 8.17 s (8.14, 8.23) | 25.04 s (24.77, 25.06) | **3.07** | 5.0 |
| **TLS primitives**, 21 operations (`tests/programs/tls_prims_bench.cho 300 3`) | | | **median 10.4** (least 3.67, most 16.7) | 8 to 10; AES 59 |
| for example: X25519 shared secret | 23.4 µs | 281.7 µs | 12.0 | 10.9 |
| ECDSA P-256 verify | 73.7 µs | 765.6 µs | 10.4 | 10.2 |
| ChaCha20-Poly1305 seal | 4.07 µs | 18.4 µs | 4.5 | 3.9 |
| AES-128-GCM seal | 0.164 µs | 2.73 µs | 16.7 | 58.9 |
| SHA-256 | 0.448 µs | 1.82 µs | 4.1 | 12.3 |
| SHA-384 | 1.95 µs | 27.3 µs | 14.0 | 24 |
| **cancho-tools' `hash`**, 256 MiB | 0.885 s (0.884, 1.170): 289 MiB/s | 1.621 s (1.607, 1.858): 158 MiB/s | **1.83** | 3.1 |
| **`seek gamma`**, 256 MiB, the matching lines to a file | 0.655 s (0.653, 1.034) | 1.668 s (1.657, 1.973) | **2.55** | 1.75 |
| **`seek omega`**, the same file, no match | 0.374 s (0.361, 0.379) | 0.437 s (0.427, 0.440) | 1.17 | 1.08 |
| **Sizes**: the compiler for macOS | 5,156,248 bytes (text 4,882,432) | 5,753,728 (text 5,210,112) | 1.12 (text 1.07) | 1.19 |
| `hash` / `seek` | 185,848 / 202,904 | 518,440 / 535,608 | 2.8 / 2.6 | 2.9 / 2.8 |
| `tls_prims_bench` | 329,576 (text 278,528) | 552,536 (text 475,136) | 1.68 (text 1.71) | 1.56 |

Every answer was checked, not only timed: the two compilers wrote the same object; `hash` gave the SHA-256 `shasum` gives; both `seek`s
gave the same output both ways (417 MB for `gamma`); and each TLS operation, run alone for four calls, gave the same checksum both ways
(the whole run's checksum differs, since how many calls each operation makes depends on its speed).

**What it says.** The same order as under qemu: native builds faster and runs slower where the program's own code is the time. Section 1
expected a real processor to show *larger* ratios than qemu. On this Mac most are smaller (the self-build 3.1 against 5, `hash` 1.8 against
3.1, SHA-256 4.1 against 12.3), the TLS rows about the same (10 to 12), and `seek gamma` larger (2.55 against 1.75). That does not isolate
qemu's effect: the compiler is not the one of section 2 (3f48eb5 against 93fabb2: #914 builds the hardware cipher instructions natively,
which is AES-128-GCM's fall from 59 to 17, and N14 moved the passes that belong to any processor), and the machines differ in every other
way. Linux on a real AArch64 machine, at one commit, would separate the two. Building is where native wins: 2.7 times faster than clang
`-O2` over the whole compiler; `build-standalone.sh`'s stages (seed, stage 1 by clang, then stages 2 and 3) took 78 s with clang and 67 s
with the native backend.

## 2c. cancho-os after wide arithmetic and the inliner (2026-12-01)

Candidate 2 (section 5) was expected to help the SSH login on the board, which is mostly cryptography in software. Measured in QEMU on the
machine of section 1, part `os` of `measure-gap.sh` with five rounds. The cancho-os build was ac74c63, with cancho-ssh e2e8386 and
cancho-tools cc18da9. Two compilers were measured, each from its own checkout (`--only os --rounds 5`):
- **before**: 3f48eb5, without #920, #924 and #926;
- **after**: 1406c4c, main with all three.

LLVM's column is the reference between the two runs. Every answer was checked as in section 2. Times are medians of five rounds, in
seconds:

| | before: native / LLVM | after: native / LLVM |
|---|---|---|
| one SSH login, the first (virt) | 0.183 / 0.214 | 0.169 / 0.215 |
| one SSH login, again (virt) | 0.160 / 0.166 | 0.192 / 0.168 |
| `sum` of 2 MiB, virtio disk | 0.795 / 0.665 (1.20) | 0.780 / 0.649 (1.20) |
| `sum` of 2 MiB, SD card (raspi3b) | 1.794 / 1.616 | 1.710 / 1.514 |
| `arm pose` (raspi3b) | 0.015 / 0.015 | 0.020 / 0.015 |
| native `kernel8.img` | 1,208,560 bytes | 1,220,848 bytes |

**Nothing moved in QEMU.**
- **`sum`** is SHA-256, a hash of 32-bit words, which neither change was aimed at. Wide arithmetic is the 64-by-64 product, and #926's
  large gain was SHA-384's 64-bit rotations. `sum` is 1.20 times LLVM's in both runs.
- **The login** is under 0.2 s either way, in ranges that overlap and that move in opposite directions between the two runs. Here its
  time is OpenSSH's client and QEMU's network, not the kernel's X25519.
- **The image** grew 12 KB, the copies the inliner makes.

Whether the login on the board gains, where the cryptography is a larger share, is not measured: that needs the board on the serial
link (section 3). The image sizes are not comparable with section 2's row: that row is an older cancho-os (a936551) built by an older
compiler.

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
- **An AArch64 machine (macOS measured 2026-11-30, section 2b).** A Mac is one: section 2b's rows are the hosted parts on it, with no emulator.
  Linux on AArch64 is still not measured here: CI's `ubuntu-24.04-arm` runner cannot be given an ad-hoc job from here. The script runs there as it is: on Linux on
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
- cancho-os's own workflow (`netout.sh`, `keys.sh`, `agents.sh`). (x86-64 is `native-x64.md` section 14; macOS is section 2b here.)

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
| 1 | **The hardware ciphers**: vectors in the reader and the generator, so that `crypto_aarch64_linux.ll` (AES, GHASH, SHA-256) is built natively too | 3.3, 12.7 | the AES-GCM rows from 33-59 times to near 1, SHA-256 and HMAC from 12 to near the software rows of LLVM or better; the TLS record layer. The largest single item for TLS, nothing for the kernel or the tools (they hash in software). *Done for AArch64* ([`native-ciphers.md`](native-ciphers.md)): the 16 operations from 16.1 to 2.32 times in qemu, AES-GCM about 3, SHA-256 of 16 KiB 1.37, with every vector in memory. *Done for x86-64* (its section 13): measured natively, from 86.4 to 6.03 times, AES-GCM about 7.5, SHA-256 of 16 KiB 3.19 |
| 2 | **Wide arithmetic and the field code**: what the native code does with the 64-by-64 multiplications, carries and rotations of `field25519`, `p256`, `bigmod` and SHA-384, found by counting instructions per primitive against clang's (23.6 has the means) | not looked at (22.10: "why so much code buys so little time" was not measured) | most of the 8 to 24 times of the cryptography in software, which is the SSH login on the board. *Measured* ([`native-wide.md`](native-wide.md)): the guess named the code but not the cause. Counted in instructions, most of X25519, P-256 and Poly1305 is one small function, `mac` (56 instructions natively on AArch64, 124 on x86-64, against clang's 4 inlined), and in it not the multiplication but the 128-bit value and the pairs of words around it kept in memory and the call itself; SHA-384 and ChaCha20 are mostly rotations by a constant that are calls of functions with checks, which the inliner's limit does not copy. *Done for the first part, both machines*: `mac` 14 instructions on AArch64 and 51 on x86-64; X25519 8.4 times LLVM's time in qemu (was 10.8) and 7.0 on x86-64 (was 11.8), the 16 software operations 7.54 and 9.30 (were 8.62 and 11.10); SHA-384 and ChaCha20's rotations, the inliner's, are left. *Done for the second part* ([`native-backend.md`](native-backend.md) 21.10): copied at the default limit, SHA-384 5.1 times LLVM's instructions on AArch64 (was 11.6), X25519 3.3 (4.7); ~~`ror` is left~~. *Done for the rotations* ([`native-backend.md`](native-backend.md) 33): a 64-bit rotation by a number is one `ror` on both machines, SHA-384 2.5 times LLVM's instructions on AArch64 (was 3.2 before it) and 3.6 on x86-64 (4.7), its time on x86-64 2.7 times LLVM's (3.8), `hash --algo sha512` 2.2 (3.5); ChaCha20's and SHA-256's 32-bit rotations are not reached, since the text does not prove their operand below 2^32 (nor does clang rotate them), so the seal and `sum` do not move; cancho-os in QEMU did not move (section 2c): its `sum` is SHA-256 and its login is not the kernel's time there. *Done for the 32-bit rotations* ([`native-backend.md`](native-backend.md) 34): the library cuts the word to 32 bits before it rotates it, and the pass reads past the cut; ChaCha20-Poly1305's seal 2.75 times LLVM's instructions on AArch64 (was 2.79) and 4.0 times its time on x86-64 (4.7), SHA-256 in software 3.5 times LLVM's instructions on x86-64 (3.8); cancho-os's `sum` is cancho-ssh's own SHA-256 and does not move |
| 3 | **A call's arguments as one parallel copy** | 20.4, 20.5 ("the largest share of the `mov`s"; 22,858 register moves in the kernel then) | a few per cent of instructions everywhere; the compiler, which is mostly calls, the most. *Done, both machines, and the guess was wrong* ([`native-backend.md`](native-backend.md) section 29): measured on the same sources, the compiler's instructions 0.53 % fewer on AArch64 and 0.12 % on x86-64 (`hash` 0.55 % and 0.13 %), its self-build natively on x86-64 3.8 % faster (75.2 s against 78.2 s, five rounds) and under qemu inside the noise. The `mov`s 20.5 counted read values live after the call, which the copy cannot reach: it reached 758 of the compiler's 61,786 moves from a register a callee keeps into an argument's. Those are candidate 4's |
| 4 | **An interval split at a call**, rather than a value kept whole in a register a callee keeps | 20.5, 22.10 (it may make common subexpressions pay, which were taken out) | a few per cent of time in call-heavy code (the compiler), more if it brings back 22.5 and 22.6. *Measured, done in the part that can be, and the guess was wrong* ([`native-backend.md`](native-backend.md) section 31): the moves 29.6 left are the price of a value live after a call, which clang's build pays too (1.51 such moves a call against the native code's 0.79), so no split reaches them. What a split reaches is a value made in an argument's register (a parameter, a call's result) moved to a register a callee keeps and moved back to be passed at its next call, counted first at 0.23 % of the compiler's instructions on AArch64 and 0.03 % on x86-64. Done as a copy of such a value in that register up to that call, on a straight line of blocks: the compiler's instructions −0.34 % (AArch64) and −0.04 % (x86-64), 0.15 % fewer run on x86-64; its self-build natively on x86-64 and under qemu, and `hash` and `seek`, inside the noise. 22.5 and 22.6 not tried again: a value live across a call costs no less |
| 5 | **Lengths the text does not show**, and a check moved out of a loop | 21.8 | the inner loops of `hash` and `seek` (a check per byte), perhaps a tenth to a third of their time. *Measured, and done in part* ([`native-backend.md`](native-backend.md) section 30): the guess was the right size under qemu and wrong on x86-64, and the cost was mostly not where it pointed. Every index check removed (unsoundly, to measure the ceiling) made `hash` 7 % faster on x86-64 and 31 % under qemu, `seek omega` 0 and 27 %, `seek gamma` nothing. What a check cost most was the jump a *proven* one left to the next instruction (7.6 % of `hash`'s instructions run), which is now left out; and the index checks of one `x + c` against one length in a stretch with no effect are merged into the first. `hash` −23 % on x86-64 and −47 % under qemu (index checks a block of SHA-256 456 → 104), `seek gamma` −10 % under qemu and inside the noise on x86-64, `seek omega` nothing that holds with qemu's chaining off; the compiler's instructions −3.05 % (AArch64) and −1.89 % (x86-64), its self-build natively on x86-64 −11.7 % (under qemu inside the noise). A check moved out of a loop was weighed and not done (sound only for a loop with no store, and worth 3.5 % of `hash`'s checks after merging); `horspool`'s checks cannot be removed by what the text shows |
| 6 | **An inline limit by heat** (how often a callee is called, or called in a loop) | 21.8 | unknown; a few per cent of the compiler's time is the guess. *Done as a leaf counted by what its copy leaves* ([`native-backend.md`](native-backend.md) 21.9, 21.10): a budget by loops was weighed and not taken; the compiler's self-build 3 % faster for 11.4 % more code, and the primitives below |
| 7 | **Leave out what no call reaches** in a hosted object (one section per function for the linker, or the image writer's reachability of 16.2; and an internal function every call of which was copied, 21.8) | 16.2, 21.8 | size: `hash` has 1,107 defined symbols natively and 375 with LLVM, so 2.9 times towards about 1.3; nothing for speed. *Done for `--link own`* ([`native-link.md`](native-link.md) section 13: at the link, from the object's relocations, the rule of 16.2; `--emit obj` and `--link system` keep everything): measured at b2ec4e2 and after, `hash` for AArch64 from 263,048 bytes and 912 defined names to 212,256 and 581, **1.28 times LLVM's** 165,184 and 351 (1.59 before); on x86-64 from 460,088 to 397,040, 1.98 times (2.29), the rest being the code of each function; `hello` from 19,776 bytes to 2,816; the compiler 2.3 % smaller (x86-64) and 2.9 % (AArch64) |
| 8 | **Optimism in folding** (SCCP: a loop's back edge) | 22.10 (1,659 branches decided against 1,545) | under 1 % |
| 9 | **An `alloca`'s address from `sp`** | 20.4, 20.5 (0.3 % of the kernel) | under 1 % |
| 10 | **Scheduling** for an in-order core (the Pi 3's Cortex-A53) | not designed | nothing QEMU can show (it models no pipeline); 0 to 10 % on the A53, less on the Pi 4's A72: to be measured on the board or not at all |
| 11 | **More registers a caller keeps on x86-64**: the generator works in seven of the nine (`rax`, `rcx`, `rdx`, `rsi`, `r8` to `r11`), so the allocator gives `rdi` alone to a value that meets no call and puts the rest in the registers a callee keeps, saved and restored in every function that uses one | [`native-x64.md`](native-x64.md) 14.5; [`native-backend.md`](native-backend.md) 31.1, 31.7 | x86-64 only. The **measured ceiling**: the saves and restores of `rbx` and `r12` to `r15` are 8.3 % of the compiler's instructions run on x86-64 (31.1, callgrind); what giving `rsi`, `r8`, `r9` takes of that is the question ([`native-backend.md`](native-backend.md) section 32). *Done, x86-64 only* (section 32): the generator works in five (`rax`, `rcx`, `rdx`, `r10`, `r11`) and `rsi`, `r8`, `r9` are given as `rdi` is; on the same sources the compiler's instructions 1.18 % fewer, its instructions run 6.05 % fewer (the saves and restores from 8.38 % of them to 5.64 %: a third of the ceiling, the rest being values live across a call), its self-build and `hash`, `seek` inside the noise; AArch64's code the same bytes |

## 6. Not done

- The board, an AArch64 machine, the whole gate both ways, instruction counts: section 3.
- Why the cryptography in software is 8 to 24 times and the compiler 5: candidate 2 is that question.
- No default changed; no candidate of section 5 started.
