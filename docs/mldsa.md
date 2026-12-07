# `std.mldsa`: ML-DSA signatures in `packages/x509`, TLS and SSH

> **Status: a design, no code.** The owner asked on 2026-12-07 to start on ML-DSA (FIPS 204), which
> [`mlkem.md`](mlkem.md) §9 left as "a document of its own when one asks". This is that document. Nothing in it is
> built; the sizes and the handshakes of §5 were made with OpenSSL, not with cancho. Not reviewed.
>
> Claims are marked as [`mlkem.md`](mlkem.md) marks them: **[measured]** (run for this document, with the command in
> §12), **[read]** (from a source named beside it, read on 2026-12-07), **[memory]** (a fact about a standard that was
> not re-read from this session, to be re-read before the code that depends on it), **[choice]** (a decision, listed
> again in §11 when it is a person's). One more: **[arithmetic]**, a number computed here from [read] sizes and not run.
>
> *Decided (2026-12-07): the owner took the five proposals of §11 as they stood.*
>
> *Slice 1 is built: [`mldsa-results.md`](mldsa-results.md).*

---

## 1. What is asked, and what it buys

`mlkem.md` §1 put signatures third in "ready for post-quantum", for a reason that still holds: **a signature fails
forwards only.** It is forged on the day a large enough quantum computer exists, and not before; a handshake that was
authentic in 2026 stays so. Key exchange, which fails backwards, is done (`mlkem.md`, all seven slices).

So ML-DSA buys nothing against a recording made today. What it buys is:

- **Being able to answer a customer who asks.** The owner's word of 2026-12-04 ("companies now ask for it") was about
  post-quantum in general; for signatures the askers `mlkem.md` §9 named are a **private PKI** that issues ML-DSA
  certificates, and a **CNSA 2.0** requirement (which asks for ML-DSA-87 **[memory]**). Neither has asked yet; the
  owner's request is to be ready before one does.
- **Keys that live long.** A root certificate or an SSH host key made in 2026 and kept for ten years must be replaced
  before the machine exists, not after. The later the switch, the shorter the window to roll every key.
- **SSH, where the other side moved first.** OpenSSH 10.6 enabled a hybrid ML-DSA signature (§4.4). A user whose key
  is of that type cannot log in to cancho-os today.

Three ways the work can be smaller than it looks:

1. **Verifying is all public data.** The public key, the message and the signature are public. No constant-time audit
   is needed to verify, only correctness and no traps on hostile input. It goes first (§3).
2. **`std.keccak` exists** ([`keccak.md`](keccak.md)): SHAKE128 and SHAKE256 are what ML-DSA hashes with, as ML-KEM
   did. `mlkem.md` §4 built it "so that it can be the second user".
3. **The CPU is not the cost; the bytes are.** OpenSSL verifies ML-DSA-65 in 78 µs on the machine of §5.3, where it
   verifies Ed25519 in 51 µs **[measured]**. An ML-DSA-65 signature is 3,309 bytes where Ed25519's is 64 (§4.1).

## 2. Where cancho signs and verifies today [read]

| Where | Verifies | Signs |
|---|---|---|
| `packages/x509` (`x509.cho`, `verify.cho`) | certificate signatures: RSA (PKCS #1 v1.5, PSS), ECDSA P-256/P-384/P-521, Ed25519, by the OID table of `x509.cho` | nothing |
| `packages/tls` client (`message.cho`, `client.cho`) | the server's CertificateVerify, for the schemes of `docs/tls-pure.md` §3.1 (0x0403 … 0x0807) | a client certificate's CertificateVerify, `ecdsa_secp256r1_sha256` only (`message.cho`) |
| `packages/tls` server (`server.cho`, `identity.cho`, `hello.cho`) | a client's CertificateVerify (`hello.client_scheme`) | its CertificateVerify, ECDSA P-256 by `std.ecdsa_sign` (`server.sign`) |
| cancho-ssh at `53b2af8` (main, 2026-12-07), server and since this week a client | user keys `ssh-ed25519` (`src/auth.cho`); the server's host key, in the client (`src/kex_client.cho`) | the host key, `ssh-ed25519` (`src/kex.cho`); a user key, in the client (`src/auth_client.cho`) |
| cancho-os (`docs/ssh.md`) | SSH users' keys, through cancho-ssh: "Only `ssh-ed25519` keys" | its host key, drawn from the board's generator when the port is first opened (32 bytes) |

The limits that ML-DSA's sizes meet **[read]**:

- `x509.max_certificate()` = 16,384 bytes, one certificate; `tls_message.max_certificates()` = 8.
- `tls_slot.hs_cap()` = 65,536: a handshake message, so the `Certificate` message (`docs/tls-pure.md` §5.2).
- `tls_identity.chain_cap()` = 16,384: the server's whole `certificate_list` for one identity ("a Let's Encrypt chain
  is about 3 KiB").
- `server.sign` writes the signature into 64 bytes in a region, and takes a SHA-256 **digest** of CertificateVerify's
  content, not the content.
- cancho-ssh's `slot.packet_max()` = 35,000; cancho-os asks for packets of 4,096 (`ssh.bytes_len(4096)`, `mlkem.md` §8).

## 3. Who needs which operation

ML-DSA has three operations. Key generation makes a public key and a private key from a 32-byte seed ξ. Signing takes
the private key, a message, a context string and (hedged) 32 random bytes. Verifying takes the public key, the message,
the context and the signature.

| Asker | Key generation | Signs | Verifies |
|---|---|---|---|
| `packages/x509`, so every TLS client: cancho-os's `fetch` and `agent`, `packages/http-client` | | | yes: each certificate of the chain |
| `packages/tls` client | | client certificates only | yes: the server's CertificateVerify |
| `packages/tls` server | | yes | client certificates only |
| cancho-ssh server, so cancho-os's way in | yes (the host key, on the board) | yes (the host key) | yes (user keys) |
| cancho-ssh client | | yes (a user key) | yes (the host key) |

Two consequences, the same shape as `mlkem.md` §2:

- **Verification has the most askers and holds no secret.** It is the first slice, and the only one a TLS client
  needs. Its bar is correctness against two other implementations and no trap on any input.
- **Signing is the secret-key half**: the rejection loop, the hint, the masking vector `y`, all on a key. Its first
  asker is SSH (a host key), then the TLS server. It goes behind its own constant-time audit, as `mlkem.md` slice 3 was.

Key generation is signing's companion and goes with it: it is needed only where cancho makes a key, which today is
cancho-os's host key.

## 4. What the standards say

### 4.1 FIPS 204 and certificates (RFC 9881)

[RFC 9881](https://www.rfc-editor.org/rfc/rfc9881.html) (Standards Track, October 2025) puts ML-DSA in X.509
**[read]**:

- OIDs `id-ml-dsa-44`, `-65`, `-87` = 2.16.840.1.101.3.4.3.17, .18, .19; the AlgorithmIdentifier's parameters MUST be
  absent.
- **Pure ML-DSA only**, with the empty context. "HashML-DSA … MUST NOT be used" in certificates (§8.3).
- The public key is the raw bytes in the SPKI's BIT STRING.
- A private key is a CHOICE of the 32-byte seed (`[0]`), the expanded key, or both; "seed-only format is RECOMMENDED",
  and with both the seed must be checked against the expanded key (§8.2).
- One thing to re-read before code: the ASN.1 module of Appendix A gives `ML-DSA-87-PublicKey` as `SIZE (2602)`,
  where the text and the module's own comment give 2,592. The code takes FIPS 204's 2,592.

The sizes, from RFC 9881 and RFC 10073's Table 1 **[read]** (FIPS 204's PDF itself was not re-read here):

| | public key | private key, expanded | seed | signature | (k, l) **[memory]** |
|---|---|---|---|---|---|
| ML-DSA-44 | 1,312 | 2,560 | 32 | 2,420 | (4, 4) |
| ML-DSA-65 | 1,952 | 4,032 | 32 | 3,309 | (6, 5) |
| ML-DSA-87 | 2,592 | 4,896 | 32 | 4,627 | (8, 7) |
| *for scale: Ed25519* | *32* | | *32* | *64* | |
| *ECDSA P-256* | *65* | | | *≤ 72 (DER)* | |

### 4.2 Composite ML-DSA (RFC 10073)

`draft-ietf-lamps-pq-composite-sigs` is now **[RFC 10073](https://datatracker.ietf.org/doc/rfc10073/)** (Proposed
Standard, November 2026) **[read]**. A composite key is an ML-DSA key and a classical one under one OID
(1.3.6.1.5.5.7.6.37 to .54), and a signature is valid only if both halves are:

- the public key is `mldsaPK || tradPK`, the signature `mldsaSig || tradSig`, the private key `mldsaSeed || tradSK`:
  concatenations, not ASN.1 sequences;
- both halves sign `M' = Prefix || Label || len(ctx) || ctx || PH(M)`, with the ASCII prefix
  `"CompositeAlgorithmSignatures2025"`, a label per combination (as `COMPSIG-MLDSA65-ECDSA-P256-SHA512`), and the
  label passed to ML-DSA as its context;
- the combinations whose classical half cancho can already verify: ML-DSA-44 with Ed25519 (.39) or ECDSA P-256 (.40);
  ML-DSA-65 with ECDSA P-256 (.45), P-384 (.46) or Ed25519 (.48); ML-DSA-87 with ECDSA P-384 (.49) or P-521 (.54); and
  the RSA ones (.37, .38, .41 to .44, .52, .53).

**Is composite the realistic path for certificates?** Not first [choice]. The reasons, each [read] or [measured]:

- **TLS has code points for pure ML-DSA and none for composite.** `draft-ietf-tls-mldsa-06` is in the RFC Editor's
  queue with 0x0904, 0x0905, 0x0906 (§4.3). `draft-ietf-tls-composite-mldsa-00` is in working-group last call, and its
  schemes are `TBD1` to `TBD16`: there is no number to put in a `signature_algorithms` list.
- **The second implementation ships pure.** OpenSSL 4.1.0 offers `mldsa65`, `mldsa87`, `mldsa44` first in its
  default ClientHello, makes ML-DSA certificates, and finishes a handshake on them (§5.2); its list of signature
  algorithms has the three pure OIDs and no composite one **[measured]**.

Composite is where the hedge `mlkem.md` §1 chose for key exchange ("hybrid, not ML-KEM alone") would point, and it is
the only form SSH has (§4.4). In `packages/x509` it is a later slice (§10, slice 6), for a private PKI that issues it.

### 4.3 TLS 1.3 (`draft-ietf-tls-mldsa`)

[`draft-ietf-tls-mldsa-06`](https://datatracker.ietf.org/doc/draft-ietf-tls-mldsa/) ("Use of ML-DSA in TLS 1.3",
Informational, in the RFC Editor's queue, held for its stream) **[read]**:

| SignatureScheme | Code point | Certificate key |
|---|---|---|
| `mldsa44` | 0x0904 | `id-ml-dsa-44` |
| `mldsa65` | 0x0905 | `id-ml-dsa-65` |
| `mldsa87` | 0x0906 | `id-ml-dsa-87` |

- In both `signature_algorithms` and `signature_algorithms_cert`. IANA's "Recommended" column says N.
- CertificateVerify is RFC 8446 §4.4.3's content, signed by pure ML-DSA with the **empty context** ("The context (ctx)
  parameter MUST be the empty string"). That content is 64 spaces, the label, a zero byte and the transcript hash:
  130 bytes with SHA-256, 146 with SHA-384 **[arithmetic]**. ML-DSA signs those bytes; it does not take a digest.
- TLS 1.3 only. The composite draft says its schemes "MUST NOT be used in TLS 1.2"; the pure draft is scoped to 1.3
  and says nothing of 1.2.

### 4.4 SSH: what OpenSSH supports

From OpenSSH's [release notes](https://www.openssh.org/releasenotes.html) **[read]**:

- **10.4 (2026-07-06)**: "experimental support for a composite post-quantum signature scheme that combines ML-DSA 44
  and Ed25519", `ssh-keygen -t mldsa44-ed25519`, "not enabled by default", under an `@openssh.com` name.
- **10.6 (2026-10-06)**: "enable hybrid post-quantum ssh-mldsa44-ed25519 signature algorithm", under the bare name;
  keys of the experimental name "must be regenerated". **10.6p2 (2026-11-05)** allows it as a CA signature algorithm.
- Not found on openssh.org: pure ML-DSA key types; whether `ssh-mldsa44-ed25519` is *preferred* by default as a host key
  algorithm; any change to `ssh-keygen`'s default key type. Secondary sources say a P-384 default and an
  `ssh-mldsa87-p384` type are in OpenSSH's development tree; nothing released says so, and this document assumes
  neither. openssh.org's `pq.html` still says signatures will come "in the future", which the release notes overtook.

The format is [`draft-ietf-sshm-composite-sigs-01`](https://datatracker.ietf.org/doc/draft-ietf-sshm-composite-sigs/)
(working group draft, 2026-11-17) **[read]**:

- `ssh-mldsa44-ed25519`: the key is `string name, string (mldsa_pk[1312] || ed25519_pk[32])`, the signature
  `string name, string (mldsa_sig[2420] || ed25519_sig[64])`;
- `ssh-mldsa87-p384`: ML-DSA-87 with ECDSA P-384, the signature `mldsa_sig[4627]`, then `mpint r`, `mpint s`;
- both halves sign RFC 10073's `M'` with SHA-512 as the pre-hash and the empty context; ML-DSA's context is the label;
- its implementation section names OpenSSH and Bitvise for `ssh-mldsa44-ed25519`.

So **SSH has no pure ML-DSA, and the one type a released OpenSSH speaks is the composite with Ed25519** [read]. That
pairing is convenient for cancho-ssh: its Ed25519 half is the code it runs today.

## 5. What it costs

### 5.1 Bytes [measured]

A chain of three made by OpenSSL 4.1.0 for one name (root, intermediate, leaf with `subjectAltName`, `serverAuth`), the
same algorithm at every level; DER bytes:

| | root | intermediate | leaf | `Certificate` message (leaf + intermediate) | CertificateVerify |
|---|---|---|---|---|---|
| ML-DSA-44 | 3,964 | 4,005 | 4,053 | **8,072** | 2,424 |
| ML-DSA-65 | 5,493 | 5,534 | 5,582 | **11,130** | 3,313 |
| ML-DSA-87 | 7,451 | 7,492 | 7,540 | **15,046** | 4,631 |
| *Ed25519, same chain* | *303* | *345* | *393* | | |

What this does to cancho's limits **[arithmetic]** from those and §2:

- **One certificate**: 7,540 bytes at most, under `max_certificate()`'s 16,384. A composite ML-DSA-87 certificate is
  about 100 bytes more. Nothing changes.
- **The client's `Certificate` message**: 15,046 under `hs_cap()`'s 65,536. Even eight ML-DSA-87 certificates
  (about 60 KB) fit. Nothing changes.
- **The server's `chain_cap()` of 16,384**: an ML-DSA-87 leaf and one intermediate fit with about 1,300 bytes to spare; a
  second intermediate does not. ML-DSA-65 fits one intermediate too (two would be 16,665 bytes), ML-DSA-44 two. §11,
  decision 4.
- **The server's flight.** ServerHello (1,206 with the hybrid), the `Certificate`, CertificateVerify and Finished: about
  11.7 KB with ML-DSA-44, 15.7 KB with -65, 20.9 KB with -87. A TCP initial
  window of ten segments is about 14.6 KB (RFC 6928 **[memory]**), so -65 and -87 cost a round trip more on a fresh
  connection than -44 does.
- **`server.sign`'s 64 bytes** become 4,627 at most, and it must take the content instead of a digest (§4.3).
- **SSH, `ssh-mldsa44-ed25519` with the hybrid exchange.** The host key blob is 4 + 19 + 4 + 1,344 = 1,371 bytes and a
  signature blob 2,511. The `KEX_HYBRID_REPLY` grows from `mlkem.md` §8's 1,267 bytes to 1 + 1,375 + 1,124 + 2,515 =
  **5,015**, over the 4,096 cancho-os asks for: cancho-os must ask for more (cancho-ssh's own limit is 35,000). A user's
  signed `USERAUTH_REQUEST` is 3,950 bytes and the user's name, under 4,096 by less than a padding block's worth of room
  to be comfortable.

### 5.2 A handshake with OpenSSL on both sides [measured]

`openssl s_server -tls1_3` with each chain and `openssl s_client -trace` against it, OpenSSL 4.1.0 on both sides, no
option but the trust anchor: each finished, `Peer signature type: mldsa44` (and 65, 87), `Negotiated TLS1.3 group:
X25519MLKEM768`, verify return code 0. The client's default `signature_algorithms` (80 bytes) lists `mldsa65 (0x0905)`,
`mldsa87 (0x0906)`, `mldsa44 (0x0904)` before `ecdsa_secp256r1_sha256 (0x0403)`. So the peer of the interop rows of
§7 exists on an ordinary machine, and the code points of §4.3 are the ones it sends.

### 5.3 Time

**On a Raspberry Pi 4: not measured.** No cancho ML-DSA exists to measure, and no board was used for this document.

What there is **[measured]**, `openssl speed -seconds 2`, OpenSSL 4.1.0 on an Apple M4 Max (one core):

| | key generation | sign | verify |
|---|---|---|---|
| ML-DSA-44 | 49 µs | 235 µs | 50 µs |
| ML-DSA-65 | 90 µs | 417 µs | 78 µs |
| ML-DSA-87 | 121 µs | 459 µs | 117 µs |
| Ed25519 | | 19 µs | 51 µs |
| ECDSA P-256 | | 14 µs | 41 µs |

Two things follow, and both are to be checked on cancho's code and on the board:

- **Verifying is close to today's cost.** A TLS client verifies three signatures (two in the chain, one
  CertificateVerify): about 0.23 ms with ML-DSA-65 here, against about 0.15 ms with Ed25519.
- **Signing is the expensive half**, 10 to 30 times ECDSA's, because of the rejection loop (on average about 4 to 5
  tries **[memory]**, FIPS 204's table of parameters). On a server that is per handshake; on cancho-os's SSH it is one
  per login.

The guess for cancho, from `mlkem.md`'s measurements and not run: Keccak will again be most of the time (verifying
ML-DSA-65 expands 30 matrix polynomials from SHAKE128, where an ML-KEM-768 encapsulation expanded 9), the native backend
will be about three times the LLVM one, and a Cortex-A72 slower again. The first slice measures it (§6.5).

## 6. The design

### 6.1 `std.mldsa`: the API

```cancho
mldsa.pk_len(level) -> [] int         // 1,312 / 1,952 / 2,592     level is 44, 65 or 87
mldsa.sig_len(level) -> [] int        // 2,420 / 3,309 / 4,627
mldsa.seed_len() -> [] int            // 32
mldsa.verify_work_len(level) -> [] int    mldsa.sign_work_len(level) -> [] int

mldsa.verify(level, pk: & [byte], msg: & [byte], ctx: & [byte], sig: & [byte], work: &! [int]) -> [] int
mldsa.public_key(level, seed: & [byte], pk: &! [byte], work: &! [int]) -> [] int
mldsa.sign(level, seed: & [byte], msg: & [byte], ctx: & [byte], rnd: & [byte], sig: &! [byte], work: &! [int]) -> [] int
```

- **Every function is pure (`[]`)**, randomness the caller's (`rnd`, 32 bytes), as `std.mlkem` [choice]. So it runs in
  a kernel and a test is deterministic.
- **Hedged signing [choice]**: `rnd` from the caller's generator, FIPS 204's default. A caller that passes 32 zero
  bytes gets the deterministic variant, which is what the ACVP vectors of §7 test.
- **The kept key is the 32-byte seed [choice]**, RFC 9881's recommended format, and `sign` expands it into `work`, as
  `mlkem.decapsulate` expands its seed. A slot or an identity keeps 32 secret bytes. Any 32 bytes are a key.
- **`msg` is the message, not a digest.** ML-DSA hashes with SHAKE256 itself. Callers that pass a digest today (TLS's
  `server.sign`) change (§6.4).
- **`ctx` is at most 255 bytes**, FIPS 204's bound. TLS and SSH pass the empty one; composite passes its label.
- **One module over the three levels [choice]**, written over (k, l, η, γ1, γ2, τ, ω) as `std.mlkem` is over its rank.
  Unlike `mlkem.md`'s "768 only", all three are exposed from the first slice: a verifier does not choose the level, the
  certificate does, and a private PKI that asks will have chosen one already. Signing may start with 44 (the level SSH
  needs) and add the others when a TLS server asks.
- **`work` is cleared before every return**, on success and on refusal.
- HashML-DSA is not built: RFC 9881 forbids it in certificates and neither TLS nor SSH uses it.

### 6.2 What is checked, and the tags

| Refusal | When |
|---|---|
| `mldsa-level` | `level` is not 44, 65 or 87 |
| `mldsa-key-length`, `mldsa-signature-length`, `mldsa-seed-length`, `mldsa-rnd-length`, `mldsa-context-length` | wrong lengths; a context over 255 bytes |
| `mldsa-work-length`, `mldsa-output-length` | as `std.mlkem`'s |
| `mldsa-bad-signature` | the signature does not verify: `z` out of range, the hint malformed (more than ω ones, or its indices not increasing), or the challenge does not match |

A well-formed but wrong signature and a malformed one get the same tag [choice]: a verifier has nothing to learn from
which, and one tag is one path for the callers. No input reaches a trap: the gate has a no-trap test over every length
of every argument from 0 to 5,000 and random bytes at the right lengths, as `mlkem.md` §5.2.

### 6.3 Constant time, for signing and key generation

**Secret:** the seed, everything expanded from it (`s1`, `s2`, `t0`, `K`), `rnd`, the masking vector `y` and its
products, and the private random seed `ρ''`. **Public:** the public key (so the matrix and `t1`), the message, the
signature, and **the number of tries of the rejection loop** [memory]: FIPS 204 rejects on values that do not depend
on the accepted signature's secret, and published implementations leave the loop count visible. That is to be re-read
from FIPS 204 before the code, since the whole audit rests on it.

`mlkem.md` §5.3's six rules hold as written. Two places need them most:

1. **`Decompose` and `HighBits` divide by 2γ2** (190,464 or 523,776) on values made from `y`. That is the KyberSlash
   shape again: the rule "no `/` and no `%` on a value derived from a secret" is held on the source, with a Barrett
   multiplication and masked correction, and the mutant that writes `/` is caught by the source check, as in
   `mlkem-audit.md` §2.
2. **The rejection tests** (`‖z‖∞ ≥ γ1 − β`, `‖r0‖∞ ≥ γ2 − β`, the hint's weight) are computed over every coefficient
   with masks, and only their final verdict is branched on. A test that leaves at the first coefficient out of range
   would say where it was.

Arithmetic: q = 8,380,417 < 2^23, so a product of two reduced coefficients is under 2^46 and fits a 64-bit word with
room; Montgomery reduction on 32 bits. All of it `wrapping_*` (rule 6).

### 6.4 `packages/x509` and `packages/tls`

**Verifying (slice 2):**

- `oid_table` gains .17, .18, .19 (generated and checked against `openssl asn1parse`, as the table's comment
  requires). The SPKI parser takes their raw keys at exactly 1,312, 1,952 or 2,592 bytes and refuses parameters.
- The signature check dispatches to `mldsa.verify(level, key, tbs, "", sig)`; a mismatch is the existing
  `x509-signature` refusal, not a new one.
- `verify.cho`'s budget counts an ML-DSA verification as one of `max_signatures()`'s 64; its work area is a region of
  its own, which §6.5 sizes.
- The client lists 0x0905, 0x0906, 0x0904 in `signature_algorithms` and `signature_algorithms_cert` after its
  classical schemes [choice]: unlike OpenSSL, which puts them first (§5.2), cancho prefers a server's classical chain
  when it has both, because a classical signature is smaller and faster and a forged one gains nothing today (§1). A
  setting can reorder this later; `pq_require` (`tls-parity.md` §7.1) is about the key exchange and does not touch it.
  Six bytes more on the ClientHello.
- CertificateVerify with 0x0904 to 0x0906 is verified over the content of §4.3 with the empty context, under a leaf
  whose key is that level, and refused (`illegal_parameter`, as a scheme that does not match the leaf is today) when
  the levels differ. Never in TLS 1.2.
- `hello.client_scheme` (the server verifying a client certificate) gains them in the same slice: it is the same
  verification.

**Signing (slice 5):**

- `key.cho` parses an ML-DSA PKCS #8 key in RFC 9881's seed format, and in "both" format after checking that the
  seed makes the expanded key. **An expanded key alone is refused [choice]**: the module keeps seeds, and a key
  without one cannot be held.
- An identity's key type chooses the scheme; the server signs with ML-DSA only if the client listed that code point,
  and otherwise refuses the identity as it refuses an ECDSA one to a client without ECDSA.
- `server.sign` takes the CertificateVerify content and a 4,627-byte output for ML-DSA; ECDSA keeps its digest.
- The signature is verified under the identity's public key before it is sent, as `tls-server.md` §3.3 does for
  ECDSA (a fault in signing must not send a wrong signature). With ML-DSA that doubles the server's verify cost and
  adds about a fifth to its signing [arithmetic]; it is kept.
- The client certificate's CertificateVerify (`clientauth.cho`) may sign with ML-DSA in the same slice, if a private
  PKI asks for client certificates.

**Composite (slice 6):** the RFC 10073 OIDs whose classical half cancho verifies (§4.2), as `x509` certificates only;
no TLS code point until `draft-ietf-tls-composite-mldsa` has numbers.

### 6.5 Memory

The targets, to be measured by the slices [arithmetic, from (k, l)]:

- **Verifying** streams the matrix as `std.mlkem` does: hold `z` (l polynomials), `c`, one accumulator and one matrix
  entry, decode `t1` row by row from the key, and absorb each row of `w1` into SHAKE256 as it is made. ML-DSA-87:
  7 + 4 polynomials of 256 words, **under 3,000 words (24 KB)**. This is what a TLS client holds while a chain is
  verified, and it fits in the lease a handshake already has (`ecdh.work_len()`, 77 KB, `mlkem.md` §5.4).
- **Signing** must keep `s1`, `s2`, `t0` (l + 2k), `y` (l) and `w` (k) at once, or make some of them again on each try.
  For ML-DSA-87 that is 2l + 3k = 38 polynomials, about 78 KB: over `ecdh.work_len()`, and over cancho-ssh's 64 KiB region for
  its key exchange. **The target is 64 KiB for ML-DSA-44 and -65** (2l + 3k = 20 and 28 polynomials, 41 and 57 KB), and
  ML-DSA-87's is measured and argued by slice 5, which is the only one that signs at
  that level.

### 6.6 SSH: `ssh-mldsa44-ed25519` in cancho-ssh

- **Host key (server) and user keys (server verifies, client signs); the host key verified by the client.** The type
  is the composite of §4.4: the Ed25519 half is cancho-ssh's existing code, the ML-DSA half is `std.mldsa` at 44, and
  both sign RFC 10073's `M'` (SHA-512 of the exchange hash, prefix, label).
- **The server lists `ssh-mldsa44-ed25519` before `ssh-ed25519` in its host key algorithms [choice]** when it holds
  both keys. A client that lists only `ssh-ed25519` gets that, as today.
- **cancho-os's host key** is drawn as now, 64 bytes instead of 32: ML-DSA's ξ and Ed25519's seed, never one from the
  other (`mlkem.md` §7.2's rule about shared secrets applies: what a quantum computer finds from the Ed25519 public key
  must lead nowhere). Key generation on the board is one ML-DSA-44 key generation, once.
- **cancho-os's packet size grows** from 4,096 to at least 8,192 (§5.1: the reply is 5,015 bytes). That is one number
  in `src/sshd.cho` and a re-measure of the kernel's memory per session.
- `ssh-mldsa87-p384` waits for a released OpenSSH that has it (§4.4).

## 7. How it is judged

| Evidence | What it must show |
|---|---|
| NIST ACVP's ML-DSA files ([`ACVP-Server` gen-val](https://github.com/usnistgov/ACVP-Server/tree/master/gen-val/json-files): `ML-DSA-keyGen-FIPS204`, `ML-DSA-sigGen-FIPS204`, `ML-DSA-sigVer-FIPS204`) **[read]**, the pure, external-interface groups at all three levels | every key and signature equal (deterministic groups with `rnd` zero, hedged groups with the `rnd` they give); every sigVer verdict equal. Groups for HashML-DSA and the internal interface are run where they reach the same functions, and the count of what was not run is said, as `mlkem-results.md` did |
| Wycheproof's ML-DSA files **[memory]** (that they exist is to be checked) | valid cases verify; every invalid one refused |
| a differential against OpenSSL 3.5 or later: `openssl pkeyutl` (or pyca/cryptography, if its wheel has ML-DSA **[memory]**), 10,000 cases a backend: keys from seeds, signatures each way, a bit flipped in each of the key, message, context and signature | 0 differences |
| `scripts/mldsa_mutants.py`: the NTT's constants and loops, each of the four rejection bounds, `Decompose`'s rounding, the hint's encoding and its order check, the challenge's sampling (τ and the sign bits), the bit-packing widths, `t1`'s shift by d, the context's length byte, the level's parameters crossed | all killed, or argued one by one |
| the no-trap test of §6.2; a build for `aarch64-none-elf`; `cancho authority` | no trap; builds; "performs nothing" |
| for signing, as its own PR: ctgrind with the seed, `rnd` and `y` undefined, the division audit, the native trace, a dudect test (fixed key against random, both on one message) | as `mlkem-audit.md` |
| TLS: the interop matrix with OpenSSL 4.x and 3.5 (`s_server` with each chain of §5.1 against the client; `s_client` against the server), Go and rustls if their releases have ML-DSA in TLS (to be found out); the lying server sending a chain at the wrong level, a signature one byte short, a CertificateVerify signed with a context, a key with parameters | handshakes finish on 0x0904 to 0x0906; each lie refused with its tag |
| SSH: OpenSSH 10.6 or later, client and server, `ssh-keygen -t mldsa44-ed25519`; a host key that is changed by one bit in either half | logs in both ways, `ssh -v` names the type; the changed key refused |
| on the Pi 4: the time to verify a chain of each level and to sign with ML-DSA-44, native backend; one SSH login with the composite host key | measured, with the board, its clock and the command said |

**What could be tested against, today:**

- **A private PKI made with OpenSSL** (§12, the chains of §5.1): the first and always-available peer, in CI on the
  Ubuntu 26.04 job that already has OpenSSL 3.5.5 (`tls-parity.md` §7.2).
- **Public hosts with ML-DSA certificates from a public CA: none known** [memory]. The Web PKI's CAs do not issue
  them yet; this is to be re-checked when the slice runs, as `tls_public_hybrid.py` did for the group.
- **`test.openquantumsafe.org`** **[read]** serves ML-DSA-44/65/87 ports, its certificates "signed by a common CA
  certificate using conventional (RSA) cryptography", on OQS's own builds. Whether its code points are 0x0904 to
  0x0906 is to be checked; if they are, it is the one public row, and a measurement of that day like §7.2's hosts.
- **SSH**: any OpenSSH 10.6 or later (Ubuntu's or Homebrew's), and Bitvise, which the draft names.

## 8. What does not change

TLS 1.2 is untouched. The key exchange (`mlkem.md`) is independent: an ML-DSA chain over X25519 is as possible as
P-256 over the hybrid, and §5.2's handshakes used both. Resumption carries no signature. With no ML-DSA certificate
in play, every existing suite passes byte for byte, except that the client's ClientHello grows by six bytes (§6.4),
which re-records `tests/vectors/tls/liar.txt` once.

## 9. What is not designed here

- **SLH-DSA (FIPS 205)**: hash-based, much larger signatures; no TLS or SSH asker.
- **HashML-DSA** and the pre-hashed OIDs: forbidden in certificates by RFC 9881.
- **Composite schemes in TLS** until they have code points; `ssh-mldsa87-p384` until a released OpenSSH has it.
- **Merkle Tree Certificates** and other ways the Web PKI may shrink post-quantum chains: a protocol change, not an
  algorithm, and not standardised **[memory]**.
- **ML-DSA in OCSP, CRLs and CMS**: `packages/x509` checks no revocation (`tls-parity.md` §6.8).
- **Signed installs in cancho-os**: `install` is by a SHA-256 a person types (`mlkem.md` §1). If it ever takes a
  signature, it can be ML-DSA from the start; that is cancho-os's design to write.

## 10. Slices

Each is one PR with a row in [`ROADMAP.md`](ROADMAP.md), in this order:

| | Slice | Repository | Asker | Rough size |
|---|---|---|---|---|
| 1 | `std.mldsa` verification at the three levels: ACVP sigVer, the differential, the mutants, the no-trap test, the bare build; its time on LLVM and native. **Built:** [`mldsa-results.md`](mldsa-results.md), with three entries where §6.1 had one and a seventh refusal (`mldsa-mu-length`) | cancho | the owner's request of 2026-12-07; every later slice | 750 lines and vectors |
| 2 | `packages/x509` and the TLS client: the OIDs, the SPKI, the chain, CertificateVerify, `signature_algorithms(_cert)`, client-certificate verification in the server; the matrix against OpenSSL 3.5/4.x in CI | cancho | a private PKI that issues ML-DSA certificates, or CNSA 2.0 | about 150 lines, the lying server's cases, mutants |
| 3 | `std.mldsa` key generation and signing, ACVP keyGen and sigGen, then the constant-time audit as its own PR | cancho | slices 4 and 5 | about 350 lines; the audit as `mlkem-audit.md` |
| 4 | `ssh-mldsa44-ed25519` in cancho-ssh (server and client), then cancho-os: 64-byte host key, packet size, the Pi 4 login timed | cancho-ssh, cancho-os | an OpenSSH 10.6 user with such a key; cancho-os's own host key | about 200 lines |
| 5 | The TLS server signing with ML-DSA: `key.cho`, the identity, `server.sign`, the flight, `chain_cap` per §11, decision 4 | cancho | a private PKI's server, or CNSA 2.0 | about 150 lines, the lying client's cases |
| 6 | Composite ML-DSA certificates (RFC 10073) in `packages/x509`, the combinations of §4.2 whose classical half cancho has | cancho | a private PKI that issues composite | about 150 lines and RFC 10073's examples |
| 7 | READMEs and `mlkem.md` §9 rewritten to say what is true; one public host if §7 found one | cancho, cancho-os | | documents |

Slice 2 needs only slice 1, so the TLS client is ready for an ML-DSA PKI before anything signs. Slice 4 needs 3. Slice 6
needs only 1 and can run beside 3.

## 11. Decisions for a person

*All five were decided as proposed, by the owner, on 2026-12-07.*

1. **Pure ML-DSA first, composite in certificates later, composite in TLS not until it has code points** (§4.2,
   proposed); or composite first, as the key exchange chose the hybrid, at the price of having no TLS code point to
   offer it with.
2. **The client lists ML-DSA after its classical schemes** (§6.4, proposed); or first, as OpenSSL 4.1 does, which gets
   an ML-DSA chain from every server that has one and pays its bytes on each.
3. **SSH (slice 4) before the TLS server (slice 5)** (§10, proposed, because a released OpenSSH speaks it now and
   cancho-os's host key lives long); or the TLS server first.
4. **`tls_identity.chain_cap()` stays 16,384** (proposed: ML-DSA-65 and -87 then allow one intermediate, -44 two, §5.1) or grows to
   32,768 for every identity (16 KB more for each of 16 identities a server may hold).
5. **Hedged signing by default** (§6.1, proposed), or deterministic (simpler to test, and one fault attack easier).

## 12. The commands of §5

With OpenSSL 4.1.0 (Homebrew) on an Apple M4 Max, 2026-12-07. A chain, for each of `ML-DSA-44`, `ML-DSA-65`,
`ML-DSA-87`, `ED25519`:

```sh
O=openssl; a=ML-DSA-65
$O genpkey -algorithm $a -out $a.root.key
$O req -x509 -new -key $a.root.key -subj "/CN=Test Root" -days 30 -out $a.root.pem \
  -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign
$O genpkey -algorithm $a -out $a.int.key
$O req -x509 -new -key $a.int.key -CA $a.root.pem -CAkey $a.root.key -subj "/CN=Test Intermediate" -days 30 \
  -out $a.int.pem -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign
$O genpkey -algorithm $a -out $a.leaf.key
$O req -x509 -new -key $a.leaf.key -CA $a.int.pem -CAkey $a.int.key -subj "/CN=test.example" -days 30 \
  -out $a.leaf.pem -addext basicConstraints=critical,CA:FALSE -addext keyUsage=critical,digitalSignature \
  -addext extendedKeyUsage=serverAuth -addext subjectAltName=DNS:test.example
for c in root int leaf; do $O x509 -in $a.$c.pem -outform DER | wc -c; done
```

The handshake, and the lengths of `Certificate` and `CertificateVerify` from the trace:

```sh
$O s_server -accept 44330 -cert $a.leaf.pem -key $a.leaf.key -cert_chain $a.int.pem -tls1_3 -naccept 1 -quiet &
echo Q | $O s_client -connect 127.0.0.1:44330 -servername test.example -CAfile $a.root.pem \
  -verify_return_error -trace | grep -E 'Certificate(Verify)?, Length=|Peer signature type|group|mldsa'
```

The times: `openssl speed -seconds 2 ML-DSA-44 ML-DSA-65 ML-DSA-87 ed25519 ecdsap256`.
