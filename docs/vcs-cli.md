# `cancho vcs` as a complete version-control CLI, agents first

> **Status: slice V1 (a local repository, section 9) is built, and so are attestations and keys (section 11) and `replay` (section 12); the rest of V2 onward is design.** Written before the code (`CONTRIBUTING.md`). A claim marked
> *(measured)* was measured on the date given, in the repository named; a claim marked *(read)* was read
> from the source; one marked *(designed)* is a proposal that a slice below must measure before it stands.
> The first draft of this document assumed that a typed-AST store could stand in for git on a code
> repository. Section 2 measures that assumption and it fails; the design below is what the measurement left.

## 1. What is asked, and what exists

Asked: `cancho vcs` should be a complete command-line tool for the whole code-development cycle, the
equivalent of git, with an agent as the first-class user: start work, change files, see the change,
record it with the reason, branch, merge, review, publish, fetch, go back, find who changed what and why.

Exists *(read, 2026-11-05)*: `crates/cancho-vcs` (1,341 lines of library) and four CLI files in
`crates/cancho/src` (`vcs_cli.rs` 1,114, `vcs_sync.rs` 355, `vcs_dir.rs` 189, `vcs_origin.rs` 158):
typed `Operation`s with BLAKE3 identity and an edition tag, the always-valid gate (`gate::check_candidate`),
a loose-file op log, a hash-chained Ed25519-sealable attestation log, a content-addressed blob store for
one file's source, and a per-file `Manifest`. The commands are `vcs publish` (one store per file, `--requires`
locks between them), `vcs log`, `vcs sync` (an `ids.txt` index in `.cancho/`) and a fetch of a locked store
through **a `git` checkout** (`vcs_origin.rs`, `vcs_dir.rs`). So the present system is a *package publisher*
that sits on top of git. It has no working copy, no commit, no branch, no merge, no remote, no history of its
own. `docs/vcs.md` section 8 lists merge, merge sessions, issues and predicate branches as not started.

## 2. The measurement that changes the design

If the store versions only `.cho` declarations, how much of a real change does it see? Two repositories
written in cancho, the last 150 non-merge commits of each, files read from `git show --name-only`
*(measured 2026-11-05)*:

| repository | commits touching only `.cho` | touching `.cho` and other files | touching no `.cho` |
|---|---|---|---|
| `cancho-forge` | **3** (2%) | 87 | 44 |
| `cancho` | **1** (1%) | 106 | 43 |

In `cancho-forge`, 496 of the 1,084 files those commits touched are `.cho`; the rest are `sh`, `md`, `txt`,
`json`, `tsv`, `pem`, `py`, the manifest `cancho.toml`, CI. The tracked tree is 335 files, 182 of them `.cho`.

**Consequence.** A store of declarations cannot replace git on a code repository: 98% of the commits
carry something it cannot hold, and the change that matters (a source file, its test, the script that runs
it, the document that states it) is one change. The unit of version control has to be the **whole tree**.
What cancho adds is not a different unit but a **different reading of the part that is cancho**: for a `.cho`
file the diff, the merge and the blame are by declaration, and a commit is refused unless the tree it makes
still checks. Everything below follows from this one choice.

## 3. The model *(designed)*

Four kinds of object, all content-addressed (BLAKE3, as `cancho-id` and `OpId` already are), all immutable,
all stored as plain files beneath `.cancho/vcs/` (so the store is inspectable with the tools an agent has,
and there is no database to corrupt).

* **Blob**: the bytes of a file, any bytes. (`blobs.rs` stores one file's UTF-8 source today; it generalises
  to bytes.) A file over a bound (default 16 MiB) is refused with a tag, not silently stored.
* **Tree**: a sorted list of `(path, mode, blob)`; a directory is not an object, the paths carry it. Modes are
  exactly three: file, executable file, symbolic link (the target is the blob). Nothing else is versioned,
  which is also why there are no submodules (section 9).
* **Change** (the commit; named *change* because it carries more than a snapshot): `tree`, `parents` (0, 1 or 2),
  `author`, `time`, and the part git has no field for, **`intent`**: `{prompt, model, session, issue?}`.
  Also `ops`, the typed operations the diff against the first parent produced for the `.cho` files in it
  (derived at record time, stored so a reader never recomputes them: an `OpId` list), and `attestations`, the
  ids of the gate results that let it exist. An unattributed change is allowed and says so, as lex-vcs does;
  an intent that is present is never rewritten.
* **Edit operation** (*designed*, not an object of its own: it is carried by a change and by `replay`): the
  replay-able form of a text edit, `{path, old, new}`. It applies to a tree only if `old` occurs **exactly once**
  in the file; zero occurrences refuses with the tag `anchor-not-found`, two or more with `anchor-ambiguous`. The
  recorder derives each operation from a display diff hunk by widening `old` with the fewest surrounding lines
  that make it unique in the base file. It is the analogue, for any text file, of a typed operation on a `.cho`
  declaration: what was *done*, which can be re-applied to a different base, not the text of a patch with line
  numbers. V1 records them for every touched non-`.cho` text file (`Change.edits`, derived and cached like
  `ops`) and offers `apply` of one list to a tree; using them to merge or to `replay` is V2. R6 (section 8)
  measured what they are worth as a merge: **not more than a line merge**, so they are proposed for `replay`
  and for the intent record, not as the merge algorithm.
* **Ref**: a branch or a tag, a file holding a change id. Moved by an atomic rename, only ever with
  `--expect <old id>`, so two agents racing on one branch cannot both win silently (compare-and-swap, section 5).

