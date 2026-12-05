# `std.keccak`: SHA-3 and SHAKE

> **Status: built. Not independently reviewed.** Slice 1 of [`mlkem.md`](mlkem.md) (ready for post-quantum): the
> four functions of FIPS 202 that ML-KEM needs, and ML-DSA after it. Software only, the state in the caller's
> `[int]`, and a build for a machine with no system from the first day. Checked against NIST's response files and
> against Python's `hashlib`; 34 mutants, all killed, after one survived (§4.3).

---

## 1. What is built

| File | What |
|---|---|
| `std/keccak.cho`, `module std.keccak` | SHA3-256, SHA3-512, SHAKE128, SHAKE256: in one call, or absorbed and squeezed in pieces |
| `tests/commands/keccak.sh` | the gate's test: NIST's files, the lengths file, the refusal, the bare build |
| `tests/programs/keccak_driver.cho` | the module driven from standard input, for the test and the two scripts |
| `scripts/keccak_differential.py`, `scripts/keccak_mutants.py`, `scripts/keccak_lengths.py` | the differential, the mutants, and the writer of `tests/vectors/keccak_lengths.txt` |

SHA3-224 and SHA3-384 are not built: nothing asks for them, and each is one more `start_` function when something
does.

## 2. The API

```cancho
keccak.state_len() -> [] int                                    // 29 words
keccak.start_sha3_256(st)   keccak.start_sha3_512(st)   keccak.start_shake128(st)   keccak.start_shake256(st)
keccak.absorb(st: &! [int], data: & [byte]) -> [] int           // 0, or -1 once squeezed
keccak.squeeze(st: &! [int], out: &! [byte]) -> [] int          // the next len(out) bytes
keccak.forget(st: &! [int]) -> [] int

keccak.sha3_256(message, digest)    keccak.sha3_512(message, digest)       // 32 and 64 bytes
keccak.shake128(message, out)       keccak.shake256(message, out)          // as many bytes as `out` holds
```

- **The state is the caller's**, 29 words: the 25 lanes, the position in the block, the rate, the domain byte, and
  whether squeezing has begun. Nothing is allocated except by the four one-call functions, which take 29 words of a
  region of their own and clear them.
- **A message is ended by the first `squeeze`**, and each later one goes on where the last stopped. ML-KEM's matrix
  needs that: it takes its stream block by block until it has 256 coefficients.
- **`absorb` after a `squeeze` is refused** with -1 and changes nothing. The output then goes on as if it had not
  been asked.
- **The rate and the domain byte cannot be chosen by a caller.** The general `start` is private, so no state can
  hold a rate the code was not written for, and no input reaches a trap.

**A correction to the design.** `mlkem.md` §4 gave `start(st, rate, suffix)` as public and a state "about 31 words".
The built module has the four named starts and 29 words; that document is corrected in place.

## 3. The permutation, and what it costs

The spike of `mlkem.md` §3 wrote Keccak-f[1600] as FIPS 202 describes it: loops over `x` and `y`, an index
computed with `%` for every lane. That was 5.4 µs a permutation on the LLVM backend and 88% of an encapsulation.

`std.keccak`'s is 24 rounds of straight-line code over 25 locals. Every rotation is written out with its constant,
as `(x << n) | ((x >> (64 - n)) & mask)`: `>>` is arithmetic ([`bitwise.md`](bitwise.md) §2), so the bits that come
round are masked. The round constants with their top bit set are written as two halves, because a literal must fit
a signed `int`.

**Measured:** one core of a Xeon at 2.10 GHz, the minimum of 9 runs of NIST's Monte Carlo test (100,000 hashes of
a digest, so one permutation each and everything around it), while the gate was running on the same machine (load
average 1.0 of 4 cores):

| | LLVM backend | native backend | OpenSSL through `hashlib`, the same loop in Python |
|---|---|---|---|
| SHA3-256 of 32 bytes | 0.48 µs | 1.35 µs | 0.72 µs |
| SHA3-512 of 64 bytes | 0.52 µs | 1.42 µs | |
| the spike's permutation alone, for comparison | 5.4 µs | 16.2 µs | |

So a whole short hash is 11 times faster than the spike's permutation alone on LLVM, and 12 times on the native
backend. The OpenSSL column includes Python's call, so it says only that the two are of one order. For
`mlkem.md` §4's target (Keccak's share of an encapsulation under half): 62 permutations are now about 30 µs where
they were 335, beside 47 µs of everything else. That is an estimate from two measurements, and slice 2 measures it.

## 4. Correctness

### 4.1 The gate's test

`tests/commands/keccak.sh` is in stage `tests`. It compares the driver's answers with the files line for line, and
the number of cases in each file is part of what is compared.

