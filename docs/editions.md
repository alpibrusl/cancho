# Editions: what one can absorb, measured on this repository's past

> **Status: edition 2 is real.** *(Corrected: the marker shipped ahead
> of `Net`, not with it — #87, after the `parser.rs` split
> ([`CONTRIBUTING.md`](../CONTRIBUTING.md)) this paragraph originally
> said it needed.)* §7 turned out to need more than the marker: nothing
> in the compiler consumed `Ast::edition_of` outside the parser's own
> unit tests, so every place a written name resolves — a signature's
> parameters and return type, a `let` that destructures a struct, a
> struct literal, a variant constructor — needed the same "which
> declarations can this file see" question `resolve_type_at`'s `lookup`
> now answers, not only that one function
> ([`connect.md`](connect.md) §9). Edition 2 is `Net`'s first slice:
> the capability, its `net_out` label, and a `connect` that takes an
> address a caller already has. `Net`'s remaining two slices — name
> resolution, then inbound — are additions of the same shape and need
> nothing further here.
>
> The audit's L2 asked for **an edition marker, a label-alias path so a
> rename is a warning for one edition, and a vocabulary freeze once
> `Net` and `Exec` have added their labels.** The measurement below
> says the second part cannot work as asked. This language has no
> warnings, and more to the point **its rows are exact**. Reading an old
> file's `io` label as `io_read, io_write`, the two labels that replaced
> it, recovers **0 of the 45** old revisions that label split broke.
>
> What editions *can* do is narrower and still worth having. A change
> that **adds** something (a capability, a label, a builtin, a field on
> `Split`) can simply be absent from an older edition, which is exact
> and costs old files nothing. A change that **refines** something needs
> a migration tool. A change that **tightens** soundness needs neither,
> and should stay a refusal. `Net` is purely additive, so the 210 files
> that destructure `Split` need no edit at all when it lands.

---

## 1. What was asked

The audit, L2:

> **Language churn**: 71% of historical `.cho` revisions no longer check,
> and 42% of that comes from one label rename (`io` → `io_read`/`io_write`).
> Introduce a **language edition marker** (`edition 0.1;` per file or per
> program), and a **label-alias / deprecation path** so a rename is a
> warning for one edition instead of a break.

The freeze has to follow `Net` and `Exec`, since both add labels. And
[`net.md`](net.md) §4.1's decision adds a sixth field to `Split`, which
every `main` destructures completely:

```
error: `Split` has 5 fields, but this pattern names 4; destructuring takes the whole value apart
```

210 files in this repository have that pattern. Adding `net` to `Split`
with no edition breaks all of them. That makes this document the
prerequisite for `Net`, not an afterthought to it.

---

## 2. The past, replayed

`scripts/history.py` checks every distinct revision of every `.cho` file
under `std/` and `examples/` with today's compiler. A library file is
checked beside today's other library files and a `main` that does
nothing. An example in a directory is checked beside its siblings as
they were in the commit that introduced it.

| | |
|---|---:|
| distinct file revisions | **141** |
| today's compiler still reads | **83** (59%) |
| no longer checks | **58** (41%) |

Classified by the first refusal:

| Revisions | First refusal | What changed |
|---:|---|---|
| **45** | `effect-not-declared` | `io` split into `io_read` and `io_write` ([`standard-input.md`](standard-input.md) §2) |
| 8 | `expected [` | written before every signature declared a row |
| 3 | `arity-mismatch` | `putchar(c)` became `putchar(io, c)` |
| 2 | `linear-value-unconsumed` | linearity got stricter |

[`hash-stability.md`](hash-stability.md) §2 measured the same history
earlier and found 71% unreadable, over 117 revisions. It does not say
how a library file without a `main`, or one file of a multi-file
example, was checked, so the two figures cannot be reconciled exactly.
This harness gives each the program it belonged to. The class that
matters is the same in both: one label split is most of the unreadable
past.

