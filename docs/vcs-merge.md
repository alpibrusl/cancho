# A structural merge by declaration (#520)

Status: **slices 1 to 5 and the op records (step 4) are built; several files per directory (step 6) is design.** The claims in §2 were measured on `cancho vcs sync` of this commit
(a scratch git repository per scenario, `git merge` of two branches); the claims in §3 are the design and are not
yet measured. This is the design the issue asks for (`CLAUDE.md`: the design is written before the code).

## 1. What is asked

Issue #520 (from `cancho-code`, which builds a program as a plan of functions and wants to build independent ones in
parallel, each by its own agent in a private copy): a merge of N variants of one program against a common base, **by
declaration identity**, as a command or a library function:

- a declaration changed (added, body-modified, removed) by one variant and untouched by the others is taken;
- the same declaration changed differently by two variants is a **named conflict**, never a silent pick;
- imports and the `module` header merge as a set; a name clash between two *added* declarations is a conflict;
- the result is gated (`cancho check`) and reported with the op records it implies;
- deterministic: the same inputs give the same bytes.

## 2. What exists, measured

`cancho vcs sync` writes `.cancho/ids.txt`, one line per declaration, sorted by its key `fn <module> <name>`, as
`fn <module> <name> <sig-hash> <body-hash>`. `docs/vcs.md` §8 said that an ordinary `git merge` of two branches
"resolves as text" and that "a conflict lands on exactly the declarations that genuinely collided". Four scenarios,
each a scratch repository with one `m.cho` as the base (`f`, `k`, `g` in A, C and D; `a`, `k`, `z` in B), and each
variant is one commit on its own branch:

| scenario | the two branches | `git merge` result | what it shows |
|---|---|---|---|
| A. disjoint, adjacent in key order | `a` changes `f`; `b` changes `g` (`f`, `g` are neighbours in `ids.txt`) | **conflict** in `.cancho/ids.txt`; `m.cho` merges clean | a conflict on declarations that did not collide |
| B. disjoint, not adjacent | `a` changes `a`; `y` changes `z`; `k` (unchanged) between them | **clean** | the claim holds here |
| C. the same declaration, changed differently | `a` changes `f` to 10; `c` changes `f` to 99 | **conflict** in `.cancho/ids.txt` and `m.cho` | a real collision, but a textual conflict, with no name for it |
| D. two added declarations with one name | `p` and `q` each add `h` with different bodies | **conflict** in `.cancho/ids.txt` and `m.cho` | a name clash, textual, not named |

So the claim in `docs/vcs.md` §8 is **false as stated**: the key order decides what git sees as one hunk, not the
source's; A is a conflict between declarations that did not collide. The claim is true for B. It is corrected in place
in `docs/vcs.md` §8. The text merge is still useful: it never picks silently (C and D conflict), and it is a
starting point for §3, which does the per-declaration decision git cannot.

## 3. Design

**Identity.** A declaration is its key `(module, name)`, as `ids.txt` sorts it, with a signature hash and a body hash
(`cancho-id`, unchanged). Three values per key for each of base `B` and variants `V1..Vn`: absent, or
`(sig, body)`.

**The decision for one key `k`.** Let `changed_i` be `V_i[k] != B[k]` (an addition, a body or signature change, or a
removal counts).

1. No variant changed `k`: keep `B[k]` (kept, or absent).
2. Exactly one variant changed `k`, or several changed it to the same value: take that value (or the removal).
3. Two or more variants changed `k` to different values: a **conflict** `conflicts-open` (the tag `docs/vcs-cli.md`
   already reserves for merges, not yet produced) naming `k`, and each variant's value. Nothing is written for `k`.
4. `k` absent in `B` and added by two or more variants: identical values merge as one addition; different values are
   case 3 (a name clash between added declarations).

**Imports and the `module` header.** Imports are merged as a set, in sorted order. The `module` line must agree across
variants; if it does not, that is a conflict naming the header.

**The result.** The merged program is written only if `cancho check` accepts it (the gate). A candidate that does not
check is refused with `gate-failed` and nothing is written, as `cancho vcs record` refuses a change that does not check
(`docs/vcs-cli.md` §17). The
merge reports the op records it implies (`AddFunction`, `ModifyBody`, `RemoveFunction`, the kinds `vcs sync` already
writes), so the merged history is the same op log a single writer would have produced.

