# `std.mlkem`: ML-KEM-768, built

> **Status: built, audited for constant time ([`mlkem-audit.md`](mlkem-audit.md)), and used by nothing yet. Not
> independently reviewed.** Slice 2 of
> [`mlkem.md`](mlkem.md) (ready for post-quantum): the three operations of FIPS 203 for the one parameter set, pure,
> on [`std.keccak`](keccak.md). Every answer of NIST's samples, Wycheproof's files and the hash Go publishes for ten
> thousand operations of each kind; 0 differences from pyca/cryptography in 50,000 checks a backend; 80 of
> 80 mutants killed and one argued (§4). *Slice 3, the constant-time audit of `mlkem.md` §6, has been run since:
> it changed the module's arithmetic on secrets to the wrapping forms, and §1, §4 and §5 below are of the module
> after it.*

Claims are **[measured]** (run on this change, with the command in §7) or **[read]** (from a source named beside it).

## 1. What is built

`std/mlkem.cho`, 659 lines, importing `std.keccak`, `std.bytes` and `std.bignum` (for the two functions that write
zeros) and nothing else:

```cancho
mlkem.ek_len()      // 1,184    mlkem.ct_len()      // 1,088    mlkem.seed_len()    // 64
mlkem.coins_len()   // 32       mlkem.secret_len()  // 32       mlkem.work_len()    // 2,080 words

mlkem.public_key(seed, ek, work) -> [] int
mlkem.encapsulate(ek, coins, ct, secret, work) -> [] int
mlkem.decapsulate(seed, ct, secret, work) -> [] int
mlkem.refusal_tag(code) -> [] &static [byte]
```

It is the API of [`mlkem.md`](mlkem.md) §5.1 with what the code needed added: the two lengths, and two refusals the
design did not list, `mlkem-work-length` (a work area under `work_len()` words) and `mlkem-output-length` (`ek`, `ct`
or `secret` not exactly its length). Every function answers 0 or a negative code, as `std.ecdh` does.

- **The key that is kept is the 64-byte seed.** `decapsulate` makes the key again each time. That costs what a key
  generation costs, 73 of its 148 µs (§5), and it is why two groups of NIST's samples cannot be run (§2).
- **The matrix is never held.** An entry is made from the stream, multiplied into a sum and written over. An operation
  holds eight polynomials: the secret vector (three), `t` (three), a sum, and one that is in turn a matrix entry, a
  polynomial of noise and a polynomial of the ciphertext.
- **Memory [measured]: `work_len()` is 2,080 words, 16,640 bytes**, under the 2,150 `mlkem.md` §5.4 set as the bound. A
  further 612 bytes are a region of the operation's own (the two hashes' outputs, one block of a stream, the two
  candidate secrets), written over before it ends, as `std.x25519` does with its scratch. *This corrects the design,
  which said everything would be in `work`:* `work` is words, and a sponge takes bytes. A caller on a bare machine
  needs room for one region of 612 bytes as well as the words.
- **The work area is zero at every return**, a refusal included. The test driver fills it with a pattern before each
  call and reports any word left.
- **The tables (256 words) are two statics computed at start** from the root of unity 17, not 256 literals: the
  mutant with another root is killed, and nobody has to read a table.

## 2. The gate's test

`tests/commands/mlkem.sh`, eight checks, 12 seconds. `tests/programs/mlkem_driver.cho` reads one case a line and
prints one answer a line; each check turns a file somebody else made into such lines with `awk`, and compares the
answers and their number.

