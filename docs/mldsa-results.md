# `std.mldsa`: ML-DSA verification, built

> **Status: built, used by nothing yet. Not independently reviewed.** Slice 1 of [`mldsa.md`](mldsa.md)
> (post-quantum signatures): ML-DSA.Verify of FIPS 204 at the three levels, 44, 65 and 87, pure, on
> [`std.keccak`](keccak.md). Every verdict of NIST's sigVer samples that the module can be asked (135 of 180) and of
> Wycheproof's three verify files (631); 0 differences from pyca/cryptography in 60,000 checks a backend;
> 52 of 52 mutants killed, one of them only after the gate was given a check that neither file has (§2). Key generation and signing are slice 3; `packages/x509` and TLS are slice 2.

Claims are **[measured]** (run on this change, with the command in §7) or **[read]** (from a source named beside it).
Everything was run on one machine, an Apple M4 Max under macOS; nothing on Linux, x86-64 or a board yet, which is
what CI and the next slices are for.

## 1. What is built

`std/mldsa.cho`, 750 lines, importing `std.keccak`, `std.bytes` and `std.bignum` (for the functions that write zeros)
and nothing else:

```cancho
mldsa.pk_len(level)            // 1,312 / 1,952 / 2,592      level is 44, 65 or 87
mldsa.sig_len(level)           // 2,420 / 3,309 / 4,627
mldsa.verify_work_len(level)   // 1,824 / 2,080 / 2,592 words
mldsa.mu_len()                 // 64        mldsa.max_context()   // 255

mldsa.verify(level, pk, msg, ctx, sig, work) -> [] int          // ML-DSA.Verify (FIPS 204 algorithm 3)
mldsa.verify_internal(level, pk, mprime, sig, work) -> [] int   // ML-DSA.Verify_internal (algorithm 8)
mldsa.verify_mu(level, pk, mu, sig, work) -> [] int             // algorithm 8 from a mu the caller made
mldsa.refusal_tag(code) -> [] &static [byte]
```

What the design (§6.1) said, and what the code changed:

- **One module over the three levels**, as designed: the parameters are seven small functions of the level, and the
  code is written once.
- **Three entries, where the design had one.** `verify` is what a protocol calls (TLS and SSH pass the empty
  context). `verify_internal` and `verify_mu` are FIPS 204's other two interfaces, which NIST's samples test: with
  them 90 more of its cases run (§2). They share every line after mu.
- **Refusals** are the design's (§6.2) with one added: `mldsa-level`, `mldsa-key-length`, `mldsa-signature-length`,
  `mldsa-context-length`, `mldsa-work-length`, `mldsa-bad-signature`, and `mldsa-mu-length` for `verify_mu`. Every
  function answers 0 or a negative code. A signature of the right length that does not verify, for any reason, is
  `mldsa-bad-signature`.
- **The matrix is never held.** An entry is made from its SHAKE128 stream, multiplied into a row's sum and written
  over; `t1` is unpacked a row at a time, already multiplied by 2^d. The work area is `z` (l polynomials), the
  challenge, a row's sum and one scratch polynomial, and the sponge: **1,824, 2,080 and 2,592 words [measured]**
  (14.6, 16.6 and 20.7 KB), under the 3,000 words `mldsa.md` §6.5 set for ML-DSA-87. A further 1,424 bytes are a
  region of the call's own (tr, mu, the commitment hash made again, one block of a stream, and w1 encoded), as
  `std.mlkem` has its 612.
- **The work area is zero at every return**, a refusal included. The driver fills it with a pattern before each call
  and reports any word left.
- **Arithmetic modulo q with no division.** q = 2^23 − 2^13 + 1, so 2^23 = 2^13 − 1 modulo q: a product under 2^47
  is folded three times and corrected once, under a mask. `Decompose` multiplies by a constant and shifts, as the
  round-3 reference does. Nothing here is secret (verification takes only public data, §5.3 of the design), so
  branches and early returns on values are allowed; the arithmetic is written this way all the same so that signing
  (slice 3) can use it under `mlkem.md`'s rules.