Running this replay also found that `check --output json` answered
invalid JSON for every parse error, 20 of the 214 reject fixtures
([`agent-errors.md`](agent-errors.md) §5, fixed in #84).

---

## 3. An alias cannot absorb a split label

The audit's alias is the obvious mechanism: an edition-1 file's `io`
means `io_read, io_write`. `scripts/history.py --alias` applies exactly
that rewrite to every row of every broken revision and checks again.

| | |
|---|---:|
| broken revisions | 58 |
| recovered by reading `io` as both halves | **0** |
| now refused with `effect-declared-not-performed` | **41** |

The reason is one rule: **a row is exact**
([`linearity-and-effects.md`](linearity-and-effects.md) §7.3). A
function that only writes, and declared `[io]` when `io` meant both,
now declares `io_read`, which it never performs, and is refused. The
old `io` has no fixed translation. Its correct translation is whichever
half each body performs, and working that out is inference over the
body.

So an alias could only work in one of two ways, and each costs
something this language decided not to pay:

- **Relax exactness for old files.** A row in an old file would be an
  upper bound, while a row in a new file is exact. That gives one
  program two meanings of the same syntax, and the authority report
  would over-state what old code does.
- **Infer the halves.** A compiler that decides what `io` meant in each
  body is inferring rows, which §7.2 refuses across a boundary and this
  would do silently, on every build.

---

## 4. What a tool can absorb

The same inference is harmless when it runs **once, in a tool, and
writes its answer into the source**, where the checker then checks it
like any other row. `scripts/history.py --migrate` simulates such a tool.
It is driven by the checker's own refusals and applied only to the file
under test, and it knows two steps:

1. **Row repair:** add a label the body performs, drop one it does not,
   and drop the old `io` once either half is added.
2. **`Split` repair:** name the capabilities the pattern leaves out, and
   release each at once.

| | Revisions |
|---|---:|
| recovered by the two steps | **23** |
| the same row repair, needed in a *sibling* file the simulation does not edit | 7 |
| a builtin gained a capability parameter (`putchar(c)` → `putchar(io, c)`) | 11 |
| a linear value the old program never consumed | 17 |

So **30 of the 58** (52%) are mechanical: the 23 plus the 7 a real tool
would reach by editing every file. Peeling back the row changes exposed
a second layer. **15 revisions break only because `Split` grew**: it
gained `heap` in #22 and `args` in #24, and each time every `main` that
destructured it stopped checking. That is exactly what adding `net`
would do today.

The other two classes are not mechanical, and should not be:

- **A capability parameter** changes the signature of every function
  between `main` and the call. A tool could thread one through, but
  where authority enters a call graph is the programmer's decision.
  Having to write it was the point of the change.
- **Linearity getting stricter** means the old program leaked a value
  the language now refuses to leak. Migrating it automatically would
  mean choosing, for someone else, how to consume it.

---

## 5. Three kinds of change

| Kind | Example | What absorbs it |
|---|---|---|
| **Additive** | a field on `Split`, a new label, a new builtin | **the edition**: the new thing is absent in older editions. Exact, with no tool and no second meaning. Old files compile unchanged |
| **Refining** | `io` → `io_read`, `io_write`; a builtin gains a capability parameter | **a migration tool**, run once at an edition boundary. Old files are refused with the edition named and the tool as the fix |
| **Tightening** | a linearity rule that closes a leak | **nothing**. It stays a refusal, because the old program was wrong |

Additive changes are cheaper than §2 suggests, and they are also the
ones that have collided before. [`file-handles.md`](file-handles.md)
§4.2 recorded that three new prelude names cost 31 fixtures and one
`extern fn` in `examples/serve/`, because the new names were ones
programs were already using. Under an edition, the new names would not
exist in edition-1 files.

---

## 6. The decisions

### 6.1 The marker

```
edition 2;
```

- **Per file**, as the first item, before `module` if both are present,
  and at most once. Per file because `Split` is destructured in one
  file, and because a file is what one author writes at one time. A
  per-program edition would have to be agreed across files that are
  compiled together but written separately
  ([`many-files.md`](many-files.md)).
- **Absent means edition 1**, the language as it is today. No existing
  file changes, and the default can never move: a file with no marker
  means edition 1 forever.
- **An unknown edition is refused**, with a rule tag of its own. A
  compiler that guessed would be the silent downgrade the rest of this
  repository refuses.

### 6.2 What an edition may change

- **Only additions are held open across editions.** Every supported
  edition is today's language minus some additions, so the checker has
  one meaning of every construct. It asks which additions are visible
  in this file, and nothing else.
- **A refining change ends support for every earlier edition.** Files
  in those editions are refused with the edition named and
  `cancho migrate` as the fix. The supported window is therefore "since
  the last refining change", and it is visible in one table rather than
  implied by a pile of aliases.
- **A tightening is not an edition matter.** It lands as a refusal in
  every edition, as it does today.

### 6.3 Identity

A file's edition changes what its code means (edition 2's `split`
returns a different `Split`), so it belongs in the identity of what
that file declares. **Edition 1 contributes no bytes.** Every hash that
exists today stays exactly where it is, and moving a file to a later
edition is a deliberate, recorded step that moves its hashes once. That
is the plateau [`hash-stability.md`](hash-stability.md) §3 asked for:
declared, not waited for.

