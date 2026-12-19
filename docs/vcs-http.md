# `cancho vcs` over HTTP: the remote for writers on other machines (#893, V4)

> **Status: design, nothing built.** Written before the code, as `CONTRIBUTING.md` asks. Every claim is marked **[measured]** (run for this
> document, on this checkout, Linux x86-64), **[read]** (taken from the named file or document, not run), **[computed]** (arithmetic or a
> model from numbers above it, stated with its assumption) or **[decision]** (a choice, with the alternatives). Three decisions need a person
> (section 9); the rest follow from what was measured.

`docs/vcs-cli.md` section 23 built the **path remote**: `push`, `pull`, `remote add|fetch`, `clone` between two stores on one machine. A company of
agents is on several machines, so this is the second slice of #893: the same moves between stores that cannot read each other's directories.

## 1. What is asked, and what exists

| piece | what it gives | what it does not | |
|---|---|---|---|
| the path remote (`vcsshare`, `vcsfetch`, `vcsclone`) | the moves of section 23: objects copied oldest first, the branch moved last by compare-and-swap, `ref-moved` for the loser of a race, `remote-diverged` for a branch that is not behind | it reads the other store's directory | **[read]** |
| `vcsrepo.history_new(src, from, dst)` | the changes the receiver lacks, found by a walk that stops at a change it has (#1016) | it asks `dst` directly: one object read per step. Over HTTP each question is a round trip, which is why section 4 has a `have` exchange | **[read]** |
| the store's own rules | a branch in `gate mode merge` moves only on a pass (`gate-not-attested`), a protected branch only on a signed decision, `record` obeys a grant (#894, #895, #899) | they are enforced by `update_ref` and the commands, so a server that moves a ref through the same functions has them | **[read]** |
| `http.server`, `tls` (server and client), `http.client` | a server loop with streamed request bodies (up to 1 GiB measured), HTTPS, a non-blocking client | they are **packages**: 1,998 lines (`http-server`), 11,488 in 13 files (`tls`), 3,101 in 3 files (`http-client`), and the compiler's closure is 199 files and 120,359 lines that import none of them | **[measured]** (`wc -l packages/*/*.cho`, and the files of `compiler/cancho.files`) |
| the CLI's authority | `cli.run` takes `Io`, `Args`, `Fs`, `Exec` and `Clock`; it has **no `Net`** | a network call from the CLI needs `net_out` in the CLI's authority, which every program that links it then reports | **[read]** (`compiler/cli.cho:81`) |
| precedent for the network through another program | `lock --git URL` runs `git` through `Exec("")` (`cliorigin.cho`); the CLI reaches a repository on the network without having a socket | the other program is outside the CLI's authority report and is not hermetic | **[read]** |
| what a server costs | 5.6 microseconds of CPU a request plain and 23.4 over TLS 1.3 (`examples/api`, `https_hello`, one core, CI's x86-64); uploads streamed at 142 MiB/s with SHA-256 at both ends, 83 MB/s over TLS | | **[read]** (`docs/http-server.md` 11.7, 11.8, 12) |

So the transport is cheap and exists as packages; **what does not exist is the protocol, and a place for the network code in the CLI**. The first is
this document's work. The second is a decision (section 6).

## 2. The claim that sets the shape: one request a move, not one an object

A change is three objects (a blob a file, a tree, the change). **[measured]** In a repository of 1,000 one-file changes the objects are 1,000 blobs of
about 4 bytes (3,890 in all), 1,000 trees of 78 bytes and 1,000 changes of 334 bytes on average (416,541 bytes). A first push of 4,004 changes into an empty store through the path
remote takes 4.8 s, 1.2 ms a change, which is the copying and hashing and not the transport.

**[computed]** With a round trip of r (an **assumption**, not measured here: 1 ms on a LAN, 20 ms across a region), asking for objects one at a time costs
3 r for each change, 1,000 changes 3,000 r: 3 s at 1 ms and **60 s at 20 ms**, before the 1.2 s of copying. One pack in one request costs r plus the
copying (the body at 83 MB/s over TLS is 5 ms for 416 KB): about 1.2 s at either. A pipelined client closes part of that gap and not the rest, and it needs
the client's own flow control. **[decision]** The unit of a move is a **pack** (many objects in one body), never an object a request.

## 3. The shape of the protocol (version 1)

A resource tree under `/vcs/v1/`, HTTP/1.1, bodies binary. The server is a thin gateway on the store: each verb calls what the path remote calls
(`vcsstore.put`, `vcsstore.update_ref`, `vcsrepo.history_new`), so every rule of section 23 and every gate holds with no second copy of it.

| verb | request | answer |
|---|---|---|
| `GET /vcs/v1/refs` | | one line a ref, `heads/main ID`, `tags/v1 ID`, sorted; header `Cancho-Vcs: 1` and the limits (`Cancho-Max-Pack`) |
| `POST /vcs/v1/have` | the ids the client offers, one a line (section 4) | the ids among them the server holds, one a line, in the order asked |
| `POST /vcs/v1/objects` | a **pack** | `{"ok":true,"stored":{"blobs","trees","changes"}}`; repeatable and resumable: it moves no ref |
| `POST /vcs/v1/ref?branch=B&expect=ID\|absent&to=ID` | empty | the ref moved by compare-and-swap, after the server has checked that `to` has its whole history; `ref-moved`, `remote-diverged`, `unknown-object` and the store's own refusals as in section 23 |
| `POST /vcs/v1/fetch?branch=B` | the ids the client has (the `have` offers that were held) | a **pack** of what the client lacks, oldest first, chunked, header `Cancho-Head: ID` |

`push` is `refs`, `have`, `objects` (one or several), then `ref`: **objects first, the ref last**, which is the crash safety of section 23 as a protocol, so an
interrupted push leaves objects and no ref, `verify` ok, and the next push sends what is still missing. `pull` is `refs`, `fetch`, and the client moves its own ref
as the path remote's `pull` does (the working files too, #1015). `remote fetch` is `refs` and `fetch` for every branch.

**A pack** is `CVP1`, then records `kind (1 byte) length (4 bytes, big-endian) bytes`, and a record of kind 0 and length 0 at the end. Kinds: 1 blob, 2 tree,
3 change, 4 attestation (section 8). **No id is on the wire:** the receiver puts each object and gets its id from the store's own hash, so a pack cannot say
that bytes are an object they are not. **[computed]** from the sizes above, the framing is 5 bytes an object: 15,000 bytes on 416,541 (3.6%); with the 64-hex id
of the path remote's files it would be 207,000 (50%) and the receiver would still have to hash to check.

**What the receiver enforces itself, because `history_new` relies on it** (#1016: a store that has a change has its history): before it puts a change it checks that
the change's parents and tree are held, and before it puts a tree that its blobs are. A pack that breaks the order is refused `unknown-object` with the id,
whole objects already put stay (they are sound), and the ref does not move. The sender's word is never what keeps the store closed.

**Refusals** carry the tag and the fields of `docs/vcs-cli.md` section 17 in a JSON body, and the status says the class: 401 and 403 (section 5), 404
`unknown-branch`, 409 `ref-moved` and `remote-diverged`, 413 `pack-too-large` (the limit in the body), 422 `bad-pack` (not `CVP1`, a record that is cut short, a length over
the limit, an unknown kind) and `unknown-object`, 503 when the store is locked. **No input reaches a panic:** the decoder is bounded by the limit before it allocates.

## 4. Finding what the receiver lacks in one round trip

The path remote asks the receiver about each step of the walk. A round trip a step is the per-object cost of section 2 again. **[decision]** The sender
**offers** ids of its own history, newest first, at offsets 0, 1, 2, 4, 8, ... back from the tip and the root, in one `have`; the receiver says which it holds;
the sender walks its history (it has all of it) stopping at the first offered id that was held and sends everything before it. An offered id that was **not**
sampled may be held too, so the sender may send objects the receiver has: that is harmless (`put` leaves a name that is there alone) and bounded.

**[computed]** Model: a linear history, the receiver holds all but the newest k changes, the offers as above. The sender sends the changes down to the first held
offer. For histories of 1,000, 4,000 and 100,000 changes, k from 1 to 200 and then up to 50,000: **12, 14 and 19 ids offered (768 to 1,216 bytes), and the sender
sends at most 1.98 times the k that are new** (worst at k = 129), never more than twice. A history with merges is **not modelled**; it can only offer more ids on each
side of the join, and the bound for it is a thing to measure in the first slice (section 7, S1), not to claim here.

For `fetch` the same offers come from the client's own history and the server does the walk.

## 5. Who may do what

**[read]** `docs/vcs-agent-first.md` P6: the store never asks an agent for a secret; a key is named by path. So a request is **signed, not bearer-tokened**: the agent's
Ed25519 key (the `keys` of section 11, the one that signs attestations) signs

    METHOD \n path-and-query \n date \n SHA-256 of the body

(built with a domain line in front, `cancho-vcs/request/v1`, which this first draft left out; section 7.5) in headers `Cancho-Key` (the public key), `Cancho-Date` (seconds since the epoch) and `Cancho-Signature`. The server refuses a date more than 60 seconds from its
clock (`stale-request`, 401), a key that is not the token's last (`unknown-key`, 401), and a key whose rights do not cover the branch (`not-granted`, 403); built, a request that carries none of the four headers is `unsigned-request` (401) and a signature that is not the key's is `bad-signature` (401). The body hash binds the
pack, the path binds the branch and the `expect`, so a captured request cannot be replayed on another ref, and the same request inside its minute moves a ref
only to the value it already has (a `ref` request with an `expect` is a compare-and-swap, so a replay after it lost its race is `ref-moved`).

**[decision]** What a key may do is a **capability token** of `cancho-token` (`alpibrusl/cancho-token`, `docs/spec.md`), not a rights file. The token is a chain of Ed25519 blocks;
whoever holds the last block's key can append a narrower block offline, and something is allowed only if every block allows it. It travels in a header `Cancho-Token`
beside the three above. The signature proves the caller holds the token's last key; the token says what that key may do. So an agent can hand a sub-agent "write
`agent-7/*`, for an hour" without the server's owner editing anything.

* **Principal** is the agent's public key (or all zeros: any). **Scope** is a pattern matched against the branch. **Expiry** is the token's.
* **Kinds.** The vcs asks cancho-token for a range of its own, **64 to 79** (`spec.md` section 5 gives 0-15 to cancho-db, 16-63 to cancho-os, and 64-255 "not given
  out"), so a database's or a board's token is malformed to the vcs and the reverse. Effects: 64 `read`, 65 `write` (target: a path pattern, the grant of section 18, `*` for any),
  66 `delete` (a path pattern), 67 `move-branch`. `refs`, `have` and `fetch` need `read`; `objects` needs a `write`; `ref` needs `move-branch` and a scope
  matching the branch. The kinds are fixed here before S4 is built, and added to cancho-token's `docs/spec.md` section 5 in the same change.
* **Patterns are cancho-token's:** a trailing `*` only. The `--grant` rule of section 18 allows one `*` anywhere; a token is stricter, so a grant that needs a middle `*` cannot be
  delegated by token. To be measured before S4 is called done: every pattern in `tests/commands/vcs_*` that a token has to express.
* **The root** is a key in `.cancho/vcs/serve/root` (a public key only: the store holds no secret, P6). **Revocation** is a file `.cancho/vcs/serve/revoked` of token ids (prefix ids, so
  revoking a token revokes what was attenuated from it). Refusals: `token-revoked` (403), `token-expired` (401), `chain-invalid` (401), `not-granted` (403).
* **TLS is required** for any address but loopback: the signature authenticates the request, TLS keeps the pack private. Everything else is the store's: a branch in `gate mode merge`,
  a protected branch, a budget, are refused by `update_ref` the same way for a pusher over HTTP as for a person at the machine. A token narrows a caller and never widens the repository's rules.

**Is Ed25519 safe against a quantum computer?** No: Shor's algorithm breaks it, and SHA-256 is only halved (Grover), which is enough. What is exposed is **forgery at attack time**, not "harvest now,
decrypt later" (that is the confidentiality of the TLS key exchange, and `packages/tls` already offers the X25519MLKEM768 hybrid, with `std/mlkem.cho`). A signed request is good for 60 seconds, so a later
break forges nothing in it. The long-lived exposures are the **root key**, a token with a far expiry, and the **attestations' signatures kept in history**. `std` has no ML-DSA or SLH-DSA, and the token format is
shared with cancho-db and cancho-os with Ed25519's bytes fixed, so S4 keeps Ed25519 and does three things: tokens carry a short expiry by default; the domain string's `v1` is the place for a `v2` block
(ML-DSA, or Ed25519 and ML-DSA both) without changing the protocol here; and the choice is revisited when `std` has ML-DSA. A change to a longer-lived scheme is cancho-token's decision, not this document's.

**Does cancho-token make a cycle?** Not in the build, and this is how it stays so. `src/token.cho` is one file that imports only `std.bytes`, `std.crypto` and
`std.ed25519`, all of which the compiler already has. cancho-token's own build needs a compiler and names one by revision (`cancho.toml`: `cancho = "431f762..."`). The vcs would take
`token.cho` **as a copy at a named revision**, never from the network at build time: so the compiler at revision R contains token revision T, and token's
tests run against compiler revision C, older than R. Nothing refers to a later revision of either. The gate checks that the copy equals revision T (a recorded SHA-256), as it checks the seed. What
would make a cycle is a token that pins "the latest compiler", or a compiler that fetches "the latest token"; neither is done. The cost is real and separate: 491 lines more in a closure
of 199 files, and a change to the token format is two pull requests (token, then the copy). Until S4 the compiler imports nothing from it.

## 6. Where the network code lives (decision 1)

The packages are not in the compiler's closure and the CLI has no `Net` (section 1). Three ways, with what each costs:

| | **A. in the CLI** | **B. the protocol over stdin and stdout, a transport outside** | **C. `curl` through `Exec`** |
|---|---|---|---|
| what is written | `tls`, `http-client` and `http-server` brought into `compiler/` (about 16,600 lines, at least nine files under the 2,000-line budget) and `Net` added to `cli.run` | `vcsproto` (section 3 as a function from request bytes to response bytes) and `vcs serve --stdio`; the transports are separate | `vcsproto` and a client that runs `curl` |
| authority of `cancho` | the CLI's authority report gains `net_out` and `net_in` | none added | `Exec("")`, as `lock --git` has today |
| reaches a remote how | built in | `ssh host cancho vcs serve --stdio`, a container exec, `socat`, or the HTTP server of S2 in front | `curl` must be installed and trusted |
| hermetic, testable with no network | the loopback tests need a port | **yes: a pipe** | no |
| bootstrap and release cost | stage 2 and 3 grow with 16,600 lines of crypto | none | none |

**Recommendation: B first.** The protocol is the same bytes whatever carries them, so it is built and tested once with no socket (a test is a shell pipe, as `vcs_share`
is two directories); an HTTP server (S2) is a program that feeds a request to `vcsproto` and writes its answer, which is the shape `http.server`'s byte-fed mode was made
for; the CLI gets a client in S3 **only if** the person picks A, and C is what can be had the same day at the price of a program the CLI does not control. A is the product
the issue pictures; B is how to get there without putting 16,600 lines of TLS into the compiler's bootstrap before the protocol is known to be right.

## 7. Slices, and what each passes

The gates are fixed here, before any number exists.

| slice | built | passes when |
|---|---|---|
| **S1** `vcsproto` and `vcs serve --stdio` | the pack encoder and decoder, `refs`, `have`, `objects`, `ref`, `fetch` as functions over the store; one request on stdin, one response on stdout | (1) a push of one change to a store of 4,000 is three requests and sends at most twice the new changes plus 5 bytes an object; (2) a first push of 1,000 changes through it is at most twice the path remote's time; (3) a pack cut at every byte offset of a real one is refused `bad-pack` with the store unchanged and `verify` ok; (4) a pack whose change names a missing tree or parent is refused `unknown-object`, and a change whose tree is not the tree in the pack is refused; (5) two pushers to one ref: exactly one wins; (6) a history with merges: the offered ids and the sent changes measured, and the claim of section 4 corrected here if it is false |
| **S2** an HTTP server | `http.server` (plain, then TLS through its byte-fed mode) feeding `vcsproto` | the same transcripts through a socket; 1,000 concurrent idle connections cost a slot each; a body over the limit is 413 before it is read |
| **S3** a client | `push URL`, `pull URL`, `remote add --url`, `clone URL`, which in B is `--via COMMAND` | the transcripts of `vcs_share`, `vcs_fetch` and `vcs_clone` pass with a URL where a path is |
| **S4** the signature (built, section 7.5) | section 5 | a request unsigned, stale, signed by another key, on a branch the key cannot write, or with its body changed after signing is refused and writes nothing |
| **S5** attestations | kind 4 records and the chain refs, as `carry` does | `vcs_share_attest` passes with a URL |

### 7.1 S1, built (`vcspack.cho`, `vcsproto.cho`, `vcs serve --stdio`)

`vcs serve --stdio [--time SECONDS]` reads one request from standard input and writes one response (`vcsproto.handle` is a function from request bytes to response bytes, so the HTTP server of S2 calls it
unchanged). The transcript test is `tests/commands/vcs_proto.sh`: its client is shell, which asks `fetch` of one store, posts the pack to `objects` of another and moves the ref with `ref`. What was
measured against the pass rules of the table above (x86-64 container, one run each, so the times have the noise of a shared machine):

| rule | result |
|---|---|
| (1) a push of one change to a store of 4,000 | **three requests** (`fetch` 19 ms, `objects` 21 ms, `ref` 21 ms); a pack of 3 objects and 1,951 bytes, of which 15 are framing (0.8%): one change, its tree and the one blob that changed. The path remote's `push` of the same change is 25 ms |
| (2) the first push of 1,000 and of 4,000 changes | 1.9 s and 8.8 s through the protocol, 1.5 s and 9.6 s by the path remote: **0.9 to 1.4 times** (the pack is 1.93 MB and 7.80 MB: a tree of 20 files is 1.5 KB a change). `objects` is the cost: it hashes and writes every object, as the path remote's copy does |
| (3) a pack cut at every byte offset | all 523 lengths of a real pack refused `bad-pack`, **0 objects added** (the framing is checked before anything is put), `verify` ok |
| (4) a missing parent or tree | a change whose parent is not held: `unknown-object`; a change whose tree is not held: `unknown-object`, 0 objects in the store. Objects that come before the change in the pack stay (sound, no ref names them) |
| (5) two pushers at once | two `ref` requests from the same `expect` to two different held changes: **one won, one `ref-moved`** |
| (6) a history with merges | 60 merge rounds (241 changes, imported from git): after the receiver held 20, 60, 123, 200 and 234 of them the server sent **exactly the new 20, 60, 123, 200 and 234** (the receiver's tip was among the 6 to 11 ids offered). The claim of section 4 (at most 1.98 times the new) is about a receiver whose tip the sender does not hold, which needs a client: it is measured in S3, not claimed here |

Three things the measuring corrected, in the places they were wrong:

* **The order of a pack.** `vcsrepo.history` takes the greatest (time, id) first, and a pack (or a copy) that is that order reversed is **not** parents before children when a merge's parents have equal or crossed times:
  the first pack of the 241-change history was refused `unknown-object` by its own receiver. A pack now orders the changes itself (`vcspack.oldest_first`: a change after those of its parents that are in the set). The path
  remote's `copy_closure` takes the same order and has the same weakness (the invariant "a store that has a change has its history" can fail if a copy is cut short in a history with merges): filed as #1075, not
  fixed in this change.
* **`fetch` found what is new by walking the whole history twice**: 264 ms at 4,000 changes, growing with the history. It now stops at the ids the client says it holds (`vcsrepo.history_stop`): 19 ms at 4,000, which is
  the process's start. The cost is the changes that are new.
* **A pack sent every blob of every tree**: 20 blobs for a one-line change. It sends the blobs a parent's tree does not have (the receiver holds the parent, in the pack or in its own history).

Where this differs from section 3 as written: the response of `fetch` has a `Content-Length`, not chunked encoding (there is no connection to stream on over stdio; S2 chunks it); and `ref` moves a branch only, `heads/B`
(tags are listed by `refs` and are not moved yet).

### 7.2 S3, the client: `push --via` and `pull --via` (design, before the code)

S3 is cut in two so that each half has a pass rule that can be measured: **S3a** `push --via COMMAND BRANCH` and `pull --via COMMAND BRANCH`; **S3b** stored remotes with a via (`remote add NAME --via COMMAND`), `remote fetch` and `clone`, which reuse S3a's requests.

**How a request is made.** `COMMAND` is split on spaces; the first word is the program (an absolute path, or `/usr/bin/env` and then the program), each word is an argument. For each request the CLI runs the program once with the
request on its standard input (`cliprog.run_capture_in`) and reads the response from its standard output; the exit status of the program is not the answer (the status line is), a program that does not start or ends without a
response is `remote-unreachable`. The child's environment is `PATH` and nothing else (the exec authority gives no more), so `ssh host cancho vcs serve --stdio` needs a wrapper script that sets `HOME` and `SSH_AUTH_SOCK`; that is
a limit of this slice, said here, not hidden. The command is **not** a shell line: no quoting, no pipes.

**The requests.** *Push:* `GET refs` (the remote tip of the branch, or none); the local branch must hold the remote tip (otherwise `remote-diverged`, the remote has what the local lacks) and the tip must be a fast-forward of it
(`history_until`); the changes to send are the local history down to the remote tip (`history_stop`), or, for a branch the remote does not have, down to the ids `have` says the remote holds among an **offer** of the local
history sampled at distances 0, 1, 2, 4, 8, ... and the root (a remote that holds a sample holds everything under it); `POST objects` with the pack; `POST ref` with `expect` the remote tip or `absent` (or `--expect`, checked
against the tip before anything is sent) and `to` the local tip. *Pull:* `GET refs`; the offer is the same sample of the local branch (or of nothing, for a branch that is not here); `POST fetch` answers a pack of what is new;
it is decoded into the local store with its checks, then the local branch moves to the remote tip with the checks the path remote makes (fast-forward only, a working copy with edits refuses, the working copy follows when
the branch is checked out), by the same compare-and-swap.

**Pass rules (S3a), fixed before the measuring.**

1. A push of one change to a remote of 4,000 takes at most **four** process runs (`refs`, `objects`, `ref`, and one spare) and a pull of one change at most **three**; the pack it sends is at most twice the new changes plus 5 bytes an object.
2. A first push of 1,000 changes costs at most **twice** the path remote's push of the same history.
3. A push to a branch name the remote does not have, whose history the remote holds up to a point: the changes sent are **exactly the new ones** when the offer reaches a held id, and the measured excess is stated when it does not (section 4's claim, measured here with the client it needs).
4. `tests/commands/vcs_via.sh` makes the moves of `vcs_share` with `--via` where a path is: the same documents (`copied`, `from`, `to`), the same refusals with the same tags (`unknown-branch`, `ref-moved` with `--expect`, `remote-diverged`, a working copy with edits), and a via that cannot run is `remote-unreachable`.

**S3a, built and measured** (`vcsvia.cho` the transport, `vcsviamove.cho` the moves; `push` and `pull` take `--via COMMAND` in place of the path; x86-64 container, one run each):

| rule | result |
|---|---|
| (1) one change to a remote of 4,000 | push **3 process runs** (`refs`, `objects`, `ref`; the `have` of an offer is asked only for a branch the remote does not have) in 31 ms, the path remote 24 ms; pull **2** (`refs`, `fetch`) in 123 ms. A push to a branch the remote lacks is 4. The pack of the one change is 3 objects (the S1 measure, 1,951 bytes) |
| (2) first push | 1,000 changes: **1.6 s** through the command, 1.8 s by path; 4,000: **5.9 s** against 5.8 s (1.0 times). A first pull of 4,001: 5.4 s |
| (3) a branch the remote does not have, the remote holding the oldest K of 4,002 | K=100: sent 4,001 for 3,902 new (1.03 times); K=1,000: 4,001 for 3,002 (**1.33**); K=3,000: 1,024 for 1,002 (1.02); K=3,900: 128 for 102 (1.25). **The claim "exactly the new ones" is false for an offer sampled at distances 1, 2, 4, 8, ...:** the sender stops at the nearest sampled id the remote holds, so it sends up to twice the new changes (the distance doubles), never fewer. The bound of section 4 (at most 1.98 times) holds in all four; the one extra round that would make it exact (bisecting the gap) is not built, because the extra changes are sent once and the next push is exact |
| (4) `vcs_via` | the moves of `vcs_share` with `--via`: V1 to V9 (documents, `ref-moved` with `--expect`, `remote-diverged` from either side, `unknown-branch`, a working copy with edits, a command that is not there, a branch name, the argument errors) |

What the measuring found, and what is not done:

* **A pull walks the whole local history to make its offer** (123 ms at 4,000 and growing: 50 ms at 1,000). The offer needs only the ids at distances 1, 2, 4, ...; a walk of the first parents that stops at the oldest sampled would cost the distance, not the history. Not done; it is the first thing to do before this runs against a history of 100,000.
* **A pull that is refused after the fetch** (the local branch has changes the remote lacks, V8) has already put the pack's objects in the store. They are sound and no ref names them, as with an interrupted push; the path remote checks before copying because it can see both histories at once.
* **The program a `--via` names runs with `PATH` only** (as said above): `ssh` needs a wrapper script that sets `HOME` and `SSH_AUTH_SOCK` (the test's `via_NAME.sh` is such a wrapper).
* S3b (stored remotes, `remote fetch`, `clone`) is below.

**S3b, built** (`vcsviafetch.cho`, `vcsviaclone.cho`; `vcsviamove.cho` dispatches): a remote may hold a command instead of a path (`remote add NAME --via COMMAND` writes the line `via COMMAND`, which no absolute path can be; `remote list` shows `"via"` for it).
`push NAME BRANCH`, `pull NAME BRANCH` and `remote fetch NAME` then run S3a's requests; `remote fetch` records every branch of `refs` as `remotes/NAME/BRANCH` (a tracking ref mirrors the remote: it moves anywhere, as the path remote's does), and
`clone --via COMMAND DEST [--branch NAME]` makes the repository, keeps the command as `origin`, fetches every branch, makes the branch local and writes its files. `refs` now says the remote's HEAD in the header `Cancho-Default-Branch`
(the clone's branch when `--branch` is not given, else `main`). The request is made, and `clone` refuses `unknown-branch`, `destination-exists` and a command that does not answer, before anything is written.

| rule | result |
|---|---|
| the transcripts of `vcs_named_remote`, `vcs_fetch` and `vcs_clone` with a via | `tests/commands/vcs_via_remote.sh` (R1 to R6): add and list, a refused second add, both and neither of `--path` and `--via`; fetch new, same, updated; `pull`, `push` and `push --expect` by the name; clone of HEAD and of `--branch`, the files, the `origin` it keeps; the refusals; a clone of an empty remote; a copy that pushes back to its origin. The documents are those of the path versions |

Two things the measuring found:

* **`fetch` offers the tips of the local branches and tracking refs** (at most 64 ids) as well as a sample of the branch's own history: without them the fetch of a second branch of a remote sent the history it shared with the first.
* **That is not enough for a branch that is an ancestor of one already held.** The server stops a walk at an offered id it meets; the tip of `main` is behind the offered tip of `dev`, so the walk from `main` meets none and the pack carries the 2 changes the receiver holds
  (`remote fetch` says `"changes": 2` for `main` after `dev`, where the path remote says 0). They are stored again to no effect. Excluding everything reachable from an offered id needs the server to walk from the offers; not built, and the pack is at most the branch's history, once.

### 7.3 S2, the HTTP server (design, before the code)

**Shape [decision].** A cancho *program*, `examples/vcs_httpd/vcs_httpd.cho`, not part of the compiler (section 6, B). It is `examples/api`'s loop on the `http.server` package: `wait`, `next`, then, for each request, one run of `cancho vcs serve --stdio --repo DIR` through `Exec` with the request rebuilt on its stdin (`METHOD target HTTP/1.1`, `Host`, `Content-Length`, the body; the client's own headers are not forwarded until S4 needs `Cancho-*` ones) and its stdout written back whole with `server.respond`. `vcsproto.handle` is the only code that knows what a request means, so a transcript through a socket is the S1 transcript.

```
vcs_httpd <port> <cancho> <repo> [max-body-KiB] [idle-seconds]
```

Choices and what each costs:

* **One child at a time.** The loop answers a request when the child has ended, so a slow `objects` holds every other connection's request, not their sockets: an idle connection is a slot and costs nothing (`http.server`'s own claim, `docs/server.md`); a *busy* one costs the others its turn. Concurrent children would need `server.hold`/`answer` (§10 of `docs/http-server.md`) and a poll on the children's pipes; not built, and the writers of one repository are serialised by `ref`'s own compare-and-set anyway.
* **A request is buffered whole.** `http.server` holds a request in its connection's input buffer and the budget for all of them is 256 MiB, so the connections that fit are `256 MiB / size`: the body limit and the number of connections are one trade, and the argument `max-body-KiB` (default 4,096) sets it. A request over `size` is refused 413 by `next` **before its body is read** (`Content-Length` is in the head), and the child is not run. The streaming body mode (§12 of `docs/http-server.md`) would lift the limit by writing to the child as the body arrives; not used. Consequence, stated now: `Cancho-Max-Pack` says 64 MiB and a server started with the default refuses a pack of more than 4 MiB, so a first push of a large history needs a server started with a larger limit (and fewer connections). The header is `vcsproto`'s, not this program's, and is not changed here; the measured gap is below.
* **The child gets `PATH` only and a timeout** (60 s). A child that is killed answers 504 and one that dies or prints nothing answers 502, both as `{"ok":false,"refused":{"message":...,"tag":"timeout"|"bad-gateway"}}`: every refusal has a rule tag.
* **No TLS in this slice.** The byte-fed mode (§11) comes once the plain one is measured; until then the server is for a loopback, a unix-socket proxy or a TLS terminator in front. The table row says "plain, then TLS"; this slice is the plain one and says so.

**Pass rules, fixed before any number exists.**

| # | rule |
|---|---|
| 1 | the transcript of `vcs_proto` (refs, fetch, objects, ref, a ref race) through a socket gives **the same status and body** as through stdio; and `push --via`, `pull --via` and `clone --via` with a command that is `curl` against the server move a history in both directions with the stores equal (`vcs verify` ok, the same tip) |
| 2 | **1,000 idle connections** open at once leave the server answering: a `GET refs` meanwhile takes at most twice its time with none, and the server's resident memory grows by at most the connection's buffer size a connection |
| 3 | a request whose `Content-Length` is over the limit is **413 with the body not sent**: the client sends only the head and reads the answer; the store is unchanged |
| 4 | a malformed request, an unknown route and a wrong method are refused with a status and a JSON body and the server keeps serving |
| 5 | throughput: `GET refs` one at a time over one keep-alive connection, requests a second, against the same run through stdio; **reported, no gate** (the child's start is the cost, section 7.1 measured it at 19 ms) |
| 6 | the server's authority report names `net_in` and `exec` and no file access |

**S2, built** (`examples/vcs_httpd/vcs_httpd.cho`, `tests/commands/vcs_httpd.sh`; plain HTTP, no TLS). What was measured against the pass rules (x86-64 container, one run each, so the times have the noise of a shared machine; the child runs at about 2 ms here, not the 19 ms of section 7.1 (a faster moment of the machine), so compare rows within this table only):

| rule | result |
|---|---|
| 1 transcripts | refs, have, fetch (two branches), an unknown branch, an unknown route, a wrong method and a `ref` with no branch: the response through the socket is **byte for byte** the one through the pipe, but for one line (below). `push --via`, `pull --via` and `clone --via` with a `curl` wrapper moved a history of two branches both ways; the stores' logs are equal and `verify` is ok. A second push of the same history copies 0 |
| 2 1,000 idle connections | a server with a 64 KiB limit (so 1,024 connections fit): `GET refs` took **2.37 ms** (median of 30) with none and **2.45 ms** with 1,000 open, and a request sent on one of the idle ones afterwards was answered. Resident memory 1,804 KiB before, 2,064 KiB with them: about **260 bytes** a connection, because the buffers are reserved and touched only as bytes arrive (the 80 KiB a connection of the pass rule is the address space, not the memory) |
| 3 a body over the limit | `POST objects` with `Content-Length: 100000` and **no body sent**, against a server with a 1 KiB limit: **413, and the connection closed**; the same for a chunked body that declares a chunk of 100,000 bytes. A 20,000-byte pack through `curl`: 413. The child was not started (nothing was written; the next request is served) |
| 4 refusals | no `Host`: 400; `HTTP/2.0`: 400; unknown route 404, wrong method 405, `ref` with no branch 400 (the protocol's own refusal JSON); and the server answered a `refs` after each |
| 5 throughput | `GET refs` x100 on **one keep-alive connection: 220 ms** (2.2 ms each), against **219 ms** for 100 runs of `serve --stdio` from a shell: the server adds nothing measurable to the child it runs. 100 `curl` processes, one connection each: 690 ms, of which a `curl` that connects to a closed port is 426 ms. First push of 1,000 changes through the socket: **1.63 s** (1.47 s by path, 1.11 times); one change to that remote: 43 ms; first pull of 1,001 changes: 1.21 s |
| 6 authority | `net_in("")` (not bounded: the port is an argument), `exec("")`, `conn_accept`, `conn_read`, `conn_write`, `poll`, `clock`, `heap`, `args`, `pipe_read`, `pipe_write`, `child_signal`, `err_write`; no `ffi`, and no file or directory label |

Three things the building and measuring found, in the places they were wrong:

* **The child's `Connection: close` kept the connection open.** `vcsproto` says `Connection: close` (it served one request on a pipe), and a server that passes the bytes through says it and does not close, so a client that reads to the end of the connection waited for the idle timeout (10 s in the first run). The server now leaves that one line out of the response, and the connection is the client's to keep: row 1 is byte for byte *but for it*.
* **Body limit and connections are one number.** The first measurement used a 64 MiB limit (the size `Cancho-Max-Pack` says) and the server held **four** connections, not 1,024 (`256 MiB / 64 MiB`): the thousand idle ones were refused. The table above is with the limit that lets them in. The default of 4 MiB holds 63, and the pack of a first push of 1,000 changes (1.93 MB) fits it and that of 4,000 (7.80 MB, section 7.1) does not. Streaming the body to the child as it arrives (§12 of `docs/http-server.md`) is the way to lift both; not built.
* **The client reported a 413 as `remote-unreachable` (fixed, #893 follow-up).** `push --via` against a server whose limit is 1 MiB, with a 1.93 MB pack, said `"the remote did not take the request"`, tag `remote-unreachable`. The first reading of the cause here, a refusal body the client did not read, was wrong, and so was the place of the fix (`vcsviamove`): the 413 is the server loop's own, written before the body is read, with no document of ours in it, and the command (`curl`) exits non-zero when the server closes while it is still sending, so `vcsvia.call` threw away the answer it had printed. Now `call` keeps an answer of status 400 or more from a command that exited normally with a non-zero status (a refusal is complete; a 200 that was cut off is not kept), and `vcsviafetch.remote_refused` gives a 413 with no tag of ours the tag `pack-too-large`. `tests/commands/vcs_httpd.sh` H3: a 40 KB pack against a server with a 1 KiB limit is `pack-too-large` (it was `remote-unreachable`), and the server's branches are as they were.

### 7.4 S2b, TLS (design, then built)

**Shape [decision].** `examples/https_hello` is the plain server's TLS twin: `tls_echo`'s engine and loop with the byte-fed `http.server` (§11 of `docs/http-server.md`) where the echo was. Its loop calls its application as the module `hello_app` and has no `Exec`, and cannot be given one without making https_hello's pinned authority report (15 labels) say `exec`. So the TLS server of the protocol shares the loop's parts and has its own turn:

* `examples/https_hello/loop.cho` changes by nine `pub`s (`pump`, `sweep`, `revoke_stale`, `stop_all`, `flush_touched` and four constants): nothing else, and https_hello's tests and 15 labels are unchanged.
* `examples/vcs_httpd/tls/loop.cho` (module `vcs_tls_loop`) is `run` for an application that runs a child: the same turn (wait, pump what the poller named, answer, move the answers, sweep), with the requests answered by `vcs_child.ask` and without routes or streams. The server is opened without `limits`, so a request is buffered whole (`request_cap`, 4 MiB: 413 or 431 from `server.next` before the rest is read) and 64 connections fit the 256 MiB input budget; `--connections` above 64 is refused at start.
* `examples/vcs_httpd/tls/app.cho` is also `module hello_app`: a build that is given it instead of `examples/https_hello/app.cho` links the shared pump to a table of "which TLS slot is this connection on, and is it touched" and nothing else. The application is chosen when the program is linked.
* `examples/vcs_httpd/child.cho` (module `vcs_child`) holds what the plain server (`vcs_httpd.cho`) and this one share: the request rebuilt for the child, one run of `serve --stdio`, the response less `Connection: close`. The protocol's bytes are one implementation behind either.
* `examples/vcs_httpd/tls/vcs_https.cho` is `https_hello`'s `main` and `serve` with an `Exec` and, in the certificate directory, a file `vcs-serve` of two lines (the path of `cancho`, the path of the repository). They are in the directory and not on the command line because `tls_front` is shared with two other programs and refuses a flag it does not know; changing it would change a file whose digest is pinned by the front-end vectors.

Certificates, identities, reload on `SIGHUP`, handshake bounds, tickets, client certificates and the log are `tls_echo`'s, unchanged.

The first draft of this section had the loop take an `Exec` and `hello_app.handle` run the child (one loop for both programs). It was dropped before any code because https_hello would then report `exec`, which its own test pins.

**Pass rules, fixed before the numbers.**

| # | rule |
|---|---|
| 1 | the requests of section 7.3 over TLS 1.3 (`curl --cacert`) answer the pipe's bytes, less `Connection: close`; `push --via`, `pull --via` and `clone --via` with an `https` curl wrapper move a history of two branches both ways with the stores equal and `verify` ok |
| 2 | a client that does not trust the certificate, plain HTTP to the TLS port and garbage are refused or closed, and the server serves after each |
| 3 | a request over the cap is refused and the store unchanged |
| 4 | https_hello is unchanged: its tests pass and its authority is the same 15 labels |
| 5 | the authority is https_hello's plus `exec("")`, `pipe_read`, `pipe_write` and `child_signal`, and nothing else; no foreign code |
| 6 | reported, no gate: one-change push and first push of 1,000 over TLS against plain |

**Built** (`tests/commands/vcs_https.sh`, run by `tls_scripts`; its client is `curl` given the test CA, and a SecureTransport `curl`, which cannot take one, skips the transcript check as `scripts/https_hello_test.py` does). Results:

| rule | result |
|---|---|
| 1 | eight requests (refs, have, two fetches, an unknown branch, an unknown route, a wrong method, a `ref` with no branch) are the pipe's bytes through TLS; two pushes, a pull and a clone moved the history; the server's `verify` is ok |
| 2 | an untrusting client: curl exit 60; plain HTTP to the TLS port: refused; garbage: closed; the server answered a `refs` after them and ended 0 on `SIGTERM` |
| 3 | a 5 MiB body: 413 (or the connection closed); nothing was written |
| 4 | `tests/commands/https_hello.sh` passes (3 of 3 checks, the labels file unchanged) with the nine `pub`s |
| 5 | https_hello's 15 labels plus `child_signal`, `exec("")`, `pipe_read` and `pipe_write` (pinned in `tests/commands/vcs_https.labels`) |
| 6 | first push of 1,000 changes: **2.63 s over TLS, 2.17 s plain** (1.21 times; the 1.93 MB pack is encrypted in 16 KiB records); one change: **69 ms against 56 ms**; 50 `GET refs`, a connection (and a handshake) each: 621 ms against 469 ms, so a handshake is about 3 ms here |

Not done: the TLS server holds at most 64 connections (the buffer is the cost, as in section 7.3); client certificates are the engine's (`--client-ca`) and are not yet how a writer is told from a reader (S4 is signatures in the request, section 5).

### 7.5 S4, signed requests (design, before the code)

**Shape [decision].** Section 5 is built as a check inside the one protocol and a signing step in front of the transport; neither the client's `call` nor the two HTTP servers learn what a token is.

* **Server.** `compiler/vcsauth.cho` (`selfhost.vcsauth`) is called by `vcsproto.handle` before any route. If `.cancho/vcs/serve/root` does not exist the store is **open** (as it was in S1 to S3: a loopback or a pipe); if it does, every request is checked. `compiler/vcstoken.cho` is a copy of cancho-token's `src/token.cho` at revision `e338e60c071a3221f3d7a38b8c862e461357b575` with two lines changed (`edition 12;` and `module selfhost.vcstoken;`); the test recomputes the SHA-256 of the copy's body and compares it to the one recorded in the file's header, so the copy cannot drift without the gate saying so.
* **What is signed** is section 5's, with a domain line in front, which section 5 did not have and a signature should: `cancho-vcs/request/v1 \n METHOD \n path-and-query \n date \n hex(SHA-256 of the body)`. `path-and-query` is the target as the client wrote it (`/vcs/v1/ref?branch=b&expect=absent&to=ID`), `date` is seconds. The four headers: `Cancho-Key` (64 hex digits), `Cancho-Date`, `Cancho-Signature` (128), `Cancho-Token` (the token, in hex).
* **Order of the checks, and the tag of each.** All headers present and well formed, else `unsigned-request` (401); the date within 60 s of the server's clock, else `stale-request` (401); the token a well-formed vcs token (kinds 64 to 79 only) whose chain verifies from the root, else `chain-invalid` (401); `Cancho-Key` the token's last key, else `unknown-key` (401); the signature the key's over the bytes above, else `bad-signature` (401); no block expired at the server's clock, else `token-expired` (401); no prefix id of the token in `serve/revoked`, else `token-revoked` (403); then the route's right, else `not-granted` (403). A refusal writes nothing.
* **Rights.** `refs`, `have` and `fetch` need effect 64 `read` with target `*`; `objects` needs 65 `write` with target `*`; `ref` needs 67 `move-branch` with the branch as target and a token whose scope matches the branch; `fetch` also needs its branch to match the scope. A pattern is cancho-token's (a trailing `*` only). 66 `delete` is reserved: no route deletes. **A `write` or `read` whose target is a path pattern (`src/*`) is not enough for `objects` and `fetch`: the paths are inside the pack, and this slice does not open it before it decides, so it fails closed.** Per-path rights on the wire are not built. A principal other than all zeros must be the signing key.
* **The client** signs by a wrapper, not by a flag threaded through the transport: `keys sign-via --key NAME --token FILE -- COMMAND ARGS...` reads the request on its standard input, adds the four headers and gives it to `COMMAND`, whose output it writes. So `push --via "cancho vcs keys sign-via --key a --token t.tok -- curl-wrapper"` and a stored `remote add origin --via "..."` need no change in `vcsvia`. The key is named, never the secret (P6); the token is a file of hex.
* **Minting.** `keys token-root NAME` writes the public key of key NAME to `serve/root`. `keys mint --key NAME [--from FILE] --to NAME|HEX [--scope PATTERN] [--allow KIND:TARGET,...] [--expires-in SECONDS]` writes a token (hex, on standard output) signed by NAME: a root token without `--from` (the key must be the root's), an attenuation of `--from` otherwise (the key must be the token's last key; a right the parent lacks is refused). `--allow` kinds are `read`, `write`, `delete`, `move-branch`. `keys revoke --from FILE [--blocks N]` appends the id of the token's first N blocks to `serve/revoked`.
* **cancho-token.** The kinds 64 to 67 are added to its `docs/spec.md` section 5 in the same change; that repository is separate and the change there is a one-paragraph pull request, named in the result.

**Pass rules, fixed before the numbers.**

| # | rule |
|---|---|
| 1 | with a root set, a request that is unsigned, one with a date 120 s old, one signed by a key that is not the token's last, one with its body changed after signing, one with its path changed after signing, a token not from the root, an expired token and a revoked one are each refused with the tag above and **the store is byte-identical afterwards** |
| 2 | a token that is `write *`, `read *` and `move-branch agent-7/*` pushes to `agent-7/x` and is `not-granted` on `main`; the refusal of `main` leaves objects stored (they are garbage) and no ref moved |
| 3 | an attenuation made offline by the holder (`read *` only) cannot push, and a block that asks for more than its parent is refused when it is made |
| 4 | the signed transcripts through `serve --stdio`, through `vcs_httpd` and through the TLS server give the same refusals and the same pushes; `push --via`, `pull --via` and `clone --via` work through `sign-via` |
| 5 | a store with no `serve/root` answers byte for byte what S3 answered (the earlier tests pass unchanged) |
| 6 | reported, no gate: the cost of checking one request (a token of one block and one of four), and of a signed `GET refs` against an unsigned one |

**Built** (`tests/commands/vcs_sign.sh`, over `serve --stdio` and `keys sign-via`; and H6 of `tests/commands/vcs_httpd.sh`, over the socket with a `curl` that carries the four headers). The files: `compiler/vcsauth.cho` (the check, the signed text and the headers), `compiler/vcstoken.cho` (the copy), `compiler/clivcsauth.cho` (the four verbs), `examples/vcs_httpd/child.cho` (`rebuild` carries `Cancho-Key`, `-Date`, `-Signature` and `-Token` to the child; the two servers need no other change, and the TLS server shares it).

| rule | result |
|---|---|
| 1 | each of: unsigned (`unsigned-request`), a date 100 s old and one 61 s ahead (`stale-request`), a body changed after signing and a target changed after signing (`bad-signature`), a GET signed and sent as a POST (`bad-signature`), another key with the token (`unknown-key`), a token of another root (`chain-invalid`), an expired token (`token-expired`), a revoked token and a token made from one (`token-revoked`) is refused with its tag, and the checksum of every file of the store is the same before and after |
| 2 | `main` by a token that moves only `agent-7/*`: `not-granted`, and the server's branches are `agent-7/x` only (the objects of `main` were stored: garbage, as designed); `agent-7/x`: pushed |
| 3 | `read:*` made by the holder: reads and pulls, `write` of objects is `not-granted`; a block that asks for `write:*` of a parent with only `read:*` is refused when it is made (`not-granted`); a key that is not the parent's last key is refused (`unknown-key`) |
| 4 | `push --via`, `pull --via` and `clone --via` through `keys sign-via` over a pipe, and `push`, `pull` and a refusal over the socket (H6): the same tags. The TLS server shares `child.cho` and was not given a transcript of its own |
| 5 | `vcs_proto`, `vcs_via`, `vcs_via_remote` and `vcs_httpd` H1 to H5 pass with no change to their expected output |
| 6 | 200 runs of `serve --stdio` on a `GET refs`: **2.87 ms** with no root, **3.24 ms** with a one-block token (+0.37 ms) and **3.63 ms** with four blocks (+0.76 ms): one Ed25519 verification a block and one for the request. The request grows from 80 bytes to 641 (one block) or 1,571 (four) |

**What this does not do, said once.**

* **The store with no `serve/root` is open.** A pipe or `--via` command on one answers anyone; the HTTP servers refuse to start on one unless told `open` (section 7.6).
* **A path pattern is not enforced on the wire** (section above): `write src/*` is not enough to push; `write *` is, and the paths of a pack are the store's own rules (`--grant`, section 18).
* **`delete` is a kind with no route.** **`principal`** other than zeros must be the signing key; a delegation to a sub-agent with its own key leaves the principal at zeros.
* **A token cannot be revoked by name.** `keys revoke` writes the id of its first blocks; revoking block 1 revokes every token made from it, and a revoked token stays refused until the line is removed from `serve/revoked` by hand.
* **Replay inside 60 seconds** of a request that is not a compare-and-swap (a `have`, a `fetch`, an `objects`) returns the same answer; only `ref` with an `expect` is protected, as section 5 says.
* **`clone --via --branch NAME` with a slash in NAME** was refused `bad-ref-name`; found while writing the S4 test and first put down to the server's answer to `fetch`, which was wrong: the server and the client's tracking refs take the name, and it was `vcsstore.init`, which makes the new repository with HEAD on the branch, that refused a `/` (so `clone SRC DEST --branch a/b` from a path failed the same way, and `init --branch a/b`). Fixed: `init` takes any ref name, as `branch create` and `switch` already did; test `vcs_clone_slash`.
* The cancho-token side: its `docs/spec.md` section 5 gets kinds 64 to 67 in a one-paragraph change of that repository (alpibrusl/cancho-token#4).

### 7.6 A server does not start on a store that answers anyone *(built)*

Section 7.5 left it open: a store with no `serve/root` takes unsigned requests, so a server started on one by mistake is a public one. The servers have no file authority (H5 pins that), so they cannot read the root; they **ask the child**. At start, before they listen, they send it an unsigned `GET /vcs/v1/refs` (`vcs_child.takes_unsigned`): a store with a root answers 401, one without answers 200. A 200 refuses the start (status 5, and a line on standard error that names `keys token-root`) unless the operator said the store is meant to be open: the word `open` among the arguments after the repository of `vcs_httpd` (`vcs_httpd PORT CANCHO REPO 64 open`), or a third line `open` in the TLS server's `vcs-serve`. A store that is served over a pipe or `--via` is not touched. This adds one run of the child at start and no authority (the labels of H5 and of `vcs_https.labels` are unchanged).

**Measured** (`tests/commands/vcs_httpd_sign.sh` H7, plain server): a store with no root, no `open`: exit 5, no listener; with `open`: serves (`200`); a store with a root, no `open`: starts and answers an unsigned `refs` 401. The TLS server shares `takes_unsigned` and its `vcs-serve` carries `open` in `vcs_https.sh`; that it refuses without the line was not given a transcript of its own.

## 8. What is not here

* **Attestations on the wire** are S5: a chain is a ref and its objects, and a chain ref is accepted only if the chain verifies (`vcsattest`); until then a push over HTTP does not carry a chain, as `remote fetch` does not.
* **The GitHub bridge** (`mirror`, `pull --from-git`) is the other half of V4 and is not this: `export-git` stays the one-way mirror.
* **Shallow clones, partial packs by path, resumption of a download.** A pack is whole; an upload is resumable because `objects` moves no ref.
* **A hosting product** (users, a web page, a pull request form). The proposals of section 25 are in the store and travel as refs once there is a verb for them.

## 9. Decisions (taken)

1. **Where the network code lives** (section 6): **B** (the protocol over stdin and stdout first; the HTTP server and the client after), or **A** (in the CLI, with `Net` in its authority), or **C** (`curl`). Recommended: **B**, then A if the CLI is to speak HTTP by itself.
2. **Signed requests with the agent's own key** (section 5), against a bearer token in an environment variable. Recommended: signed, because a token is a secret the store would be asked to hold, and P6 says it never does.
3. **The unit is a pack, with no ids on the wire** (sections 2 and 3). Recommended; the alternative (a request for each object) is measured to cost 60 s a thousand changes at a 20 ms round trip, an assumption.

**Taken, in this order:** 1. **B**. 2. **Signed requests**, no bearer secret. 3. **A pack with no ids on the wire**. 4. **Rights are cancho-token capability tokens** (section 5), vcs kinds 64-79, a copy of `token.cho` at a named revision.
