# `cancho vcs`, agent first: the principles, and what each one still needs

> **Status: design (2026-11-29); nothing here is built by this document.** It is the statement behind epic #902. Claims are
> marked **[read]** (from a document or the source, named), **[measured]** (a run, named) or **[choice]** (a decision). A claim
> found false is corrected here, in place, with the commit that corrected it.

## 1. The question

Git was designed for a person: someone who browses a repository, remembers it, composes a commit by hand, and is trusted with
everything the checkout can do. `cancho vcs` already departs from that where it was cheap to (`vcs-cli.md` §4: JSON as the only
output, a rule tag on every refusal, no staging area, nothing interactive, `--expect` on every ref move) **[read]**. This document
asks the question from the start: **what changes in version control when the author is a program?**

An agent:

* has a **bounded context** and **no memory** between sessions: it cannot browse, it must be told;
* acts on **what a tool answers**, so an answer it cannot parse, or a refusal that does not say what to do, costs a retry;
* is **many**: tens of them may work at once on one repository;
* is **not trusted by default**: it acts on a grant, and a person approves what matters;
* **tries and fails** more often than it succeeds, and each try costs money.

The principles below follow from those five facts. None of them is about one tool: cancho-forge (a company of agents), cancho-code
(one builder) and a person with an assistant are all users of the same store.

## 2. What is not changed

* **The unit is the whole tree** (`vcs-cli.md` §2): 98% of commits in cancho-forge and cancho touch files that are not `.cho`
  **[measured there]**. Every file is versioned; the `.cho` part is *read* by declaration.
* **Content addressing, immutable objects, plain files beneath `.cancho/vcs/`**, refs moved only by compare-and-swap.
* **Git stays a transport**: `export-git` is built (`vcs-routing.md` §19) **[read]**. A pull request on GitHub is a rendering of
  what the store holds, not the record.

## 3. The principles

### P1. The store answers questions; it does not hand over files

An agent is shown a selection that fits its context, never the repository (cancho-code refuses a selection over 400,000 bytes,
`bundle-too-large`) **[read]**. So the primary interface is a query with a size in mind: what changed in a declaration since a
revision, which changes touched it and why, a diff by declaration as data.