### 6.4 The freeze

Once `Net` and `Exec` have added their labels, the vocabulary of that
edition is **closed**. New labels, builtins and capabilities go into the
next edition, which costs old files nothing (§5). A refinement happens
only at an edition boundary, with a migration step to go with it.

### 6.5 The tool

`cancho migrate` is designed here and not built. §4's two steps are
its first two. It is worth building when the first refining change is
planned, and none is: `Net` is additive.

---

## 7. What `Net` needs from this

**Edition 2 is edition 1 plus `Net`**: the `net` field on `Split`, the
`net_in` and `net_out` labels, and the socket builtins. Built so far
(slice 1, [`connect.md`](connect.md) §9): the `net` field, `net_out`,
and `connect`. `net_in` and the rest of the socket builtins are slice
3. An edition-1 file's `split` returns today's five fields, and its
programs cannot reach `Net`, which they never could. The 210 files
that destructure `Split` stay as they are. A program that wants the
network writes `edition 2;` in the file whose `main` calls `split`.

`Split` is two declarations of one source name rather than a sixth
field appended to the existing one, and that is the part §6.2 did not
anticipate: `Split` is `res` by inference, so a sixth field nothing
edition-gated could unname would still have to be consumed by every
caller, which is exactly the break an addition must not cause. Name
resolution now asks two questions where it asked one — is this
declaration visible at all, and (new) is it the latest one this file's
edition can see — everywhere a written name resolves to a declaration,
not only in `resolve_type_at`.

A program can mix editions. Library files written in edition 1 are
used by an edition-2 `main` unchanged, since nothing in them mentions
`Net`. What an edition-1 file cannot do is name something only edition 2
has, and that is refused like any other unknown name.

**Edition 5 is edition 4 plus the socket handles**
([`native-sockets.md`](native-sockets.md)): the types `Listener`, `Conn`,
`Listening`, `Accepted`, `Received` and `Sent`, the builtins
`tcp_listen`, `tcp_accept`, `conn_read`, `conn_write`, the two
`*_nonblocking` and the two `*_close`, and the `conn_accept`,
`conn_read` and `conn_write` labels. Purely additive, so no `Split`
changes: an edition-5 file's `split()` is edition 2's, with `net`.

One rule this edition tightened rather than added: a user type named like
a *prelude* type used to be refused whatever the file's edition
(`BuiltinRedeclared`), so a file that declared its own `Net` or `Thread`
was refused even at an edition that cannot name them. The check now asks
the file's edition, which `Conn` -- a name a great many programs want --
would otherwise have broken (`tests/accept/socket_names_are_edition_five.cho`).

**Edition 6 is edition 5 plus the signal capability**
([`signals.md`](signals.md)): the types `Signals`, `SignalWatch` and
`Watching`, the builtins `signals_watch`, `signals_pending`,
`poller_add_signals` and `signals_close`, the labels `signals("...")` and
`signals_read`, and **an eighth field on `Split`**. That last is the
additive change this document's §5 names, and it is why this is an edition
and not a fifth slice of edition 5: slice 4 of
[`native-sockets.md`](native-sockets.md) added `clock` to edition 5's
`Split` because no edition-5 file destructured it yet, and that argument
expired when 48 `.cho` files in this repository (and the programs embedded
in three conformance modules, and every service built on them) came to
write the seven fields. `Split` is now four declarations of one name; an
edition-5 file's `split()` still answers seven.