| Check | Source | Cases |
|---|---|---|
| NIST's ACVP samples, ML-KEM-768 (`tests/vectors/acvp`) | usnistgov/ACVP-Server | 25 keys, 25 encapsulations, 10 key checks (5 taken, 5 refused) |
| Wycheproof (`tests/vectors/wycheproof/mlkem_768_*.json`) | C2SP/wycheproof | 100 keys from seeds; 201 cases of key and decapsulation (382 lines: 161 valid, 40 with a seed or a ciphertext of a wrong length, each refused with its tag); 265 encapsulations (133 answered, 132 refused: 112 keys not reduced, 20 of a wrong length) |
| CCTV's encapsulations (`tests/vectors/cctv`) | C2SP/CCTV | the intermediate-values case and the "unlucky" one whose matrix needs more than three blocks of the stream |
| CCTV's keys that are not reduced | C2SP/CCTV | 780: every value from 3,329 to 4,095 and every position, each refused `mlkem-key-range` |
| The accumulated hash | Go's `crypto/mlkem`, `TestAccumulated` | 10,000 keys, 10,000 encapsulations, 20,000 decapsulations (half of ciphertexts nobody made), into one hash: `8a518cc6...3f22fc` |
| Every length | made by the test | lengths 0 to 2,500 of each of the five arguments: 12,505 calls, the five of the right length answered, every other refused with the tag of its argument; and a work area one word short |
| Bytes nobody chose | made by the test | 300 random keys (refused: not reduced), 300 keys of random reduced coefficients (answered), 300 random ciphertexts (answered). No trap, no word left in the work area |
| No system | `tests/programs/mlkem_bare.cho` | builds for `aarch64-none-elf`; `cancho authority` says "performs nothing" |

**What the files could not test, and why.**

1. **NIST's decapsulation groups (20 cases) and Wycheproof's `semi_expanded` file (9) are not run.** They give the
   standard's 2,400-byte decapsulation key and no seed, and a seed cannot be found from that key. This is the price
   of keeping the seed, and it was not seen when `mlkem.md` §6 promised "the 768 groups: key generation,
   encapsulation, decapsulation, and the key checks". Decapsulation is compared by Wycheproof's 201 cases (which
   give seeds, and include the one where a comparison that stops at a zero byte goes wrong), by the accumulated hash
   and by §3.
2. **CCTV's keys and its accumulated hashes are of the draft.** The draft made a key from `d` alone; FIPS 203 §7.1
   hashes the rank after `d`. So the `ek` of a CCTV file is no longer the key of its `d` and `z` **[measured]**: the
   module's key for them differs, while its ciphertext for the file's `ek` and `m` is the file's. Only what starts
   from `ek` is run. The accumulated hashes on CCTV's page are not reached by any implementation of the standard;
   the gate uses the one in Go's source, made the same way (one SHAKE128 gives every input) from the standard, and
   Go's test hashes exactly what a seed-only API gives. `mlkem.md` §6 is corrected.
3. **The vector files alone were not enough [measured].** A mutant whose reduction estimates the quotient with 5,038
   in place of 5,039 gave every answer of every file: its result is wrong only for products above 9,777,273, and
   then only out of range, which later steps often put right. The accumulated run of 10,000 catches it (the hash
   differs, and a ciphertext does not open), 100 does not. So the accumulated run is in the gate at 10,000 and not as
   a script by hand.

## 3. The differential