What is *derived and never authoritative*: the per-declaration index (`SigId`/`StageId`, today's `ids.txt`),
the operations, the rendered diff, blame. They can be recomputed from trees and are cached; a cache that
disagrees with the trees is deleted, not trusted.

**Always-valid head.** A branch ref moves only to a change whose tree passes the branch's *gate*. The built-in
gate is `cancho check` over every `.cho` file the change touches (the rule tag of the first failure is the
refusal). A repository may add commands to its gate (`scripts/gate.sh` for this one); a command's exit status
and the hash of its output are recorded as an attestation on the change, so "this head passed the gate at
this tree" is a fact in the store and not a claim in a CI log. `record --no-gate` exists and writes an
unattested change to a ref that is not protected; a protected ref refuses it. *(The gate cost is the open
question of section 8, R2: this repository's gate is 18 minutes.)*

## 4. The command surface *(designed)*

Agent-first means, for every command: `--output json` is the only output form (V1 has no text rendering: an agent reads JSON, and a second form is a second thing to keep in step); every
refusal carries a **rule tag** and exit code (the repository's rule), and the same refusal is the same tag on
every run; nothing is interactive, nothing opens an editor or a pager, nothing asks a question; every command
that changes state is **idempotent** (running it twice records once) and has `--dry-run`; every command that
moves a ref takes `--expect`. There is **no staging area**: a person stages to compose a commit by hand, an
agent knows the paths it changed, and `record <paths>` (or `record --all`) says them. (Git's index is its
largest source of state an agent can get wrong; omitting it is a decision, with the cost that a partial hunk
cannot be recorded. Hunk-level recording is not offered; a change is made of whole files.)

| group | commands | notes |
|---|---|---|
| start | `init`, `clone <url\|path>`, `import-git <dir>` | `import-git` reads a git repository's objects **in cancho** (loose objects and packs; zlib and delta decoding are the work), never by running `git`; it makes the whole history, one change per commit, with the commit message as the unattributed intent prompt |
| see | `status`, `diff [a [b]]`, `show <change>`, `log`, `blame <path\|decl>`, `cat <change> <path>`, `tree <change> [prefix]` (section 16) | `diff` is by declaration for a `.cho` file (added, removed, signature-changed, body-changed, renamed) and by lines for anything else, in one JSON document; `log` filters by `--intent`, `--session`, `--path`, `--decl`, `--issue`; `blame` names the change **and its intent** that last touched a line or a declaration |
| record | `record [paths] --intent-prompt .. --intent-model .. --intent-session ..` | runs the gate; refuses on failure with the tag; returns the change id. `--grant`, `--grant-add`, `--grant-delete` name the paths it may touch (section 18); `--usage-input`, `--usage-output`, `--usage-calls`, `--usage-cost` with `--usage-prices` record what it cost (section 19) |
| undo | `revert <change>`, `restore <paths> [--from <change>]`, `reset-ref <ref> --expect <id> --to <change>` | `revert` records a new change that undoes one; nothing rewrites history, there is no `rebase` (a replay is `replay`, below) |
| branch | `branch {list,create,delete}`, `switch <ref>`, `tag` | `switch` refuses over uncommitted changes unless `--keep` (carry) or `--discard` |
| combine | `merge <ref>`, `conflicts`, `resolve <path\|decl> --take {ours,theirs,base} \| --with <file>`, `merge --abort` | section 6 |
| replay | `replay <change> --onto <ref>` (built: section 12) | re-applies a change's **operations** (not its text) onto another base and gates the result; the agent's answer to cherry-pick and rebase; reports `exact` (same tree) or `moved` |
| share | `remote {add,list}`, `push`, `pull`, `fetch` | section 7 |
| bridge | `export-git <dir>`, `mirror <git-url>` | section 7; one-way, derived |
| keep | `verify` (re-hash everything, check the attestation chain), `gc`, `keys {new,sign}`, `attest`, `attestations` (section 11) | `verify` is the single command that says the store is sound |

Not offered, on purpose, and said so: staging area and `add -p`, interactive rebase, stash (a branch and
`switch --keep` do it), submodules, hooks (the gate is the hook), `reflog` (refs have an append-only
`refs/<name>.log` instead, one line per move, so a lost head is recoverable), worktrees (a second working copy
is a second `clone` of a local path: objects are immutable and hard-linked, the refs are copied; measured in section 21).

## 5. Concurrency and failure *(designed)*

Agents run in parallel on one machine, so this is not optional. (1) Objects are written to a temporary name,
fsynced, and renamed to their hash; a crash leaves garbage that `gc` removes and never a wrong object.
(2) A ref move is a rename under a lock file, with `--expect`; the loser gets the tag `ref-moved` and the
winner's id and can `merge` or `replay`. (3) The working copy has one lock (`.cancho/vcs/lock`), taken by
`switch`, `merge`, `restore` and `record`; a stale lock is reported with the pid and age, never broken
silently. (4) No command shells out: no `git`, no `diff`, no `patch`, no `tar` (the project rule). The text
diff and the three-way text merge are written in Rust in the crate, and the crash and race behaviour of (1) to (3) is
exercised by a test that kills the process at every write, as `tests/conformance/crash_*` do in `cancho-forge`.

## 6. Merge *(designed; the part with most risk)*

A merge works in three layers and reports in one structured document.

1. **Tree layer**: for each path, base/ours/theirs. Same on both sides, or changed on one side only, resolve
   without reading content. Added/deleted/renamed handling by path and by blob identity (a rename is a delete
   plus an add of the same blob; a rename with an edit is not detected in V2 and is a conflict with a tag
   `rename-edit`, said rather than guessed).
2. **`.cho` layer**: a file changed on both sides is merged **by declaration** (`vcs.md` section 4): a declaration
   changed on one side only takes that side; added on both with identical identity is one; changed on both is a
   conflict naming the declaration; order and layout are re-derived by the canonical printer, so a pure
   reformat conflicts with nothing. Then the merged tree goes through the gate, which is where the cancho
   difference lives: two edits that each check can together move a linear value twice, so a merge that is clean
   by declaration can fail the gate (`vcs.md` section 4 predicted this and has not measured the rate).
   A gate failure after a clean merge is reported as `merge-gate-failed` with the rule tag and **both** changes'
   intents, which is more than the agent would get from a conflict marker.
3. **Text layer** for every other file: a line-based three-way merge (diff3). *(R6, section 8, measured on the
   historical merges of both repositories: no `json` or `toml` file was edited on both sides of any merge, so
   there is nothing for a key-path layer to do on this data, and an anchored-operation merge conflicted at
   least as often as the line merge. Format-aware layers stay deferred to V2 and need a counter-example in
   a real history to be built at all.)* A conflict is **data, not markers
   written into the file**: `merge` leaves the working copy at "ours" for those paths and `conflicts` returns
   `{path, base, ours, theirs, hunks:[{base_lines, ours_lines, theirs_lines}]}`; `resolve --with <file>` or
   `--take` settles one. (An agent that edits a file full of `<<<<<<<` markers has to parse them; one that
   is given three versions does not.)

`merge` records a change with two parents only when every path is settled and the gate passes; otherwise it
records nothing and says what is open. `merge --abort` is exact because nothing was recorded.

## 7. Remotes and the GitHub bridge *(designed)*

Our PRs, CI and merges are on GitHub, which speaks git only. So the system has two relations to git:

* **Out**: `export-git` renders every change as a git commit (tree exact, message = intent prompt, trailers
  `Cancho-Change`, `Cancho-Intent`, `Cancho-Session`), and `mirror` pushes it. Derived and one-way, as lex-vcs's
  mirror; git SHAs are a function of the changes, so they are stable (author and time are stored, which the
  lex-vcs mirror's SHAs were not). This is how a pull request still exists.
* **In**: `import-git` (above) for a repository's history, and `pull --from-git <url>` to take what a person
  pushed to GitHub as new changes (unattributed intent, the commit message as prompt). The round trip
  `import-git` then `export-git` must reproduce every original commit SHA; that equality is the V1 acceptance test.

Between cancho stores: a **path** remote (a directory, objects copied by content address, refs by
compare-and-swap) in V3, and an **HTTP** remote in V4 (the shape `docs/vcs-publish.md` section 5 left open: a thin
gateway, objects by id, `push` is "here are the objects the other side lacks, then move the ref with
`--expect`"). Nothing about transport needs git. TLS and HTTP are packages cancho already has in `.cho`; the
Rust CLI uses the crate's own client or the packages, decided in V4 on what is measured then.

Where signatures matter (a branch that only accepts signed changes) the existing Ed25519 attestation chain
signs the change id; `verify` checks it.

## 8. What `cancho-forge` gets, and the open questions

Forge's uses of git today *(read)*: `repo.change` takes a checkout and a base and returns a patch;
`repo.publish` makes a commit on a branch; `repo.authority` runs `git show` and `git -C` on a published
commit; `compiler_rev` and company steps pin a 40-hex commit; the operator file names a git checkout. With
this CLI a `repo` row gains `vcs: "cancho"`, and the pins become change ids; the patch a builder returns
becomes a `Change` proposed against a base (its tree, not a text patch), the publish a ref move, and the
review step reads the change's ops and intent rather than a text diff. None of that is built, and it should not
start before V2: a worker that shells out to `git` today is not wrong, it is the next thing to replace.

Open questions, each with the measurement that closes it:

* **R1: can the history be imported exactly?** Import `cancho-forge`'s 194 commits (59 of them merges; the first
  draft said 193, which was the count before the latest commit), export them, compare every SHA. Closes V1.
  **Measured 2026-11-05, V1 as built (`scripts/vcs_r1.sh`, release build, macOS arm64): passed, no mismatch.**
  `cancho-forge`: 228 commits reachable from any branch or remote-tracking ref (194 from `HEAD`, 59 merges there),
  all 228 re-exported with their original SHA; `cancho`: 1,338 commits (545 from `HEAD`, 22 merges there; of those 545, 494
  carry a PGP and 16 an SSH signature), all 1,338 identical. The export passes `git fsck --strict`, `git rev-list --all`
  gives the same set in both, and every branch and remote-tracking ref points at the same SHA (the
  `refs/remotes/*/HEAD` symbolic refs are not imported). The two repositories are read from loose objects and
  18 (`cancho`) and 1 (`cancho-forge`) pack files with delta chains; nothing was run but `cancho`. What had to be
  true for it: the change keeps the commit's header lines and message byte for byte (signatures, encoding
  headers) and parents in order. Not met by these two but not tested either: submodules and unusual modes
  (`160000`, `100664`) are refused with `submodule-unsupported` / `mode-unsupported`; a path with a newline or
  non-UTF-8 name is refused `path-unsupported`; neither occurs in either history. Time: import 9 s and 94 s,
  export 1 s and 9 s (each object fsynced).
* **R4: is a content-addressed store larger than git's?** *(measured with the same runs; apparent bytes of the
  object files.)* **Yes: `cancho-forge` 30.9 MiB against git's 6.1 MiB (5.1x), `cancho` 826.9 MiB against 60.4
  MiB (13.7x).** The store has no compression and no deltas; `cancho` versions generated JSON fixtures many
  times. The bound in the question ("more than a few times") is exceeded, so compression and packs move from
  "V5 if R4 says" to a planned slice; V1 stays uncompressed.
* **R6: what do the non-`.cho` files look like, and which merge strategy would conflict on them?** *(measured
  2026-11-05 with `scripts/vcs_r6.py`, which runs `git` to read the two repositories; the product never does.)*
  File touches by type over every non-merge commit of `HEAD`: `cancho-forge`, 135 commits, 1,091 touches, of
  which `.cho` 499, `md` 257, `sh` 187, `cancho.toml` 49, `py` 32, `txt` 22, `json` 8, other 37. `cancho`, 523
  commits, 16,018 touches, of which `json` 4,721 (generated fixtures, 46 commits), `rs` 2,480, `ls` 2,421,
  extensionless 1,949, `md` 1,678, `.cho` 1,666, `py` 391, `txt` 255. So the part that is not `.cho` is most of
  the touches in `cancho` (90%) and half in `cancho-forge` (54%), and it is dominated by Markdown, shell and
  Rust, not by structured data. Merges: for each two-parent merge, the non-`.cho` files changed on both sides
  since the merge base. `cancho-forge`: 59 merges, 6 such files (2 `md`, 4 `sh`), a line three-way merge
  conflicts on 4, anchored operations on 3. `cancho`: 22 merges, 64 such files (43 `rs`, 21 `md`), line
  conflicts on 1, anchored operations on 3 (2 `rs`, 1 `md`). **No `json` or `toml` file was edited on both
  sides of any merge in either history**, so a key-path merge would have had no case to decide.
  Conclusions: (a) double-edited non-`.cho` files are rare (70 in 81 merges), (b) the line merge is already
  rarely wrong on them (5 of 70), (c) anchored operations are **not** a better merge (6 of 70: a short
  anchor is often ambiguous in a repetitive `sh` or `rs` file, which is the tag `anchor-ambiguous` doing its
  job), (d) format-aware layers have no evidence behind them. Anchored operations stay as the form `replay`
  re-applies, which a line merge cannot be. The merge-versus-real-result comparison (does a clean strategy
  reproduce the file the human merge produced?) was not done.
* **R2: what does the gate cost per record?** This repository's gate is 18 minutes on CI; a gate that runs on every `record`
  makes the agent loop unusable. Proposed: the built-in gate is the check of touched `.cho` files (seconds),
  heavier commands are attested **asynchronously** and a protected ref requires them at `merge`/`push`, not at `record`.
  Measure the check time of a typical change in `cancho-forge`. *Not measured.* *Partly measured in V1:* the built-in gate
  as first written (each touched `.cho` file checked as a program of its own) refused 30 of the first 60 files
  of `cancho-forge` with `unknown-name`, because they import sibling modules: a false refusal rate of 50%. The
  gate as built follows imports to the modules the tree declares and adds `std` when imported; of all 182 `.cho`
  files of `cancho-forge`, touched by a comment, 168 pass and 14 are still refused `unknown-name` because they
  import packages that `cancho.toml` installs (`http_client`, `tls`, `http.server`) and are not in the tree.
  Those need project-dependency resolution (V2) or `--no-gate`. *Corrected 2026-11-24:* "follows imports" was true of the Rust command and not of the command in cancho that replaced it: that one followed the imports of a file that declares a module and **not of a file that declares none** (a test file, a program's `main`), so it checked such a file alone and refused it `unknown-name` for any import, of `std` or of the tree, although `cancho check` accepts it. No test had a file without a module (the goldens of `tests/commands/vcs_repo.sh` all declare one). Found by cancho-forge publishing a model's change with a test file; fixed (`identity.modules` lists the root module's imports for the gate), with three cases in that script. The cost: `record --dry-run` of one forge file
  is 0.06 s wall (release). The heavier-gate and asynchronous-attestation parts of R2 are not built or measured.
* **R3: how often does a clean declaration merge fail the gate?** Take the 59 merge commits of `cancho-forge`
  (the PR merges) and replay each as a declaration merge; count conflicts and
  gate failures, against what a text merge did. *Not measured; this is the claim of `vcs.md` section 4 and it decides
  whether layer 2 of section 6 earns its complexity.*
* **R4: is a content-addressed store larger than git's?** No delta compression is planned in V1 (loose, zlib-free
  objects). Measure the repository sizes. If it is more than a few times git's, packs become V5, not never.
* **R5: how much of `.cho` must the structural diff cover?** `vcs.md` section 4 sizes `compute_diff`+`diff_to_ops`+
  `body_merge` at about 1,500 lines for lex-lang and says cancho's differ in shape. V1 needs only a
  declaration-level diff (what `vcs sync` already does: it knows added, removed, signature-changed, body-changed
  per declaration); the body-level diff is for merge and `replay` and is V2.

## 9. Slices, and what measures each

| slice | content | measured by |
|---|---|---|
| **V1: a local repository** | objects, trees, changes (with recorded anchored edit operations, section 3), refs; `init`, `status`, `diff`, `record` with intent and the built-in gate, `log`, `show`, `blame`, `branch`, `switch`, `revert`, `restore`, `verify`; `import-git` and `export-git` | R1 (SHA-exact round trip on two real repositories); a crash test at every write; two agents racing one ref (`ref-moved`, nobody loses an object); every command's JSON pinned by a test; `cancho` and `cancho-forge` histories open with `log` and `blame` |
| **V2: merge and replay** | the three layers, `conflicts`, `resolve`, `merge --abort`, `replay`; the body-level `.cho` diff | R3 (historical merges), R5; a merge of two branches that git merges clean produces the same tree, except where the declaration merge is finer, and the exceptions are listed |
| **V3: path remotes** | `clone`, `fetch`, `pull`, `push`, `--expect` | two stores, interleaved pushes, an interrupted push leaves both sound (`verify` on each) |
| **V4: HTTP remote and the GitHub bridge** | the gateway, `mirror`, `pull --from-git` | a pull request opened from a mirrored branch; a change pushed to GitHub by a person arrives as a change |
| **V5: forge** | `vcs: "cancho"` rows, workers and pins, packs if R4 says | `cancho-forge` conformance scripts run unchanged against a cancho-VCS repo; one real pilot step end to end |

Each slice ends only when the gate in `CONTRIBUTING.md` passes, no file is over 2,000 lines (the crate is split
by concern: `object`, `tree`, `change`, `refs`, `diff_text`, `diff_cho`, `merge`, `remote`, `bridge`), and every
refusal in the table of tags below has a test that reaches it.

Refusal tags built in V1, each reached by `crates/cancho/tests/vcs_repo.rs`: `not-a-repository`,
`path-escapes`, `file-too-large`, `gate-failed`, `ref-moved`, `ref-protected`, `dirty-working-copy`, `lock-held`,
`object-corrupt`, `object-missing`, `anchor-not-found`, `anchor-ambiguous`, `nothing-selected`, `bad-ref-name`,
`bad-revision`, `revert-conflict`, `revert-unsupported`, `git-unreadable`; also built, with a test of the
library only or none yet: `bad-argument`, `path-unsupported`, `tree-invalid`, `binary-file`, `path-not-found`,
`decl-not-found`, `submodule-unsupported`, `mode-unsupported`. An I/O failure is `io-error` and exits 3, not 1.
Not yet built (V2 onward): `conflicts-open`, `merge-gate-failed`, `rename-edit`,
`intent-missing`, `remote-unreachable`, `remote-diverged` (`chain-broken` and `unsigned-change` are built: section 11). The first list was *(designed)*: `not-a-repository`, `path-escapes`,
`file-too-large`, `gate-failed`, `ref-moved`, `ref-protected`, `dirty-working-copy`, `lock-held`, `conflicts-open`,
`merge-gate-failed`, `rename-edit`, `object-corrupt`, `chain-broken`, `unsigned-change`, `intent-missing`
(only on a ref that requires it), `remote-unreachable`, `remote-diverged`.

## 10. What this does not do

* It does not replace GitHub: pull requests, CI and reviews stay there, fed by `mirror`.
* It does not version a file's meaning across languages: only `.cho` is read structurally; a `.py` or `.sh`
  file is bytes and lines.
* It does not offer history rewriting. A mistake is a `revert` or a `reset-ref` (logged), not a lost change.
* It does not run on its own authority: like every cancho program it is checked for the effects it uses, and
  the CLI performs file and (V3 onward) network effects only, never starts another program. *Corrected 2026-12-08:* `gate run` (section 24) starts the program a branch's gate declares, under the `Exec` the command line already held; it is the only command that does, and the one place the CLI's report shows `exec`.
* V1 is built; R1 did not show its scope to be wrong. Not built, said plainly: `merge`, `conflicts`, `resolve`,
  `tag`, `reset-ref`, `gc`, remotes, `clone` (`keys`, signatures and attestation chains are built: section 11; `replay`: section 12),
  `.cho` body-level diff, hunk-level recording, format-aware merge layers, compression. `switch` and `restore`
  work on whole files; `blame` follows first parents only; the histogram diff falls back to one replacement
  when no line occurs 64 times or fewer. `.canchoignore` supports names, `dir/`, `*suffix` and path prefixes
  only. Edit operations are derived at `record` and not for imported changes. A kill leaves a lock that
  `verify` reports and `unlock` removes (a pid-liveness check needs `unsafe` or another program).

## 11. Attestations and keys *(built, #817)*

Section 3 said a change carries `attestations`, "the ids of the gate results that let it exist", and section 4 listed
`verify` ("check the attestation chain") and `keys {new,sign}`. What `record` writes into a change *(read, 0.1.0)* is one
string, `gate:cancho-check:ok:N`: that the built-in gate ran over N files, with no compiler, no output, no time and nobody's
name on it. That string stays as it is (a change's bytes, and so its id, do not move). What this section adds is beside the
change, not in it.

**The record.** An attestation is an object of its own kind (`objects/attestation/`), one line of JSON in a fixed order,
which is what is hashed and what is signed:

```
{"change":C,"gate":S,"command":S,"status":N,"output":H,"compiler":S,"time":N,"previous":P[,"key":K,"signature":G]}
```

`change` is the change it speaks of; `gate` a name (`check`, `tests`, `authority`, `sign`, any word of letters, digits, `-`
and `_`); `command` the command line with its arguments; `status` its exit status; `output` the blob id of what it wrote;
`compiler` the version and commit of the `cancho` that wrote the record; `previous` the attestation of the same change
that came before (empty for the first). `key` is an Ed25519 public key and `signature` its signature (`std.ed25519`), as
lowercase hexadecimal digits, over the bytes of the record up to and including the key, closed with `}`. A record is read
back only if it is byte for byte what the writer writes: nothing may follow `previous` but the key, and nothing the key but
the signature, so there is no part of a signed record the signature does not cover.

**Why the change is not rewritten.** The attestation names the change, so it cannot be part of what the change's id is
made of; and the gates that matter most run after the change exists (R2: this repository's gate is 18 minutes). So the
attestations of a change are a **chain** beside it: the ref `refs/attest/CHANGE` holds the last one, each names the one
before, and the ref moves by compare-and-swap with its log, as every ref does (two writers attesting the same change: one
is retried on the other's link; read from the code, not exercised by a test). A chain per change, not one log for the repository, so that two stores
that hold the same change can exchange its attestations without one order to agree on (remotes are V3; not built).

**Commands.** `attest [REV]` runs the built-in gate again on the change (the `.cho` files it changed against its first
parent, checked in its tree) and records it; a tree that does not check is `gate-failed` and nothing is recorded.
`attest [REV] --gate NAME --status N [--command TEXT] [--output-file FILE]` records what another gate said: **the command
runs no program** (section 10), so the status and the output are what the caller gives it, and the record is the caller's
claim; the output file is stored as a blob, so `output` names bytes the store has. A status that is not 0 is recorded as it
is: that a gate failed is also a fact about a change. `attestations [REV]` lists the chain, the last first, each with its
key and whether the key is trusted. `--key NAME` on `attest`, `record` and `revert` signs; `keys sign [REV] --key NAME`
adds a `sign` record, the key's holder vouching for the change with no gate.

**Keys.** `keys new NAME` writes `.cancho/vcs/keys/NAME.key` (the 32-byte seed as 64 digits, mode 0600; from
`/dev/urandom`, or from `--seed-file`) and adds the public key to `keys/trusted`; `keys trust KEY` adds another's;
`keys require BRANCH` adds the branch to `keys/required`; `keys list` shows both lists.

**A branch that asks for a signature.** `record` and `revert` on a branch of `keys/required` are refused `unsigned-change`
without `--key` (a dry run too). With one, the signed attestation of the built-in gate is stored after the change and
**before** the branch moves, so a required branch is never at a change the store has no signature for; a kill between the
two leaves an attestation of a change no ref names, which is garbage and not a wrong head.

**`verify`.** Every chain is walked from its ref: each link must be in the store, hash to its name, be a record, be of the
chain's change, and, when signed, carry a signature that is its key's. The first link that fails is named with the tag
`chain-broken`. Every branch of `keys/required` must be at a change with a signature by a key of `keys/trusted` in a
sound chain, or the problem is `unsigned-change`. `objects.attestation` counts the links read (left out when there are
none, so the document of a store with no attestation is what it was).

**What this is worth, and what it is not.**

* The keys and the two lists are files of the store, not of the tree. Whoever can write `.cancho/vcs` can add a key to
  `trusted` or take a branch out of `required`. So `required` protects against an agent that forgets, and a signature
  proves who holds a key **to a reader who brings their own `trusted` list**; it does not protect a store from someone
  with write access to it. A policy in the tree, itself signed, is the stronger form and is not built.
* A chain that lost its **last** links cannot be told from one that never had them: nothing outside the chain says how
  long it was. The ref's log (`refs/attest/CHANGE.log`) has a line per move and is not checked. A transparency log or a
  witness was not asked for.
* An attestation of a gate this command did not run is a claim. It says what the signer says ran; a reader who needs more
  runs the gate.
* The authority report is recorded as any other gate (`--gate authority --output-file report.txt`); two changes whose
  reports differ have records whose `output` differs, and nothing here reads the two and says *widened*. Not built.
* `branch create` and `switch --create` do not ask for a signature: a required branch can be made at an unsigned change,
  and `verify` then says so.
* `show` and `log` do not print the chain; `attestations` does. `import-git` makes none.

**Measured** *(2026-11-23, macOS arm64, the store of `tests/commands/vcs_attest.sh`)*: a signed record is about 600 bytes;
`attest --key`, `attestations` and `verify` of a store with five attestations each take under 20 ms wall. The public key
`keys new` prints for the secret key of RFC 8032 section 7.1 test 1 is the one the RFC gives (the test checks it), and a
record edited after signing, re-hashed and put in the chain is refused (`the signature is not its key's`).

Refusal tags built here, each reached by `tests/commands/vcs_attest.sh`: `chain-broken` (a record that does not hash to
its name, a signature that is not its key's, a link that is missing, a link of another change), `unsigned-change`,
`key-not-found`, `key-exists`; and `gate-failed`, `bad-argument`, `bad-ref-name`, `bad-revision` from these commands.

## 12. Replay *(built, #818)*

Section 4 designed `replay <change> --onto <ref>`: the agent's answer to cherry-pick and rebase, applying a change's
**operations** and not its text. Several agents start from one base; one lands; the others are on a stale base. This is
the one-writer step of the merge of section 6 (#520), built before it.

**What a change's operations are** *(read)*. For a text file that is not `.cho`, the anchored edits it recorded
(`edits`: `{path, old, new}`, section 3). For a `.cho` file, the declarations it recorded as added, removed or changed
(`decls`: `{path, name, kind}`); the record names the declaration and holds no text, so the text of a declaration is
read from the trees: the change's own, and its parent's.

**The command.** `replay CHANGE --onto BRANCH [--expect REV] [--author A] [--time T] [--key NAME] [--no-gate] [--dry-run]`.
The change must have exactly one parent (`replay-unsupported` otherwise). With P the parent's tree, X the change's and O
the branch's, each path that differs between P and X is taken in the order of its bytes:

| the branch's path | what happens |
|---|---|
| is what P had (or absent in both) | it becomes what X has: added, removed, changed, its mode |
| is what X has | nothing |
| a `.cho` file in all three | each recorded declaration is put into O's text when O's declaration is byte for byte what P's was (or absent in both), skipped when it is already what X's is, and is `replay-conflict` otherwise. A changed declaration replaces the old one where it is; an added one goes to the end of the file after an empty line; a removed one goes with the newline after it |
| another text file in all three | the recorded edits of the path, in order, each where its `old` occurs exactly once: `anchor-not-found`, `anchor-ambiguous` |
| anything else (added or removed on one side and changed on the other, a link, bytes that are not text, a file with no recorded operation) | `replay-conflict` |

The new tree then goes through the path of `record`: the gate (`gate-failed`), the declarations and edits of the new
move, the store, and the branch moved by compare-and-swap from where it was read (`ref-moved`; `--expect` as for
`record`). The new change has **one parent, the branch's head**, the **intent and the author of the change replayed**
(`--author` replaces the author), and a new member, `"origin": CHANGE`, which `show` prints. The issue asked that "its
parents say where it came from"; a second parent would make the replayed change's own history an ancestor of the branch,
which a replay is exactly not, so where it came from is said by `origin` and the parents say only where it is.

The answer says `result`: `exact` when the new tree is X (the branch was at P), else `moved`; and `unchanged` when the
branch already had everything (nothing is recorded, so a replay run twice records once).

**The working copy.** When `BRANCH` is the branch HEAD is on, the working copy must be clean (`dirty-working-copy`) and
is brought to the new tree. Otherwise it is not read or written: an agent replays onto `main` from its own branch
without leaving it.

**A conflict is a document, not a marker.** `replay-conflict`, `anchor-not-found` and `anchor-ambiguous` answer
`{"path", "declaration", "base", "change", "onto", "intent", "message", "tag"}`: for a declaration, `base` is its text
in P, `change` in X and `onto` on the branch (null where it is not there); for an edit, `base` is the text it looks for
and `change` what it puts there. `intent` is the whole intent of the change. Nothing is written to any file.

**Deterministic.** Nothing reads the time of day or the order of a directory: the same change on the same branch head
with the same `--time` is the same change id (the test copies a repository and replays in both).

**Measured** *(2026-11-23, macOS arm64, the two-file repository of `tests/commands/vcs_replay.sh`)*: a replay of one
declaration into a file the branch changed too, with the gate, is under 10 ms wall. Not measured: a real repository, and
how often a replay of a real stale change ends clean, in a conflict, or refused by the gate (R3 asks the same of merges).

**What it does not do.**

* **What a change did outside its declarations is not carried** when the branch changed the same `.cho` file: an
  `import` it added, a comment between declarations, the order of the declarations. The gate then usually refuses the
  result (a missing import is `unknown-name`); a comment is silently not there. A comment directly above a declaration
  stays as the branch has it, since a declaration starts at its `pub`, `fn` or `type`.
* Only `fn` and `type` declarations are operations (what a change records); a `static` or a foreign function changed
  in a file the branch also changed is not carried, with the same consequence.
* Declarations are compared as bytes, so a branch that only reformatted a declaration conflicts.
* An imported change (`import-git`) has no recorded operations; it replays only onto a branch that did not touch its
  files.
* A change with two parents, or none, is not replayed. A range of changes is one `replay` each, in order.
* `--dry-run` moves no ref and writes no change, **but stores the blobs of the files it rewrote** (objects no change
  names), because the gate reads a tree from the store. `gc` is not built.
* One change is replayed onto one branch; `replay` does not open the conflict for `resolve` (section 6, not built).

Refusal tags built here, each reached by `tests/commands/vcs_replay.sh`: `replay-conflict`, `replay-unsupported`; and
`anchor-not-found`, `anchor-ambiguous`, `gate-failed`, `dirty-working-copy`, `ref-moved`, `bad-revision`,
`bad-argument` from this command.

## 16. Reading a file or a tree at a change *(built, #892)*

`cat REV PATH` writes the bytes of the file PATH in the tree of REV, and `tree REV [PREFIX]` lists the tree of REV as JSON, both
without a working copy. They are the agent's answer to "the file at the base" that Forge asked git for (`git show REV:path`).
The reading is `compiler/vcsread.cho`; its command line is `compiler/clivcsread.cho`.

Choices, each in the code's header:

* **PATH is relative to the root of the repository**, as a path of the tree, not to the current directory. `vcsobj.check_path`
  decides what it may be: an absolute path is `path-escapes`, a path that is not a path of a tree is `path-unsupported`.
* **`cat` writes the bytes as they are**, with no document, so a file's content is never parsed or escaped. Every other
  outcome is a JSON refusal, exit 1.
* **`tree` is a document**, `{"command": "tree", "ok": true, "entries": [{"mode", "blob", "path"}, ...]}`, the entries in path
  order as the tree holds them. `PREFIX` lists the entries at it and below it (`src` does not match `src.cho`); a trailing `/`
  is dropped; a prefix that names nothing lists nothing, and is not an error.
* **A directory is not a file**: `cat` of one is `path-not-found`, with the path and the revision in the message.
* **Revisions** are named as every command names them (`vcsrepo.resolve`): `bad-revision` for one that names nothing.
* The tree of a change is read with `vcsrepo.change_trees`, which also reads the first parent's tree and discards it. The
  cost is one extra tree read per call; it is not measured, and it is the first thing to remove if a listing of a large
  repository is slow.

Refusal tags added here, each reached by `tests/commands/vcs_read.sh` (run by the gate's `tests` stage): `path-not-found`, `path-escapes`, `path-unsupported`,
`bad-revision`, `bad-argument`.

## 17. What a refusal carries (#906)

Every refusal is `{"command", "ok": false, "refused": {"message", "tag", ...}}`, exit 1 (exit 3 for an io failure). A refusal
says what to do in its **data**, not only in its message. This section lists each tag, the fields it carries beyond
`message` and `tag`, and the next step an agent takes. A field marked **open** is a known gap, not yet built.

Built in this section's slice, each reached by `tests/commands/vcs_replay.sh` (its transcript shows the documents):

| tag | command | fields | next step |
|---|---|---|---|
| `ref-moved` | `replay` | `current` (the id the branch is at, or null), `expected` (the `--expect` id), `ref` (the branch) | re-read the branch, then replay with `--expect current` |
| `dirty-working-copy` | `replay` | `paths` (the changed files) | record or restore those paths, then replay |

The others, as the store and the commands produce them (`compiler/clivcsout.cho` and the modules named in each row):

| tag | fields today | next step | open gap |
|---|---|---|---|
| `path-not-granted` (`record`, section 18) | `action` (`add`, `change` or `delete`), `path` (the first path the grant does not allow) | record within the grant, or ask whoever gave it for a wider one | none |
| `ref-moved` (branch, switch) | `current`, `expected` (absent for switch), `ref` | as above | none |
| `ref-moved` (record, revert) | `current` (the change the ref is at, or null), `expected` (the `--expect` change; else the change HEAD was on; or `absent`), `ref` (`heads/NAME`, or `HEAD` when detached) | re-read the ref and retry | none |
| `dirty-working-copy` (switch, revert) | `paths` | record or restore, or switch with `--keep` or `--discard` | none |
| `revert-conflict` | `paths` | resolve the listed paths, then retry | none |
| `replay-conflict`, `anchor-not-found`, `anchor-ambiguous` (replay) | `base`, `change`, `declaration`, `intent`, `onto`, `path` | rebase or merge by hand, then replay | none |
| `anchor-not-found`, `anchor-ambiguous` (apply) | `path` (the file, relative to the repository), and `matches` for `anchor-ambiguous` (the occurrences, not overlapping) | re-read the file and add context to the anchor | none |
| `gate-failed` (record, revert) | `path`, `rule`, `diagnostics` | fix the file, then record again | none |
| `gate-failed` (replay, attest) | `path`, `rule`, `diagnostics` (as for record) | fix the file, then replay or attest again | none |
| `decl-not-found` (blame) | `declarations` | pick a listed declaration key | none |
| `lock-held` | `age_seconds`, `lock`, `pid` (each null when unknown) | `unlock` if the process is gone, else wait | none |
| `object-corrupt`, `object-missing` | `objects`, `problems` (verify); `object` (the id, which is the object that is missing: the change, its tree, its parent's tree or a blob) for `object-missing` on `show` (also `--patch`), `log`, `tree`, `cat`, `status`, `diff`, `blame` (also `--decl`), `replay` and `restore` (measured by `tests/commands/vcs_read.sh`) | run `verify` | none. The refusal writes `object` only when the id reached it. |
| `chain-broken` | `problems` (verify only); `link` (the broken attestation's id) for `attestations` when the problem is a link (measured by `tests/commands/vcs_attest.sh`) | run `verify`, re-attest the link | none: a problem that is not an attestation (the ref of the change does not hold an id) has no link to name, so `link` is absent by design, and `verify` names its `problems` as before. |
| `file-too-large` (record, status, diff) | `path`, `size` (bytes), `limit` (bytes) (measured by `tests/commands/vcs_cycle.sh`) | use a smaller file, or exclude it with `.canchoignore` | none |
| `path-unsupported` (scans: a link whose target is not UTF-8, or a name `check_path` refuses) | `path` (the file, relative to the repository), on `status`, `record` and `diff` (measured by `tests/commands/vcs_read.sh` for the link case) | use a path inside the root, rename, or exclude the file | none |
| `path-escapes` (scans) | not reached by any scan on disk, so it has no refusal to carry data. `skips` drops `.cancho` and `.git` before `check_path` runs, and a directory listing has no `.`, `..` or empty name, which are the only names `check_path` refuses with 1 (measured by `tests/commands/vcs_read.sh`: a file named `.git` is no refusal) | none | none |

| `path-not-found` (cat, blame), `binary-file` (blame) | `path` (the path given, relative to the repository), on `cat` (measured by `tests/commands/vcs_read.sh`) and on `blame` (measured by the goldens `refuse_blame_*` in `tests/commands/vcs_repo.sh`) | check the path with `tree`, or use `cat` | none |
| `bad-ref-name` (switch, init, branch, keys) | `name` (the name given) | choose a valid name | none |
| `bad-id` | not reached by any command: a name that is not an id is `bad-revision`, and a store that holds a mismatched object is `object-corrupt` (measured by `tests/commands/vcs_read.sh`) | none | the tag stays in the table of the store (`vcsstore.tag` 17) for a future caller that takes an id directly |
| `key-not-found`, `key-exists` | `key` (the name given) | `keys new NAME`, or choose another name | none |
| `unsigned-change` (record, revert, replay) | `ref` (the branch that asks for a signature; no key is named, because none was given) | sign with `--key NAME` | none |
| `io-error` | `errno` (the OS's number, when the command knows it) on `restore` and the other commands answered from the store's status 10; `errno` and `path` on `apply` (its edits file, or a file an edit names) and on `attest` (its `--output-file`). Measured by `tests/commands/vcs_repo.sh` and `tests/commands/vcs_attest.sh` | read `errno`, check the path, the disk and permissions; exit 3 | none for those. No data: `apply` on a file that is not valid UTF-8 (no errno; the path is in the message), and `vcs merge`'s write failure (#988) |
| `bad-revision`, `bad-argument`, `not-a-repository`, `nothing-selected`, `nothing-to-record`, `revert-unsupported`, `replay-unsupported`, `ref-protected`, `git-unreadable`, `tree-invalid`, `submodule-unsupported`, `mode-unsupported`, `import-git`/`export-git` (command names, not tags) | none, or `candidates` for `bad-revision` | as the message says | none (the message names the one input at fault) |

Tags in the docs that the code does not produce (`rename-edit`, `intent-missing`, `remote-unreachable`,
`remote-diverged`) and `expect-mismatch` (the code's tag is `ref-moved`) are not refusals of the built commands; they are
kept for the commands not yet built. **Correction (step 3 of #520):** `conflicts-open` is now produced by `vcs merge`
(its conflict document, exit 1, with a `conflicts` array), and a merge's gate refusal is `gate-failed`, not
`merge-gate-failed`, which no command produces. `vcs merge` also refuses `merge-unsupported` (an input its merge does not
take: a file that is not a program, an import that is not of the standard library, an extern, a header line that differs, or two files of one directory that declare one
name) with `path`. **Correction (#986):** an `import std.NAME;` is not refused: imports of the standard library are merged as a set and the gate checks with the library (`docs/vcs-merge.md` §6, step 7); the row said every import was refused. **Correction (step 6 of #520):** a directory of several files is merged, not refused; its document says `files`, and, as the single-file merge, `decls` (the records of the merge, `moved` among them). **Correction (increment 4):** the values it compares are the whole program's, so a move of a callee and an edit of its caller in another file merge (`docs/vcs-merge.md` §6, F6); a directory that does not check as a whole is refused `merge-unsupported`.

The rows other than the built ones were read from the producers in `compiler/vcs*.cho` and `compiler/clivcs*.cho`, not measured one by one; a row becomes measured when a test reaches its refusal.

The built rows are measured: `tests/commands/vcs_replay.sh` prints their documents, so its transcript is the reading.
The `key` field of `key-not-found` and `key-exists`, and the `ref` field of `unsigned-change` (record), are measured by `tests/commands/vcs_attest.sh`. The `name` field of `bad-ref-name` is measured by `tests/commands/vcs_cycle.sh` (`branch create`) and `tests/commands/vcs_attest.sh` (`keys require`). The replay and attest `gate-failed` rows are measured by `tests/commands/vcs_replay.sh` and `tests/commands/vcs_attest.sh` (they read `path` and `rule`). The record and revert `ref-moved` rows are measured by `tests/commands/vcs_cycle.sh` (a stale `--expect`) and by the goldens `record_expect_wrong.json` and `revert_expect_wrong.json` in `tests/commands/vcs_repo.sh`. The apply anchor rows are measured by `tests/commands/vcs_cycle.sh` (the `anchor-ambiguous` case checks `path` and `matches`). They also add `path` (and `matches`) to the golden documents of `apply` in `tests/vcs_fixtures/golden/`, which were recorded from the Rust command; the Rust command did not write these fields, so this is a known difference from it.
The open rows are the rest of #906.

**The last rows of #906 (design, recorded before its code).** `io-error` carries `errno` (a number, the OS's, when the
command knows it; absent when it does not) and `path` (the file, when the failure is of one file the command names):
`clivcsout.io_refused`. It is used where the errno is in hand and was dropped: the store's status 10 in
`clivcsout.answered` (`errno` alone: the store does not say which file), `apply` that cannot read its edits file or a
file an edit names (`errno` and `path`), and `attest` that cannot read its file (`errno` and `path`). The message and
the exit status (3) stay. `vcs merge`'s write failure keeps its bare refusal: `filewrite.store` returns the errno, but
no test reaches that failure, so it is left for #988. The `chain-broken` row is not open: a problem that is not an
attestation has no link to name, by design, and `verify` lists it in `problems`. To measure: `tests/commands/vcs_repo.sh`
reads `errno` and `path` on the `apply` refusals and `errno` on the `restore` one. **Built and measured:** `restore` where a file became a directory carries `errno` (20 on Linux; the test asks only that it is there, since the number is the OS's); `apply` carries `errno` 2 and `path` for an edits file and for an edited file that are not there; `attest` carries `errno` 2 and `path` for an output file that is not there. No row of this section is open.

## 18. Path grants, enforced by `record` (#894) *(built)*

`docs/vcs-agent-first.md` P6: an agent records on a grant, and the store enforces it, not each tool. Today the only
enforcement is `cancho-code`'s own (`src/change.cho`, `path_tag_in`, read 2026-12-07): a path a builder writes must be
a `.cho` file under `tests/` or in the repository's sources, else `path-outside`. Any other tool that records would
have to write that check again.

**The grant.** `record` takes three options, each any number of times, each with a pattern:

| option | what it allows |
|---|---|
| `--grant PATTERN` | changing a file that HEAD has (its content or its mode) |
| `--grant-add PATTERN` | adding a file HEAD does not have |
| `--grant-delete PATTERN` | deleting a file HEAD has |

The three are separate: `--grant-add` does not allow a change. A pattern is a path relative to the repository's root
with at most one `*`, which stands for any run of bytes, `/` included. So `src/main.cho` is one file, `src/*` a
directory and all under it, `src/*.cho` its `.cho` files at any depth. A pattern that is empty, starts with `/`, has two
`*`, or has a `..` component is refused `bad-argument`. `cancho-code`'s rule for a repository whose sources are `src`
is `--grant 'src/*.cho' --grant-add 'src/*.cho' --grant 'tests/*.cho' --grant-add 'tests/*.cho'`; "a builder may only
write existing `src/` files or `tests/`" is the same without the second option.

**The check.** With at least one of the three options, `record` compares every path its change touches (the selected
paths that differ from HEAD) with the grant, before the gate runs: an added path needs a `--grant-add` pattern that
matches it, a changed one a `--grant`, a deleted one a `--grant-delete`. The first path, in the tree's order, that has
none refuses the whole record with **`path-not-granted`**, which carries `path` and `action` (`add`, `change` or
`delete`); nothing is stored. `--dry-run` checks the same way, so an agent can ask before it records. Without any of
the options nothing is checked, as before.

**The grant is part of the intent.** A change recorded under a grant stores it:
`"intent": {..., "grant": {"change": [..], "add": [..], "delete": [..]}}`, the patterns as given, in the order given.
`show` prints it. A grant therefore needs an intent: the options without `--intent-prompt` are refused
`bad-argument`. A change without a grant has no `grant` member, so the id of every existing change stays what it is.
`replay` carries the grant of the change it applies again, as it carries the rest of the intent, and does not check
it again: the paths are the same and the grant was checked when the change was made. `revert` records no grant.

**What this does not do, said plainly.**

* The grant is given by whoever runs `record`. It protects against an agent whose *output* is recorded by a tool (the
  builder case: the model writes files, `cancho-code` runs `record`), not against a caller that leaves the options
  out. A branch that refuses a record without a grant, or grants stored per session by a person's key, needs the
  signatures of #895 and is left to it.
* A pattern has one `*`; there is no "all but". `cancho-code` also limits the bytes of a path (letters, digits,
  `_ - . /`) and refuses hidden components; the first is its own choice and stays its own, the second `record`
  already does for `.cancho` and `.git` only.
* `export-git` does not write the grant into the commit; the trailers stay as they are.

**To measure.** A record inside its grant (stored, and `show` prints the grant); an added file with only `--grant`
(`path-not-granted`, `add`); a changed file outside the patterns (`change`); a deletion without `--grant-delete`
(`delete`); a bad pattern and a grant without an intent (`bad-argument`); `--dry-run` refusing the same way; a replay
that carries the grant. Then `cancho-code`'s refusals: its tests name the paths it refuses `path-outside`, and the
same paths must be refused here under the grant above.

**Built (#894).** `compiler/vcsgrant.cho` (the patterns, the check, the grant's JSON, the refusal), the grant threaded
through `vcsrecord.record_command` and `changed` into the intent (`vcschange.intent_granted`), `show` and `record`'s
own document printing it (`vcsrepo.emit_intent`), `replay` carrying it (`vcschange.intent_grant`). Measured by
`tests/commands/vcs_grant.sh`, every case of "To measure" above: G1 a change within the grant is recorded and `show`
prints `"grant": {"change":["src/*.cho","tests/*.cho"],"add":["tests/*.cho"],"delete":[]}`; G2 a new file under `src/`
is `path-not-granted`, `add`; G3 a changed `README.md`, `change`; G4 a deleted file, `delete`; G5 a pattern with two
`*` and one with `..`, and G6 a grant without an intent, `bad-argument`; G7 `--dry-run` refuses as G3; G8 a new test
file and a changed one are recorded; G9 the replayed change holds the same grant; G10 a record without a grant checks
nothing. **`cancho-code`'s verdicts:** its `scripts/test-repo-patch.sh` holds 20 paths that its `path_tag_in` answers
`ok` or `path-outside` for, over two areas (`src` and `tests`; a project's `lib/plot tools/plot one/file.cho` and
`tests`). Each, as a new file recorded under the grant that says that area, gets the same verdict: the 9 `ok` are
allowed and the 11 `path-outside` are `path-not-granted` (C1 and C2 of the same script). **Not measured, and not
done:** `cancho-code` does not record through `cancho vcs` today (it writes files into its own checkout and no call
of `vcs record` is in its sources), so "it drops its own check" is a change in that repository, which this one cannot
make; what is measured is that the check it would drop is the one `record` now makes. Its 10 other verdicts
(`path-dotdot`, `path-chars`, `path-component`, `path-git`, `path-absolute`) are about the form of a path, not the
area, and stay its own. The grant's JSON is written on one line inside the indented documents.

## 19. Usage in a change's intent (#897) *(built)*

`docs/vcs-agent-first.md` P3: a change says what it cost. Today the intent has `{prompt, model, session, issue?}` and,
since section 18, the grant; what the change cost lives in the caller's own journal, if anywhere.

**The options.** `record` takes five, each at most once:

| option | value | stored as |
|---|---|---|
| `--usage-input N` | input tokens, a whole number | `"input_tokens": N` |
| `--usage-output N` | output tokens, a whole number | `"output_tokens": N` |
| `--usage-calls N` | model calls, a whole number | `"calls": N` |
| `--usage-cost D` | the cost as the caller computed it: digits, and at most one `.` with digits on both sides | `"cost": "D"` |
| `--usage-prices NAME` | the name of the price table the cost was computed with | `"prices": "NAME"` |

The intent then has `"usage": {..}` with the members given, in that order. The numbers are JSON numbers; the cost is
**text**, kept as written: the store has no floating point in a change and does not round a caller's money, and the
unit is the price table's. A whole number has at most 18 digits; a cost at most 32 bytes.

**Refusals**, all `bad-argument`, before anything is read: a value that is not of its form; `--usage-cost` without
`--usage-prices` or the reverse (a cost without its table cannot be compared with another); any of the five without
`--intent-prompt` (the usage is part of the intent, as the grant is).

**Written once.** The usage is part of the change's bytes, so of its id: it is never rewritten. `show` prints it, and
`record`'s own document does. A change without usage has no `usage` member, so no existing id moves. **`replay` does
not carry it**: the work was paid for once, by the change the replay names in `origin`; a copy that carried the
usage would count it twice in any sum. (It does carry the grant, section 18.) `revert` records none.

**Summing is `log --sum` (#998, built, section 19.1):** a sum of a cost that is text in a table's unit is taken only within one price table, with the exact decimal addition of the budget (section 27).

**To measure.** A record with all five (the JSON pinned, `show` printing it); with only the token counts; each bad
form; a cost without its table; usage without an intent; a replay of a change with usage, which must have none; and a
record with a grant and usage together.

**Built (#897).** `compiler/vcsusage.cho` (the five options and their forms), `vcschange.intent_granted` writing the
`usage` member after the grant, `vcschange.intent_object` reading an object member of the intent back (it replaces
`intent_grant`), `show` and `record`'s document printing it on one line as they print the grant. Measured by
`tests/commands/vcs_usage.sh`: U1 all five are stored and shown, `"usage": {"input_tokens":1200,"output_tokens":340,"calls":3,"cost":"0.0412","prices":"table-2026-12"}`;
U2 two members only; U3 `twelve`, `1,5`, `1.`, a cost without its table and a table without its cost are `bad-argument`;
U4 usage without `--intent-prompt` is `bad-argument`; U5 the replay of U1 onto `main` holds the intent and no `usage`;
U6 a grant and usage are both in the intent.

### 19.1 `log --sum` (#998) *(built)*

`log [REV] [--session S] [--issue I] [--author A] [--intent P] [--path P] --sum` selects the changes as `log` does (`--limit` is not used: a sum is of all of them) and answers their usage summed, in place of the rows:

```
{"command":"log","ok":true,"sum":{"calls":10,"changes":6,"costs":[{"changes":2,"cost":"1.05","prices":"t1"},..],"over":0,"tokens":382,"unreadable":0,"with_usage":4,"without_usage":2}}
```

`tokens` is input plus output; `costs` has one total per price table (at most 16, in the order the tables are first met, newest change first), because a cost in one table's unit is not another's; `changes` of a table counts the changes that added to it. `without_usage` are the selected changes that record none (a change with only `--usage-calls` has usage: its tokens and costs are not counted, not unreadable). Sums are exact decimal text of at most 32 bytes: a change whose number would pass that is **left out of that total and counted in `over`**, and a usage member that is not of its form, or a 17th price table, is counted in `unreadable` (a count of members, not of changes). Nothing is rounded. The word is a flag and may be anywhere, last included. **Measured** *(2026-12-14, Linux x86-64, as processes)*: over a branch of **2000 changes** that all have usage, `log --sum` takes **106 ms** and `log` (every row) **96 ms**: the cost is the walk of the changes (~0.05 ms each), the sum itself is below it. Measured by `tests/commands/vcs_log_sum.sh`: a branch with two tables and changes with none; a session, an issue and an author; a selection that matches nothing; an empty repository; the 32-byte limit; 17 tables; and `--sum` as the last word.

## 20. Attempts (#904) *(built: `record --attempt` and `log --attempts`)*

`docs/vcs-agent-first.md` P7: an agent tries, is refused, retries; git keeps the survivor. What was tried, and why it was
not kept, is what a retrospective, a measurement and the next agent on the task need. Today a record the gate refuses
stores nothing (the always-valid head rule, section 3), so the refusal exists only in the answer the caller read.

**An attempt** is a change recorded by `record --attempt TASK`, kept at the ref **`attempts/TASK/N`** (N = 1, 2, ..
for that task, the next free number). It is *not on a branch*: the branch HEAD is on does not move, and the change's
parent is HEAD's change, so every attempt at a task starts from the same base and they compare. `refs/attempts/` is not
`refs/heads/`: the always-valid head rule is about branches, so an attempt may hold a tree that fails the gate, which is
the point. TASK is 1 to 64 bytes of letters, digits, `_`, `-` and `.`, not starting with `.`.

**Outcome.** Three, as the issue says:

| outcome | when it is known | where it is kept |
|---|---|---|
| `refused` | at `record --attempt`: the gate refused the tree | **in the change**, as the attestation `gate:cancho-check:refused:RULE:PATH` (where a passing record has `gate:cancho-check:ok:N`) |
| `open` | the gate passed (or `--no-gate`), nothing said since | no outcome yet |
| `abandoned`, `accepted` | later, by someone | a **write-once** file `refs/attempts/TASK/N.outcome` (*not built in the first slice*) |

A refusal is kept inside the change because the change is immutable and content-addressed: the outcome cannot be lost
or overwritten, and a crash between storing the attempt and writing a second file cannot leave a refused attempt that
reads `open`. Outcomes decided later cannot be in a change, so they get their own file, created once and never rewritten.

**`record --attempt TASK`.** It takes the options of `record` (intent, grant, usage, `--time`, `--author`); it needs
`--intent-prompt` (an attempt with no reason is not worth keeping), and refuses `--expect`, `--dry-run` and `--key`
(`bad-argument`: no ref is compared, nothing is "dry" about a kept attempt, and an attestation signs a gate result that a
refused attempt does not have). The gate runs as for `record`, but a refusal does not stop the attempt:
* the gate passes: the document is `{"attempt": {"change", "number", "ref", "task"}, "command": "record", "ok": true, "outcome": "open"}`, exit 0;
* the gate refuses: the document is the same `gate-failed` refusal `record` gives (the rule, the path, the sentence; exit 1), **plus** `"attempt": {..}` in
  `refused`, so a caller that already handles a refused record handles this, and sees that the attempt was kept;
* nothing differs from HEAD: `nothing-to-record`, nothing stored;
* two agents take the same number at once: the later is `ref-moved` and runs the command again (compare-and-swap, section 5).

**`log --attempts TASK`** answers `{"attempts": [..], "command": "log", "ok": true, "task": TASK}`, in the order of N; each
entry has `change`, `number`, `ref`, `time`, `intent` (with grant and usage when it has them), `outcome` and, for a refused attempt, `rule` and `path`.
An unknown task is an empty list.

**What is kept after `gc`.** The intent and the outcome of an attempt are kept for ever: they are the change object (a
few hundred bytes) and the ref. Its **tree and blobs** are kept only within a retention the repository sets
(`attempts.retention`, days; none by default, which keeps everything), after which `gc` may delete the objects only
the attempt reaches and leave the change, which then says its tree is gone. *`gc` is not built* (section 15 says so), so
retention is designed here and not buildable: a first `gc` is its own piece of work.

**Size, measured before the code.** A real run: this repository's `compiler/` directory as the working copy (255 files, 7.17 MB),
recorded once, then ten records that each change one file (a comment appended to ten of the largest `vcs*.cho`, 5 to 39 KB); the
objects are the same ones an attempt writes, so the measurement is of an attempt's cost. Per record: the **change object is 258 bytes**
(intent, parent, tree id, one declaration entry; the first, root change is 460 KB because it lists every declaration of the base),
the **tree object is 24,407 bytes** (a line for each of the 255 paths, whatever the change touched), and the **blobs are the changed
files**, 5 to 39 KB each. The ref is 65 bytes and its log about 140 bytes a move. So what "kept for ever" costs is about 0.5 KB an
attempt, and what the retention governs is the **tree, which is 24 KB for every attempt on a tree of this size** (a hundred attempts
are 2.4 MB of trees) and the blobs, which are only the files the attempt changed. This is why the retention is by objects an attempt
alone reaches, and why the tree is the part worth dropping first. Two limits of the measurement: one machine and one repository, and
the ten records changed one file each (an attempt that rewrites many files costs its blobs).

**Built in the first slice:** `record --attempt TASK` (outcomes `open` and `refused`) and `log --attempts TASK`. **Left, as issues:**
closing an attempt (`abandoned`, `accepted`) and `gc` with its retention. Nothing here moves a branch: promoting an attempt is an
ordinary `record` or `replay` of its work.

## 21. Many isolated working copies (#905) *(measured)*

§4 says a second working copy "is a second `clone` of a local path, which is cheap because objects are content-addressed and hard-linked".
`clone` was not built when this section was written, so that was a design, not a fact (it is built now, section 23, and copies: the objects cannot be linked without a call the language lacks). An agent-first store has many writers at once (tens of agents, each on its own
attempt, §20), so the claim is measured here before anything is built on it.

**What is measured.** Three ways to make an isolated copy of a repository with the commands that exist today, at N = 1, 10 and 100 copies of
one base (`compiler/` and `docs/` of this repository, one root change): **full** (`cp -a`: the working files and the store are copied),
**linked** (`cp -al`: every file is a hard link; objects are immutable and the tool writes a file by a temporary and a rename, so a write in
one copy does not reach the others, which is itself checked) and **store-linked** (`cp -al` of `.cancho/vcs` alone, then `restore` writes the
working files: the working files are owned by the copy, the objects are shared).

**The pass rule, fixed before the run.** A way passes at N = 100 if all of these hold:

1. making one copy takes under 1 second;
2. the disk one copy adds is under 10% of the base's (working files and store, by `du`, hard links counted once);
3. `record` of a one-file change from a copy takes at most twice the same `record` in the base;
4. dropping a copy (`rm -rf`) takes under 1 second;
5. a write in one copy changes nothing in the base or in another copy (the base `verify` and a byte comparison).

If no way passes, a lighter workspace is designed in `docs/` before any code (a view of a tree that materialises only the files an agent
opens or writes). A way that fails only rule 2 says what it costs per copy, so the choice is made on the number.

### Measured

Base: `compiler/` and `docs/` of this repository, 629 files, 14.8 MB of working files and 15.4 MB of store (one root change; 34.2 MB on disk
by blocks). Run in this session's container with the compiler built from this branch. Not measured: `cancho-forge`
(not in this session's repositories); this repository stands in, and the numbers are those of 629 files, not of a large repository.
One run per cell, so the times are about +-20%.

| way, N = 100 | make one | disk added per copy | `record` one file (base: 1.3 s) | drop one | isolated |
|---|---|---|---|---|---|
| full (`cp -a`) | 0.08 s | 30.2 MB (100%) | 1.7 s | 0.30 s | yes |
| linked (`cp -al`, refs private) | 0.07 s | 0.8 MB (2.3%, directories only) | 1.4 s | 0.05 s | yes, with the hazard below |
| store-linked (`cp -al` of the store, then `restore .`) | 0.49 s | 14.8 MB (49%) | 1.6 s | 0.11 s | yes |

At N = 1 and N = 10 the per-copy numbers are the same within the noise (full 0.05 and 0.09 s; linked 0.04 and 0.08 s; store-linked 0.48
and 0.56 s per copy), so cost is linear in N and nothing is shared that slows with N. **Rule 2 is the only one that is not met by every way:
`full` and `store-linked` fail it (100% and 49%); `linked` passes all five.**

**Two things the first run got wrong, kept because they decide the design.**

1. `cp -al` of the whole store shared the **ref logs**. `record` appends to `refs/heads/main.log` in place, so ten records from the copies
   put ten lines into the base's log (it went from 1 line to 10). The heads did not move and `verify` stayed ok, so this is a history leak
   and not corruption, but rule 5 failed. With `refs/` copied instead of linked (the table above) the base's log is byte-identical after
   100 copies recorded from (checked with `cksum`).
2. A linked working file is one inode in every copy. The tool writes a file by a temporary and a rename, so its writes stay in the copy
   (the base stayed `clean` at N = 100). **An in-place writer does not:** a shell `>>` in one copy changed the file in the base and in
   every other copy. An agent with its own editor is such a writer unless it saves by rename.

**What it decides.** Objects are immutable and are always safe to share by hard link (that part of §4 is true). A working copy that shares
its working files is 2.3% of the repository but is only isolated against writers that rename; one that owns them is 49% (the working files
themselves, which no sharing of the store can reduce). So the design is:

* `clone PATH` (when it is built) links `objects/`, **copies** `refs/`, `HEAD` and `format`, and by default writes the working files
  (`store-linked`: 0.5 s and the size of the working files per copy, safe for every writer);
* `clone --share-files` links the working files too (`linked`: 0.07 s, 2.3%) for a writer that is known to save by rename (the tool
  itself, or an agent whose editor does);
* a lighter workspace (a view that materialises only the files an agent opens or writes) is **not** designed here: the rule is met by
  `linked`, and the failure of the safe way is a measured size, not an unbounded one. It stays an option if a repository's working files
  grow past what 100 private copies can pay.

**Also measured, and not what the issue asked:** the root `record` of these 629 files took **461 s** (the gate and the declarations of every
`.cho` file), while a one-file `record` takes 1.3 s. A new repository from a large tree is the slow case, not a copy of one.

**Where the 461 s went, and what was done (#1004, *built*).** `record --no-gate` of the same 659 files (`compiler/` and `docs/` as they are today) takes
**1.3 s**: the declarations, the tree and the store are not the cost. The gate is: it checked, for **each** touched `.cho` file, the program that file and
its imports make (`closure`, then `check_program`, with the standard library), so *N* files were *N* checks of programs that overlap almost wholly.
Measured on this session's machine (x86-64): the old build did not finish the 659 files in 580 s, nor the 208 files of the compiler's own program
(`compiler/cancho.files`) in 500 s; one check of that whole program (`cancho check`) takes 12 s.

The fix is one rule: **the program of every touched file is a part of the program all the touched files make together**, so one check of that union
passes every one of them (a check judges each module on its own and what it imports), and the gate says each touched file checked, as before. When the
union does not pass (a file is broken, or the files are several programs that cannot be one), the gate falls back to the old loop, with one addition: a
touched file that is already part of a program that passed is not checked again. A refusal is therefore the same as it was, naming the first touched file
whose program fails; only its cost has changed (one more check for the union). The test `vcs_gate_together` pins the transcripts (a program of three
files, one broken, two files declaring one module, a touched file that imports another touched file); they are the same under the old and the new build.

| Tree, `record --all` with the gate | Before | After |
|---|---|---|
| the 208 files of `compiler/cancho.files` (one program) | > 500 s (stopped) | **19.6 s** (12 s of it the one check) |
| `compiler/` and `docs/`, 659 files (several programs: tools with their own `module main`-style roots) | > 580 s (stopped) | **108.6 s** |

**Left:** a tree of several programs that cannot be one is still a check of each program that is not part of one already checked, in the order of the
touched paths. Grouping them (the biggest first, the programs that agree together) would take the second row toward the first; the cost to take is that
the first failing path is no longer the first in path order unless the loop is kept as the fallback, as it is here. Not done: it is a measured 108 s, not
an unbounded one.

**Left, as issues:** `clone` is built (section 23) but copies the objects, because there is no call that makes a hard link; `--share-files` needs one.

## 22. Claims (#900) *(built: `claim take|renew|release|show|list`)*

Refs already move only by compare-and-swap (`--expect`), so two agents cannot both win a race on a branch. They can still spend money building
the same issue and find out at the end. A **claim** is a lease on a name: who holds it, since when, until when. It is for agents to read
before they start, and **it never blocks a person**: no command but `claim` looks at a claim (`record`, `switch`, `replay` ignore them), and
a person takes one over with `--force`.

**Shape.** A claim is the ref `claims/NAME` (NAME is 1 to 64 bytes of `[A-Za-z0-9_.-]`, not starting with `.`; `issue-900`, `branch-main`).
The ref holds the id of a blob of four lines: the holder, `since`, `until` (seconds since the epoch) and a note (one line, may be empty). The
ref's log records each move (`claim take`, `claim renew`, `claim release`), so who held what is history. A claim is not on a branch and no
change points at it; `verify` checks `heads`, `tags` and `remotes` only, so a claim does not need it to pass.

| command | what it does | refuses with |
|---|---|---|
| `claim take NAME --holder H --ttl SECONDS [--note T] [--force]` | the claim is free (absent, or `until` is not after now) or already H's: it becomes H's until now + ttl; a live claim of another holder is refused, unless `--force` | `claim-held` (with `holder`, `until`) |
| `claim renew NAME --holder H --ttl SECONDS` | H's claim, live or expired and not yet taken, now ends at now + ttl; `since` is kept | `claim-not-held` when it is absent or another holder's |
| `claim release NAME --holder H [--force]` | the ref is deleted | `claim-not-held` when it is absent; `claim-held` when it is another's, unless `--force` |
| `claim show NAME` | the claim, with `live` (`until` is after now) | `claim-not-held` when it is absent |
| `claim list` | every claim, by name, each with `live` | |

Each answers JSON, exit 0 (`{"action": A, "claim": {holder, live, name, note, since, until}, "command": "claim", "ok": true}`; `list` gives
`"claims": [...]`). `release` answers the claim as it was (its `live` is what it was at the release). `--time T` pins now, as for `record`. `--ttl` is 1 to 2,592,000 (30 days). A holder is 1 to 128 bytes without a space or a control
character; a note is at most 256 bytes without a newline.

**Taking is the ref's compare-and-swap.** `take` reads the ref, and writes the new claim with `expect_absent` (it was not there) or `expect_id`
(it was the claim just read, expired or the holder's own). Two agents taking at once: one write wins, the other gets `ref-moved` from the
store and answers `claim-held` after reading who won. Nothing is held in a lock past the call, so a crashed agent holds nothing and its claim
simply expires: that is the lease.

**Across remotes** a claim needs the remote's compare-and-swap (`push --expect`), so it is the first thing #893 (a remote) has to carry; this
slice is local. **Built in the first slice:** the five actions, local to one store (`vcs_claims`). **Left, as issues:** `claims` in `log` and `status`, a claim on a branch that `record` warns about (it never refuses), and the remote.

## 23. A path remote: `push` and `pull` (#893, V3's first slice) *(built)*

§7 designs two remotes between cancho stores: a **path** (V3) and **HTTP** (V4). Without either a company's repository lives on one machine
and GitHub is the only other copy. This section is the path remote: `push PATH BRANCH` and `pull PATH BRANCH`, where PATH is the root of another
repository (a directory with `.cancho/vcs`). HTTP is a second slice, measured on the same tests (designed in `docs/vcs-http.md`, whose first slice, `vcs serve --stdio` (one request of the protocol on standard input, its response on standard output), is built, and `push --via COMMAND BRANCH` and `pull --via COMMAND BRANCH` move a branch through a command that runs it, one request each; `remote add NAME --via COMMAND` and `clone --via COMMAND DEST` keep one). `export-git` stays the one-way GitHub mirror.

**What moves.** A branch is a change id; a change names a tree (one flat object: mode, blob id, path per line) and its parents, so the closure
of a change is its ancestors, their trees and the blobs the trees name. Objects are content-addressed and immutable, so copying one is
`get` from one store and `put` into the other (`put` leaves a name already there alone). **Order is the crash safety:** for each change the
blobs first, then the tree, then the change, and the branch ref last. A change present in a store therefore has its whole closure there, and an
interrupted push leaves extra objects and an unmoved ref, which `verify` accepts. Nothing is locked across the two stores.

| command | what it does | refuses with |
|---|---|---|
| `push PATH BRANCH [--expect ID]` | copies the objects PATH lacks, then moves `heads/BRANCH` of PATH to the local branch's change by compare-and-swap | `remote-unreachable`; `unknown-branch` (no such local branch); `ref-moved` (the remote branch is not `--expect`'s id, or moved while the push ran; carries `current`); `remote-diverged` (the remote branch is not an ancestor of the local one) |
| `pull PATH BRANCH` | copies the objects the local store lacks, then moves the local `heads/BRANCH` to PATH's by compare-and-swap, creating it if absent | `remote-unreachable`; `unknown-branch` (PATH has none); `remote-diverged` (the local branch is not an ancestor of PATH's) |

Both are **fast-forward only**: a push or pull that would drop a change is refused, never merged (`merge` is separate) and never forced. `--expect ID`
says what the pusher believes the remote branch is (`absent` for none): the CAS then holds the caller's view, not just the store's, so an agent that
read the remote an hour ago cannot overwrite what was pushed since. Without it the push expects what it read a moment earlier, which still makes a
race between two pushers safe: **exactly one wins, the other gets `ref-moved`, and nothing is overwritten silently.** Both answer
`{"branch", "command", "from", "ok", "remote", "to", "copied": {"attestations", "blobs", "changes", "trees"}}`; `--time T` pins the time of the ref log line, as for `record`.

**`pull` brings the files along (#1015, built, `vcs_pull_files`).** *Corrected here:* the first slice moved only the ref and answered `"working_copy": "stale"`, leaving `restore .` to the agent; an agent that pulls wants the files. When BRANCH is the branch HEAD is on, `pull` first scans the working copy against that branch's tip (the same scan `replay` and `revert` use): with edits, **or files the tree does not have**, it is refused with `dirty-working-copy` and the paths, **before** anything is copied or moved (so the refusal changes nothing); with none, the objects are copied, the ref moves, and the files are made the new change's with the code of `restore` (a file changed, one added, one removed), under the work lock, and the answer says `"working_copy": "updated"`. A branch that is not checked out is moved as before and no file is touched; a pull where the branch is already there answers with nothing copied. If the files cannot be written after the ref moved (a full disk), the pull answers the failure and the ref stays where it moved: the ref log has the move and `restore .` finishes it. A file the agent has not recorded counts as an edit, as it does for `switch`. **Measured** (Linux x86-64, this checkout, a pull of one changed file into a repository of 1,000 changes, two rounds each): 55 and 64 ms with the files, 74 and 84 ms for the ref alone; the difference is noise, so bringing the files costs nothing that shows next to the scan and the copy.

**Built and measured (`vcs_share`):** the race (two pushers to one ref at the same time, five rounds: exactly one wins each time, the other is refused with `ref-moved`, and the remote's branch is the winner's change), an interrupted push (a locked ref: the objects are copied, the ref does not move, `verify` is ok with the lock reported, and the next push copies nothing and moves the ref), and the cost of a push as the history grows (measured as linear in the history; #1016 removed it for a path remote, see
"What a move costs" below). **Left, as issues:** attestation objects (a change's own gate string travels in the change; the signed
chain beside it does not) and the HTTP remote (`pull` materialises the files, #1015; `clone` is below).

**Named remotes (#1013, built, `vcs_named_remote`).** `remote add NAME --path PATH`, `remote list` and `remote remove NAME` keep a name for a path in `.cancho/vcs/remotes/NAME` (the path is stored absolute, resolved against the working directory when added). `push NAME` and `pull NAME` use it. The rule for a word: **a word that names a remote is that remote; `./NAME` is the directory of that name**; a word that names no remote is a path, as before, so nothing that worked changes. Refusals: `remote-exists` (add over a name), `remote-not-found` (remove of an unknown name), `bad-ref-name` (a name that is not a plain word), `bad-argument` (no `--path`). `list` is sorted: `{"remotes":[{"name","path"}]}`.

**`remote fetch NAME` (#1012, built, `vcs_fetch`).** The branches of a named remote recorded here as remote-tracking refs `remotes/NAME/BRANCH`, so the remote's work can be read before anything local moves: `log remotes/origin/main`, `show` and `diff` take it as they take a branch (measured: all three answer it), because a revision's last resort is a ref name (`vcsrepo.resolve`). The objects this store lacks are copied (blobs, tree, change, the order of `push`); `heads/*`, the working files and the gates are not touched, and the attestation chains are not carried (a `pull` carries them with the branch). A tracking ref mirrors the remote: it moves to wherever the remote's branch is, forward, back or elsewhere, since it is a record of what the remote said and not a branch to work on, so there is no fast-forward check; a branch the remote no longer has is left (no prune). The word is `remote fetch` and not `fetch` because `vcs fetch --lock` is the package store's, which the help table lists first. The answer is `{"action":"fetch","branches":[{"branch","changes","from","state","to"}],"command":"remote","ok":true,"remote":NAME}`, `state` being `new`, `updated` or `same` and `from` null for a new one; refusals `remote-not-found`, `remote-unreachable`, `bad-argument`. **Measured** (Linux x86-64, this checkout, a remote of 1,000 changes on one branch): the first fetch copies all of them in 1,000 ms; a fetch where nothing moved 4 ms (the ref is read and compared, no history is walked); a fetch after the remote gained one change 58 ms, because the history of the new head was walked to find what is lacking, which is linear in the history (#1016 changed that: 5 ms for that fetch at 1,000 changes (44 ms before, one run each), "What a move costs" below). **Left, as issues:** `remote fetch NAME BRANCH` of one branch, a prune, a command that brings a tracking ref into a local branch (not designed: `merge` here is the directory merge), and the same cost question for `clone` (#1011).

**`clone SOURCE DEST` (#1011, built, `vcs_clone`; not linked, #1065).** A new repository at DEST made of what exists already: the store is made there (`init`), SOURCE is kept as the remote `origin`, every branch of it is recorded as `remotes/origin/BRANCH` with the objects it needs copied (the work of `remote fetch`), the branch asked for (`--branch NAME`, else the one HEAD of the source names; `main` when it names none) is made local at the change its tracking ref names, and that change's files are written (`restore`). The answer is `{"branch","command":"clone","from","head","ok":true,"remote":"origin","to","working_copy"}`: `head` is the change id (null for a source with no change) and `working_copy` is `written` or `none`. Refusals: `remote-unreachable` (the source is not a repository), `destination-exists` (DEST holds a repository: nothing is written), `unknown-branch`, `bad-ref-name`, `bad-argument`. The copy is its own repository: a `record` in it leaves the source as it was and `push origin main` moves the source's branch (tested). **Nothing is linked, and section 21's design is not what is built.** Hard-linking `objects/` and linking the working files (`--share-files`) need a call that makes a hard link, and the language has none (`dir_symlink` makes a symbolic link, `dir_nlink` counts names: `docs/directory-links.md`, `docs/directory-nlink.md`), so the objects are copied the way `push` copies them. **Measured** (Linux x86-64, this checkout, a source of 1,000 changes on one branch holding one 4-byte file, three runs): a clone takes 919, 993 and 1,109 ms and the copy is `verify` ok, `clean` and has all 1,000 changes, against 71 ms for `cp -a` of the same directory. So the copy costs what the first `remote fetch` costs (1,000 ms for 1,000 changes), about fourteen times the link, and is linear in the history; the 0.07 s of section 21's `linked` row is what a `dir_link` would have to reach. **Left, as issues:** a `dir_link` call and `clone --share-files` on top of it (#1065); a clone of a named remote or of an HTTP one.

**What a move costs (#1016, built, `vcs_share_new`).** The claim in the issue was that every object of the closure is probed. Measured before any change (Linux x86-64, a branch of N changes of one 2-byte file each, a clone of it, then one more change and a `push` of it; one run per cell): 29, 46, 90 and 192 ms for N = 500, 1,000, 2,000 and 4,000, against 4 ms when nothing is new, and the same time as `log --limit 100000` of the source (26, 47, 97, 201 ms). So the cost was **not the probing of the objects**, it was the walk of the whole history that ran before it (`vcsrepo.history` reads and parses every change), 48 microseconds a change, and a `pull` or a `remote fetch` paid it the same. Built: `vcsrepo.history_new(src, from, dst)` is that walk that **does not go on from a change the receiver has** (it is left out, and so is its history), and `history_until(from, until)` is the walk that stops at the receiver's tip, which is how a fast-forward is decided without the whole history (a branch that is not behind still walks all of it, to be refused, as before). The rule that makes the stop sound is that a store that has a change has its history: a change is put after its blobs, its tree and its parents, and `copy_closure` now copies **the oldest first** (it copied the newest first, so a copy cut short could leave a change without its parents). After: the same push is 7, 10, 8 and 6 ms for N = 500 to 4,000, and a `pull` of one change 7, 9, 7 and 11 ms (before: 28 to 185 ms); the walk costs the changes that are new, and a first push of 4,004 changes into an empty store still takes 4.8 s (about 1.2 ms a change: that is the copying, which no exchange removes). `verify` of the receiver is ok after it and its log has all the changes (`vcs_share_new`, which also pins the numbers a move reports: 30, then 2, then 0, then 1 for a new branch). **What this changes, said plainly:** the attestation chains carried by `push` and `pull` are those of the changes that were copied (and the pass of the branch's head), where they were the chains of every change of the history that the receiver had no chain for; a change the receiver already had and that was attested only afterwards is no longer carried by a later move (`vcs_share_attest` passes unchanged). **Not done:** a want/have exchange, which the issue offered: the receiver here is a directory the sender reads, so it is asked directly which change it has (one object read per step of the walk), and a want/have is for the HTTP remote (V4, #893), where each question is a round trip. Not measured: a history with many merges (the walk's `seen` list is searched linearly for each parent, which is quadratic in the changes taken), nor a receiver that holds the history but on another branch at a long distance.

## 24. A branch gate that runs a command (#899) *(slices 1a, 1b, 2a, 2b and 3a built: `gate set|show|clear|run`, `record`, `revert` and `replay` run the gate before the branch moves, a pass is cached, and `mode merge` is checked at every move of the branch; `push` and `pull` carry the attestation chains and the pass; `merge`, `push` and `pull` do not run a missing gate; a policy carried by the parent change is not built)*

Section 3 says a branch moves only to a change whose tree passes the branch's gate, and section 8 R2 left the heavier
commands open. Today the gate is `cancho check` over the touched `.cho` files; "the tests pass" is CI's word, which a
company with no CI service does not have. This section is what it takes for a branch of the store to say it.

**What exists, read 2026-12-08.** `clivcsrepo.command` already receives `exec: &Exec("")` (`cli.cho`), so the vcs
commands hold the capability to start a program though none uses it (section 10 says "never starts another program";
that sentence is what this section changes, and §10 is to be corrected when slice 1 lands). `cliprog.run_capture_in`
starts a program with **exactly** the environment it is given (`docs/processes.md` §4.3: nothing inherited, `LD_*` traps),
captures output, and `process.capture_both` ends a child at a deadline or an output bound (`Ran::TimedOut`, `TooMuch`).
`exec_spawn_in` starts the child in a `Dir` (§4.10). An attestation (section 11) already records `gate`, `command`,
`status`, `output` (a blob) and `compiler`, and the chain is verified by `verify`.
`cliprog.run_capture_in` fixes the deadline at 86,400,000 ms and does not take a directory; slice 1 adds a variant that
does, and does not duplicate the body.

**Measured** *(2026-12-08, Linux x86-64, this checkout; the compiler of the branch)*: the gate's `files` stage takes
0.78 s wall; CI shows `tests/commands/vcs_share.sh` at 4 s and the whole gate at about 18 minutes. So a gate whose
command is a few seconds can run at `record`, and one that is minutes cannot: both are cases, section 8 R2.

### 24.1 Where the command is declared

In the store, never in the tree: `.cancho/vcs/gates/BRANCH`, a small file of lines `KEY VALUE`:

```
name    tests
command /usr/local/bin/cancho\0test\0          # argv, \0-separated, no shell
timeout 600                                     # seconds, at most 86400
output  1048576                                 # most bytes kept, at most 67108864
mode    record|merge                            # when it runs, 24.3
env     NAME=value                              # repeated; nothing else is passed
```

*Why not the tree.* A change that edits the file that decides whether the change may land gates itself: the agent
this is written for would edit its own gate. The store is outside any change, and the commands that write it
(`gate set|show|clear BRANCH`) are not in the `record` path of an agent whose store handle is a grant (section 18 and
`docs/vcs-agent-first.md` P6): the same limit as `keys/required`, which section 11 states plainly and this section
repeats: **whoever can write `.cancho/vcs` can remove a gate.** A policy in the tree of the *parent* change (a change is
gated by the policy its parent carried, so no change controls its own gate) is the stronger form; it is named here and not
built.

The command is an **argv with an absolute program path**, never a line for a shell: the program is the first entry, no
`PATH` is searched, nothing is expanded. `exec_spawn_under`'s bound is the program's directory when the deployment sets one;
without it the bound is `Exec("")` and the authority report says so.

**As built (slice 1a).** The file is `.cancho/vcs/gates/BRANCH`, one `KEY VALUE` per line, written by `gate set BRANCH --exec PATH [--arg A].. [--env NAME=VALUE].. [--timeout SECONDS] [--output-limit BYTES] [--name GATE]`
(replacing the file) and read back by `gate show BRANCH`; `gate clear BRANCH` removes it. The keys are `name`, `exec` (an absolute path, checked at `set`), `arg` (once per
argument), `env` (once per variable), `timeout` (1 to 86,400 seconds, default 600), `output` (1 to 67,108,864 bytes, default 1,048,576) and `mode record`. A branch with a gate has
a name of letters, digits, `_`, `-` and `.`: no `/`, so a gate is one file. An `env` named `LD_*` or `DYLD_*` is refused `bad-argument` at `set` (the loader would run code the
declaration did not name, `docs/processes.md` §4.3), and no value holds a newline. `--mode record|merge` (default `record`) is written as the `mode` line; any other value is `bad-argument`.

### 24.2 How its authority is bounded, and what is not

The child gets: the working directory `scratch/gate-N/` holding the change's tree, written fresh for the run (never the
working copy, so an uncommitted file cannot make a failing change pass and a gate that writes files cannot dirty it);
exactly the declared `env` (an empty environment by default); no standard input; its output kept up to `output` bytes
(over it: `TooMuch`, the run is killed); a deadline `timeout` (over it: `TimedOut`, killed). A run that leads a process
group is killed as a group (`child_kill_group`, §4.12). The directory is removed after the run, whatever the result.

**What this does not bound.** The child runs with the operating-system authority of the process that started it:
network, other files, other users' processes. The standard library has no sandbox and this section does not invent one.
A deployment that needs one declares it **as the command** (`bwrap ... cancho test`, a container runner, a different user
through `sudo -u`): the gate is "run this argv", and an isolating wrapper is an argv. What the store guarantees is the
shape of the run (which tree, which argv, which environment, how long, how much output) and that it was recorded, not
what the program could have done.

### 24.3 When it runs

* `mode record`: `record` (and `revert`) writes the change, runs the gate in a scratch copy of the new tree, stores the
  attestation, and only then moves the ref. This is the order section 11 uses for signatures, so a kill between the two
  leaves an attestation of a change no ref names: garbage, not a wrong head.
* `mode merge` **(built, slice 2b)**: `record` does not run it; the ref moves to a change **only if** the gate of that name
  has passed it: `gate run` on a pass writes `.cancho/vcs/gatepass/CHANGE` (the gate's name), and `vcsstore.update_ref`
  (status 106, `gate-not-attested`) asks for it when the ref is `heads/B` and `gates/B` says `mode merge`. So `record`
  and `revert` on the branch are refused, and so is every command that moves it by `update_ref`: `branch create`,
  `switch --create`, `push`, `pull`, `import-git` and the raw `ref-cas`. `proposal merge` (`update_ref_approved`) asks the
  attestation itself (`gate-not-passed`, section 22). **Not built:** `merge`, `push` and `pull` running a missing gate on the
  result (they refuse instead; `push` and `pull` do carry a pass that exists, slice 3a); the marker is the store's note of an attestation, not the attestation, so a gate renamed
  or redeclared under the same name keeps the passes of the old one until `gate clear`. This is
  R2's asynchronous form: an agent records on `attempts/…` (no gate, §20), `gate run REV` runs it where it is cheap to
  wait, and the move onto `main` is the check.
* `gate run [REV] [--branch B] [--force]` runs it by hand and records it; `--force` ignores the cache (24.4).

A gated ref is checked at the **move**: the single point every command goes through is `vcsstore.update_ref`, but
that function knows refs, not gates, so slice 1 adds the check to the commands that move a branch (`record`, `revert`,
`merge`, `switch --create`, `branch`, `push`, `pull`, `reset-ref`) and the test that exercises each; a command not in
that list that moves a branch is a hole, and the list is written down for that reason.

### 24.4 What is cached

The key is **(tree id, gate name, command, `env`, compiler)**. An attestation whose change has the same tree, whose
record has the same command and compiler and `status` 0 and whose gate is the same name satisfies a gate without
running it: a `revert` that returns to a tree already attested, or a merge whose result equals one side. The index is
`gatecache/KEY` (**corrected when built:** not `gates/cache/`, which would collide with a branch named `cache`), one line naming the attestation; it is **derived** (the attestations are the truth, as in section 3: a
cache that disagrees is deleted, not trusted). Only passes are served; a failure is run again. A gate that passes once and
fails the next time (a flaky test) is cached as a pass; `--force` and the key's `compiler` field are the only ways out, and
this is said here and not hidden: the store records what ran, it does not decide that the command is deterministic.

**As built (slice 2a, `vcsgate.run_core`).** `KEY` is the id of the text of the tree, the whole declaration of the gate (name, program, arguments, environment, timeout, output bound: a
change to any is another key, which is stricter than the list above) and the compiler. A hit is served only when the attestation the line names is still a sound record with status 0, of
the same gate, of a change whose tree is the tree asked for; any other line (damaged, stale, of another tree) is ignored and the program runs, and a pass writes the line again.
**A served gate is not a missing attestation:** the new change gets an attestation of its own that repeats the cached one (same command, same output blob), so a later check "this change
has a passing record" (`mode merge`) holds for it. `gate run --force` ignores the cache; a failure is never written to it.

### 24.5 What a refusal carries

All three also record an attestation, so that "this change failed this gate" is a fact in the store (section 11):

| tag | when | fields | attestation `status` |
|---|---|---|---|
| `gate-run-failed` | the command exited non-zero or by a signal | `gate`, `status`, `output` (blob id), `tail` (last 20 lines, at most 2,048 bytes) | the exit status, or 128 plus the signal |
| `gate-run-timeout` | the deadline passed | `gate`, `timeout`, `output` | 124 |
| `gate-unavailable` | the program could not be started or the scratch tree not written | `gate`, `path` | 127 |
| `gate-not-attested` **(built, 2b)** | a ref whose gate is in `mode merge` would move to a change that gate has not passed | none (the store's status 106 carries the tag and a message; the fields `gate`, `change` and `ref` are not built) | none written |

`gate-failed` stays the tag of the built-in check. A gate with `TooMuch` is `gate-run-failed` with `status` 125 and
`output` holding what was kept; it is not a pass. No tag is a panic, and each is reached by a case in the transcript test
of slice 1.

### 24.6 Slices, and what each measures

1a. **Built:** `gate set|show|clear` and `gate run BRANCH [--change REV]` (the declared program on the tree of a change, in a directory of its own that is removed after, the result
   stored as an attestation of the change whether it passed or not), the tags `gate-run-failed`, `gate-run-timeout`, `gate-unavailable`, `gate-not-declared`; `tests/commands/vcs_gate.sh`.
   **Measured** *(2026-12-08, Linux x86-64, a tree of 122 files)*: `gate run` of `/bin/true` takes 10 ms wall end to end (the tree written, the program started and waited for,
   the output and the attestation stored; the program itself 1 to 2 ms); a program that sleeps 30 s under `--timeout 1` is ended after 1.017 s; the scratch directory is empty after
   every run, a pass, a failure, a deadline, an output bound and a program that is not there (`verify` is sound after them). The environment is exactly the declared one: with
   `A=1` declared, `HOME` and a variable set in the caller's environment are not there. **Findings:** a program that is `/bin/sh` sees the `PATH` that shell supplies when it
   has none, so "the environment is empty" is true of the process and not of what a shell makes of it; the transcript tests `HOME` and an exported variable instead. `--key` (a
   signed attestation of a gate) is not built here.
1b. **Built:** `record`, `revert` and `replay` onto a branch with a declared gate run it inside the same store step as the ref move: the change and its attestations are stored, the gate
   runs on the tree of the new change, and only if it passes is the ref moved (store, attest, move: the order of section 11). A failure ends as the refusal `gate-run-failed`
   (or `-timeout`, `-unavailable`) carrying the gate, the change, the status, the output id and the tail; the branch is unmoved, the change and its failing attestation stay stored,
   and `verify` is sound. `--no-gate` on a gated branch is refused `ref-protected` and moves nothing. An attempt (`record --attempt`) and a branch without a gate are not gated.
   The gate's file being outside the tree is by construction (`.cancho` is never recorded), not a test. Transcript: G12 to G18 of `tests/commands/vcs_gate.sh`, including a gate
   that is `kill -9 $PPID` (the recorder dies mid-gate: the branch is unmoved, `verify` reports the lock, `unlock` removes it, and the next `record` works).
   **Measured** *(2026-12-09, Linux x86-64, a tree of 122 files, one file changed, five runs each)*: `record` without a gate 6 to 7 ms; with a gate of `/bin/true` 18 to 23 ms. A gate
   costs about 12 to 16 ms over the record: writing the tree out and starting the program, as in 1a; the program's own time is added to that. **Not done:** `replay` has no
   transcript of its own for a gated branch (it shares the `store` step with `record` and `revert`, which have).
2a. **Built** (`vcs_gate_cache`): the cache of 24.4 and `gate run --force`. **Measured** *(2026-12-12, Linux x86-64, as processes)*: a gate of `sleep 1` takes **1018 ms** in `record` and `gate run --force`
   (1009 ms), and **7 ms** in a `revert` to a tree already attested and **5 ms** in `gate run` on it: a repeated gate costs a read and an attestation, not a run. A gate of `/bin/true` costs
   12 ms in `record` and 5 ms served, so the cache pays from the first millisecond the program takes beyond starting. The transcript counts the program's starts (it appends to a file
   outside the store): a pass runs it once, a revert to the same tree 0 times, `--force` once, a failure each time, another declaration once, a damaged line once and then 0.
2b. **Built** (`vcs_gate_merge`): `gate set --mode merge`, the `gatepass` marker, and the check in `vcsstore.update_ref` (the list of movers is 24.3's). **Measured**
   *(2026-12-12, Linux x86-64, as processes)*: `branch create` takes about **3 ms** onto a merge-gated branch and about **4 ms** onto an ungated one: the check is one directory open and one file read, below what the process measures.
   The transcript has 4 `gate-not-attested` refusals (a record, a branch onto an unattested change, one after a failed gate, a pass of another gate), a pass that lets the branch move, a failing gate that does not, and a record-mode gate that is not asked.
3a. **Built** (`vcs_share_attest`; #1014): `push` and `pull` copy the attestation chain of every change moved (`attest/CHANGE` and its objects, each with the output blob it names) when the receiving store has **no**
   chain for that change, and set the chain's ref last; a chain the receiver already has is neither merged nor replaced, so a gate run on both sides keeps two chains. When the receiving branch's gate is in `merge`
   mode and the chain of the new head holds a passing record of the gate of that name (`vcsattest.examined`), `gatepass/HEAD` is written before the ref moves, so a pass travels with the change; otherwise the move is
   refused `gate-not-attested`. The document says how many attestations were copied (`copied.attestations`, 0 when none). **This trusts the sender's record as far as the store trusts an unsigned one (section 11):**
   a sender can write any chain; a receiver that wants more requires signed changes (`keys require`). **Measured** *(2026-12-13, Linux x86-64, as processes)*: a first push of 303 changes (no attestations) takes
   **342 ms** against **317 ms** without the chain step (0.08 ms a change, one ref read each), and a push of one more change over them **16 ms** against **18 ms**. The transcript has a push that copies 2 chains
   onto a merge-gated branch and notes the pass, the same push again (0), a push of unattested changes and a push of another gate's pass (both refused `gate-not-attested`), and a pull that notes the pass.
3b. A policy carried by the parent change (24.1's stronger form): **not built**; it needs a decision on where the policy lives in the tree and how a root change is gated, and is left open on #899.

### 24.7 What this does not do

* It does not make the test suite deterministic or the gate trustworthy: it records that a command was run on a tree and
  what it said. A reader who does not trust the store's keys runs the gate (section 11, last bullet).
* It does not sandbox the command (24.2).
* It does not run on `import-git`, on `mirror`, or on a change that a ref already names.
* It does not make `--no-gate` safe: on a gated branch `--no-gate` is refused `ref-protected`, as section 3 says of a
  protected ref.

## 25. Proposals: a change, a review and a signed decision, in the store (#895) *(slices 1 to 3 built: `proposal open|update|body|decide|show|list|require|review|merge`, `verify` of the chain, `approvers/BRANCH` guarding the branch and `reviewers/BRANCH`; the rendered page is not built)*

A pull request is where a change, the request it answers, a review and a person's decision meet. Forge writes that as
`pr.md` plus journal records and asks GitHub to open the PR (`forge company pr`); if the store is the source of record,
the proposal is an object in it, and "main moved because a person approved" is a signature, not a click in a service
(`docs/vcs-agent-first.md` P4, P6).

**Measured** *(2026-12-08, `gh api` over the last 38 merged PRs of this repository, which is one author and its agents)*:
24 of the 38 had more than one commit, and 4 had a comment of any kind. So the common case is a change that is
**updated after it was opened**, and a person's words are rare; two consequences are designed in below: a decision names
the exact head it decided (24.3), and a proposal's review is optional, its decision is not. This is one repository and
does not say how a company of agents behaves (alpibrusl/cancho-forge#153 would).

**What exists, read 2026-12-08.** An attestation is an object of its own kind in a chain beside the thing it speaks of:
`refs/attest/CHANGE` holds the last link, each link names the one before, moved by compare-and-swap, one line of JSON in a
fixed order, signed by Ed25519 over the bytes up to the key, read back only if byte for byte what the writer writes
(section 11). `keys/trusted` and `keys/required` are files of the store. `merge`, `replay` and the gate exist
(sections 6, 12). A branch is protected from deletion only when checked out (`ref-protected`, `clivcsrepo.cho`); there is no
way yet to say "this branch moves only through a decision".

### 25.1 The object: a chain of records, not a document that is edited

A proposal is **a chain of immutable records** under the ref `proposals/ID`, built as the attestation chain is (a new
object kind `proposal`; `verify` walks it with the same checks). `ID` is the id of the first record, so a proposal is named
by what opened it (the `proposal` field of that record is therefore empty, and every later record carries `ID`). A record is one line of JSON in a fixed order; `previous` names the one before; `key` and `signature`
are present on a decision and optional on the others:

```
{"proposal":ID,"kind":K,...fields of K...,"previous":P,"time":N[,"key":PUB,"signature":SIG]}
```

| kind | fields | meaning |
|---|---|---|
| `open` | `target` (`heads/main`), `base` (the target's head when opened), `head` (a change), `request` (blob id) | the change asked to land and what it answers. `request` is the text the person or the issue gave; when the head's intent has one, `request` is that intent's prompt, copied once so the proposal does not depend on a change staying readable |
| `update` | `head`, `retry_of` (the head it replaces) | the head moved: a retry or a revision. All earlier decisions stop applying (25.3). The two heads are both in the chain, which is "the two, when there is a retry" |
| `review` | `items` (blob id), `count`, `blocking` | review items, a blob of one JSON line per item: `{"path":P,"decl":D,"severity":"blocking\|note","text":T}` (`decl` and `path` optional). Anyone, agent or person, may add one; a `review` does not decide |
| `decision` | `decision` (`accepted`, `refused` or `changes-requested`), `target`, `head`, `base`, `seen`, `reason` (blob id, optional) | a decision about **one head**, signed (25.3); `target` is in it because the signature covers it (25.3 said so; the table did not) |

The gate results are **not copied**: they are the head change's attestation chain (section 11, #899). A decision records
`seen`, the id of that chain's last link when it was made, so the decision covers exactly the evidence the decider saw; an
attestation added afterwards does not retroactively approve or condemn.

Two writers appending at once: the ref moves by compare-and-swap, one is retried on the other's link, as for attestations.
A proposal is never rewritten and never deleted by a command; `gc` keeps what a proposal ref names.

### 25.2 Commands

| command | what it does |
|---|---|
| `proposal open --target BRANCH --head REV [--request-file F]` | writes `open`; base is the target's head now |
| `proposal update ID --head REV` | writes `update` (refused `proposal-closed` after a merge or a refusal) |
| `proposal review ID --items-file F` | writes `review` |
| `proposal body ID --decision D` | prints the exact bytes a decision of `D` would sign, and their id (25.4) |
| `proposal decide ID --decision D (--key NAME \| --public KEY --signature SIG) [--reason-file F]` | writes `decision` |
| `proposal show ID`, `proposal list [--target B] [--open]` | the proposal's state, derived from the chain: head, base, review counts, the last decision per key, evidence, `mergeable` and, when not, the tag that says why |
| `proposal merge ID` | moves the target to the head by compare-and-swap (25.5) |

`show` prints, for an agent, what to do next as it does for every refusal (section 17): `"next":"decide"|"update"|"replay"|"merge"`, `"open"` for a refused proposal (open a new one) and `"none"` for a merged one. It is `replay` when the head does not
descend from where the target is, and `merge` only when the newest decision accepts on the base the target is at. Its `base` is the one the newest decision names or, before any, the one a decision made now would name (`tests/commands/vcs_proposal_moved.sh`).

### 25.3 A decision is a signature over one head

The signed bytes are the record up to and including the key, closed with `}`, as for an attestation: so the signature
covers `proposal`, `decision`, `target`, `head`, `base`, `seen`, `reason`, `previous` and `time`. A decision is therefore about the
exact tree that would land (a head) on the exact base it was read against, with the evidence it saw. An `update` makes every
decision before it **stale**: `proposal merge` considers only decisions after the last `update`, and `show` lists the earlier
ones as `stale`. This is the answer to the 24 of 38: a head that changed is a head nobody approved.

**Who may decide.** `.cancho/vcs/approvers/BRANCH` lists public keys (a file of the store, as `keys/required`). A branch
with such a file is *gated by proposals*: `record`, `revert`, `merge`, `push`, `pull` and `reset-ref` onto it are refused
**`proposal-required`**, naming the command that would do it (`proposal merge`). The two limits of `keys/required` apply and
are said again: whoever can write `.cancho/vcs` can empty the file, and the file is not in the tree; a policy carried by a
signed parent change is the stronger form, not built (the same as 24.1). The approver is not any trusted key:
`keys/trusted` says whose attestations a reader believes, `approvers/BRANCH` says who may let the branch move, and an agent
key that signs attestations is not on it unless a person put it there.

**No self-approval.** A decision whose key is also the key of the proposal's `open` or `update` record, or of an attestation
of the head, is refused `self-approval` when the branch's file says `distinct` (a line `distinct` in it); by default a
branch may be one person's. The refusal carries the key and the record it duplicates.

### 25.4 The signer need not be here

P6 says the store never asks for a secret. A person's phone (alpibrusl/cancho-forge#149's buttons) holds the key and the
store does not. `proposal body ID --decision accepted` prints the bytes to sign and their id; the phone signs them;
`proposal decide ... --public KEY --signature SIG` stores the record after `std.ed25519` verifies it, refusing
`signature-invalid` otherwise. The bytes depend on `time`, so `body` takes `--time N` and `decide` the same value; a body
whose proposal moved in between (a new link, an update) is refused `ref-moved` with the current link, and the phone asks
again. With `--key NAME` the store signs with a key file it holds (section 11), for a person at a terminal.

### 25.5 Merging

`proposal merge ID` moves `target` from `base` to `head` by compare-and-swap (`vcsstore.update_ref`, expected = the base
of the decision), and only if all hold; the first that does not is the refusal:

1. The last `decision` after the last `update` is `accepted`, its `head` is the proposal's head, and its key is in
   `approvers/BRANCH`: else **`proposal-not-accepted`** (or `approver-not-accepted`).
2. No `review` item with `severity: blocking` is newer than that decision: else **`review-open`** (built in slice 3; it does not name the items). A branch with reviewers also needs a review signed by one of them since the last update: else **`review-required`**.
3. The head passes the target's gate with a record in its chain (#899, section 24); until that is built, the built-in
   gate.
4. The target is still at the `base` **the decision names**: else **`proposal-base-moved`**, carrying the target's head. A
   decision names the target's head when it is made, if the proposal's head descends from it, and else the base the proposal
   was opened on, which no longer merges. So a head that descends from the target's new head needs only a new decision, which
   names *that* base; any other is replayed (`replay HEAD --onto BRANCH` on a branch made at the target, section 12), then
   `proposal update`, then a new decision. *(Corrected 2026-12-14, alpibrusl/cancho#1053: as built in slice 2, the base was
   the one of the `open` record whatever was decided later, so a proposal whose target had moved could never merge.)* **A merge never invents a tree nobody
   decided**: that is the reason a base that moved needs a new signature. (Whether a person may sign "accepted for any
   base my merge resolves cleanly" is left out on purpose: it would sign a tree it has not seen.)
5. `--expect` is the target's head the caller read; `ref-moved` as everywhere else.

The merge writes no new change: the target moves **to the head** (a fast-forward of the proposal's own change), so the
history says what was decided. `show` after a merge says `merged`, and goes on saying it when the target moves on (the head is in the target's history); the chain is closed.

### 25.6 What the store does not do here

* It does not say that the person who signed is who they claim. A key is a key (section 11).
* It does not enforce review: `review` is optional, and a decision with no review is allowed. A branch that needs one says it
  by listing a reviewer key in a `reviewers/BRANCH` file (`proposal require BRANCH --reviewer KEY`, built in slice 3, section 25.7).
* It does not replace GitHub: `export-git` and `mirror` render the result; a proposal page is a rendering of `show`
  (P8), and nothing here opens a PR.
* A key lost or taken: removing it from `approvers/BRANCH` stops new decisions; a decision already made is a fact in the
  chain and stays valid for what it signed. A revoke list is not built.

### 25.7 Slices, and what each measures

1. **Built:** the record kind, `proposal open --target BRANCH --head REV [--request TEXT]`, `update ID --head REV`, `body ID --decision D --public KEY [--reason TEXT] [--time N]`, `decide ID --decision D (--key NAME |
   --public KEY --signature SIG) [--reason TEXT] [--time N]`, `show ID`, `list [--target BRANCH] [--open]`, and `verify` of every chain (a record that is not its id, not a record of this module, signed wrongly, of another
   proposal, or a chain that does not start at its name is `chain-broken`); `vcsproposal.cho`, `tests/commands/vcs_proposal.sh`. **What differs from the design above, corrected here:** the request and the reason are
   given as text (`--request`, `--reason`) and stored as a blob, not read from a file (`--request-file` and `--reason-file` are not built); the `review` kind and `proposal review` are not built (slice 3), so a record
   is `open`, `update` or `decision`; a refused decision closes the proposal (`proposal-closed` on `update` and `decide`), which the design said only for `update`; `show` prints `next` (`decide`, `update`, `merge` or `open`)
   but no `mergeable` (there is no `merge` to ask it of); a decision is read back only if it is signed, an `open` or an `update` may be. **Not enforced:** who the key is (no `approvers/BRANCH`), `distinct`, and the
   base and the head of a decision against the target: slice 2. **Measured** *(2026-12-09, Linux x86-64)*: a signed decision is 615 bytes in the store (690 with a reason), an `open` 301; `show`, `decide` and `verify` of
   a proposal of 11 records take 5 to 9 ms each (the target was under 50). The bytes `body` prints are the bytes signed: a signature OpenSSL made over them, with a seed that is not given to the store, is accepted by
   `decide --public --signature` and gives the same record id as `decide --key` with that seed (the test pins both); one changed digit is `signature-invalid`. `seen` is empty for a head with no attestations (the
   test's heads have none); a head with attestations is not tested yet.
2. **Built:** `.cancho/vcs/approvers/BRANCH` (public keys, one per line, and an optional `distinct` line), `proposal require BRANCH [--approver KEY] [--distinct] [--clear]`, `proposal merge ID [--expect CHANGE]`, and the guard:
   `vcsstore.update_ref` and `delete_ref`, the choke point of every command, refuse **`proposal-required`** (status 84) for `heads/NAME` when `approvers/NAME` exists; only `proposal merge` (`update_ref_approved`) passes.
   The test goes through `record`, `branch delete`, `replay`, `pull` and `push`. Refusals in the order they are checked: `proposal-closed` (a merged proposal, as a refused one), `proposal-not-accepted`
   (no decision of an approver on this head, or the newest is not an acceptance; stale decisions after an `update` do not count), `self-approval` (with `distinct`, a key that has signed an attestation of the head,
   by `vcsattest.examined`), `gate-not-passed` (the target has a gate and no passing attestation of the head), `proposal-not-fast-forward`, `proposal-base-moved`, `ref-moved` (`--expect`). **What differs, corrected here:**
   approvers are set by `proposal require`, one `--approver` per call; `review-open` and `approver-not-accepted` are not built (no review kind); the merge moves the **ref only**: a working copy on the target is
   not updated, so `switch --discard` follows; branch names with a `/` or a leading `.` have no approvers; `reset-ref` does not exist and `revert` against a gated target is not tested. **Measured** *(2026-12-09)*: two
   concurrent `proposal merge` of one proposal, 5 rounds: one merged and one refused every round, and the branch was at the head each time (`vcs_proposal_merge` M8).
3. **Built:** the `review` record, `proposal review ID --text TEXT [--severity blocking|note] [--path P] [--decl D] [--key NAME] [--time N]`, `.cancho/vcs/reviewers/BRANCH` (public keys, one to a line) set by `proposal require BRANCH --reviewer KEY`
   (and removed by `--clear`), `show` with `blocking` and `reviews` (each `stale` after an update), and two refusals of `proposal merge`: **`review-open`** (a `blocking` review of the current head is newer than the newest decision of an
   approver: the approver decides again after it) and **`review-required`** (the branch has reviewers and no review signed by one of them was written since the last update). Test: `tests/commands/vcs_proposal_review.sh` (R1 to R4).
   **What differs from the design above, corrected here:** one item to a record, not a blob of lines: a record is `{"proposal","kind":"review","head","severity","text","previous","time"[,"key","signature"]}`, `text` the id of a blob that
   holds the item's line (`{"path":P,"decl":D,"severity":S,"text":T}`, `path` and `decl` only when given), so `count` and `blocking` are not fields; an item is not read from a file (`--items-file` is not built); a review is signed only by
   `--key NAME` (the `body` and `--public --signature` way of a decision is not built for it), and an unsigned review is allowed and counts for nothing on a branch with reviewers; `show` prints the blob's id and no command prints the item
   (the store's own object reader does). A review names the head it was written about and is **stale** after an `update` as a decision is. **Measured** *(2026-12-09)*: a signed review is 566 bytes in the store, an unsigned one 350.
   **Not built:** the rendered proposal page for `export-git` (a rendering of `show`, P8), printing the items of a review, a review of a head other than the current one, and `review-open` naming the items.

Refusal tags built: `review-open`, `review-required`, `proposal-required`, `proposal-closed`, `proposal-not-accepted`, `proposal-base-moved`, `proposal-not-fast-forward`, `self-approval`, `gate-not-passed`. Not built: `approver-not-accepted`.

## 26. Issues: a typed intent whose *done* is a proof at the head (#896) *(built: the object, its commands, `status` and `list` with states; the Forge intake, which is in another repository, is not)*

An issue on GitHub is closed by a person ticking a box, which says nothing about the code. `docs/vcs-agent-first.md` P4 says
the alternative: an issue is **done when a named proof holds at the head**, not when someone closes it. This section says
what an issue is in the store, what a proof is, and what `issue status` answers. Section 26.8 says in
what slices it is built (slice 1: the chain, `open`, `amend`, `withdraw`, `show`, `list`, the proof parser, `verify`, `log --issue`
by prefix; slice 2: `status`), and 26.7 what it does not claim.

**What exists, read 2026-12-10.**

* A change's intent has an `issue` string (section 3) that `record --intent-issue S` writes and `log --issue S` filters by.
  It is free text today (`7`, `gh:alpibrusl/cancho#896`): nothing says what it names.
* An attestation (section 11) is a record in the chain of one **change**: `gate` (a name: `check` and `sign` are the built-in
  ones, `gate run` writes the name the branch's gate declares, `attest --gate NAME --status N` writes any), `status`, the
  `command`, an `output` blob, and a signature when a key signed it. `vcsattest.examined(change, gate, key)` already answers
  "does the chain of this change hold a link of gate G with status 0, and is one of them signed by KEY" (it is what
  `proposal merge` asks, section 25.5).
* A claim (section 22) is a lease on a name; `issue-900` is the name an agent takes today so two agents do not take one issue.
* Forge's intake reads issues with `gh issue list` and writes `pr.md` for GitHub (section 25); it has no way to ask the
  store whether an issue is done.

**Measured** *(2026-12-10, Linux x86-64, a store of 201 changes, each with one `tests` attestation and the intent `issue 7`)*:
`verify` of the whole store (every chain of every change read and checked) takes 27 ms; `log --issue 7` over the 200 changes
takes 12 ms; `attestations` of one change takes 6 ms as a process, which is its start. So reading one chain per change while
walking a history costs well under a millisecond a change at this size, and `status` can afford to walk (26.3); a store of
thousands of changes is not measured.

### 26.1 The object: a chain of records, as a proposal is

An issue is **a chain of immutable records** under the ref `issues/ID`, `ID` the id of the first record, built with the same
rules as a proposal (section 25.1): one line of JSON in a fixed order, `previous` names the one before, a record is read back
only if it is byte for byte what the writer writes, `verify` walks every chain, two writers race by compare-and-swap. A new
object kind `issue`.

```
{"issue":ID,"kind":K,...fields of K...,"previous":P,"time":N[,"key":PUB,"signature":SIG]}
```

| kind | fields | meaning |
|---|---|---|
| `open` | `title` (blob id), `body` (blob id, may be empty), `proof` (blob id: the predicates, 26.2), `source` (text, may be empty: `gh:alpibrusl/cancho#896`, where it came from) | the issue and what would show it done |
| `amend` | `proof` (blob id) | the predicates changed. Earlier ones stay in the chain: an issue whose proof was made easier shows it |
| `withdraw` | `reason` (blob id) | someone says it will not be done (a duplicate, a wrong request). **Not** `done`: 26.3 |

`done` is **not a record**. Nothing a person writes makes an issue done; `status` derives it from the store (26.3). That is the
whole difference from a box ticked. A record may be signed (`--key NAME`) and is not required to be: whoever may write the store
may write an issue, as for a claim; an issue is not a decision, so it has no approvers.

The intent's `issue` field names an issue by its `ID` (or a prefix of it, as `--expect` takes one) once the issue exists;
text that is not an id (`7`) stays what it is, an external reference, and `log --issue` matches it as it does now. Nothing
checks that a change's `issue` names an issue of the store: an agent may work for an issue the store has not heard of.

### 26.2 The proof: one kind of predicate, read from the chain

A predicate is a line of the `proof` blob. **One kind**:

```
gate NAME            # the head change has an attestation of gate NAME that ended with status 0
gate NAME KEY        # the same, and a link of NAME in that chain is signed by KEY (64 digits)
```

The two forms are what `vcsattest.examined` answers; nothing new is read. "A named test passes" is `gate test-NAME`, a name
the person who writes the test's runner gives the attestation (`attest --gate test-NAME --status 0`); "a named check passes" is
`gate check` (the built-in one) or any other name. There is no `run` predicate: **`status` never runs anything.** To prove, one
runs the gate that exists (`gate run BRANCH --change REV`, section 24) or a test runner and `attest`; the proof is then in the
chain and `status` reads it. This keeps `status` at the cost of reading (26.3), and keeps "who ran what, with which command and
environment" where section 24 put it. The kinds are kept few on purpose, as the issue asks; a second kind (a path exists, a
declaration has a signature) would be read from the tree and is **not designed here**.

An `open` with an empty `proof` is allowed (an issue is written before its proof is known) and is never done (26.3,
`no-proof`). A predicate is at most 128 bytes, a proof at most 32 lines; a line that is none of the two forms is refused
**`proof-invalid`** naming the line.

### 26.3 What `issue status` answers

`issue status ID [--branch B | --change REV]`: the head is the tip of `B` (default: the current branch) or `REV`. It reads the
proof, then for the head and, walking the first parents back, for each change up to a bound (`--depth N`, default 200, at most
4096), asks each predicate. The answer is one of:

| `state` | when | what it also says |
|---|---|---|
| `done` | every predicate holds at the head | `at` (the head), `since` (the oldest change of the unbroken run of changes, ending at the head, at which every predicate holds) |
| `stale` | the predicates hold at an older change on the walk and not at the head | `proved_at` (the newest such change), `distance` (how many changes after it), `failing` (the predicates that fail at the head) |
| `open` | no change on the walk holds them all | `failing` (at the head), `held` (the ones that do hold at the head) |
| `no-proof` | the proof is empty | `next`: `amend` |
| `withdrawn` | the chain has a `withdraw` | `reason` |

**Why `stale` exists.** An attestation belongs to one change. A change recorded after the proof has no attestation yet, so
"holds at the head" would flip from true to false at every commit and an issue would be done only until the next change. The
state says it as it is: the proof is of an older change, `distance` changes ago, and **`next` is `prove`** (run the gate on the
head). Whether the changes since touched what the proof was about is not something the store can say; an agent or a person
reads `distance` and the changes. This is the cost of per-change attestations and is stated, not hidden (section 11).

`status` prints, as every answer does, `next`: `prove` (`stale`, `open`), `amend` (`no-proof`), `none` (`done`, `withdrawn`).

### 26.4 Commands

| command | what it does |
|---|---|
| `issue open --title T [--body TEXT] [--proof LINE].. [--source S] [--key NAME]` | writes `open`; prints the id. `--proof` once per predicate |
| `issue amend ID [--proof LINE].. [--key NAME]` | writes `amend` with the new full set (not a delta) |
| `issue withdraw ID --reason TEXT [--key NAME]` | writes `withdraw` |
| `issue status ID [--branch B \| --change REV] [--depth N]` | 26.3 |
| `issue show ID` | the records, the proof as it is now and as it was, the source |
| `issue list [--open \| --done] [--branch B]` | the issues of the store, each with its state at the tip of `B` (one walk per issue, so a list is bounded by `--depth` and the count) |

`log --issue ID` matches the intent `issue` by id or prefix (26.1); that is how an agent finds the changes made for an
issue. `claim take issue-ID` (section 22) is unchanged: a claim is a lease on a name, and an issue's id is a name.

### 26.5 Forge, and GitHub

Forge's intake can read `issue list` and `issue show` instead of `gh issue list`, and, for an issue whose `source` is a GitHub
reference, close it there when `issue status` says `done` (Forge does the closing; this store never writes to GitHub). An
issue Forge reads from GitHub is written with `issue open --source gh:OWNER/REPO#N`, so one issue is one id whichever side
it was seen from. How a company of agents behaves with this is not measured (alpibrusl/cancho-forge#153 would).

### 26.6 With proposals

A proposal (section 25) may later ask that the issues its head names be `done` before `proposal merge`; that is a
`merge` rule that reads this status and is **not designed here**: it would make a merge depend on a proof of an issue a person
or an agent named in a free-text field, and 26.1 says that field is not checked.

### 26.7 What this does not claim

* **A passing proof is not a solved issue.** `done` says the named gates passed on the head; a gate that checks nothing
  (`check` on a change with no test) passes. The person who writes the predicate chooses what it asks; the store records it.
* **Attestations are believed as far as the store is** (section 11): an unsigned link is believed; `gate NAME KEY` asks for a
  signature, and it is the only form that does.
* **Whoever can write `.cancho/vcs` can write an attestation** of any gate name, and so can make a predicate hold. The same
  limit as `keys/required` (section 11) and a gate (section 24.1): a policy carried by a signed parent change is the stronger
  form, not built.
* **`stale` is not `done`.** An issue whose last proof is `distance` changes old is not reported done.
* **Nothing checks that a change's `issue` names an issue of the store** (26.1).

### 26.8 Slices, and what each measures

1. **Built.** The object: the record kinds, `issue open|amend|withdraw|show|list`, `verify` of every chain (`vcschain.check_family`,
   `verify` counts `objects.issue`), the predicate parser; `log --issue ID` by prefix. The chain reader and writer of
   `vcsproposal.cho` was **moved to a module both use**, `vcschain.cho`, with the family (proposal, issue) as a parameter:
   the two have the same record layout, the same signed-tail check and the same load loop, and the duplication test
   (`tests/commands/duplication.sh`) refuses a second copy. The proposal tests print what they printed before the move.
   **Measured** (2026-12-10, Linux x86-64): an `open` with a source (`gh:o/r#1`) is **233 bytes** (a proposal's is 301); `verify` of a
   store with 200 issues and 402 blobs takes **12 ms**, `issue list` of the 200 takes 8 ms (both as processes, the start included).
   **Where it differs from 26.1 to 26.4, corrected here:**
   * `list` prints each issue's `id`, `records` and `state`, and that state is only `open` or `withdrawn` (not withdrawn);
     `--open` hides the withdrawn ones; `--done` and `--branch` come with `status` (slice 2), because they need the walk.
   * A command takes the **whole id** (64 digits); only `log --issue` takes a prefix, 4 to 63 digits of `0-9a-f`, matched against an
     intent `issue` that is itself 64 digits. Any other `issue` text matches exactly, as before.
   * `show` prints the title, the body (`null` if none), the source, the proof as lines, and `proofs`, every proof the chain
     held (`open` and each `amend`, newest first, as blob, record and time), and `withdrawn` (the reason) when it is.
   * A predicate's name is letters, digits, `-` and `_`, at most 64 bytes, **as an attested gate's name is** (`attest --gate` refuses a
     `:`, so the `test:NAME` of 26.2 could never have been written: it is `test-NAME`); a key is 64 hex digits.
     `--proof` repeated is read as a gate's `--arg` is (`vcsgate.collect`, now taking the word to start from).
   * `amend` with no `--proof` writes an empty proof: the issue then has no proof (`no-proof`, slice 2).
2. **Built.** `issue status ID [--branch B | --change REV] [--depth N]`: the five states, read from the attestations along the first
   parents (`vcsattest.examined` per change and predicate); nothing is run. The head is `--change`, else `--branch`, else `HEAD`;
   `--depth` is 1 to 4096 changes, default 200, and counts the head as the first. `done` also says `since`, `stale` says
   `proved_at` and `distance`, `open` and `stale` say `failing` and `held`. **Measured** (2026-12-10, Linux x86-64, a history of 2000
   changes, one passing attestation of the proof's gate on change 1800, as processes): `status` at the default depth 13 ms; a walk
   of the whole history to depth 4096 with no proof anywhere 79 ms; 100 changes back to a proof 62 ms with the revision named by
   `~1900`; `stale` is reported for the change after a proof (test `vcs_issue_status`). **Corrected here:** a gate name is letters,
   digits, `-` and `_` (see slice 1), and when the walk ends at `--depth` with no change holding the proof the state is `open`, as 26.3
   says, though a proof may be further back: `--depth` says how far to look.
3. **Built** (the part in this repository). `issue list [--open | --done] [--branch B | --change REV] [--depth N]`: each issue of the
   store with its state at the head (`vcsissue.state_of`, the same walk as `status`, `walked`). `--open` shows the issues neither
   done nor withdrawn (slice 1 hid only the withdrawn: corrected), `--done` the done ones, both together are refused
   `bad-argument`; a bad `--branch` or `--change` is refused `bad-revision`, and in a store with no change yet every issue with a
   proof is `open`. **Measured** (2026-12-10, Linux x86-64, 201 issues, a history of 2000 changes, none of the proofs attested, the
   worst case): `list` at the default depth 0.74 s, at depth 4096 7.1 s. That is the cost the design said (one walk per issue, so
   bounded by `--depth` and the count): about 3.7 ms per issue per 100 changes walked. The walk reads the attestation chain of each
   change once per issue and predicate; reading each change's chain once for all issues is the obvious saving and is **not built**
   (follow-up). **Not built:** the Forge intake reading `issue list` and `issue show`, and the note for a `merge` rule (26.6): the
   first is alpibrusl/cancho-forge's to do, the second is not wanted yet.

Refusal tags, built: `issue-not-found`, `issue-closed` (a record after a `withdraw`), `proof-invalid`, `no-proof` is a
state and not a refusal.

## 27. Budgets: what may be spent on an issue or a branch, enforced by `record` (#907) *(slices 1, 2 and 3a built: the object, the sums, `record` refusing, and `log --sum`; the lock for the issue-budget race is not)*

Section 19 stores what a change cost, in the change's intent. A **budget** is the other half: a person says how much may be
spent on an issue or a branch, and `record` refuses the change whose recorded usage would take the total over it. The budget
belongs with the work, in the store, not in one tool's journal (today Forge keeps its spend ceilings in its own journal, and
any other agent tool would have to repeat them). 27.7 says in what slices; slice 1 (`budget allow|set|show|list|clear`, the sums, `verify`) and slice 2 (`record` refusing) are built.

**What exists, read 2026-12-11.** A change's intent may hold `usage` (section 19): `input_tokens`, `output_tokens`, `calls`
(whole numbers, at most 18 digits) and `cost` (text, `D` or `D.D`, at most 32 bytes) with `prices` (the name of its table).
`record --attempt TASK` (section 20) keeps a change that is on no branch; `replay` copies none of the usage (it was paid
for once). Nothing sums usage: section 19 left it to this section. An intent's `issue` is free text (section 26.1), an id
or prefix when it names an issue of the store.

**Measured** *(2026-12-11, Linux x86-64, a store of 2000 changes on one branch, as processes)*: reading every change of the
branch and filtering by its intent (`log --issue 7 --limit 100000`) takes **99 ms**, about 0.05 ms a change; printing the
same changes (`log`) takes 835 ms, which is the output and not the walk. So summing usage by walking the branch costs well
under a millisecond a change, and a sum over 2000 changes is a tenth of a second, which is paid by each `record` that has a
budget to check (27.4). A history of tens of thousands of changes is not measured: 27.1 bounds the walk so it need not be.

### 27.1 What is counted, and what is not

A budget has a **unit**, one of:

| unit | the total is | counted from a change's usage |
|---|---|---|
| `tokens` | whole number | `input_tokens + output_tokens`, a missing one as 0 |
| `calls` | whole number | `calls` |
| `cost:PRICES` | decimal text | `cost`, **only** when the change's `prices` is `PRICES` |

* **Only usage a caller recorded is counted.** A change with no `usage`, or without the member the unit needs, adds nothing.
  The store cannot know what a model call cost; it holds the number the caller wrote (section 19). A budget is therefore a
  **bound on recorded usage, not on spend**: an agent that records no usage evades it, and the answer of `budget show` says
  `unrecorded` (how many changes in the scope say nothing of the unit) next to `spent`, so the evasion is visible and not
  hidden. Making usage mandatory for a scope is **not designed here** (it would stop a person recording by hand).
* **A cost is summed only inside one price table.** A change whose `prices` differs from the budget's `PRICES`, or that has a
  `cost` and no table, is **not added** and is counted in `skipped`. Two tables are two units: the store does not convert.
* **Decimal text is added exactly**, digit by digit, as text, with no floating point (section 19: the store has none in a
  change). The sum and the limit are compared as decimals; a limit and a total keep at most 32 bytes, so a change whose
  addition would pass that is refused `bad-argument`, not rounded.
* **Replays count nothing** (section 19: no usage), so a replay never counts twice. **Reverts** record none.
* **Attempts count** (section 20): an attempt is a change that was paid for, refused or not, so it is in the total of its
  **issue** (below). An attempt is on no branch, so it is **not** in a branch's total: the branch's budget bounds what was
  recorded onto it, and the work spent on attempts that were never promoted is the issue's budget's to bound. Stated, because
  a branch budget alone does not bound what an agent spends trying.

### 27.2 The scope, and what is summed for it

| scope | written | the total is |
|---|---|---|
| `issue ID` | an issue of the store (section 26), the whole 64-digit id | every change whose intent `issue` is `ID` or a prefix of it (26.1), on any branch, **and every attempt** whose intent says so, counted once |
| `branch NAME` | a branch (letters, digits, `_ - . /`) | every change on the branch's first parents from its tip back to `since` |

`since` is the branch's tip **when the budget was set**, so a budget on a long-lived branch bounds what is spent from then, and
the walk is as long as the work since, not as long as the history (27.4 measures it). An issue's budget has no `since`: it is
the whole issue, found by the intent's `issue` field, which means **a change that names no issue is outside every issue
budget** (section 26.1 says that field is not checked). It is the same evasion as unrecorded usage and is stated, not closed.

### 27.3 The object, and who may set it

A budget is **one record per scope**, stored as a blob and held by the ref `budgets/issue/ID` or `budgets/branch/NAME`; the
ref's log keeps every earlier record (as a claim's does, section 22), so a raise or a lowering is history, not a rewrite.

```
{"budget":"issue ID","unit":"tokens","limit":"500000","since":C,"time":N,"key":PUB,"signature":SIG}
```

`limit` is text (a whole number, or a decimal for a cost), `since` the branch tip at the time (empty for an issue). The record
is **signed**, as a decision is (section 25.3), and it is **not valid unsigned**: a person sets a budget with
`budget set SCOPE --unit U --limit L --key NAME`, and the signer must be listed in the file `budgeters` (a list of keys, written
by `budget allow KEY`, as `approvers/BRANCH` is written by `proposal require`). So the agent that is bounded cannot raise its own
limit by writing a record, unless its key is in `budgeters`; and `budget set` by a key that is not listed is refused
**`budget-not-allowed`**. The limit this does not hold: whoever can write `.cancho/vcs` can write `budgeters`, the same limit as
`keys/required` (section 11) and a gate (section 24.1); a policy carried by a signed parent change is the stronger form, not built.

A raise and a lowering are both a `set` by a listed key; `budget clear SCOPE --key NAME` deletes the ref (the log keeps it). **Corrected
when built:** a `set` over a budget that exists **keeps its `since`**, so a raise does not forget what was spent before it (the first
reading, that `since` is the tip at every `set`, would have made a raise a reset); to start a count again, `clear` and `set`. `clear`
too needs a listed key. A `--time N` (seconds) may be given to `set` and `clear`, as it is to the other commands, so a test is exact.
`verify` reads every budget: a record that is not byte for byte what `set` writes, a signature that does not hold, or a key that is
no longer a budgeter is a `chain-broken` problem.

### 27.4 What `record` refuses

`record` (and `record --attempt`), when a budget applies to the change it is about to store, adds the usage of this change to the
total of its scope and **refuses with `budget-exhausted`** when the sum is **over** the limit (equal is allowed); nothing is
stored and the branch does not move. The refusal carries `scope`, `unit`, `limit`, `spent` (before this change), `this` (what
this change adds), `skipped` and `unrecorded`. Which budgets apply: the branch's (the branch `record` moves), and the issue's
(the intent's `--intent-issue`, when it names an issue that has a budget by its whole id or by a prefix that is one). Both are
asked; the first over is the one named. A change with no usage adds 0 and is **not** refused, even if the scope is already
over: refusing it would stop the person who has to record the note that explains the overspend, and 27.1 says what an agent that
omits usage does. `replay` and `revert` record no usage and are not refused.

**Built (slice 2, `vcsbudget.ask`, called by `vcsrecord.changed` before the gate runs):** the refusal is the tag `budget-exhausted` with the
members above; it is asked also under `--dry-run`, which then says what the record would; a change with no `--usage-*` is not asked at all;
a budget whose record is not sound, or whose key is no longer a budgeter, refuses **`budget-invalid`** (it fails closed: an unsound budget
must not switch itself off); an issue is found among the budgets by the prefix the intent names (the first match); the branch's budget is
not asked for an attempt, which is on no branch (27.1). `replay` and `revert` pass no usage and are never asked.

The ask reads one ref per budget (a scope with no budget costs the one miss) and walks as 27.2 says. Because `since` bounds the
branch walk and an issue's walk is the changes that name it, the cost is the 0.05 ms a change measured above, paid on the
changes of the scope.

### 27.5 Commands

| command | what it does |
|---|---|
| `budget allow KEY` / `budget allow --list` | adds a key to `budgeters` (the file `.cancho/vcs/budgeters`, one key to a line); lists them |
| `budget set SCOPE --unit U --limit L --key NAME` | writes the signed record; refuses `budget-not-allowed`, `bad-argument` (a scope that is none, a unit, a limit not of its form: a whole number of at most 18 digits for `tokens` and `calls`, a decimal of at most 32 bytes for a cost; PRICES is 1 to 64 letters, digits, `-`, `_`, `.`), `issue-not-found`, `bad-revision` (a branch with no change), `ref-moved` |
| `budget show SCOPE` | the record, and `spent`, `skipped`, `unrecorded`, `remaining` read now |
| `budget list` | every budget, by scope, each with `spent` and `remaining` (one walk each, bounded as 27.4) |
| `budget clear SCOPE --key NAME` | the ref is deleted; the log keeps it; `budget-not-found` when there is none |

A sum that would pass 32 bytes is refused `bad-argument` by `show` and `list` (nothing is rounded); a record that is not sound is `budget-invalid`.

### 27.6 What this does not claim

* **It is a bound on recorded usage.** An agent that records no usage, or records a low one, is not stopped (27.1).
* **It does not meter.** The store learns of spend at `record`, after the model calls were made: a change may take a scope
  over the limit by one change's usage before the next is refused. The refusal is of the **next** record, not of the spend.
* **A signed record is believed as far as `budgeters` is** (27.3), and `budgeters` is a file of the store.
* **Two agents recording at once** each see the total before the other: the branch's compare-and-swap (section 5) makes one
  `ref-moved`, so a branch budget is not passed by a race; an **issue** budget can be, by one change per racing agent, because
  two branches are two refs. Closing that needs a lock on the budget, which is **not designed here**.
* **Money is the caller's number** in the table's unit (section 19). Nothing here knows a price.

### 27.7 Slices, and what each measures

1. **Built** (`vcsbudget.cho`, `vcsbudgetsum.cho`, test `vcs_budget`). The object: `budget allow|set|show|list|clear`, the signed record, `budget-not-allowed`, the sums of 27.1 (`tokens`, `calls`,
   `cost:PRICES` with exact decimal addition), `verify` of the budget refs. **Measures:** the size of a record, `show` over a
   branch of 2000 changes and over an issue with 200 changes and 50 attempts, and that decimal addition is exact on the
   corner cases (a carry, 32 bytes, two tables). **Measured** *(2026-12-12, Linux x86-64, as processes)*: a record of a branch scope
   is **360 bytes** in the store (the 217-byte signed tail is most of it); `budget show branch main` over **2000 changes** with usage
   takes **32 ms** (0.016 ms a change, a third of the 0.05 ms measured above, because only the intent's usage is read and nothing is
   printed per change), and `budget show issue ID` over **200 changes that name the issue and 50 attempts** on a branch of 2000
   changes takes **37 ms** (the chains are walked until they meet a change an earlier chain walked, so the 2000 are walked once).
   `0.99 + 0.01 + 9999999999999999999999999999.99` is `10000000000000000000000000000.99` (32 bytes, exact), and one more
   29-digit cost passes 32 bytes and is refused, not rounded; two price tables are two sums (`skipped` says how many changes
   were of the other). The test also shows an attempt counted once, a change that names the issue by a 12-digit prefix counted, and
   one that names another issue not counted.
2. **Built** (test `vcs_budget_record`). `record` and `record --attempt` refuse with `budget-exhausted` (27.4): both scopes, `this`, `skipped`, `unrecorded`,
   replays and reverts untouched. **Measured** *(2026-12-12, Linux x86-64, as processes, the 20 records after 1980 changes with usage)*: a `record` with
   no budget takes **5 ms**, with a branch budget set at the first change **32 ms**: **27 ms more** at 2000 changes, which is `budget show`'s
   walk (0.016 ms a change) and grows with the changes since `since`; a budget set at the tip walks nothing. A branch that is long-lived and
   budgeted should have the budget set again by `clear` and `set`, which starts the count at the new tip.
3a. **Built** (`vcslogsum.cho`, test `vcs_log_sum`, #998): `log --sum`, section 19.1. It shares the sums of slice 1.
3b. A lock for the issue-budget race (27.6): **not built**, and not designed.

Refusal tags, all built: `budget-exhausted`, `budget-not-allowed`, `budget-not-found`, `budget-invalid`.