Edition 6 also has the **directory handle**
([`directory-handles.md`](directory-handles.md)): the types `Dir` and
`DirOpened`, the builtins `open_dir`, `dir_enter`, `dir_open_read`,
`dir_close`, `dir_open_new`, `dir_open_append`, `dir_rename`, `dir_remove` and
`dir_sync`, and the labels `dir_read` and `dir_write`. Purely additive, like edition 5's
later slices: no edition-6 file in this repository declared any of the names. The same holds
for **directory listing** ([`directory-listing.md`](directory-listing.md)): the
types `DirList`, `Listing`, `Listed` and `DirStat` and the builtins `dir_list`,
`dir_next`, `dir_list_close` and `dir_stat`, under the existing `dir_read`.

And it has **`value_barrier`** ([`value-barrier.md`](value-barrier.md)), a builtin for constant-time code. Purely additive in
the same way: no edition-6 file declared the name. `std/bigmod.cho` and `std/ecdh.cho` are the first `std` modules to declare
`edition 6;`, to use it.

And it has **`f32`** ([`f32.md`](f32.md)): the type, the `f32` literal suffix, and the builtins `f32_of`,
`float_of32`, `bits_of32` and `f32_of_bits`. Purely additive, and counted first as `file-handles.md`
§4.2 asks: `f32` or any of the four names appears in **0 of the 547** `.cho` files under `tests/`,
`examples/`, `std/`, `packages/` and `benches/`, so it joined edition 6 rather than opening a
seventh, as `value_barrier` did. An earlier file still owns every one of those names
(`tests/accept/f32_names_are_edition_five.cho`).

**Edition 7 is edition 6 plus the capability to start a program**
([`processes.md`](processes.md)): the types `Exec`, `Child`, `Pipe`, `ChildEnd`,
`Stdio`, `Piped`, `Spawned` and `Exited`, the builtins `pipe_open`, `exec_spawn`,
`exec_spawn_in`, `child_wait`, `child_kill`, `pipe_read`, `pipe_write`, `pipe_nonblocking`,
`pipe_close`, `child_end_close`, `poller_add_pipe` and `poller_add_child`, the labels `exec("...")`, `child_signal`,
`pipe_read` and `pipe_write`, and **a ninth field on `Split`**, `exec`. The ninth
field is why this is an edition and not a later slice of edition 6, for the reason
the eighth was: edition-6 files already destructure eight fields. `Split` is now five
declarations of one name; an edition-6 file's `split()` still answers eight.

Edition 7 also has **`float_of_bits`** ([`floating-point.md`](floating-point.md) §4.1), `bits_of`'s inverse, a
bitcast and a name an older file may already declare (`tests/reject/float_of_bits_is_edition_seven.cho`), and
**`dir_rename_new`** ([`directory-handles.md`](directory-handles.md) §3, slice 4), the rename
that never replaces a name, and `dir_mode` and `dir_own_mode` ([`directory-listing.md`](directory-listing.md) §3.5).
Each is a builtin under an existing label and a name an older file may already declare, so it is absent before
edition 7 (`tests/reject/dir_rename_new_is_edition_seven.cho`) and nothing else about edition 6 changes.

**Edition 18 is edition 17 plus x86-64's I/O ports** ([`x86-ports.md`](x86-ports.md)): the builtins `port_in8(cpu, "port N")` and `port_out8(cpu, "port N", v)`, under the label `cpu` that edition 14 has, with the port as the label's argument. They are names an older file may already declare, so they are absent before edition 18 (`tests/reject/port_is_edition_eighteen.cho`); they add no type and no `Split` field, and nothing else about edition 17 changes.

**Edition 17 is edition 16 plus x86-64's `cpuid`** ([`x86-bare.md`](x86-bare.md) section 3): the builtin `cpu_id(cpu, "cpuid", leaf, subleaf, out)`, under the label `cpu` that edition 14 has. It is a name an older file may already declare, so it is absent before edition 17 (`tests/reject/cpu_id_is_edition_seventeen.cho`); it adds no type and no `Split` field, and nothing else about edition 16 changes.

**Edition 16 is edition 15 plus random bytes** ([`bare-system.md`](bare-system.md) 11k): the builtin `random_bytes(clock, out)`, under a new plain label `random` that a `Clock` carries beside `clock`. It is a name an older file may already declare, so it is absent before edition 16 (`tests/reject/random_bytes_is_edition_sixteen.cho`); it adds no type and no `Split` field, and nothing else about edition 15 changes.

**Edition 15 is edition 14 plus the way down to a program** ([`cpu.md`](cpu.md) section 7): the builtin `cpu_run_el0`, under the label `cpu` that edition 14 has. It is a name an older file may already declare, so it is absent before edition 15 (`tests/reject/cpu_run_el0_is_edition_fifteen.cho`); it adds no type and no `Split` field, and nothing else about edition 14 changes.

