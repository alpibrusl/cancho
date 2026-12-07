# `std.mlkem`: ML-KEM-768, and the hybrid key exchange in TLS and SSH

> **Status: all seven slices built ([`keccak.md`](keccak.md), [`mlkem-results.md`](mlkem-results.md), [`mlkem-audit.md`](mlkem-audit.md), cancho-ssh's hybrid exchange (§8), the TLS server's ([`tls-server.md`](tls-server.md) §14), the TLS client's and the setting ([`tls-parity.md`](tls-parity.md) §7), and the matrix with an OpenSSL that has the group, in CI (§10, slice 7)). Since then ([#980](https://github.com/alpibrusl/cancho/pull/980)): Chrome against the server, rustls with the group and four public services against the client. Not independently reviewed. One real board has run the hybrid, as an SSH server: cancho-os 0.0.106 on a Raspberry Pi 4, 2026-12-05, one board and one session, where OpenSSH 10.0p2 logged in by `mlkem768x25519-sha256` (cancho-os [`docs/ssh.md`](https://github.com/alpibrusl/cancho-os/blob/main/docs/ssh.md), "The hybrid key exchange"); its time there is not measured, and TLS's hybrid has run on no board. (This line said "no real board has run the hybrid" until 2026-12-07.)** The owner's word, 2026-12-04: cancho is to be
> ready for post-quantum, because companies now ask for it. That reopens the decision of
> [`tls-parity.md`](tls-parity.md) §6.9 ("not now, with triggers"), which was written from another question: whether any
> *server* requires the hybrid. A *customer* asking is the trigger it named last. This document is the design that
> section said a build would need, widened to the two other places a key is agreed: the TLS server and
> [cancho-ssh](https://github.com/alpibrusl/cancho-ssh), the SSH server of
> [cancho-os](https://github.com/alpibrusl/cancho-os).
>
> Claims are marked **[measured]** (run here, with the command in §12), **[read]** (from a source named beside it),
> **[memory]** (a fact about a standard that could not be re-read from this session, to be re-read before the code that
> depends on it) or **[choice]** (a decision, listed again in §11 when it is a person's).
>
> *Decided (2026-12-04): the owner took the five proposals of §11 as they stood.*

---

## 1. What is asked, and what "ready" means

A large enough quantum computer breaks every public-key algorithm cancho uses today, by Shor's algorithm. It does not
break the symmetric ones: Grover's algorithm halves a key's strength at most, and AES-256, ChaCha20 and SHA-256/384/512
stay as they are.

The two kinds of public-key use fail at different times:

- **Key exchange fails backwards.** A connection recorded today can be decrypted the day the machine exists
  ("harvest now, decrypt later"). So this is urgent wherever what is sent must stay secret for years.
- **Signatures fail forwards only.** A signature is forged on the day the machine exists, and not before. A handshake
  that was authentic in 2026 stays so.

What the three repositories agree keys with today **[read]**:

| Where | Key exchange | Signatures |
|---|---|---|
| `packages/tls`, client and server (`message.cho`, `hello.cho`) | X25519, P-256, P-384 | Ed25519, ECDSA P-256/P-384, RSA |
| cancho-ssh at `e2e8386`, a server (`src/kex.cho`) | `curve25519-sha256` only | host key and user keys `ssh-ed25519` only |
| cancho-os | SSH in (cancho-ssh); TLS out (`fetch`, `agent`, over `packages/tls`) | as above; `install` is by a SHA-256 a person types, which is not a signature |

**"Ready" is three things, in this order [choice]:**

1. **Every key exchange can be hybrid**: X25519 and ML-KEM-768 (FIPS 203) together. This document.
2. **A caller can require it and can show which was used**: a policy and an accessor (§7.4), because a company that
   asks for post-quantum will ask for the evidence next.
3. **Signatures (ML-DSA, FIPS 204)** are a later document (§9). They are less urgent for the reason above, and
   nothing cancho talks to can use them yet.

**Hybrid, not ML-KEM alone [choice].** The secret is derived from both exchanges, so it holds if either does. Lattice
cryptography is young next to elliptic curves, and a new implementation is where mistakes are; X25519 beside it means a
mistake in `std.mlkem` cannot make a connection weaker than it is today.

**768, not 1024 [choice].** ML-KEM-768 with X25519 is the group TLS standardised and the one OpenSSH uses by default
(§7, §8). ML-KEM-1024 is what NSA's CNSA 2.0 asks of national-security systems, with other groups
(`tls-parity.md` §6.9 **[read]**). The module is written over the rank `k` so that 1024 is a parameter, and only 768 is
exposed and tested until someone asks for the other.

## 2. Who needs which operation

ML-KEM has three operations. Key generation makes an encapsulation key `ek` (1,184 bytes) and a decapsulation key.
Encapsulation takes `ek` and 32 random bytes and makes a ciphertext (1,088 bytes) and a 32-byte secret. Decapsulation
takes the decapsulation key and the ciphertext and gives the same secret.

| Asker | Generates | Encapsulates | Decapsulates |
|---|---|---|---|
| cancho-ssh (a server), so cancho-os's way in | | yes | |
| `packages/tls` server | | yes | |
| `packages/tls` client, so cancho-os's `fetch` and `agent`, `packages/http-client` | yes | | yes |

Two consequences:

- **Encapsulation has two askers and holds no key.** Its secrets are the 32 random bytes and what is derived from
  them, used once. That is CONTRIBUTING's bar for a feature, and the smaller constant-time surface. It goes first.
- **Decapsulation is the secret-key half**: the Fujisaki-Okamoto re-encryption, the comparison and the implicit
  rejection, all on a key. It has one asker with three programs behind it, and goes second, behind its own audit.

## 3. The spike

`tests/programs/mlkem_spike.cho` is ML-KEM-768 whole (key generation from a seed, encapsulation, decapsulation) over a
Keccak written for it: 711 lines with its driver, 579 without. `scripts/mlkem_spike.py` checks it against
pyca/cryptography 50.0.1's ML-KEM-768, a second implementation (OpenSSL's, inside the wheel). **It is a spike and not
the module:** no audit of its branches or its timing was made, and it is deleted by the PR that lands `std.mlkem`.

*Slice 2 deleted it, as said: `tests/programs/mlkem_spike.cho` and `scripts/mlkem_spike.py` are in the history at
commit `9a860a6` and nowhere else. What this section measured is kept as it was written; the module's own numbers are
in [`mlkem-results.md`](mlkem-results.md) §5 (an encapsulation: 382 µs here, 97 µs there, 94 after slice 3).*

**It is right [measured].** 300 random cases on each backend (LLVM and native, x86-64), 600 in all, 0 differences. A case
checks four things:

- the encapsulation key made from a seed is the reference's, byte for byte;
- the reference decapsulates the spike's ciphertext to the spike's secret;
- the spike decapsulates its own ciphertext to that secret;
- the spike decapsulates the reference's ciphertext to the reference's secret. In half the cases one bit of that
  ciphertext is flipped first, and both must then give the same *other* secret: the implicit rejection.

**What it costs [measured].** One core of a Xeon at 2.10 GHz, minimum of 5 runs of 2,000 operations:

| | LLVM backend | native backend | OpenSSL through pyca, same machine |
|---|---|---|---|
| key generation | 382 µs | 1,181 µs | 106 µs |
| encapsulation | 382 µs | 1,212 µs | 54 µs |
| decapsulation | 430 µs | 1,307 µs | 44 µs |
| SHA3-256 of 1,088 bytes (9 permutations) | 48.6 µs | 145.6 µs | |

**What it found:**

1. **Keccak is where the time is.** An encapsulation runs 62 permutations (9 to hash `ek`, 1 for the coins, 45 for the
   matrix, 7 for the noise). At 5.4 µs each that is 335 of the 382 µs, 88%. The spike's permutation is the textbook
   loop, with a `%` for every index; an unrolled one is §4's first measurement. The polynomial arithmetic is not the
   problem.
2. **A hexadecimal literal with its top bit set is refused** (`0x800000000000808a`: "a literal must fit the type").
   Keccak's round constants are written as two halves, `0x80000000 << 32 | 0x0000808a`, as `std.crypto`'s SHA-512
   constants are.
3. **No division instruction, on any of the four.** `x / 3329` and `x % 3329` compile to a multiplication on both
   backends, for x86-64 and for `aarch64-none-elf` (no `div`, `idiv`, `sdiv` or `udiv` in the objects). That is the
   compiler's choice today and nothing promises it, which is how KyberSlash happened to others. The spike uses neither
   operator on a coefficient (a Barrett multiplication instead), and §5.3 makes that the rule.
4. **It builds for the bare target and holds no authority.** The three operations with a `main` that reads nothing
   build with `--target aarch64-none-elf --emit obj` on both backends: 21 KB of code, and the only undefined symbols
   are the two heap bounds of the link script. `cancho authority` says "performs nothing".
5. **The work area is 53 KB** (26 polynomials of 256 words), because the spike keeps the whole matrix. A region holds
   one 64 KiB chunk ([`region-limit.md`](region-limit.md)), so this does not fit beside a kernel's other buffers. §5.4
   sets a smaller target.

**What it did not do.** It asks for 840 bytes of each matrix entry's stream at once and would trap if they were not
enough (they give 455 coefficients on average where 256 are needed; the module squeezes block by block instead). It checks no
input. It has no vectors but the reference's own answers, no mutants, and no timing test.

## 4. `std.keccak`

> *Built: [`keccak.md`](keccak.md). Two things below were changed by the build and are corrected here: the general
> `start` is private, behind four named starts (no caller can hold a rate the code was not written for), and a state
> is 29 words. The cost: a whole SHA3-256 of 32 bytes is 0.48 µs on the LLVM backend, where the spike's permutation
> alone was 5.4 µs.*

`std` had no SHA-3. ML-KEM needs four functions of it, and ML-DSA would need the same (§9), so it is a module of its
own.

```cancho
keccak.state_len() -> [] int
keccak.start_sha3_256(st: &! [int]) -> [] int        // and start_sha3_512, start_shake128, start_shake256
keccak.absorb(st: &! [int], data: & [byte]) -> [] int
keccak.squeeze(st: &! [int], out: &! [byte]) -> [] int                   // may be called again
keccak.sha3_256(m, out)   keccak.sha3_512(m, out)   keccak.shake128(m, out)   keccak.shake256(m, out)
```

- **The state is the caller's `[int]`**, as every hash of `std.crypto` has it: 25 lanes, the position, the rate, the
  suffix, and room for the permutation's five column sums. No allocation.
- **One permutation, unrolled [choice]**: the 24 rounds as straight-line code over 25 locals, no index computed with
  `%`. The target is the share of §3 falling from 88% to under half; the number is reported by the slice.
- **Constant time by construction.** The permutation is `^`, `&`, `~` and rotations by constants: no addition, so no
  overflow check; no branch or index on data. The rotation is `(x << n) | ((x >> (64 - n)) & ~(-1 << n))`, since `>>`
  is arithmetic ([`bitwise.md`](bitwise.md) §2).
- **It asks the processor nothing.** `std.crypto.sha256` asks `hw_sha256()` first, and cancho-ssh had to carry its own
  SHA-256 for the kernel because of it (its `docs/design.md` §1 **[read]**). `std.keccak` is software only and builds
  for `aarch64-none-elf` from its first PR, with that build in the gate. ARMv8.2's SHA-3 instructions are a later
  question, asked only if a measurement on a board asks it.

**Gates:** NIST's SHA-3 and SHAKE byte-oriented vectors (short, long and Monte Carlo); a differential against Python's
`hashlib` over random lengths around every multiple of each rate; a mutant for each of θ, ρ, π, χ, ι, the padding byte,
the last-byte bit and the rate; absorbing and squeezing in pieces of every size from 1 to twice the rate equal to one
call.

## 5. `std.mlkem`

### 5.1 The API

```cancho
mlkem.ek_len() -> [] int        // 1,184        mlkem.ct_len() -> [] int        // 1,088
mlkem.seed_len() -> [] int      // 64           mlkem.work_len() -> [] int

mlkem.public_key(seed: & [byte], ek: &! [byte], work: &! [int]) -> [] int
mlkem.encapsulate(ek: & [byte], coins: & [byte], ct: &! [byte], secret: &! [byte], work: &! [int]) -> [] int
mlkem.decapsulate(seed: & [byte], ct: & [byte], secret: &! [byte], work: &! [int]) -> [] int
```

- **Every function is pure (`[]`).** Randomness is the caller's: 64 bytes for a key, 32 for an encapsulation, as
  `std.x25519` takes its 32. So the module runs in a kernel that owns its own generator, and a test is deterministic.
- **The key that is kept is the 64-byte seed [choice]**, FIPS 203's `d || z`, and not the expanded 2,400 bytes.
  `decapsulate` expands it into `work`. This costs a key generation more per decapsulation (to be measured; the spike's
  is 382 µs before §4's work), and it means a TLS slot keeps 64 secret bytes where it keeps 32 today instead of 2,400
  ([`tls-memory.md`](tls-memory.md) counts every byte of a slot). It is also the one format with no malformed keys:
  any 64 bytes are a key.
- **`work` is cleared before every return**, on success and on refusal.

*As built (slice 2):* the API also has `coins_len()`, `secret_len()` and `refusal_tag(code)`; every function answers 0
or a negative code. `work_len()` is 2,080 words. The cost of keeping the seed was measured: a decapsulation is
161 µs, of which 78 are the key made again ([`mlkem-results.md`](mlkem-results.md) §5); 148 and 73 after
slice 3.

### 5.2 What is checked, and the tags

| Refusal | When |
|---|---|
| `mlkem-key-length` | `ek` is not 1,184 bytes |
| `mlkem-key-range` | a coefficient of `ek` is 3,329 or more (FIPS 203 §7.2, the modulus check) |
| `mlkem-ciphertext-length` | `ct` is not 1,088 bytes |
| `mlkem-seed-length`, `mlkem-coins-length` | the caller's bytes are the wrong length |
| `mlkem-work-length`, `mlkem-output-length` | *added by slice 2:* `work` is under `work_len()` words; `ek`, `ct` or `secret` is not exactly its length |

A ciphertext of the right length is never refused: a wrong one gives a secret that agrees with nobody, by design of
the algorithm. No input reaches a trap: every product of two coefficients is under 2^24, every shift amount is a
constant, and every index is a loop counter. The gate has a no-trap test over random bytes of every length from 0 to
2,500 for each argument.

*As built:* the test is two. Every length from 0 to 2,500 of each argument is answered by a length check before a
byte is read, so those 12,505 calls use bytes of a pattern and compare the tag; random bytes are where they can
matter, at the right lengths (900 calls). [`mlkem-results.md`](mlkem-results.md) §2.

### 5.3 Constant time

**Secret:** the seed and what is expanded from it (the vector `s`, the noise, `z`), the coins and what is expanded from
them, the message, the shared secret, and in decapsulation the result of the comparison. **Public:** `ek` (so the
matrix and `t`), the ciphertext.

The rules, each with the failure it is written against:

1. **No `/` and no `%` on a value derived from a secret.** Reduction and compression multiply by ⌊2^24 / 3329⌋ = 5,039
   and correct by one under a mask. KyberSlash recovered keys from exactly this division in the reference code
   (`tls-parity.md` §6.9 **[read]**). The audit searches the module's functions for a division instruction on both
   architectures and both backends, and a mutant that writes `% 3329` in the compression must be caught by it.
   *Wrong, and corrected by slice 3: no object shows that mutant, because both compilers make a multiplication of
   a division by a constant. The rule is held on the source, where the gate checks it; the objects are the second
   look ([`mlkem-audit.md`](mlkem-audit.md) §2).*
2. **Every mask made from a secret passes through `value_barrier` once** ([`value-barrier.md`](value-barrier.md) §4).
   LLVM turned `x & mask` into a branch in `std.ecdh`; the conditional subtraction of 3,329, the message bit that
   becomes a coefficient, and the selection between the secret and the rejection secret are the same shape. The
   message bit is named because clang did this to it in the reference implementation in 2024 **[memory]**.
3. **The ciphertext comparison ORs every byte** and branches on nothing; the selection that follows reads both
   candidates.
4. **Sampling the matrix rejects candidates, and that is variable time on purpose.** It is a function of `ek`'s public
   seed only.
5. **No index depends on a secret.** The noise sampler reads bits by position and adds them.

*Slice 3 added a sixth, from what it found:* **6. Arithmetic on a secret is `wrapping_add`, `wrapping_sub` or
`wrapping_mul`.** A checked `+`, `-` or `*` is followed by a conditional jump to the trap; it is never taken, and it
is still a jump on a flag made from a secret, which Valgrind reports 72,064 times in one encapsulation
([`mlkem-audit.md`](mlkem-audit.md) §1).

### 5.4 Memory

The spike's 53 KB comes from keeping nine polynomials of matrix. The module makes each entry as it is multiplied and
drops it **[choice]**, so an operation holds the secret vector (3 polynomials), an accumulator, one matrix entry, one
polynomial of noise and one of scratch.

**Target: `work_len()` at most 2,150 words (17 KB)**, eight polynomials and the sponge, to be measured by the slice.
*Measured by slice 2: 2,080 words, 16,640 bytes. And one thing this section had wrong: not everything is in `work`.
A sponge takes and gives bytes and `work` is words, so each operation also has a region of 612 bytes of its own,
written over before it ends, as `std.x25519` has. A caller on a bare machine gives room for that region too.*
The two tables of constants (256 words) are a `static`. Two bounds make this a requirement and not a wish:

- `ecdh.work_len()` is 77 KB of words that a TLS handshake already leases (`tls_slot.ints_len()` **[read]**). Under it,
  ML-KEM uses the same lease and no slot grows by a word.
- cancho-ssh allocates its key exchange's scratch in a region of its own, one 64 KiB chunk, inside a kernel
  (`src/kex.cho` **[read]**).

### 5.5 Size

`std/keccak.cho` about 300 lines and `std/mlkem.cho` about 550, from the spike's 579 for both with no checks and no
streaming. *As built: 355 and 643 (659 after slice 3).* Neither is near the 2,000-line budget.

## 6. Gates for `std.mlkem`

In the order they are built. None of the vector files could be fetched from this session, so their counts are filled
in by the slice.

*Slice 2 fetched them and built the rows down to the mutants; the counts are in
[`mlkem-results.md`](mlkem-results.md) §2 to §4. Two rows promised more than the files can give, and are corrected
here:*

- *NIST's decapsulation and decapsulation-key-check groups give the standard's 2,400-byte key and no seed, so a
  module that keeps the seed (§5.1) cannot run them. Key generation, encapsulation and the encapsulation key check
  are run; decapsulation is compared by Wycheproof's cases, which give seeds, by the accumulated hash and by the
  differential.*
- *CCTV's files are of the draft of the standard, which made a key from `d` alone. Its keys from seeds and its
  accumulated hashes are not reached by an implementation of FIPS 203. What starts from `ek` is run (the
  encapsulations, the 780 keys that are not reduced), and the accumulated hash is the one in Go's `crypto/mlkem`,
  made the same way from the standard. It runs in the gate, at 10,000, because a mutant passed every file and not
  it.*

| Evidence | What it must show |
|---|---|
| NIST ACVP ML-KEM vectors, the 768 groups: key generation, encapsulation, decapsulation, and the key checks | every answer equal; every key the vectors call invalid refused with the tag its reason names |
| Wycheproof's ML-KEM-768 files | valid cases equal; invalid keys and lengths refused |
| Valsorda's CCTV cases (`tls-parity.md` §6.9 **[read]**): the "unlucky" matrix streams that need more than three blocks, the keys with a coefficient at or above the modulus, the accumulated hash of 10,000 runs | equal; refused; equal |
| `scripts/mlkem_differential.py` against pyca/cryptography, as §3 but 10,000 cases a backend and both rejection paths | 0 differences |
| `scripts/mlkem_mutants.py`: the NTT's constants and its two loops, the base multiplication's sign, each compression width, the noise's bit order, the matrix's index order (the transposition), the domain byte of the seed, the modulus check, the comparison, the rejection's selection, each mask | all killed, or argued one by one |
| the branch audit ([`scripts/chacha20_branches.py`](../scripts/chacha20_branches.py) over the module's functions) and the division audit of §5.3, LLVM and native, x86-64 and AArch64 | no conditional jump but a loop counter's or a trap's; no division |
| ctgrind, as [`scripts/curve25519_ctgrind.sh`](../scripts/curve25519_ctgrind.sh): the seed, the coins and the message marked undefined; and a control with a planted branch | 0 reports; the control reported |
| a dudect timing test, as [`scripts/ecdh_timing.py`](../scripts/ecdh_timing.py): a fixed seed against random ones for `decapsulate`, fixed coins against random for `encapsulate`, a valid ciphertext against an invalid one | max \|t\| under 4.5, with the machine and its load said |
| the native backend's trace ([`native-backend.md`](native-backend.md) §23, `tests/commands/ct_trace.sh`) | the same trace for four secrets |
| the no-trap test of §5.2; the build for `aarch64-none-elf`; `cancho authority` | no trap; builds; "performs nothing" |

*Slice 3 ran the four constant-time rows; [`mlkem-audit.md`](mlkem-audit.md) has what each showed. Three are
corrected by it: the branch audit's script finds functions by a name the objects no longer carry, so Valgrind and
the trace are the branch audit, and a trap's jump is not let through either; the `% 3329` mutant is caught on the
source and by no object; and the timing test uses one key, since the time to make a key again depends on its public
seed of the matrix.*

**The constant-time rows are a gate of their own PR, before any consumer** (§10). That is what
`tls-parity.md` §6.9 asked of a build: "the constant-time audit as its first gate".

## 7. TLS: the group X25519MLKEM768

From `tls-parity.md` §6.9 **[read]**: code point 0x11EC; the client's share is `ek` then its X25519 share, 1,216
bytes; the server's is the ciphertext then its X25519 share, 1,120 bytes; the shared secret is ML-KEM's then X25519's,
64 bytes, where the key schedule takes the 32 of X25519 today.

### 7.1 The server

- `hello.group_bit` gains the group, and `share_group` prefers it when the client sent a share of it **[choice]**.
- The share must be exactly 1,216 bytes. `ek` is checked (§5.2); a refusal is `illegal_parameter`, as a point off its
  curve is.
- ~~It draws 32 bytes of coins and an X25519 scalar~~ *Corrected by the build: it draws nothing more than the slot's
  32 secret bytes, and derives the X25519 scalar and the coins from them with two labels (`"hybrid x25519"`,
  `"mlkem coins"`); the 32 bytes themselves are no key. See the rule under §7.2.* It answers 1,120 bytes. `max_client_hello` is already 16,384
  (`hello.cho` **[read]**: it was sized for this share), so only the ServerHello's bound grows.
- **No HelloRetryRequest to get the hybrid** when the client listed the group and sent only a classical share
  **[choice]**, unless the policy of §7.4 requires it. A retry costs a round trip, and whether that is worth it is the
  operator's call. *Built so; OpenSSL 3.5.9 was measured to do the other thing, a retry for the hybrid
  (`tls-server.md` §14.4), so a client that lists the hybrid and sends X25519 alone gets the hybrid from OpenSSL and
  X25519 from this server.*

*Built: [`tls-server.md`](tls-server.md) §14, with what was not run.*

### 7.2 The client

- `supported_groups` lists the hybrid first.
- **It sends two shares [choice]: the hybrid and X25519.** Today it sends one (`message.cho` **[read]**). With one
  hybrid share, a server without ML-KEM answers with a HelloRetryRequest, and the evidence of §6.9 is that most still
  are without it. With two, no server costs a round trip more than today. The price is 1,220 bytes on every
  ClientHello and one key generation a handshake.
- The ML-KEM seed and the hybrid's X25519 scalar are derived from the slot's 32 secret bytes with labels
  (`"mlkem seed"`, `"hybrid x25519"`), as `slot.new_ecdh_share` derives the P-256 scalar after a HelloRetryRequest
  **[read]**. So a slot holds no more secret than today, and the two shares do not use one X25519 key.
- **A rule the server's build found, which this section had wrong by omission.** The classical X25519 share's
  scalar is the slot's 32 secret bytes today. If the hybrid's secrets were derived from those same bytes, a quantum
  computer that finds the classical share's scalar from its public key would hold the bytes the ML-KEM seed is
  derived from, and the hybrid would be worth X25519 alone. So with the hybrid offered or required, **no share's
  secret is the slot's bytes:** the classical scalar is a third derivation (`"x25519"`), and what is found from a
  public key leads HKDF nowhere. With the setting `off`, the hello and its scalar are today's to the byte.
- `max_client_hello` (`message.cho`) grows by 1,220. A ClientHello no longer fits one TCP segment. That is allowed, and
  it is where Chrome met middleboxes that assumed otherwise (§6.9 **[read]**); the caller can turn the hybrid off.
- The server's share must be exactly 1,120 bytes, else `illegal_parameter`.

*Built: [`tls-parity.md`](tls-parity.md) §7, with what was not run. `max_client_hello` grew by 1,222 (the entry's four bytes and the group's two with the share), not 1,220.*

### 7.3 What does not change

TLS 1.2 has no hybrid group, so a caller that requires post-quantum gets TLS 1.3 or nothing. Certificates and
`CertificateVerify` are as they are (§9). Resumption keeps `psk_dhe_ke`, with the hybrid as the exchange. With the
group turned off, every existing suite must pass byte for byte as it does now.

### 7.4 Requiring it, and showing it

- **A setting of three values [choice]:** `off` (today's hello, to the byte), `offer` (the default: §7.1 and §7.2), and
  `require` (a handshake that would finish on a classical group is refused instead, with its own tag,
  `tls-pq-required`; a server then sends a HelloRetryRequest for the hybrid before it gives up).
  *Built as `tls.set_post_quantum(engine, tls.pq_off() | pq_offer() | pq_require())`; a value that is none of the
  three is `tls-pq-config`. One thing the build decided that this did not say: a client under `require` still lists
  the classical groups, and sends no share of them, so that a server without the hybrid answers in a way the client
  can name (`tls-pq-required`) where a hello listing the hybrid alone got only an alert
  ([`tls-parity.md`](tls-parity.md) §7.1).*
- **An accessor, `tls.group(ints)`**, answers the group a connection agreed on, so a program can write it in its log.
  cancho-os's record of a connection out is the first place for it. *`tls.group(engine, slot)` existed already and
  answers 4588 (`tls.group_hybrid()`) for the hybrid; before the server has chosen it answers the client's first
  share's group. cancho-os's record does not write it yet.*

### 7.5 Gates

- The interop matrix of [`tls-parity.md`](tls-parity.md) and [`tls-server.md`](tls-server.md), each way, with the
  group: OpenSSL 3.5 or later (`s_server` and `s_client -groups X25519MLKEM768`), Go 1.24 or later **[memory]**, a current Chrome
  against the server, and one public host that offers it. **The OpenSSL of this machine is 3.0.13 [measured] and has
  no ML-KEM**: the CI runners need a newer one, and which they get is the first thing the slice finds out.
- The lying server and client (`scripts/tls_liar*.py`): each share one byte short and long, a coefficient at the
  modulus, the two halves in the other order, a ciphertext with a bit flipped (the handshake must fail at Finished, and
  not sooner in a way that tells which half was wrong).
- The differentials against `openssl s_client` and `s_server` for the same flights; the fuzz corpora extended; the
  mutants of `scripts/tls_mutants.py` extended.
- The cost of a handshake with and without, and the bytes per connection, measured as `tls-memory.md` did.

## 8. SSH: `mlkem768x25519-sha256` in cancho-ssh

**Why this asker is first.** OpenSSH added `mlkem768x25519-sha256` in 9.9 and made it the default key exchange in 10.0.
From 10.1 its client warns the user when a connection agrees on no post-quantum exchange (the `WarnWeakCrypto`
option, on by default) **[read: openssh.com `pq.html` and the 10.0 and 10.1 release notes, through a search]**.
cancho-ssh offers only `curve25519-sha256`. So every such client that logs in to cancho-os is told today that the
connection is weak. That is the gap a customer sees without asking.

**The exchange [memory].** The IETF document (`draft-ietf-sshm-mlkem-hybrid-kex`) could not be reached from this
session; what follows is to be re-read from it and from OpenSSH's `kexmlkem768x25519.c` before the code.
*Slice 4 built it as written here, and OpenSSH 10.0p2 and 10.2p1 and asyncssh log in with it, which is the judge
this section named:*

- the client sends `SSH_MSG_KEX_HYBRID_INIT` (30) with one string, `ek` then its X25519 key: 1,216 bytes;
- the server answers `SSH_MSG_KEX_HYBRID_REPLY` (31): the host key, one string of the ciphertext then its X25519 key
  (1,120 bytes), and the signature of the exchange hash;
- the shared secret is `K = SHA-256(ML-KEM's secret || X25519's secret)`, and it enters the exchange hash and the key
  derivation as a `string`, where `curve25519-sha256` encodes its secret as an `mpint`.

Whatever the re-reading corrects, the judge is OpenSSH's client logging in.

**What changes in cancho-ssh [read at `e2e8386`]:**

- `kex.kex_names` lists the new name first; `on_kexinit` remembers which was agreed.
- `kex.on_ecdh_init` accepts exactly 37 bytes of payload today. The hybrid's is 1 + 4 + 1,216 = 1,221. The same
  function takes both by the agreed name, and `hash_mpint(st, k)` becomes a string for the hybrid.
- The reply grows from under 192 bytes to 1 + 55 + 1,124 + 87 = 1,267. cancho-os asks for packets of 4,096
  (`ssh.bytes_len(4096)`, `src/sshd.cho` **[read]**), so both messages fit with room; a host that asked for less than
  about 1,300 is refused the name at `start`, not at the first client.
- The server only encapsulates. **There is no ML-KEM key in an SSH server**, only 32 bytes of coins from the
  generator it already draws its X25519 scalar from.
- Its scratch is a region, so §5.4's 17 KB is what makes this fit in the kernel.
- `cancho.toml` pins the compiler at `e9cbde8`, before `std.keccak` exists: the pin moves, and with it cancho-os's
  `SSH_REF`.
- The host key and user keys stay Ed25519: SSH has no post-quantum signature to agree on **[memory]** (§9).

*Built (cancho-ssh's `docs/design.md` §3 and §9, cancho-os's `docs/ssh.md`). What the build corrects here:*

- *OpenSSH prints its warning only when `KexAlgorithms` was not set by the user (`sshconnect.c`, read at 10.2p1).
  So "a 10.1 client prints no warning" is tested with the client's own list, and a check that pins
  `curve25519-sha256` and expects the warning can never see one.*
- *The names are the client's order, so a client that lists `curve25519-sha256` first gets it. The server's order
  only says which guess is right.*
- *The machine this was written on has OpenSSH 9.6, with no hybrid. Its client's hybrid is seen in cancho-ssh's CI
  (a job in an Ubuntu 26.04 container) and nowhere else; here the peer was asyncssh.*
- *Measured with asyncssh, 1,000 logins on a Xeon: 0.8 ms a login with the curve, 0.9 to 1.0 with the hybrid. The
  bare object's code is 135,188 bytes before and 148,959 after. In cancho-os the image grows by 16,400 bytes
  (native backend). The Pi 4's time is still not measured: no board was on the line.*

**Gates:** OpenSSH's client, 9.9 or later, logs in with `-o KexAlgorithms=mlkem768x25519-sha256`, and `ssh -v` names
it; a 10.1 client prints no warning; a client that offers only `curve25519-sha256` still logs in; a share one byte
short or long, and an `ek` with a coefficient at the modulus, are `ssh-bad-key-share`; a re-key uses the same path; the
package's mutants and its bare run (`scripts/bare_run.py`) pass. In cancho-os: `./keys.sh` and `tests/sessions.py`
unchanged, and the time of a login on the Pi 4, which nothing here measures. The kernel is built by the native
backend, where the spike's encapsulation is 1.2 ms on a Xeon **[measured]**; on a Cortex-A72 it is unknown until run.

## 9. What is not designed here

- **ML-DSA (FIPS 204) signatures**: verifying them in `packages/x509`, offering them in `signature_algorithms`, signing
  with them in the TLS server. No public certificate authority issues such certificates today **[memory]**, so the
  first asker would be a private PKI or a CNSA 2.0 requirement. It is a document of its own when one asks, and
  `std.keccak` is built so that it can be the second user. SSH host keys follow whatever OpenSSH standardises.
- **ML-KEM-1024**, the groups on P-256 and P-384, and ML-KEM with no classical half.
- **Hardware SHA-3 and a vectorised NTT.**
- **`packages/secp256k1`**: signatures, for whoever uses it; nothing here helps it.
- **AES-128-GCM stays offered.** Grover leaves it about 64 bits of quantum work in a model nobody can run in
  parallel; NIST counts it as its category 1. A caller under CNSA 2.0 wants AES-256 only, which is a cipher policy
  and not this document's.
- **cancho-quantum** can show Shor's algorithm on a toy key and count the gates for a real one. That explains why
  this work exists; it is not part of it.

## 10. Slices

Each is one PR with a row in [`ROADMAP.md`](ROADMAP.md), in this order:

| | Slice | Repository | Rough size |
|---|---|---|---|
| 1 | `std.keccak`, its gates, the permutation's cost measured. **Built:** [`keccak.md`](keccak.md) | cancho | 355 lines and vectors |
| 2 | `std.mlkem`: the three operations, the vectors, the differential, the mutants. The spike is deleted. **Built:** [`mlkem-results.md`](mlkem-results.md) | cancho | 643 lines and vectors |
| 3 | The constant-time audit of §6 as its own PR, with what it found written in this document. **Run:** [`mlkem-audit.md`](mlkem-audit.md) | cancho | four scripts, a gate test, and the module's arithmetic on secrets made wrapping |
| 4 | `mlkem768x25519-sha256` in cancho-ssh, then the pin in cancho-os and its tests. **Built:** cancho-ssh#3, cancho-os#173 (§8) | cancho-ssh, cancho-os | about 150 lines |
| 5 | The TLS server's hybrid. **Built:** [`tls-server.md`](tls-server.md) §14 | cancho | about 100 lines, 15 cases of the lying client, 12 mutants |
| 6 | The TLS client's hybrid, the setting and the accessor of §7.4. **Built:** [`tls-parity.md`](tls-parity.md) §7 | cancho | about 260 lines, 31 cases of the lying server and 14 of the lying client, 21 mutants |
| 7 | The interop matrix with the group, `tls-parity.md` §6.9 and the READMEs rewritten to say what is true. **Built:** a CI job on Ubuntu 26.04 (OpenSSL 3.5.5) that fails when a row of the group does not run, 39 rows of the client ([`tls-parity.md`](tls-parity.md) §7.2) and 91 of the server, 21 of them the group's ([`tls-server.md`](tls-server.md) §14.2). **Found:** cancho-os's kernel did not send the group, because it drives `tls_client` itself and the default of "offer" is the engine's; corrected in `tls-parity.md` §7.1 and in the kernel ([cancho-os#182](https://github.com/alpibrusl/cancho-os/pull/182), in QEMU only). cancho-ssh's README already said the exchange; nothing changed there | cancho, cancho-os | documents and CI, one call in cancho-os |

Slice 4 needs only encapsulation, so it can follow slice 3 while 5 and 6 are written.

## 11. Decisions for a person

*All five were decided as proposed, by the owner, on 2026-12-04.*

1. **The client sends both shares by default** (§7.2, proposed), or the hybrid only after a HelloRetryRequest
   (smaller hellos, and no post-quantum secrecy with a server that prefers what it was sent).
2. **`offer` is the default of §7.4** (proposed), or `off` until a caller turns it on.
3. **SSH before TLS** (§10, proposed, because OpenSSH warns today), or TLS first.
4. **768 only** (§1, proposed), or 1024 as well from the start.
5. **ML-DSA waits for an asker** (§9, proposed), or is scheduled now.

## 12. The spike's commands

*The two files are deleted (slice 2); these commands run at commit `9a860a6`.*

```sh
sh scripts/build-standalone.sh --out /tmp/cancho-out --rev $(git rev-parse HEAD)
/tmp/cancho-out/cancho build tests/programs/mlkem_spike.cho --std --backend llvm -o /tmp/spike_llvm
/tmp/cancho-out/cancho build tests/programs/mlkem_spike.cho --std --backend native -o /tmp/spike_native
python3 scripts/mlkem_spike.py /tmp/spike_llvm 300       # needs pyca/cryptography with ML-KEM
python3 scripts/mlkem_spike.py /tmp/spike_native 300
```

The program reads `<iterations> <operation> <hex>` (the hex is a 64-byte seed, 32 bytes of coins and a ciphertext),
prints the key, the ciphertext and three secrets, and then repeats one operation (1 key generation, 2 encapsulation,
3 decapsulation, 4 SHA3-256 of 1,088 bytes) `iterations` times; the times of §3 are the difference between a run with
2,000 and a run with 0. The division and bare-target checks were made on the same functions as a module of their own,
with `--emit obj`, `objdump -d` and `llvm-nm`.