**Determinism.** The output order is the base order for keys in the base, then the added keys in variant order, then
by key. The same inputs give the same bytes; this is a claim to measure, not one yet.

**Interface.** Library first: a pure function `(base, variants) -> (merged, conflicts)` over the program texts. Then
the command `cancho vcs merge --base DIR VARIANT... -o OUT`, exit 0 on a merge, 1 on conflicts or a refused gate, with
the conflicts as a JSON array in the document, as every refusal of `cancho vcs` is (`docs/vcs-cli.md` §17).

**Not in this design.** Concurrency primitives, locking, a server: the issue asks for none of them, and a pure
function is enough.

## 4. What is not measured yet

- the cost of N variants (the implementation measures it on the program of `tests/commands`);
- the determinism of the bytes across Linux and Darwin;
- whether the gate of the merged program agrees with the gate of each variant on the same declarations.

## 5. Decisions

Taken on the owner's word, 2026-12-01 ("follow your recommendation"), with the defaults proposed here:

- **Where the output goes:** a new directory `OUT`. The base directory is not written in place.
- **Signature changes:** a changed signature conflicts when two variants change it, as a body change does. A changed
  signature with an unchanged body is one change, as `vcs sync` counts it today.
- **Library first:** the library function is the first slice; the command waits for it.

## 6. Slices

1. This design (documents only). Index row in `docs/README.md`; correction in `docs/vcs.md` §8.
2. **Built.** The decisions of §3 over the declaration views of `vcsdecl.view` (one line per key, `KEY`, the signature id
   and the body id): `compiler/vcsmerge.cho`, `decide`. Measured by `tests/commands/vcs_merge.sh` on
   `tests/vcs_fixtures/merge/driver.cho`: A (both changes taken), C (a conflict on the changed declaration, the other
   taken), B (both taken with an unchanged key between them), D (a conflict on the name added twice), a removal, and no
   change. Slice 2 decides *which* declarations are taken or conflicting; it does not write text.