**Edition 14 is edition 13 plus the processor's registers** ([`cpu.md`](cpu.md)): the type `Cpu`, the builtins `cpu_read`, `cpu_write` and `cpu_do`, and **a sixteenth `Split` field**, `cpu`, after `mmio` (`tests/reject/cpu_is_edition_fourteen.cho`).

**Edition 13 is edition 12 plus the memory of the machine** ([`mmio.md`](mmio.md)): the type `Mmio`, the builtins `mmio_read8`, `mmio_read32`, `mmio_read64`, `mmio_write8`, `mmio_write32` and `mmio_write64`, and **a fifteenth `Split` field**, `mmio`, after `speaker`. `Split` changes shape, so it is an edition (`tests/reject/mmio_is_edition_thirteen.cho`).

**Edition 12 is edition 11 plus the device capabilities** ([`camera.md`](camera.md), [`audio.md`](audio.md), [`device-backends.md`](device-backends.md)): the types `Camera`, `Cam`, `CameraOpened`, `Mic`, `Capture`, `MicOpened`, `Speaker`, `Playback` and `SpeakerOpened`, the builtins `camera_open`, `camera_configure`, `camera_next`, `camera_close`, `mic_open`, `mic_configure`, `mic_read`, `mic_close`, `speaker_open`, `speaker_configure`, `speaker_write` and `speaker_close`, the labels `camera_open("...")`, `camera_next`, `mic_open("...")`, `mic_read`, `speaker_open("...")` and `speaker_write`, and **three more `Split` fields**: `io, ffi, fs, heap, args, out, ports, clock, signals, exec, tty, camera, mic, speaker`. `Split` changes shape, which is why this is an edition and not a later slice of 11, for the reason edition 8 and edition 11 were: an edition-11 file destructures eleven fields, and that pattern is `arity-mismatch` against an edition-12 `split()` (`tests/reject/split_eleven_is_edition_eleven.cho`). `Split` is now eight declarations of one name; an edition-11 file's `split()` still answers the eleven fields it did. *(The first version of `camera.md` §6 put the field behind edition 8 as "additive"; it is not, and was corrected before any code.)* Edition 12 also has **`dir_rmdir`** ([`directory-links.md`](directory-links.md) §3, slice 1): `unlinkat` with `AT_REMOVEDIR`, a name a program may declare for itself, so absent before edition 12 (`tests/reject/dir_rmdir_is_edition_twelve.cho`). It adds no type, no label (`dir_write`) and no `Split` field. So does **`dir_readlink`** (`dir_read`), and **`dir_symlink`** adds one label of its own, `dir_symlink` ([`directory-links.md`](directory-links.md) §4, D2), so that an authority report shows who could make a link; neither adds a type or a `Split` field (`tests/reject/dir_symlink_is_edition_twelve.cho`). So does **`dir_nlink`** (`dir_read`, [`directory-nlink.md`](directory-nlink.md)): how many names a file has, so a program can refuse a hard link; no type, no label and no `Split` field (`tests/reject/dir_nlink_is_edition_twelve.cho`). It is in the compiler in cancho only ([`builtin-tables.md`](builtin-tables.md)).

**Edition 11 is edition 10 plus the network split in two** ([`net-bounds.md`](net-bounds.md) §3): the types `Out` and `Ports`, and
**an eleventh `Split` field in place of `net`**: `io, ffi, fs, heap, args, out, ports, clock, signals, exec, tty`. `Split` changes
shape, which is why this is an edition and not a later slice of 10: an edition-10 file destructures `net`, and that pattern is
`arity-mismatch` against an edition-11 `split()` (`tests/reject/split_net_is_edition_ten.cho`). The dial verbs take a borrowed `Out`
(or `Net`) and the listen verbs a borrowed `Ports` (or `Net`), so a package written earlier and handed a `Net` keeps working;
nothing in an edition-11 file can make a `Net`. `Split` is now seven declarations of one name; an edition-10 file's `split()`
still answers the ten fields it did.