`scripts/mlkem_differential.py`, against pyca/cryptography 50.0.1 (OpenSSL's ML-KEM inside the wheel). For each of
10,000 random seeds, five checks: the key is the other's; the other's ciphertext opens here to its secret; that
ciphertext with one bit changed gets here the secret it gets there; 1,088 random bytes do too; a ciphertext made here
opens there to the secret made here.

**50,000 checks on the LLVM backend, 50,000 on the native one, 0 differences [measured].** pyca takes no coins, so two
ciphertexts cannot be compared this way; the files of §2 do that (160 encapsulations with their coins, and the
accumulated 10,000).

## 4. Mutants

`scripts/mlkem_mutants.py` builds the module with one bug and runs `tests/commands/mlkem.sh` itself on it; a mutant is
killed when the transcript changes. **80 mutants, 80 killed [measured]:** the root of unity and both tables, the
reduction and the division, the transform's two loops and its constants, each term of the base multiplication, the
matrix's candidates, its indices and the transposition, the noise's bits and counters, the rank hashed after `d`, both
compressions' widths and rounding, the message's bits, each term of the encryption, the key check and each length
check, the work area left dirty, the comparison (a row skipped, a last byte skipped, stopping at a zero byte), the
selection (always one, always the other, the other way round, one bit short) and each input of the rejection's hash.

**One mutant survives and is argued, not killed:** decompression rounding down. Only `decapsulate` decompresses; the
change moves each coefficient of `u` and `v` by at most one, a few tens of noise against the 832 that changes a bit
of the message, and a ciphertext is answered by its message only when re-encrypting it gives the same ciphertext. An
answer changes only for an honest ciphertext within that margin of failing, which FIPS 203 puts at 2^-164
**[read]**. The script runs it and fails if it is ever killed, since that would make the argument wrong.

**What the script cannot see:** a change that only moves time (a mask without its `value_barrier`, a `%` where the
multiplication is), and whether the 612 bytes of the region are written over. Both belong to slice 3.
*Slice 3 answered both ([`mlkem-audit.md`](mlkem-audit.md) §2, §3 and §6), and ran this script again on the
module it changed: 80 of 80 killed, the one argued as argued.*

## 5. What it costs

One core of a Xeon at 2.10 GHz, the minimum of 5 runs of 3,000 calls through the driver, less the time the driver
takes to read the same lines and do nothing **[measured]**, after slice 3 (before it, with a checked operator on
every coefficient: 78, 97 and 161 µs on LLVM, 315, 404 and 731 on the native backend):

| | LLVM backend | native backend | the spike (`mlkem.md` §3), LLVM | OpenSSL through pyca |
|---|---|---|---|---|
| `public_key` | 73 µs | 259 µs | 382 µs | 121 µs |
| `encapsulate` | 94 µs | 341 µs | 382 µs | 47 µs |
| `decapsulate` | 148 µs | 576 µs | 430 µs | 36 µs |

The gain over the spike is `std.keccak`'s unrolled permutation, as `mlkem.md` §4 expected. `decapsulate` is 4 times
OpenSSL's because it makes the key again from the seed and OpenSSL keeps it expanded; `mlkem.md` §5.1 chose that for
64 bytes kept in place of 2,400, and a TLS or SSH handshake decapsulates once. The object for `aarch64-none-elf`,
the three operations with `std.keccak`, is 53 KB of code.

## 6. Not done here

- **The constant-time audit** was not done here and has been done since: [`mlkem-audit.md`](mlkem-audit.md).
- **A consumer.** Nothing in `packages/` imports the module.
- **ML-KEM-512 and ML-KEM-1024.** The code is written over a rank and exposes one.
- **The standard's expanded decapsulation key**, in or out. Asked for by nobody; it is what would let NIST's
  decapsulation samples run.

## 7. Commands

```sh
sh scripts/build-standalone.sh --out /tmp/cancho-out --rev $(git rev-parse HEAD)
sh tests/commands/mlkem.sh /tmp/cancho-out/cancho /tmp/mlkem-work             # the gate's test, alone
/tmp/cancho-out/cancho build tests/programs/mlkem_driver.cho --std -o /tmp/mlkem_driver
/tmp/cancho-out/cancho build tests/programs/mlkem_driver.cho --std --backend native -o /tmp/mlkem_driver_native
python3 scripts/mlkem_differential.py /tmp/mlkem_driver                       # needs pyca/cryptography with ML-KEM
python3 scripts/mlkem_differential.py /tmp/mlkem_driver_native
python3 scripts/mlkem_mutants.py /tmp/cancho-out/cancho                       # about 25 minutes
echo "A 10000" | /tmp/mlkem_driver                                            # the accumulated hash
```

A time of §5 is `K <seed>`, `E <ek> <coins>` or `D <seed> <ct>` repeated on 3,000 lines, less `N` with the same
bytes.