| Evidence | Cases | Result |
|---|---|---|
| NIST short messages: SHA3-256, SHA3-512, SHAKE128, SHAKE256 | 137, 73, 337, 273 | equal |
| NIST long messages: SHA3-256, SHA3-512 | 100, 100 | equal |
| NIST variable output: SHAKE128, SHAKE256 | 1,126, 1,246 | equal |
| NIST Monte Carlo, all four: 100,000 hashes each, 100 checkpoints | 4 | equal |
| `tests/vectors/keccak_lengths.txt`: `hashlib`'s answers for messages of 0, 1, and one less than, exactly and one more than one, two and three rates; in one call, in a state that held another message, and in pieces of 1, 7, one less and one more than the rate; SHAKE outputs on and beside one and two rates | 264 | equal |
| `absorb` after `squeeze` | 1 | refused, and the output goes on |
| the build for `aarch64-none-elf`, and `cancho authority` | 1 | builds; "performs nothing" |

The files are NIST's, unchanged, from pyca/cryptography's `cryptography_vectors` 50.0.1
(`tests/vectors/cavp/README.md`); NIST's own site could not be reached from where this was built. The SHAKEs'
long-message files (3.1 MB) are left out, as SHA-512's is: the lengths file and the differential cover what they
would.

**The first run of this test failed, and the test was wrong.** The variable-output files have no `Len` line, and
the script's `awk` took a length never set as a length of zero, so every message became the empty one. Both files
were reported as wrong at case 1. It is fixed, and it is the evidence that the comparison can fail.

### 4.2 The differential

`scripts/keccak_differential.py` against `hashlib`: random messages of 0 to 600 bytes, one in fifty of 64 to 200
KiB, each in one call and in pieces of random sizes, SHAKE outputs of 1 to 700 bytes.

- LLVM backend, 10,000 rounds: **80,000 checks, 0 differences.**
- native backend, 2,000 rounds with another seed: **16,000 checks, 0 differences.**

### 4.3 Mutants

`scripts/keccak_mutants.py`: **34 mutants, 34 killed**, over the test's evidence without the two long-message files
(3,461 cases).

- **The permutation:** a column sum short of a lane, the neighbour not rotated, the wrong neighbour; a rotation one
  bit short, a rotation with the arithmetic shift not masked, two lanes in each other's place; χ without its
  complement, χ with the wrong neighbour at the end of a row; no round constant, a wrong one in the last round, one
  with its high half lost; 23 rounds; a lane not written back.
- **The four functions:** each domain byte swapped for the other, each rate swapped for another, each one-call
  function through another's start.
- **The sponge:** the padding's last bit a lane early and left out; the domain byte or a single byte always in the
  first byte of its lane; a whole lane taken a byte too early; a lane's bytes misplaced in and out; a full block not
  permuted, in and out; the position not kept between calls, in and out; the message ended again at every
  `squeeze`; `absorb` allowed after a `squeeze`.

**One mutant first survived:** a `start` that leaves the position in the block as it was. Every case used a state
that had never held anything, so nothing saw it. The lengths file now has each message hashed in a state that was
left part way through another message's output, and the mutant is killed.

## 5. No system under it

- `tests/programs/keccak_bare.cho` calls all four functions and builds with `--target aarch64-none-elf --emit obj`
  on both backends: 10 KB of code with the runtime, the only undefined symbols the link script's two heap bounds,
  and no division instruction.
- The module calls no builtin that asks the processor what it has. `std.crypto.sha256` does, and cancho-ssh
  carries its own SHA-256 for the kernel because of it (its `docs/design.md` §1).
- `cancho authority` of the probe: "performs nothing".

## 6. Constant time

Nothing in the module depends on the data it hashes: the permutation is `^`, `&`, `~` and shifts by constants, with
no addition and so no overflow check, and every branch and index in the sponge is on a length or a position, which
are public in every use `mlkem.md` makes of it.

**That is an argument from the source, and no audit of the object was run.** `scripts/chacha20_branches.py` could
not be pointed at the permutation: in the driver's object LLVM has inlined the module's functions and no symbol of
theirs is left. The audit of slice 3 (`mlkem.md` §6) covers the permutation where `std.mlkem` calls it on secrets,
with the branch audit, ctgrind and the native backend's trace.

*Slice 3 ran it ([`mlkem-audit.md`](mlkem-audit.md) §3 and §4):* with the coins of an encapsulation and the z and
message of a decapsulation undefined, every one of which this module absorbs, Valgrind reports nothing in it on
either backend, and the native backend's trace is the same for four secrets.

## 7. Not done here

- **SHA3-224, SHA3-384, cSHAKE, KMAC**: no asker.
- **The processor's SHA-3 instructions** (ARMv8.2): asked only if a measurement on a board asks it.
- **`absorb` takes whole lanes only when the position is on a lane's edge.** A caller that feeds odd pieces pays a
  byte at a time until it is; ML-KEM's inputs are 32, 33, 34, 64 and 1,184 bytes, which do not.