**Edition 10 is edition 9 plus exact host matching in a `Net` bound** ([`net-bounds.md`](net-bounds.md) §2.3). Not a name but a
meaning: before edition 10 the host half of a bound is a prefix (`127.0.0.1` admits `127.0.0.10`, `ns1.example.com` admits
`ns1.example.com.attacker.net`), and from it the host is the whole name, or `*.suffix` for one more label, with an empty host
half still admitting every name. That cannot join a closed or open earlier edition, since it would change what an existing file
does, so it opens 10. `Split` is unchanged, no label or builtin is added, and a file that declares `edition 10` hashes differently from
its edition-9 text (§6.3); no other file's hash moves.

**Edition 9 is edition 8 plus the word-at-a-time scan** ([`word-scan.md`](word-scan.md)): the builtins `load_le64`,
`byte_mask64`, `trailing_zeros`, `leading_zeros` and `popcount`. It exists because §6.4 closes edition 7 and edition 8 is the serial-port capability (the freeze: a name
added to a closed edition could shadow a user's own), and these are exactly the names a program may declare for itself: `popcount` and
`trailing_zeros` are what anyone writes by hand before the language has them (`tests/accept/word_scan_beside_own_names.cho`
declares all five at edition 7 and means its own). `Split` is unchanged, so an edition-9 file destructures the ten fields
edition 8 does. A file that declares `edition 9` hashes differently from its edition-8 text (§6.3), which touches only the
files that adopt it; no other file's hash moves (`word-scan.md` §6 counts it).

And **`read_bytes`** ([`standard-input.md`](standard-input.md) §7), standard input in bulk under the existing
`io_read` label: `read_bytes(io, into) -> [io_read] Read`, with `file_read`'s own `Read`. A builtin under an existing
label and a name a program may already declare (it is a natural name for a user function), so it is absent before
edition 9 (`tests/reject/read_bytes_is_edition_nine.cho`) and nothing else about edition 8 changes. It adds no type, no
label and no `Split` field. It was written against edition 7 and moved to edition 9 when that edition was found closed
(§6.4) with word-scan opening 9. Adding it moved no identity: `cancho ids --std` over a program that imports every
`std` module gives the same hashes before and after (counts in the PR), and the repository's programs give the same list
(`std.json.parse_with`, which came in the same change, is a new `std` name, so it adds a `body` and a `sig` line and
changes none; `std` modules are not editions).

Edition 7 also has **`ghash_update`** ([`crypto-builtins.md`](crypto-builtins.md) §3), which #382 **retired but kept**. #382
added **`aes_ctr32`, `ghash_powers`, `gcm_tag` and `gcm_tag_diff`** ([`gcm-wide.md`](gcm-wide.md) §3.4) to **edition 9**, the
latest, for the reason the word-scan builtins are there: edition 7 is closed (§6.4) and these are names a program may declare
for itself (`std/gcm.cho` declares `edition 9`). *(Corrected before merge: the first version of #382 put them in edition 7,
written while edition 7 was still open.)* `std.gcm` stopped calling `ghash_update`, but the builtin still reads and still answers what it did (a block at a time,
now computed with the new reduction), so a program written against it before #382 still compiles and runs. *(Corrected
before merge: the first version of #382 removed it within the edition, and `scripts/history.py --explain`
(`stability-exemptions.md`) showed the cost: `std/gcm.cho` as it stood before #382 stopped reading, a `not-a-function` past the
recorded count. Keeping it costs one small function, emitted only in a module that calls it.)* A retired builtin is
documented as such where it is declared, and nothing in this repository calls it.