* **Exists:** `diff`, `blame` and `log` by declaration; call edges and signatures per declaration (#816, closed) **[read]**.
* **Built (#892):** `cat REV PATH` and `tree REV [PREFIX]` read a file or a tree *at a change* without a working copy (`vcs-cli.md` section 16).
* **Missing:** history queries as JSON (#898).

### P2. Every answer is machine-checkable, every refusal says what to do

* **Exists:** JSON as the only output, a stable rule tag and exit code on every refusal, idempotent commands, `--dry-run`
  (`vcs-cli.md` §4) **[read]**.
* **Missing:** the *data* of a repair in each refusal (the current id on `expect-mismatch`, the path and count on
  `anchor-ambiguous`), the decision `agent-errors.md` §2.1 already took for the checker (#906).

### P3. Intent is part of the change, and so is what it was allowed and what it cost

A change records why it exists: `{prompt, model, session, issue?}` (`vcs-cli.md` §3) **[read]**. An agent's change also has a
*grant* (what it was allowed to touch) and a *cost*. With all three, history answers "why does this line exist, who could have
written it, and what did it cost".

* **Exists:** the intent; it is never rewritten.
* **Exists too (#894):** the grant: `record --grant ..` refuses a path outside it (`path-not-granted`) and stores it in the intent
  (`vcs-cli.md` §18). It is given by whoever runs `record`; a grant a person signs is #895.
* **Exists too (#897):** the usage: `record --usage-input N ..` stores tokens, calls, the caller's cost and the name of its price
  table in the intent (`vcs-cli.md` §19); `log` does not sum it yet.
* **Missing:** a lock on the issue budget (#907 slice 3: two branches recording at once can each pass an issue budget by one change, `docs/vcs-cli.md` 27.6) and `log --sum`; the budget itself (a signed record per issue or branch, refused by `record` as `budget-exhausted`) is built.

### P4. Done is proven, not declared

A branch head is always valid: a ref moves only to a change whose tree passes the branch's gate (`vcs-cli.md` §3) **[read]**.
Taken further: a change carries the evidence that let it exist (signed, chained attestations, #817, closed); an issue is *done*
when its predicate holds at the head, not when someone closes it (#896); a person's approval is a signature on a proposal (#895).

* **Exists:** the type-check gate at `record`; attestations and `verify`.
* **Missing:** a gate that runs tests (#899; the cost is the open question, cancho's own gate is 18 minutes, `vcs-cli.md` §8 R2
  **[read]**; designed, `vcs-cli.md` §24), proposals (built, `vcs-cli.md` §25), issues with predicates (designed, `vcs-cli.md` §26).

### P5. Many writers is the normal case

* **Exists:** compare-and-swap refs; `replay` of a change onto a new base by its operations (#818, closed).
  `claim take|renew|release|show|list`: leases on a name, taken by the ref's compare-and-swap, local to one store (`vcs-cli.md`
  section 22); across stores a claim needs the remote's compare-and-swap.
  `push PATH BRANCH` and `pull PATH BRANCH` between two stores (a path remote: objects copied by content address, the branch moved by compare-and-swap,
  fast-forward only; of two pushers to one ref exactly one wins; `vcs-cli.md` section 23).
* **Missing:** the HTTP remote (#893's second slice), for writers on other machines; `clone PATH` (many working copies: measured, `vcs-cli.md` section 21; linked objects and
  private refs make 100 copies cost 2.3% each with working files shared, 49% with them owned).

### P6. Authority is explicit and as small as the task

An agent records on a grant, not on the authority of whoever ran it; the store, not each tool, enforces it (#894). A person mostly
approves rather than types, and a protected branch moves only on a signature the branch accepts (#895). **[choice]** The store
never asks an agent for a secret: a key is named by path, as cancho's capabilities name a directory.

### P7. Exploration is cheap, and failure is history

An agent tries, is refused, retries. Git keeps the survivor. An agent-first store keeps the *attempts* with their outcomes
(refused with which rule, abandoned, accepted), because they are what a retrospective, a measurement or the next agent needs
(#904). **[choice]** The intent and outcome of an attempt are kept forever; its tree only within a retention the repository sets.

* **Exists:** `record --attempt TASK` keeps a change at `attempts/TASK/N` without moving the branch, a gate refusal included
  (`refused`, with rule and path); `log --attempts TASK` lists them (`vcs-cli.md` §20). **Left:** closing an attempt
  (`abandoned`, `accepted`) and `gc` with the retention.

### P8. Changes are operations; renderings are derived

A change carries the typed operations for its `.cho` files and anchored edits for other text files (`vcs-cli.md` §3) **[read]**;
`replay` re-applies them. A person's view (a git commit, a proposal page, a rendered diff) is computed from them and never
authoritative. Structured merges for `toml`, JSON or Markdown wait for a measurement that says conflicts in them are real (#901):
none was found in the historical merges of cancho and cancho-forge **[measured, `vcs-cli.md` §8]**.

## 4. The order

1. **What every user needs first:** #892 (read at a change), #906 (repair data), #520 (merge).
2. **The agent's record:** #894 (grants), #897 (usage), #904 (attempts).
3. **Many writers:** #905 (measure working copies), #900 (claims), #893 (remote).
4. **Proof and decision:** #899 (test gate), #895 (proposals), #896 (issues), #907 (budgets).
5. **Measure, then maybe:** #898 against a text diff on a review, #901 on real parallel runs.

Each item is designed in its own section or document before code, with its pass rule fixed before its first measured run
(`CONTRIBUTING.md`).

## 5. Users, so that none of them is the design

| user | what it needs most |
|---|---|
| a builder (cancho-code) | P1 (a selection, not a repository), P6 (its grant enforced for it), P7 (its retries recorded) |
| a company of agents (cancho-forge, alpibrusl/cancho-forge#153) | P4 (proposals, issues, a gate as CI), P5 (claims, merge, a remote), P3 (cost) |
| a person with an assistant | P2 (a refusal it can act on), P8 (a rendering to read), P4 (a signature that is the merge) |