- **The table of 256 roots is a static computed at start** from 1,753, not 256 literals: the mutant with another root
  is killed, and nobody has to read a table.

## 2. The gate's test

`tests/commands/mldsa.sh`, six checks. `tests/programs/mldsa_driver.cho` reads one case a line and prints one answer
a line; each check turns a file somebody else made into such lines with `awk`, and compares the answers and their
number.

| Check | Source | Cases |
|---|---|---|
| NIST's ACVP sigVer samples (`tests/vectors/acvp/ML-DSA-sigVer-*`) **[read]** | usnistgov/ACVP-Server at `c719d09b` (2026-12-01) | 45 external pure (with a context), 45 internal, 45 internal with an external mu: 27 taken, 108 refused, as the file says. The 45 HashML-DSA cases are counted and not run |
| Wycheproof (`tests/vectors/wycheproof/mldsa_{44,65,87}_verify_test.json.gz`) **[read]** | C2SP/wycheproof at `c0cfeee0` | 180 + 210 + 241 = 631: 227 valid, and 404 invalid each refused with the tag of its fault (12 keys and 9 signatures of a wrong length, 15 contexts over 255 bytes, and 368 bad signatures: a norm over its bound, a malformed hint, a modified signature, boundary cases) |
| A hint position written twice | Wycheproof's 227 valid signatures, each edited by the driver | the last hint position of the first row that has one is written twice and every later position moves down: 217 refused, `mldsa-bad-signature`; 10 have no room in the hint and are left out |
| Every length | made by the test | lengths 0 to 5,000 of the key and of the signature at each level, 0 to 300 of the context, 0 to 100 of mu, and the 98 levels from 0 to 100 that are none of the three: 31,310 calls, each refused with the tag of its argument; and a work area one word short, for each entry and level |
| Bytes nobody chose | made by the test | 600 random keys and signatures, and 600 random keys with a well-formed signature whose z is 0 and whose hint is empty, which reach the comparison of the commitment hash. No trap, every one refused, no word left in the work area |
| No system | `tests/programs/mldsa_bare.cho` | builds for `aarch64-none-elf`; `cancho authority` says "performs nothing" |

**What the files could not test, and why.**