3. Writing the merged program text. **Built for root-module functions:** `compiler/vcsassemble.cho`, `assemble`, takes the
   base and variant views and texts, decides with `vcsmerge.decide`, and writes, for each taken key `fn NAME`, the text of
   that function from `fn` to its closing brace (`nstart`..`nend`, the span measured by the probe). A conflict writes
   nothing and returns the conflicts. The header is the base's text before the first declaration (its `module` line); a
   variant whose header differs is refused. Measured by `tests/commands/vcs_assemble.sh` on hand-written views (A: a change
   and an addition taken, B: a conflict, C: an import in the changed variant refused (taken since step 7, #986), D: another module line refused), and
   by `tests/commands/vcs_assemble_real.sh` on real views: `vcsdecl.view` of `tests/vcs_fixtures/assemble/real/base.cho`
   and `variant.cho` (`tests/accept/wrapping_arithmetic.cho` with one constant changed). The merge takes the variant's
   `highest` and keeps every other function byte-identical to the base, and the result passes `cancho check`. This is the
   link between view bodies and texts, measured on a real program. **Found on the way:** `decide` counted a trailing
   empty variant when the variants end with byte 1 (their documented form), so a single variant conflicted with an
   empty one; its loops now stop at the end of the list (`q < len`), and the merge fixture is unchanged. **Limits:** only
   root-module `fn` declarations are written: a real program with a type (`res struct`, `struct`, `enum`) is refused:
   the first attempt, `tests/accept/borrow_and_return.cho`, was refused, which the non-function rule accounts for (the struct
   `Ticket`), though that cause is inferred from the rule, not measured separately; comments and blank lines between declarations are not
   kept; the key order is `decide`'s, not the base order section 3 names. (Done later: types and statics, step 5.) Then
   the assembly still refused types and statics; the gate on the merged result; the command; the op records.
   **Step 2, the gate (built):** `compiler/vcsmergegate.cho`, `merge`, assembles as above and then checks the merged text
   with the record gate: the driver's mode 10 (`check_quiet`, the same check `cancho vcs record` applies), not `cancho check`.
   The two differ: `cancho check` requires a `main`, the record gate does not, and a merge of library declarations has none.
   A merge that does not check is refused `gate-failed` with the rule of its first refusal, and writes nothing. Measured by
   `tests/commands/vcs_merge_gate.sh` on real views (`tests/vcs_fixtures/assemble/gate`): S1 (f changed to 5, h calls f:
   merged, checks), S2 (f and g changed to bool, h calls f as an int: each variant checks alone, the merge is `gate-failed`,
   rule 3, a type mismatch). **Limit, not measured:** `vcsrecord` checks with the standard library added when it is asked
   (`with_std`); the merge gate checks the merged text alone, so a merged program that calls the standard library would be
   refused. **Correction (step 3):** the assembly refuses every `import`, so a program that uses the library names it in an
   import and is refused at status 2 before the gate runs; the gate never checks a program that needs the library. The gap
   is closed by that refusal, not by adding the library to the gate. **Correction (step 7, #986):** imports of the standard
   library are taken and the gate checks with the library; see step 7 below. (Done later: types and statics, step 5; the op
   records, step 4.)
   **Step 3, the command (design, recorded before its code):** `cancho vcs merge --base DIR VARIANT... -o OUT`, in
   `compiler/clivcsmerge.cho`, routed from `compiler/cli.cho`. First increment:
   - Each directory argument must be a directory holding exactly one file, and every directory's file must have the same
     name. Otherwise refused `merge-unsupported` with `path` (the directory). Several files per directory are step 6 (§6, below); **correction, step 6 increment 2:** a directory of several files is merged now, and the one-file refusal above is the single-file path only.
   - `OUT` must be an existing directory that holds no file of that name; otherwise refused `bad-argument` with `name`
     (`OUT`). The command does not create directories (no `mkdir` plumbing in this slice).
   - Each file is read (`clibase.read_file`) and viewed (`vcsdecl.view`); a view that is not ok is refused
     `merge-unsupported` with `path`. The views and texts are then merged by `vcsmergegate.merge`.
   - Status 0: the merged text is written to `OUT/NAME` (`filewrite.store`) and the command prints
     `{"command": "vcs merge", "ok": true, "file": "OUT/NAME"}`, exit 0.
   - Status 1: nothing written; a refusal document with tag `conflicts-open` and a `conflicts` array of keys (`fn NAME`),
     exit 1.
   - Status 2: nothing written; refused `merge-unsupported` with `path` (the name), exit 1. This is the assembly's refusal:
     an import, a type or static, or a module line that differs. (Since step 7: an import that is not of the standard
     library; a library import is merged.)
   - Status 3: nothing written; refused `gate-failed` with `path` (the name) and `rule`, exit 1.
   - A write failure exits 3 (`io-error`). A missing `--base` or `-o`, or no variant, is refused `bad-argument`; so is an
     OUT that already holds a file of that name, which is never overwritten.
   Measured by `tests/commands/vcs_merge_cmd.sh` on the binary built from these sources (`scripts/build-standalone.sh --seed`),
   with the scratch directory named SCRATCH in its transcript: M1 merged (the file is written, and it is the merged text),
   M2 conflicts (the array names `fn f`), M3 gate-failed (rule 3), M4 an import refused `merge-unsupported` (since step 7 it is merged, and M4 shows the import written), M5 (corrected by
   step 6: a directory of two files is merged, the comment-only file is not written, and the test now names it so), M6 an OUT that is not a directory refused, M7 an OUT that already holds the file refused, M8 no
   variant refused. **Not measured:** the exit 3 write failure. The conflict and gate documents are written on one line,
   while the refusals of `clivcsout` are indented: the two shapes differ, and no reader depends on either yet. (Done later:
   the op records, step 4; several files per directory is step 6.)
   **Step 5, types and statics in the assembly (design, recorded before its code).** The assembly takes `type NAME` (a
   struct or an enum) and statics as it takes functions: each taken key's text is the declaration's span (`nstart` to `nend`),
   and the span line of `spans` carries the kind of the declaration (`KIND NUL NAME NUL START NUL END`), so a key `type Point`
   finds the struct `Point`, and a key `fn f` finds the function, as before. **A static is keyed `fn NAME`**: measured, the view
   of `static limit: [int] {...}` is the line `fn limit`, as identity names it, so the assembly matches a static under `fn` (a
   function and a static cannot share a name in one program, so the key stays unambiguous). An earlier attempt keyed statics
   `static`, and every merge with a static was refused for it. `extern` declarations (foreign functions) stay refused, with
   imports (library imports are taken since step 7), module lines that differ, and non-root names: `merge-unsupported`.
   The gate (`vcsmergegate.merge`) checks the merged program, so a merge that breaks a use of a changed type is refused
   `gate-failed`, not written. Measured by `tests/commands/vcs_merge_types.sh` with `cancho vcs merge` on
   `tests/vcs_fixtures/merge_types`: T1 a changed static and an added struct are merged and check; T2 two variants change
   the struct `Point` differently: conflicts on `type Point` **and on `fn origin`**, because identity hashes the struct into
   the function that uses it, so a change to a struct is also a change to every function over it (the view records it, and
   `decide` names both); T3 a variant renames a field and another reads the field it renamed: `gate-failed` (rule 11); T4 an
   `extern` declaration: `merge-unsupported`. **Not measured:** comments and blank lines between declarations (still
   dropped); the key order (still `decide`'s). (Done later: the op records, step 4; several files per directory is step 6.)
   **Step 4, the op records (design, recorded before its code).** A merge that is written reports the declaration records of
   its change: `vcsdecl.decl_changes` over the base view and the view of the merged text, the same `{"path", "name", "kind"}`
   records a change carries, with `kind` one of `added`, `removed`, `signature-changed`, `body-changed`. They are the `decls`
   of the merge's document (`path` is the file's name). **Not built, and not claimed:** section 3's "the same op log a single
   writer would have produced": the merge does not record a change into the repository's history (that is `vcs record`, a
   later step), so the records are reported, not stored. Measured by `tests/commands/vcs_merge_cmd.sh`: M1 reports `fn f` and
   `fn h` body-changed (`h` calls `f` in the variant, its body changed; the base has `h` already); M9 (the variant `remove`
   keeps only `f`) reports `fn f` body-changed and `fn g` and `fn h` removed. `tests/commands/vcs_merge_types.sh` reports `fn double`
   added and `fn limit` body-changed. The kind `signature-changed` is not measured by a transcript yet.   **Step 6, several files per directory (design, recorded before its code).** A program is a set of files (`cancho run`
   takes the files on the command line), and the merge must take a directory of them. Measured on this tree with `cancho ids`
   (the name resolution of `check`, without the need for a `main`): a file that calls a function of another file does not
   check on its own (`prog.cho` alone: "the name in call position is not a function in this program"), and checks together
   with the file that declares it (both listed). So **the gate must check the merged files together, not one by one.**
   Measured also: the identity of a declaration does not depend on its file: `helper` in `lib.cho` and `use_it` in
   `prog.cho` has the same `sig` and `body` ids as the same two in the other layout, and a `helper` moved into `prog.cho`
   (`lib.cho` empty) has the same ids again. So a move is invisible to the views of §2, and a merge that compares only
   the views would lose a move without a word.

   The design, as increments of the command:
   - **Files are matched by name** across the base and the variants: a file in a variant but not in the base is an added
     file, one in the base but not in a variant is a removed file (every declaration in it leaves). Two directories
     whose files have different names are merged by name, not refused.
   - **The directory view** is the union of the per-file views (`vcsdecl.view` of each file), with the file name appended
     to each line: `KEY NUL SIG NUL BODY NUL FILE`. A key that two files of one directory declare is refused
     `merge-unsupported` with `path` (the second file): a flat program has one declaration per name.
   - **Placement is part of the value.** `decide` compares the value from its NUL on, so a move (same text, another
     file) is a change to the key. Two variants that move one key to the same file merge as one (case 2 of §3); two that
     move it differently, or move it and edit it, are a conflict on that key, as two edits are. That is deliberately
     conservative: a move and an edit of one declaration are not merged silently.
   - **The assembly writes per file.** For each output file `F`, its header is the base's header of `F` (the text before
     its first declaration), or the header of the first variant that has `F` when the base has none; a header two variants
     disagree on is refused, as a module line is now. Then the taken declarations placed in `F`, in key order, each from
     the variant file that supplied it. A file with no taken declaration is not written. Comments and blank lines between
     declarations stay dropped, as now.
   - **The gate checks the set.** `vcsmergegate.merge` takes the merged files together and checks them as one program
     with the record gate (mode 10, which takes several files as `cancho ids` does). A refusal is `gate-failed` with
     `path` (the first file that names the failing rule) and `rule`, and nothing is written.
   - **Records.** The `decls` records of the merge get one new kind, `moved` (same declaration, another file, same text),
     with `path` the file it is in after the merge. `moved` is not a kind `vcs record` writes yet; it is reported by the
     merge only, until a later step decides how a move is recorded.
   - **Writes.** Every output file is written to `OUT/NAME` only after all of them are built and gated; a name that exists
     in `OUT` is refused `bad-argument` (as now), so a partial write does not happen.

   **Not measured yet, to measure in the step:** the gate of a merged set that calls across files (the record gate on
   several files, the same rule numbers as `cancho ids`); the determinism of the file order (`walk.collect` is documented in its
   comment as listing paths in sorted order, which is not measured here; the merge must not depend on that order); the `moved` record in a transcript; a file that
   ends with no declaration; a name clash between two files of one variant (the refusal). The increments: the first is the union view (built, below); the second is the matching by name in the command, the per-file
   assembly and the set gate; the third is `moved` in the records and the transcripts.
   **Increment 1, built:** `compiler/vcsdirview.cho`: `tag_file` appends the file name to each line of a file's view, and
   `merge_sorted` unions two tagged views sorted by key, refusing a key in both (`ok` false). `vcsmerge.before` is now public, for
   the order. Measured by `tests/commands/vcs_dirview.sh` on `tests/vcs_fixtures/dirview`: A two files joined, each line with its
   file; B one name in both files refused; C an empty file beside one with two; D two files out of key order, the union sorted.
   **Increment 2, built:** the command merges a directory of several files. `compiler/vcsmultimerge.cho`: `merge_files` decides
   on the tagged views (a move is a change, as §6 says), writes each output file from the source that has the exact value of its
   declaration (the base's file, else the variant's file of that name), keeps the header of each file, and checks the files
   together (`vcsmergegate.check_raw`, the driver's mode 10 over all of them). `clivcsmerge.cho` lists every `.cho` file of a
   directory (`set_of`), tags it and merges it by key, refuses two files that declare one name (`merge-unsupported`, `path` the
   second file), and takes the single-file path when every directory holds one file, so its transcripts are unchanged. A file
   with no declaration after the merge is not written; the document lists `files` (not `file`). **Correction (increment 3):** the
   `decls` are reported for several files too (below); the increment 2 text said they were not. Measured: `tests/commands/vcs_merge_files.sh` on
   `tests/vcs_fixtures/merge_files`: F1 a changed helper and an added file, F2 the helper changed two ways (a conflict on
   `fn helper`), F3 the helper moved into prog.cho (lib.cho not written), F4 a rename that breaks a call in another file
   (`gate-failed`, rule 32: the check across files), F5 an OUT that holds one of the files (refused); and the merge command's
   M5 and M10 (`tests/vcs_fixtures/merge_files/dup`: two files declaring `fn f`, refused). **Not in this increment:** the
   `decls` of a directory, and the `moved` kind (increment 3).
   **Increment 3, the records of a directory (design, recorded before its code).** The merge of a directory reports its
   `decls` as the single-file merge does, the records of the change from the base to the merged files:
   - **The merged view** is built from the output files, not from the decision: each file in `files` is viewed
     (`vcsdecl.view`), tagged with its name (`vcsdirview.tag_file`), and the tagged views are merged by key
     (`vcsdirview.merge_sorted`). So the records describe what would be written, placement included.
   - **Records per key**, in key order, as `decl_changes` gives them, with `path` the file the key is in: `added` (the merged
     file), `removed` (the base file), `signature-changed` or `body-changed` (the merged file; a signature change wins, as
     in `decl_changes`), and `moved` when the file differs (the merged file). A key that is both edited and moved reports
     both its edit and `moved`: both happened, and neither is hidden by the other.
   - **Why not `decl_changes` as it is:** its body is the rest of the line, which in a tagged view includes the file, so a
     move would read as a body change with no `moved`. The new function, `vcsmultimerge.tagged_changes`, reads the fields
     apart. The merged view is `vcsmultimerge.merged_tagged`.
   - **Document:** `{"command": "vcs merge", "ok": true, "files": [...], "decls": [...]}`, the same `decls` form as the
     single-file merge.
   **Not measured in this increment:** a removal inside a directory (no fixture removes a declaration with its file still
   present); a key both edited and moved (no fixture has it); the order of the records when two files change (the key order
   is measured on one file only); and the determinism of the file order (see above). Measured by `vcs_merge_files.sh`:
   F1 (`added` extra.cho, `body-changed` lib.cho) and F3 (`moved` prog.cho).
   **Built.** `vcsmultimerge.tagged_changes` and `merged_tagged`, and `clivcsmerge.directory_decls`, which reports the records
   of a merge of several files; the document is `{"command": "vcs merge", "ok": true, "files": [...], "decls": [...]}`.
   Measured by `tests/commands/vcs_merge_files.sh`: F1 reports `added` extra.cho `fn extra` and `body-changed` lib.cho
   `fn helper`; F3 reports `moved` prog.cho `fn helper`. The directory transcript M5 of `vcs_merge_cmd` now reports its
   `decls` too (`body-changed` `fn f`).
   **Finding, measured (F6): the views are per file, so the merge can refuse a merge that should be clean.** F3 also reports
   `body-changed` for `fn use_it`, though its text did not change. The cause, measured with `cancho ids`: the body id of a
   function that calls a function in another file depends on the layout. Over the whole program, `use_it`'s body id is the same
   in both layouts (`06afc4de…`); a view of `prog.cho` on its own gives it another value, because the call does not resolve in
   that file (`cancho ids base/prog.cho` alone refuses the call: "not a function in this program"). The merge takes its views per
   file (`vcsdecl.view`), so the values it compares are per-file values. Consequence, measured as F6: a variant that edits
   `use_it` (`helper() + 3`) and a variant that moves `helper` into `prog.cho` are refused as a conflict on `fn use_it`
   (`conflicts-open`), where the merge should take both. It is a refusal, not a silent wrong merge: the gate checks every merged
   text, and nothing is written. The fix is to compute the views of a directory over the whole program (the identities of
   `cancho ids` over the set), not per file, and it changes the views of §2 for a directory; it is the next increment and needs
   its own design before code. **Correction to the increment 2 text above:** "a move is invisible to the views" was measured
   with `cancho ids` over the whole program, and it holds there; it does not hold for the per-file views the merge takes.
   **Not measured:** a removal inside a directory; a key both edited and moved (the records say both, no transcript has it);
   the order of the records across two files; the determinism of the file order.
   **Increment 4, whole-program views for a directory (design, recorded before its code).** The fix of the finding above
   (F6). Measured first: `vcsdecl.view` already gives the driver its text as a `FILE <length>` block (mode 20), and the
   driver takes several blocks, so the listing of a whole directory is one call, with no change to the compiler. Measured
   also, with `cancho ids`: the body id of `use_it` over the whole program is the same when only the body of `helper`
   changes (base and `three`: `06afc4de…` both), so whole-program values do not make a caller change with its callee.
   - **The values come from the whole program.** `vcsdecl.view_raw` is the view of a run of `FILE` blocks (`view` is it for
     one block). The view of a directory is `view_raw` over all its files.
   - **The files come from the per-file pass, as now.** The listing names no file, so each file is still viewed on its
     own, tagged and merged by key (`set_of`), which finds the file of each key and refuses a name two files declare.
     Then `vcsdirview.whole` replaces the signature and body of each tagged line with the whole program's line of that
     key. A key the whole view lacks is refused (`merge-unsupported`).
   - **The same for the merged files:** `vcsmultimerge.merged_tagged` ends with the same step, so the records compare
     whole-program values on both sides.
   - **A directory that does not check as a whole** (its view is not ok) is refused `merge-unsupported` with `path` the
     directory, where the per-file views took it. That is a narrowing: a base or a variant must be a program.
   **To measure:** F6 becomes a merge (the edit of `use_it` and the move of `helper` both taken); F3 loses its
   `body-changed` of `use_it`; the other transcripts stay. `whole` finds each key by a scan of the view, so its cost
   grows with the square of the declarations; not measured on a large directory.
   **Built.** `vcsdecl.view_raw`, `vcsdirview.whole`, `vcsmultimerge.raw_of` and `whole_tagged`; `set_of` and
   `merged_tagged` end with the whole program's values. Measured by `tests/commands/vcs_merge_files.sh`: F6 is merged
   (`prog.cho` holds `helper` and the edited `use_it`; the records are `moved` `fn helper` and `body-changed` `fn use_it`),
   and F3 reports `moved` `fn helper` alone. The other merge transcripts are unchanged. **Not measured:** a directory that
   does not check as a whole (the new refusal); the cost on a large directory.
   **Step 7, imports of the standard library merged as a set (#986; design, recorded before its code).** Until this step
   every file with an `import` was refused, so no program that uses the library could be merged. Measured first, with
   `cancho ids`: a program that imports `std.bytes` does not list on its own ("the name is not in scope", on the
   import), and lists with the library (`--std`), in 0.33 s; the listing then holds the library's declarations too
   (2,520 lines), its functions under their module (`std.bytes`, ...). `vcs record` already checks with the embedded
   library added (`vcsrecord`, `with_std`).
   - **The library is added when a program says `import`.** `vcsstd.with_library` adds the embedded library's files as
     `FILE` blocks to a program whose text holds the word `import` (read as a word, not parsed: a comment that says it
     costs time, 0.33 s, and nothing else). The views of the merge (`vcsdecl.view_lib`, `view_raw_lib`) and its gate
     (`vcsmergegate.check_raw`) use it. The view drops the lines of a module `std` or `std.*`, so it holds the
     program's declarations alone. `vcsdecl.view` is unchanged: the other commands keep their behaviour.
   - **Only library imports are taken.** An import of another module (not `std.NAME`) stays refused
     `merge-unsupported`: a program of several modules has keys the assembly does not write (`fn MODULE.NAME`), and
     that is not this step.
   - **The header is merged, imports as a set.** A header is the text before the first declaration. Its lines are
     import lines (a line whose first word is `import`) and the rest. The rest, blank lines aside, must be the same
     in the base and every variant, as the whole header had to be. The imports are merged three ways, as a set of
     lines: an import of the base stays unless a variant dropped it; an import a variant adds is added (once, when
     two add it). The merged header is the base's header (the first source's, for a file the base lacks) without
     the dropped imports, with the added ones after its last import line (at its end when it has none), in the order
     the variants give them. One import a line is assumed, which `cancho fmt` writes.
   - **An import nobody uses is not removed, and a dropped one that is still used is caught by the gate**, which
     checks the merged files with the library.
   **To measure:** two variants that each add a different import and a function that uses it (merged, both imports,
   checked); a variant that drops an import another still uses (`gate-failed`); an import of a module that is not the
   library (refused); the M4 transcript of `vcs_merge_cmd`, which was the refusal of an import.
   **Built (#986).** `vcsstd.cho` (`says_import`, `line_kind`, `with_library`), `vcsdecl.view_lib` and `view_raw_lib`,
   `vcsassemble.merge_headers` (it replaces `same_header`), and the library added in `vcsmergegate.check_raw`. Measured
   by `tests/commands/vcs_merge_imports.sh`: I1, a base without imports and two variants that add `import std.bytes;`
   and `import std.crc;`, each with a function that uses it, is merged with both imports and both functions, 0.38 s
   (the library is listed for each view); I2, an import dropped by one variant with its only user while another adds
   a second user, is `gate-failed`, rule 14, and nothing is written; I3, `import other.thing;`, is
   `merge-unsupported`; I4, a directory of two files where each variant adds an import to another file, is merged,
   0.52 s; I5, an import dropped with its only user, is merged without the import, 0.07 s. M4 of `vcs_merge_cmd` and
   case C of `vcs_assemble` now merge and show the import written. Two things found while building, both decided
   here: an import added to a header that has none is followed by one blank line; and the blank line after a dropped
   import goes with it when it would open the file or follow another blank line. **Not measured:** an import with
   `as`, which is a line like any other to the header merge and whose uses the gate checks, but no fixture has one;
   two variants that add the same library module under two different lines (`import std.io;` and
   `import std.io as console;`), which the merge writes both of and the gate then judges; and a program of the
   compiler's own size, where the cost of listing the library for each view is the same 0.3 s but was not timed.