Edition 9 also has **`tcp_listen_on`** ([`native-sockets.md`](native-sockets.md) §12, #498): `tcp_listen` bound to one IPv4 address named by a
string literal, under the existing `net_in` label, with the inbound bound reading as a port, a `host:port` or a host. A builtin under an existing label
and a name a program may declare for itself, so it is absent before edition 9 (`tests/reject/tcp_listen_on_is_edition_nine.cho`). It adds no type, no label
and no `Split` field, and `tcp_listen` is unchanged.

Edition 9 also has **`hw_sha256`, `sha256_blocks` and `sha256_block_words`** ([`sha256-builtin.md`](sha256-builtin.md) §3,
#445), for the same reason as #382's: edition 7 is closed and these are names a program may declare for itself. `std/crypto.cho`
declares `edition 9` to call them, which moves its own hashes and no other file's (§6.3).

Edition 9 also has **`exec_spawn_detached`, `child_release` and `child_pid`** ([`processes.md`](processes.md) §4.11, #524), and with them
the label **`exec_detached`**: names a program may declare for itself, so absent before edition 9
(`tests/reject/child_release_is_edition_nine.cho`). The label is reachable only through those builtins, so no older file can
name it, perform it or be broken by it; it adds no type and no `Split` field. **`exec_spawn_detached_under`** ([`processes.md`](processes.md) §4.15, #562) is the same with a child that leads a session and a process group of its own, so `capture`'s deadline reaches what the worker started; its row is `exec_under` and `exec_detached`, and it is absent before edition 9 as well.

Edition 9 also has **`child_kill_group`** ([`processes.md`](processes.md) §4.12, #533): `child_kill`'s signals to the process group a
detached child leads, a name a program may declare for itself, so absent before edition 9
(`tests/reject/child_kill_group_is_edition_nine.cho`). It is a second builtin and not a change to `child_kill` because edition 7
is closed (§6.4). It adds no type, no label (`child_signal`) and no `Split` field; `std/process.cho` declares `edition 9` to call it,
which moves its own hash and no other file's (§6.3).

Edition 9 also has **`dir_mkdir`** ([`directory-handles.md`](directory-handles.md) §3, slice 5, #595): `mkdirat` with a mode, a name a
program may declare for itself, so absent before edition 9 (`tests/reject/dir_mkdir_is_edition_nine.cho`). It adds no type, no label
(`dir_write`) and no `Split` field, and no standard-library file changes edition for it.

Edition 9 also has **`dir_open_new_mode`** ([`directory-handles.md`](directory-handles.md) §3 item 6, #596): `dir_open_new` with the permission bits the file is made with. It is a second builtin and not a change to `dir_open_new` because edition 7 is closed (§6.4), and a name a program may declare for itself, so absent before edition 9 (`tests/reject/dir_open_new_mode_is_edition_nine.cho`). It adds no type, no label and no `Split` field.

Edition 9 also has **`exec_covers` and `fs_covers`** ([`processes.md`](processes.md) §4.13, #535): `bool` predicates that answer whether
`exec_spawn` (or an `Fs` operation) would take a path under the capability's bound or trap, by the same emitted check. Names a program
may declare for itself (cancho-forge's supervisor wrote its own), so absent before edition 9
(`tests/reject/exec_covers_is_edition_nine.cho`, `fs_covers_is_edition_nine.cho`). They have no row, add no type, no label and no `Split`
field, and the trap of an operation outside its bound is unchanged in every edition.

Edition 9 also has **`exec_spawn_under`** ([`processes.md`](processes.md) §4.14, #534): `exec_spawn_in` whose program is a name resolved in the `Dir`, under the `Exec` that bounds nothing, with a new path-free label `exec_under`. A name a program may declare for itself, so absent before edition 9 (`tests/reject/exec_spawn_under_is_edition_nine.cho`); it adds no type and no `Split` field.

---

## 8. What this does not do

- **The marker built nothing on its own.** *(Corrected: it shipped
  ahead of `Net`, not with it.)* `edition N;` parses and is stored per
  item alongside `docs/modules.md`'s module side table; an unknown
  edition is refused under its own tag (`unknown-edition`). That slice
  landed unobservable from any program a file could write, since
  nothing yet named anything edition 2 added. `Net`'s slice 1 is what
  makes edition 2 observable for the first time.
- **It does not migrate the past.** §2's 58 revisions stay unreadable,
  and nothing in this repository needs them.
- **It does not replace refusals with warnings.** A diagnostic here is
  still a refusal ([`AGENTS.md`](../AGENTS.md) §8). A later edition's
  convenience is never paid for with a softer earlier one.
- **It does not settle `Exec`.** `Exec` is expected to be additive in the
  same way as `Net`, but that is a prediction until its design exists.

---

## 9. The suite

| What | Pins |
|---|---|
| `scripts/history.py` | §2's table: 141 revisions, 58 unreadable, by first refusal |
| `scripts/history.py --alias` | §3: 0 of 58 recovered by reading `io` as both halves |
| `scripts/history.py --migrate` | §4: 23 recovered by two mechanical steps, and what stops the rest |

These are measurements of a history that only grows, so they are
scripts rather than tests: a test would fail every time a slice changed
the language, which is exactly the rate being measured.