1. **HashML-DSA (45 of NIST's 180 cases) is not built**, so not run: RFC 9881 forbids it in certificates and neither
   TLS nor SSH uses it (`mldsa.md` §4.1, §6.1).
2. **The files did not catch a hint position written twice [measured].** The mutant that lets a position equal the
   one before it (FIPS 204 algorithm 21 asks that they increase) passed NIST's samples and all 631 of Wycheproof's
   cases: none of them is a valid signature with a position repeated at the end of a row. It matters: where the repeated position
   is the last of its row, reading the positions in order still gives the honest hint, so that signature verifies
   under the mutant: a second, different encoding of a valid signature, which strong unforgeability forbids. The
   driver now makes exactly that edit to every valid Wycheproof signature, and the mutant accepts 217 of 217 of them
   where the module refuses all. It is in the gate (`mldsa_refuses_a_hint_position_written_twice`).
3. **Nothing here signs**, so NIST's keyGen and sigGen files and Wycheproof's sign files wait for slice 3. Every
   valid signature the gate verifies was made by somebody else.

## 3. The differential

`scripts/mldsa_differential.py`, against pyca/cryptography 51.0.1 (OpenSSL's ML-DSA inside the wheel). For each of
10,000 random cases, at a level drawn from the three, a key from a random seed signs, there, a random message (0 to
300 bytes) with a random context (0 to 255 bytes); six verdicts are compared, here against there: the signature as
made, one bit of it changed, one bit of the message, one bit of the context (or a byte added to an empty one), one
bit of the public key, and random bytes of the signature's length.

**60,000 checks on the LLVM backend, 60,000 on the native one, 0 differences [measured]**; 10,000 of each were valid
there and taken here.

## 4. Mutants

`scripts/mldsa_mutants.py` builds the module with one bug and runs `tests/commands/mldsa.sh` itself on it; a mutant is
killed when the transcript changes. **52 mutants, 52 killed [measured]**, none argued: the
arithmetic modulo q (the root, the bit-reversed order, the reduction's folds, the conditional subtraction), both
transforms, `c·t1` and the unpacking of `t1` (the shift by d, the offset), the encoding of `w1` (two values a byte in
the other order, six bits packed as five), the matrix (rho, the row and the column in the other order, the top bit
of a candidate, the hash, the stream begun again), `SampleInBall` (the signs, a position drawn again, one 1 short,
`c̃` cut to 32 bytes), `z` (a value at the bound, the norm unchecked, the sign), the hint (each check of its encoding,
and its use), `Decompose` and `UseHint` (each constant and the wrap at 43), mu and tr, the comparison of `c̃`, the
lengths, the level, and the work area left as it was. The first run killed 51: the one left was the repeated hint position, which is
what §2's third check is for; it kills that mutant on 217 cases of 217.

## 5. What it costs

An Apple M4 Max, one core, the least of 5 runs of 2,000 verifications of one valid Wycheproof case through the
driver, less the time the driver takes to read the same line and do nothing **[measured]**:

| | LLVM backend | native backend | OpenSSL 4.1.0 (`mldsa.md` §5.3) |
|---|---|---|---|
| ML-DSA-44 | 97 µs | 333 µs | 50 µs |
| ML-DSA-65 | 157 µs | 465 µs | 78 µs |
| ML-DSA-87 | 286 µs | 758 µs | 117 µs |

On LLVM, 1.9 to 2.4 times OpenSSL; the cost
grows with k times l (16, 30, 56 entries of the matrix), as the matrix is made from SHAKE128 on each call. A TLS
handshake with an ML-DSA chain verifies two or three signatures, so under a millisecond on LLVM. The native backend is
3 times LLVM, as it is for `std.mlkem`; nothing here was tuned for it. The object for `aarch64-none-elf` is 19,896
bytes of code on LLVM and 24,176 on the native backend (with `std.keccak`), with no division instruction in either.

## 6. Not done here

- **A consumer.** Nothing in `packages/` imports the module: `packages/x509` and the TLS client are slice 2.
- **Key generation and signing**, and the constant-time audit that must come with them: slice 3.
- **The time on a Raspberry Pi 4**, and on Linux and x86-64: the gate runs there in CI; the Pi waits for a consumer
  on cancho-os.
- **The design's other gates for verification** that are not in this slice: a lying TLS server and the interop
  matrix are slice 2's.

## 7. Commands

```sh
sh scripts/build-standalone.sh --out /tmp/cancho-out --rev $(git rev-parse HEAD)
sh tests/commands/mldsa.sh /tmp/cancho-out/cancho /tmp/mldsa-work             # the gate's test, alone
/tmp/cancho-out/cancho build tests/programs/mldsa_driver.cho --std -o /tmp/mldsa_driver
/tmp/cancho-out/cancho build tests/programs/mldsa_driver.cho --std --backend native -o /tmp/mldsa_driver_native
python3 scripts/mldsa_differential.py /tmp/mldsa_driver                       # needs pyca/cryptography 51 or later
python3 scripts/mldsa_differential.py /tmp/mldsa_driver_native
python3 scripts/mldsa_mutants.py /tmp/cancho-out/cancho                       # about 20 minutes
```

The cost: the driver's `T <level> <count> <pk> <msg> <sig>` verifies one case `count` times, and `N` reads a line and
does nothing; a call's time is the difference between 2,000 calls and 0, the least of five runs.
