# A system lent for a block: programs written for a system, built into one that has none

> **Status: the mechanism is built, for the streams, the arguments, files and directories** ("What is built",
> below), **and so is the discharge of effects** (§6, as §12 designs it). The block's own capabilities (§4 `as`,
> §7 (b)) are not.
> Decided in #857 (option A, 2026-11-26). Sections 1 to 9 are the design as it was written before any code;
> where what was built differs, "What is built" says so.

## What is built

```
system probe_io(mem, used) in {
    status = tell(io, args);
}
```

- **The statement.** `system`, the name of a module, what is lent in brackets, `in`, a block. `system` is no
  reserved word: it is taken only where two names and a `(` begin a statement. There is no `as (...)` yet: the
  `Io` and the `Args` are the ones `split(world)` gave the program.
- **What is lent** is names, each locked for the block as a unique borrow locks it, eight at most.
- **The module's functions**, by these names, each with what is lent as its first parameters:
  `out(.., p: &[byte]) -> int` and `err` the same (bytes written); `key(..) -> int` (a byte, or -1 at the
  end of the input); `flush(..) -> int` (0, or why not); `arguments(..) -> int`; `argument(.., n: int,
  into: &![byte]) -> int` (its length; 255 bytes at most, and the first 1,024 arguments in a block, sixty-four with none). They cannot
  be called `arg` and `arg_count`: those are the prelude's. One that the module does not have is a trap
  if it is reached.
- **What they answer**: `write_bytes` and `putchar` (`out`), `write_err` (`err`), `getchar` (`key`),
  `flush_out` (`flush`), `arg_count` and `arg`. On the bare target those builtins are no longer refused in
  a program that has a `system` block; in one that has none they are refused as before.
- **What it compiles to** is §5: the functions the builtins call (`@cancho_write_bytes`, `@putchar`,
  `@write`, `@getchar`, `@cancho_flush_out`, `@cancho_arg`) are written into the module, each loading
  what was lent from a global and calling the module's function; a call with nothing lent traps. How many
  arguments there are is asked once, at the block. `bare.ll` gains `strlen`, which `arg` measures with.
- **Where there is a system under the program** the block is only its body. The module's functions are
  still held to their places, and what their rows say the block performs, so the same source is checked
  the same way on either kind of target.
- **Files that are read** (§9, step 3). Seven more functions of the module, each answering a whole
  number, a handle or a count, or minus the reason it failed (the numbers an `errno` has: 2, no such name):
  `folder(.., path: &[byte])` for `open_dir`; `step(.., dir: int, name: &[byte], which: int)` for a name
  under an open directory (`which` 0 a directory, `dir_enter`; 1 a file to read, `dir_open_read`; 2 and 3
  are the two that would write); `open(.., path: &[byte], mode: int)` for `open_read` (mode 0);
  `read(.., file: int, into: &![byte])`; `read_at(.., file: int, from: int, into: &![byte])` for
  `file_pread`; `size(.., file: int)`; `close(.., handle: int)` for a file or a directory. What they are
  written into is `@cancho_dir_open`, `@cancho_dir_step`, `@cancho_open`, `@cancho_fd_read`,
  `@cancho_fd_pread`, `@cancho_fd_size` and `@cancho_fd_close`.
- **What a directory holds** (the listing `list` needs). Three more functions: `list(.., dir: int)` for
  `dir_list`, a handle of a listing; `next(.., listing: int, into: &![byte])` for `dir_next`, which writes
  the next name into the bytes and answers its length plus 65536 times its kind (1 a file, 2 a directory,
  3 a link, 0 not known), 0 at the end, or minus why not; `stat(.., dir: int, name: &[byte], which: int)`
  for `dir_stat`, asked three times for a name (`which` 0 its kind, 1 its length, 2 when it was changed,
  in seconds since 1970): the first that answers below zero is the failure. `dir_list_close` is `close`
  again. They are written into `@cancho_dir_list`, `@cancho_dir_next`, `@cancho_dir_list_close` and
  `@cancho_dir_stat`. A name given to `dir_stat` is held to being one component first, as `step`'s is.
- **Files that are written** (§9, step 4). Five more functions, and two more answers of `step`:
  `step(.., dir, name, which)` with `which` 2 for `dir_open_new` (a file that must not be there yet) and 3 for
  `dir_open_append` (a file to add to, made if it is not there); `write(.., file: int, bytes: &[byte])` for
  `file_write`, answering how many bytes it took, which may be fewer than it was given; `sync(.., handle: int)`
  for `file_sync` and, with a directory's handle, `dir_sync`; `lock(.., file: int)` for `file_lock`;
  `rename(.., dir: int, from: &[byte], to: &[byte], fresh: int)` for `dir_rename` (`fresh` 0) and
  `dir_rename_new` (`fresh` 1: a name that is taken is refused, 17); `remove(.., dir: int, name: &[byte])` for
  `dir_remove`. They are written into `@cancho_fd_write`, `@cancho_fd_sync`, `@cancho_fd_lock`,
  `@cancho_dir_rename`, `@cancho_dir_remove` and `@cancho_dir_sync`. Both names of a rename, and a name that is
  removed, are held to being one component first. A system with none of these is one that only reads: a
  program that reaches a writing builtin through it traps.
- **What stays the language's and is not the system's to get wrong.** Before the module is asked, a path
  is held to the prefix of the `Fs` it was opened through (`cancho_path_covers`, the same text as on a
  hosted target, now in `bare.ll`): one that is outside it, or has `..` in it, is a trap, as it is on a
  system. A name under a directory is held to being one component (`cancho_sys_component` in `bare.ll`,
  what `dirrt_component` of `dirs.c` checks) and is refused with 22 without the module being asked.
- **Effects are discharged at the block, for no system** (§12). The function that contains the block does not
  declare a hosted label the module answers every function of (the table of §12.2): `io_write`, `err_write`,
  `io_read`, `args`, `fs_read("...")`, `file_read`, `dir_read`, `file_write`, `dir_write`. It still declares
  what the module's functions perform, what the body performs that is not hosted (an `mmio` of its own, the
  `heap`), and a hosted label one of whose functions the module lacks. If it is the function that contains
  the block and its row still lists a discharged label it performs nowhere else, it is refused
  (`effect-declared-not-performed`). For a hosted target nothing is discharged, so the row of such a function
  is one for no system or one for a system, not both; a function that owns its capabilities (a `main` with
  the `World`) is the same on both.
- **`cancho authority --target aarch64-none-elf`** is taken, and leaves the labels the program's block
  discharges out of the report (§12.5). `cancho check --target aarch64-none-elf` is how such a program is
  checked.

Not yet, and refused or stated rather than wrong:

- **A function with a type parameter cannot contain a block that discharges.** Its definition is checked once
  without code being written, and that check is the hosted one: it asks for the hosted labels, which its
  instances for no system then refuse. Region parameters are no trouble (a kernel's function has only those).
- **A caller's row that still lists a discharged label** is refused only as far as rows were held before: a
  function that performs a label with an argument is not held to "the row says more" for plain labels while
  code is written (`effects.check`). The function that contains the block is held; the functions that call it
  are the writer's to clean. A stale label there travels up the callers' rows and not into the report.
- **A command that checks without a target** (the ones that list identities) holds the program as a hosted
  one, and refuses a row written for no system.

- **One `system` block in a program.** A second is refused ("no code for what is here").
- **No `return` inside the block**, however deep: what was lent would stay lent. Refused the same way.
- **A function that contains the block and is entered again while the block runs** (it calls itself
  through the body) lends again, and the inner block's end switches the system off for the outer one: what
  the outer one then asks traps. Not checked.
- **`read_bytes`** is not answered: only `getchar`.
- **No `file_pwrite`, `file_truncate`, `dir_mkdir`, `dir_rmdir`, `dir_open_new_mode`, `dir_mode`, no links,
  and none of the path-taking `open_write`, `open_append`, `open_new`, `open_rw`, `fs_rename`, `fs_remove`**:
  those builtins are still refused on the bare target. What is served is what `write`, `replace` and `move`
  of cancho-tools reach (§2).
- **A length or a time of 2^63 or more** cannot be told from a failure: `stat` answers one whole number.
- **A trap in a hosted function is a trap of the whole program.** On a system a program that traps ends
  and the system goes on; here the program *is* the kernel. A path with `..` in it is the case a person
  can type: a function that takes a path from outside must look before it opens, as cancho-tools do.

Measured:

- **The discharge** (§12). The compiler builds itself with it (three stages, the second and third equal).
  `tests/commands/freestanding.sh`, three cases over `tests/probes/bare_discharge*.cho`, thirty-nine comparisons and two builds:
  the row with nothing in it is accepted for no system and is `effect-not-declared` for the machine the
  gate runs on, and the row for a system the other way round (and built and run there); with no `flush`,
  no `key` or no `open` in the module, `io_write`, `io_read` or `fs_read("")` stays in the row and in the
  report; the addresses the body writes to itself inside the block, and the ones the module's `out` writes
  to, are in the row exactly (one less is `effect-not-declared`, one more
  `effect-declared-not-performed`); a file read before or after the block is the function's own; a
  discharged label left in the row of the function that lends is `effect-declared-not-performed`, with
  addresses in that row or without. The compiler before the change fails eighteen of those steps. Broken
  four ways by hand, each rebuilt and run: the body's whole set dropped (twelve steps fail); the module's
  functions not looked at (ten); discharged on a hosted target too (five); the flags for a label with an
  argument never carried over (two).
- **The discharge, on the kernel.** cancho-os at `83bc06e` (0.0.48), built with this compiler: as it is
  written it is refused at `hosted`, the function with the block (`effect-declared-not-performed`). With
  the nine hosted labels taken out of the rows of `hosted`, `shell` and `kernel` it builds, and the image is
  the same bytes the compiler before the change makes from the rows as they were. `cancho authority
  --target aarch64-none-elf` of it is `docs/authority.txt` without `args`, `dir_read`, `dir_write`,
  `err_write`, `file_read`, `file_write`, `fs_read("")`, `io_read` and `io_write`, and with the console, the
  filesystem and the command line under "never touches"; the addresses, the registers and `heap` are line
  for line the same. Not run on a machine: the image did not change.
- The compiler builds itself with the first step (three stages, the second and third equal).
- `tests/commands/freestanding.sh`: `tests/probes/bare_system.cho`, a function that writes its arguments
  to its `Io`, with a system that writes into a slice, builds for `aarch64-none-elf` into a module that
  calls nothing it does not define, defines the seven functions and declares none of them; lends at the
  block and not after it. The same two files for the machine the gate runs on print the command line's
  arguments and answer how many. With the block taken out, the bare build is refused where the builtin
  is written.
- The same test, for files: `tests/probes/bare_system_files.cho` opens a directory, a file under it by
  name and reads it to its end, with a system of one directory and one file kept in the module. It builds
  for `aarch64-none-elf` into a module that calls nothing it does not define and defines the seven
  functions; the two checks are called (twice and once); with no `step` in the module the function is
  there and traps; with a `size` whose parameter is a run of bytes the build is refused.
- The same test, for a directory: `tests/probes/bare_system_list.cho` lists one, asks `dir_stat` of each
  name, of one that is not there and of one that is not a component. It builds for `aarch64-none-elf` into
  a module that calls nothing it does not define and defines the four functions; `stat` is called three
  times, after the check of the name.
- The same test, for what writes: `tests/probes/bare_system_write.cho` holds a lock, makes a file that must not be
  there, writes eleven bytes to a system that takes four at a time, has it kept, and renames it over a name, first
  refusing a name that is taken. It builds for `aarch64-none-elf` into a module that calls nothing it does not
  define and defines the six functions; both names of a rename are checked; with a system that has nothing that
  writes, `@cancho_fd_write` is there and traps.
- **A file written, on a machine.** cancho-os with cancho-tools' `replace` built in as it is written, and a module
  whose `rename` is the kernel's one write of the disk. In `qemu-system-aarch64` as `virt` and as a Raspberry Pi 3
  with an SD card, on FAT16 and FAT32 volumes macOS made: nine commands answer the same bytes as the same tool
  built for the Mac, the four files it changed are the same bytes as the Mac's, and macOS's `fsck_msdos` finds
  nothing wrong with the volumes. Not yet tried on a real board.
- **A directory, on a machine.** cancho-os with a command `names [path]` written against `dir_list`,
  `dir_next` and `dir_stat`. In `qemu-system-aarch64` as `virt` and as a Raspberry Pi 3 with an SD card, on
  FAT16 and FAT32 volumes macOS made with four files of known lengths and times and a directory: each line
  is the length and the time that was put there (FAT's time read as UTC), with a long name whole, at the
  console and over SSH. Not yet tried on a real board.
- **Files, on a machine.** cancho-os with a command `count <path>` whose function takes an `Fs`, opens
  the file (`open_dir` and `dir_open_read` for a name, `open_read` for a path) and adds its bytes up, and
  a module that reads the kernel's FAT volume. In `qemu-system-aarch64` as `virt`, on a FAT32 image another
  system made: a file of 300,000 bytes is counted as 300,000 bytes adding up to 38,241,496, which is what
  Python counts in the same file; the same through two directories and a long name; a file of no bytes, one
  of exactly a cluster's; a name that is not there. Not yet tried on a real board.
- **On a machine.** cancho-os, built with this compiler, with a command whose function takes an `Io` and
  an `Args` and nothing of the kernel, and a module that answers with the shell's output and the words of
  the line. In `qemu-system-aarch64` as a Raspberry Pi 3 and as `virt`: `tell one two three` prints the
  three arguments and its last line, at the console and over SSH with OpenSSH's client; the shell answers
  afterwards. `cancho authority` of that kernel gains `io_write` and no longer says it never touches the
  console or the command line, which is what §10 said step 1 would cost.

## 1. The asker

[cancho-os](https://github.com/alpibrusl/cancho-os) is a kernel in cancho for `--target aarch64-none-elf`
([`freestanding.md`](freestanding.md)). It wants to carry other people's cancho programs inside it,
unchanged: first the tools of [cancho-tools](https://github.com/alpibrusl/cancho-tools) as what an agent
calls on the board, later this compiler (cancho-os#35).

Those programs are written for a system. `hash` of cancho-tools, built for the bare target, stops at:

```
contract/cli.cho:357:31: error: The program reaches something this target cannot do ...
        if c.offset > 0 && c.at < arg_count(args) {
```

which is [`freestanding.md`](freestanding.md) §5 doing its job. Its entry point is

```
fn run[&h, &g, &f, &i](heap: &!h Heap, args: &g Args, fs: &f Fs(""), io: &!i Io)
    -> [heap, args, fs_read(""), dir_read, file_read, io_write, err_write] int
```

Since #839 the heap is there. What is missing is `Args`, `Fs` and `Io` that do something.

## 2. What the tools ask of a system, measured

The nine tools (`seek list peek jsonq tally hash write replace move`), cancho-tools `main`, 2026-11-26.
Their rows beyond `heap`:

| tools | effects |
|---|---|
| `hash`, `peek`, `seek` | `args`, `fs_read("")`, `dir_read`, `file_read`, `io_write`, `err_write` |
| `list` | `args`, `fs_read("")`, `dir_read`, `io_write`, `err_write` |
| `tally`, `jsonq` | the first row and `io_read` |
| `write` | the first row and `dir_write`, `file_write`, `io_read` |
| `replace`, `move` | the first row and `dir_write`, `file_write` |

No network, no clock, no process, no thread, no foreign code.

**The runtime already has a narrow waist.** A hosted builtin does not call the C library where it is
written; it calls a function of `compiler/runtime.ll` (or `runtime/dirs_*.ll`), and that one calls the C
library. Each tool was built to LLVM text for the host (`--emit ll`), and the functions that can be
reached from its `main` were followed through that text. These are all the runtime's functions any of the
nine reaches, apart from the regions, the heap and the trap, which the bare target has:

| the runtime's function, as it is defined today | reached by |
|---|---|
| `ptr @cancho_arg(i64 %n)`, with the globals `cancho_argc` and `cancho_argv` the C `main` stores | all nine |
| `i64 @cancho_write_bytes(ptr %p, i64 %n)` | all nine |
| `void @cancho_flush_out(ptr %out)` | all nine |
| `getchar` | `jsonq`, `tally`, `write` |
| `ptr @cancho_checked_path(ptr %src, i64 %len, ptr %prefix, i64 %plen)`, `i1 @cancho_path_covers(...)` | all nine |
| `void @cancho_dir_open(ptr %src, i64 %len, ptr %prefix, i64 %plen, ptr %out)` | all nine |
| `void @cancho_dir_step(ptr %dir, ptr %name, i64 %len, i64 %which, ptr %out)` | all nine |
| `i64 @cancho_open(ptr %src, i64 %len, ptr %prefix, i64 %plen, i64 %mode)` | `seek`, `peek`, `jsonq`, `tally`, `hash`, `write` |
| `i64 @cancho_fd_read(i64 %fd, ptr %p, i64 %n)` | all but `list` |
| `i64 @cancho_fd_close(i64 %fd)` | all nine |
| `i64 @cancho_fd_pread(i64 %fd, ptr %p, i64 %n, i64 %at)`, `i64 @cancho_fd_size(i64 %fd)` | `peek` |
| `void @cancho_dir_list(ptr %dir, ptr %out)`, `void @cancho_dir_next(ptr %list, ptr %buf, i64 %room, ptr %out)`, `i64 @cancho_dir_list_close(i64 %stream)` | `list` |
| `void @cancho_dir_stat(ptr %dir, ptr %name, i64 %len, ptr %out)` | `list`, `move` |
| `i64 @cancho_fd_write(i64 %fd, ptr %p, i64 %n)`, `i64 @cancho_fd_sync(i64 %fd)` | `write`, `replace` |
| `i64 @cancho_fd_lock(i64 %fd)` | `write`, `replace`, `move` |
| `void @cancho_dir_rename(ptr %dir, ptr %from, i64 %flen, ptr %to, i64 %tlen, i64 %fresh, ptr %out)`, `void @cancho_dir_sync(ptr %dir, ptr %out)` | `write`, `replace`, `move` |
| `void @cancho_dir_remove(ptr %dir, ptr %name, i64 %len, ptr %out)` | `write`, `replace` |
| `i64 @cancho_errno()`, `ptr @cancho_errno_location()` | all nine |

Twenty-three functions, with plain signatures: integers, pointers with lengths, an `out` pointer for the
directory ones. Under them, on a hosted target, are about forty functions of the C library (`fopen`,
`openat`, `read`, `fstatat`, `renameat`, `flock`, `fsync`, ...). **A system, to these programs, is whoever
defines those twenty-three.** The first nine rows are everything the five tools that only read need.

(Followed, not proven: a function whose address is taken counts as reached, so the list can be a little
long and cannot be short. §9's first step makes the count a program in the repository and a test.)

## 3. Why defining them is not enough

On a hosted target they are defined over the C library, which is ambient: its descriptor table, buffers
and `errno` are global state, reachable from anywhere.

A kernel in cancho has nothing ambient, on purpose. cancho-os's disk driver is a function that is *lent*
an `Mmio` for the card's registers and the kernel's state; `cancho authority` lists exactly those
addresses; a function that was not lent them cannot touch the card. When `file_read` is called six calls
deep inside a tool, the tool holds an `Fs`, not an `Mmio`, and must not be given one.

So the functions of §2, on the bare target, need two things a hosted runtime gets for free: **the
kernel's state, and the capabilities for its devices.** They can only come from the kernel, at the place
where the kernel decides to run the tool.

## 4. The form

For the bare target only, a statement:

```
system kernel_files(k, vio, dma) as (args, fs, io) in {
    status = hash.run(heap, args, fs, io);
}
```

- **`kernel_files`** is a module of the program. It must define one function for each operation of §2,
  by fixed names (`open`, `read`, `write`, `pread`, `pwrite`, `close`, `size`, `sync`, `truncate`,
  `lock`, the directory ones, `arg`, `arg_count`, `out`, `err`, `in`, `flush`). Their parameters are the
  values lent, in order, and then the operation's own.
- **`(k, vio, dma)`** are lent to the system for the block, as `borrow ... in { }` lends: they cannot be
  used in the block by anything else, and are back after it.
- **`as (args, fs, io)`** names three capabilities, an `Args`, an `Fs("")` and an `Io`, that exist in the
  block and nowhere else.
- Inside the block, and only while it runs, a hosted builtin reached through those three is answered by
  the module's function, called with what was lent.

It is a block and not a builtin with a function-value argument because of what a function value is here
([`function-values.md`](function-values.md)): captureless and non-generic. The functions of the system
are generic in the regions of what they are lent and mention the `Mmio` bounds of the kernel in their
types; a table of them cannot be one type. Named by module, each is an ordinary generic function called
directly, and is checked like any call.

**One system at a time.** A `system` block inside a `system` block is refused where it is written
(`nested-system`), at first. The bare target has one thread.

## 5. What it compiles to

Nothing changes at a builtin's call site: `file_read` still compiles to `call i64 @cancho_fd_read(...)`.
What changes is who defines `@cancho_fd_read` in a module for target 3.

- If the program has no `system` block, nobody does, and the builtin is refused as today.
- If it has one, the driver writes, for each operation, a small function with the runtime's exact
  signature (§2) that loads the lent values from one global of the module and calls the program's
  function. The block stores the lent values in that global on entry and clears it on exit. A call that
  arrives while it is clear traps.

That is one global for the bare runtime, added to the audited list of
[`unsafe-and-global-state.md`](unsafe-and-global-state.md) §4, and it holds borrowed values only between
the block's braces, which is the lifetime the checker already gave them.

`cancho_checked_path` and `cancho_path_covers` are string code with no system under it. They are compiled
for target 3 as they are, so that an `Fs` narrowed by a tool (`--root`) confines it by the same code that
confines it on Linux. (`bare.ll` gains `memcmp` and `strlen`, which they call.)

**Handles are the system's own.** `open` answers a number; what it means is the module's business (an
index into a table in the kernel's state). The runtime's convention for failure (how an errno comes back)
is taken from `runtime.ll` as it is, and is written down in §9's first step, not guessed here.

## 6. Effects and authority

- The module's functions have rows of their own: for cancho-os, the `mmio(...)` of its card. The block's
  row is those rows and the body's.
- The body's hosted effects (`args`, `fs_read`, `fs_write`, `file_read`, `file_write`, `dir_read`,
  `dir_write`, `io_read`, `io_write`, `err_write`) are **discharged** by the block: they do not appear in
  the row of the function that contains it. This is the one place a row stops being the union of what is
  called, and it is sound for the reason a handler is: within the block those effects are *implemented*
  by functions whose own effects were just added.
- So `cancho authority` of the image still prints addresses and registers and nothing else, which is
  what it prints today; and `authority` of a tool on its own still prints `fs_read("")` and the rest,
  which keeps its manifest (`tools.toml` in cancho-tools) true on both kinds of target.
- A tool holds `Args`, `Fs`, `Io`. It holds no `Mmio`. That a function not lent a device cannot reach it
  stays true of the tool's code: it reaches the card only by asking the system, which is what a program
  does to a kernel.

## 7. What is static and what is not

Static: the module has every function, with the right types; the block is not nested; the three
capabilities do not leave the block (they are in a region of the block's own, like a borrow's).

Not static, and stated: a hosted builtin can be reached on the bare target with a capability that did
not come from a block, since `split(world)` still hands a bare program an `Fs`, an `Args` and an `Io`.
Today that is refused if reached (§5 of `freestanding.md`). With a `system` block somewhere in the
program the refusal can no longer be "this builtin is reached", because it is reached, rightly, from
inside the block. Two ways:

- (a) **Trap at run time** when the global is clear. Simple; a mistake is found the first time it runs.
- (b) **Make the capabilities of `split(world)` unusable on this target**: `Args`, `Fs` and `Io` from the
  world are a different, uninhabited flavour there, so a hosted builtin type-checks only with a block's.
  Static; costs a rule in the checker and words in `freestanding.md`.

Proposed: (a) first, (b) before the feature is called done. The owner may prefer (b) at once.

## 8. What it does not do

- **It is not isolation.** The tool's code runs in the kernel's address space with the kernel's
  privileges. What holds it is the type system: it was compiled by this compiler, in the same image.
  Loading a program that was compiled elsewhere is cancho-os's open question and is not answered here;
  this block is meant to be the shape that answer plugs into (the module is the system-call table).
- **No clock, network, process or thread** for the code in the block: those builtins stay refused.
- **One system at a time, one thread.**
- **A tool's `main` is not used.** The kernel calls the tool's `run`; each tool's `main` only splits the
  world and calls it. Two tools in one image need their top-level names not to collide, which is the
  ordinary rule for modules.

## 9. Steps, each with what shows it works

1. **The exact list as a program.** The table of §2 was made by a throwaway script. It becomes a program
   in the repository (with `scripts/ll-census.cho` of the native-backend epic, #841), and the runtime's
   convention for each of the twenty-three is written down beside it: arguments, result, how an error is
   told. *Shows:* the table reproduced, and a test that fails when a tool starts to reach one more.
2. **Streams and arguments.** `out`, `err`, `in`, `flush`, `arg`, `arg_count`. The form, the checker's
   rules for it (§4, §6), the driver's functions (§5), the trap.
   *Shows:* `tests/probes/bare_system.cho`, a program for target 3 whose system writes into a slice,
   builds into a module that calls nothing it does not define; the same source built hosted with the same
   module answers the same bytes; cancho-os prints `jsonq`'s answer to a document given on its console.
3. **Files and directories, read.** `open`, `read`, `pread`, `size`, `close`, the directory ones, with
   `cancho_checked_path` on the bare target.
   *Shows:* a system whose files are slices in memory; `hash`, `peek`, `seek`, `list`, `tally` built into
   cancho-os and run over SSH against its FAT card, their answers compared with the same tools run on
   another machine over the same files.
4. **Files and directories, written.** `write`, `pwrite`, `sync`, `truncate`, `lock`, rename, remove.
   (Built: `write`, `sync`, `lock`, rename, remove and the two of `step`; `replace` runs in cancho-os.)
   *Shows:* `write`, `replace`, `move` in cancho-os, each change a version and a line in its record;
   cancho-tools' own conformance suite, as far as it can be pointed at a remote board.
5. **§7 (b)**, if (a) was built first.

## 10. What was read in the compiler, and what it means for the order

Read at `ad5bbbb8`, before any code, to find where the work is.

- **How a function is called.** A cancho function is `@lexs_N` in the module, N its node. A parameter that
  is a slice (`&r [byte]`) is two arguments, a pointer and a length; any other reference, a capability's
  among them, is one pointer; a whole number is an `i64`. (A function `out[&s, &b](k: &!s [int], p: &b
  [byte], extra: int)` is `@lexs_28(ptr, i64, ptr, i64, i64)`.) So the functions of §5 are short: load what
  was lent from the global, pass it on with the runtime's own arguments, which already are a pointer and a
  length wherever the operation takes bytes.
- **A statement is known in ten places.** `borrow` is the nearest existing one: the parser (`ast.cho`),
  the kinds (`kinds.cho`), the checker and writer of bodies (`body.cho`, three places), the formatter
  (`printing.cho`), the two listings (`listing.cho`, `jsonprint.cho`), the reader of a stored program
  (`ingest.cho`) and its identity (`identity.cho`). A new statement is all ten.
- **No new reserved word is needed.** `system` then a name then `(` is two names in a row at the start of
  a statement, which is nothing today. The parser can take it there and nowhere else, so no program that
  has a variable called `system` changes meaning.
- **Effects are the hard part, and not where §6 put it.** What a function performs is a set of bits
  (`effects.cho`, `st[54]`), one for each label a builtin performs. A label that carries an argument
  (`fs_read("")`, `mmio("...")`) is *not* in the set: it raises flags that say "this function performed
  something the set does not follow", and what exactly is worked out elsewhere, for `authority`
  (`authority.cho`, `narrowing.cho`). So discharging `fs_read("")` at the block is not "clear some bits":
  the flags it raised are the same flags a `mmio("...")` in the same body raised, and clearing them would
  lose the kernel's own. Doing it soundly means following labels with arguments precisely at the block,
  in both places.

**So the order changes, and §6 and §7 are not the first thing built.**

1. *First, the mechanism and no change to effects.* The block lends, the driver's functions answer, a
   call with nothing lent traps. The hosted effects are **not** discharged: the function that contains
   the block declares them (`io_write`, `args`, `fs_read("")`, ...), and so do its callers up to `main`.
   The capabilities are the ones `split(world)` already gives a bare program (§7 (a)). `cancho authority`
   of the image then lists those labels beside its addresses. That is true (the image does read files,
   its own), and it is less sharp than today's report, which says the image never touches a filesystem.
   Nothing about effects can be wrong in this step, because nothing about effects is touched.
2. *Then the discharge of §6 and the capabilities of the block (§4 `as (...)`, §7 (b)), together*, as one
   change to the effect checker and to `authority`, with tests that can fail: a body that performs a
   `mmio` of its own inside the block must still have it in the row.

Step 1 is enough for cancho-os to run the tools. Step 2 is what makes the report as sharp as it is today.

## 11. Open, for the owner

- The word: `system ... as ... in { }`, or another.
- §7: (a) then (b), or (b) at once.
- Whether the names of the module's functions are fixed by this document or by a module of the library
  (`std.system`) that a program's module must mirror, which would let the checker's message point at one
  place.

## 11b. The clock, from a lent system

`clock_ms(clock)` and `clock_unix_ms(clock)` are answered by the module's `clock(.., wall: int)` (`wall` 0: milliseconds
since a moment of the system's choosing, which only go up; 1: since 1970), written into `@cancho_clock_ms`, the
function both builtins call on every target. The block discharges `clock` when the module has `clock` (the table of
§12.2 gains that row). Without it, `@cancho_clock_ms` traps and `clock` stays in the row, as for every other operation.
A system that does not know the date answers what it decides; cancho-os answers 0 (its `docs/clock.md`).

Random bytes need nothing here: a program asks for them by opening `/dev/urandom` through an `Fs` that covers it
(`docs/narrowing-into-several.md`), which a lent system answers with `open` and `read` like any other path.
*Corrected with 11k:* a system need not have such a path, and cancho-os does not; random bytes are `random_bytes`, under
the label `random`, operation 37 of a lent system.

The block takes up to twelve lent values (it took eight): cancho-os lends nine since it lends the processor for its
counter.

Measured: `tests/probes/bare_system_clock.cho` asks twice how long it has been and once what the date is, from a module
that counts by twos; it builds for `aarch64-none-elf` into a module that calls nothing it does not define;
`cancho authority` of it for that target says it performs nothing; with no `clock` in the module, `@cancho_clock_ms`
traps and the report says `clock` (`tests/commands/freestanding.sh`, `a_lent_system_answers_the_clock`). cancho-os 0.0.52
runs a program that asks both, in QEMU.

## 11c. A connection out, from a lent system

`tcp_connect(out, host, port)`, `conn_read`, `conn_write` and `conn_close` are answered by the module's `dial(.., host:
&[byte], port: int)` (a handle, or minus why), `receive(.., handle: int, into: &![byte])` (how many bytes came, 0 when
the other end has closed, or minus why), `send(.., handle: int, data: &[byte])` (how many were taken, or minus why) and
`close`, the same function that closes a file: a handle is the system's to tell apart. They are written into
`@cancho_net_tcp_connect`, `@cancho_net_conn_read` and `@cancho_net_conn_write`, the functions the builtins call on
every target, and the answers are laid out as the hosted runtime lays out its own (`runtime/net.c`), so `Dialed`,
`Received` and `Sent` are matched the same way. A connection from a lent system waits: `Received::Again` and
`Sent::Again` are never answered (`conn_nonblocking` is not served). *Corrected with 11j:* they are answered when the
system answers minus 11 (EAGAIN), which it does only for a connection the program made not to wait.

The host and the port are held to the bound of the `Out` before `dial` is asked, by `@cancho_sys_dial_check` in
`runtime/bare.ll`, which traps where the hosted runtime traps (`netrt_dial`, `netrt_checked_host`): exactly from edition
10, `*.` for one label, a prefix before. That is the language's promise, as the prefix of a path is; whether the system
lets *this* program reach that host is the system's own rule. `net_out` is then discharged whatever its argument, as
`fs_read` is (§12.2); which labels with an argument a block discharges are kept in bits 40 on of the lent mask
(`instances.lent_args`: 2 `fs_read`, 8 `net_out`).

The block takes up to twenty lent values (it took twelve): a system that answers connections over its own network
stack lends that stack's state too, and cancho-os lends seventeen.

Measured: `tests/probes/bare_system_net.cho` connects through an `Out` narrowed to `10.0.0.1:80`, sends four bytes,
reads until the other end closes and closes, against a module whose host answers three bytes twice; it builds for
`aarch64-none-elf` into a module that calls nothing it does not define, the dial is checked before the module is asked,
and `cancho authority` for that target says it performs nothing; with no `dial`, `@cancho_net_tcp_connect` traps and the
report says `net_out("10.0.0.1:80")` (`tests/commands/freestanding.sh`, `a_lent_system_answers_a_connection_out`). The
check itself was held, outside the compiler, to thirteen hosts, ports and bounds whose verdicts were read off `net.c`:
it agreed on all of them.

## 11d. The trap is a call, and the allocator is behind one pointer

The first slice of cancho-os's `docs/programs.md` (a program that fails ends alone, and a program that waits), which
changes nothing a program can see:

- **`cancho_trap` is `noinline` on the bare target.** It was one `udf #0xc11f` that LLVM wrote in line at every check.
  Now each function that can trap calls it: LLVM folds the checks of one function into one call, so the address a
  trap is called from names the function, not the check. A lent system can later make that one function end the
  program instead of the kernel. On other targets it is written as before.
- **The allocator of `runtime/bare.ll` keeps its state in one record** of 52 words: where the next fresh memory
  begins, the chunks given back, the 48 lists of the heap's blocks by size, and the two ends of the memory it hands out
  (0 for the link's two symbols). `@cancho_bare_arena` points at it; null is the module's own, `@cancho_bare_own`.
  Pointing it at another record is how a later slice gives a program its own block.

Measured on cancho-os 0.0.54 (the LLVM backend): the image went from 865,952 to 808,544 bytes; its 8,560 `udf` are 1,
reached by 609 `bl cancho_trap`, and no other branch reaches it (`llvm-objdump -d`). The kernel's `heap` check (600
growing buffers, a block of 64 KiB made and given back 20,000 times, 0 bytes wrong), `fail trap` and `fail memory`, and
`netout.sh`, `keys.sh`, `agents.sh`, `authority.sh` and a listing of 5,000 names over SSH pass as before.
`freestanding`, `native_subset`, `duplication` and `regen` pass.

## 11e. A block that runs on its own stack, and is left by a trap

The second slice of cancho-os's `docs/programs.md` (its section 9), designed here before it was built, as that
document's decision 1 asks, and built as the owner took it (2026-11-28: all three open points as proposed). What a
program that fails does to the kernel is that document's business; this is what the language and the compiler do.

### The statement

```
system ksys(con, vio, dma, k, line, h) runs (mem, at, size) as (heap: Heap, args: Args, fs: Fs(""), io: Io) in {
    return which_tool.run(heap, args, fs, io);
}
```

- **`runs (mem, at, size)`**: `mem` is a name of the function, an `Mmio` capability; `at` and `size` are whole
  numbers. The block of memory `at .. at + size` is the program's: its stack, its heap, and the compiler's record of
  it. `size` must be a power of two of at least 64 KiB, `at` a multiple of 16, and the block inside one range of
  `mem`'s bound. Each is checked where the statement is reached; one that fails is a trap with nothing lent, which is
  the kernel's (it is the kernel that chose them).
- **`as (name: Type, ...)`**: the capabilities the block makes, which exist in it and nowhere else (§4 proposed
  `as (args, fs, io)` by position; the types are written, since the list has grown with §11b and §11c and will grow
  again). Each type is one the system answers: `Heap`, `Args`, `Io`, `Fs("..")`, `Clock`, `Out("..")`, `Ports("..")` (11h). In the block
  each is a unique borrow (`Heap`, `Io`) or a shared one (the others) whose region is the block's, so none can leave it.
  None has any bytes in the code.
- **What the body may name of the function around it**: whole numbers and booleans, which are copied into the
  block when the program starts, and nothing else. It assigns to none of them. The lent values are frozen as they are
  now. So the body can be run on another stack, and (in the next slice) across several calls of the function, whose
  own variables are gone by the second.
- **`return e`** in the body, `e` a whole number, ends the program with `e`. It leaves the body, not the function,
  and runs no `defer` of the function. A body that reaches its end ends with 0. Without `runs` a `return` in a
  `system` block is refused, as now.
- **After the statement** nothing is lent, in every case. The kernel reads what happened from the block, through
  `mem` (`mmio_read64`), at fixed places:

  | bytes from `at` | |
  |---|---|
  | 0 | the state: 0 fresh, 1 running, 2 ended, 3 failed |
  | 8 | the value it ended with, or why it failed: 1 a check of the language, 2 no memory left, 3 no stack left |
  | 16 | where it failed: the address `cancho_trap` was called from |
  | 24 to 191 | the program's saved registers (21 words) |
  | 192 to 607 | its allocator's record (52 words, §11d) |
  | 608 to 863 | the whole numbers and booleans the body names, copied (at most 32) |
  | 1024 | its heap begins, growing up |
  | `at + size * 3 / 4` | its stack's end: below it the heap stops, and 4 KiB above it the stack does (16 KiB when the module is built by the backend of cancho's own: `docs/native-backend.md` 19.3) |
  | `at + size` | its stack's top, growing down |

  A statement reached with a state that is not 0 runs nothing (the next slice gives 1 its meaning: a program that
  waits goes on). The kernel writes 0 there before it starts a program in a block.

### What it compiles to

The checker writes code as it walks a function (`emit.cho`), into the function's body (buffer 1) and its entry
block's `alloca`s (buffer 2). The body of the block is written there as any block is, and **cut out** when it ends:
what was added to the two buffers since it began is the body's, and becomes a function of its own,
`@cancho_runs_body`, with an `alloca` for each binding the body named outside it, filled from the block's copies. Its
temporaries, labels and slots are numbered on from the function's, so nothing in it collides with what stays. A
variable of the function that the body reads is a load of its slot (`%s<n>`), so the checker records which slots the
body reached outside itself; that list is what is copied.

In the function, where the body was, the statement becomes:

1. the checks of `at` and `size`; the state read, and if it is not 0, on to step 6;
2. the copies stored at `at + 608`; the allocator's record cleared, its two ends set to `at + 1024` and the stack's
   end; the program's saved stack pointer set to the top and its return address to `@cancho_runs_start`;
3. what is lent stored, as now; `@cancho_sys_block` set to `at`, the allocator's pointer (`@cancho_bare_arena`) to
   the block's record, `@cancho_stack_end` to the stack's end plus 4 KiB, `@cancho_runs_hook` to the module's
   `@cancho_runs_failed`; `@cancho_sys_on` to 1;
4. `call void @cancho_switch(ptr @cancho_sys_back, ptr <the program's registers>)`;
5. (back here when the program has ended or failed) `@cancho_sys_on` 0, the four back to null and 0;
6. nothing lent.

`@cancho_runs_start` is written once per module: the state 1, a call of `@cancho_runs_body`, its value and the state
2 stored, and `@cancho_switch(<the program's registers>, @cancho_sys_back)`, which does not come back. The switch is
one function in the module's `module asm`: the 21 words of the processor's calling rules (x19 to x30, the stack
pointer, d8 to d15) stored where the first argument says and loaded from where the second says, and `ret`. (For the backend of cancho's own the same instructions, from the same list,
are the body of a function marked `naked`, which it writes with its encoder; the words are the same: `docs/native-backend.md`
section 19.) It is
the run of instructions the probe of cancho-os's `docs/programs.md` section 8 measured. LLVM sees an ordinary call
that keeps what a call keeps, which is true.

**The functions of the system** (§5) gain, for a block with `runs`, a call of `@cancho_runs_away` before the call of the
module's function and of `@cancho_runs_back` before each `ret` (put into their text once they are written): room for
the kernel's answer (the stack pointer less 16 KiB not below the end, or a trap, which at 1 is the program's, why 3; 64 KiB
with the backend of cancho's own, whose answers take more of the stack: `docs/native-backend.md` 19.3),
`@cancho_sys_on` to 2 and the allocator to the kernel's; and back. Both do nothing when no program runs. The stack's end stays the
program's while the kernel answers: an answer that overran it would trap at 2, which resets the board, and writes
nothing outside the block's stack first.

**The trap** (`driver.cho`, the target with no system) becomes: if `@cancho_sys_on` is 1 and `@cancho_runs_hook` is
not null, the hook is called with where the trap was called from (`llvm.returnaddress`), and it stores the state 3,
why from `@cancho_sys_why` (1 unless the place that traps stored 2 or 3) and where, and does
`@cancho_switch(<the program's registers>, @cancho_sys_back)`; otherwise `udf #0xc11f` as now. The trap is written
after the module's functions, so that whether it has a block that runs is known: one without keeps the trap of one
instruction, and so the forms the backend of cancho's own reads (`tests/native/subset.txt`) do not change for it. (A module
with a block that runs adds the forms of `docs/native-backend.md` section 19, which that backend reads since N8.) The
switch is reached through the hook, and `@cancho_sys_on`, the hook, the stack's end and why are `runtime/bare.ll`'s. A `system` block without `runs`
never sets the hook, so its traps stay the kernel's. The allocator's traps for no memory (`bare.ll`) store 2 first.

**The stack's end, at every function** (cancho-os `docs/programs.md`, decision 2): on this target each function
begins with `call void @cancho_stack_check()`, which compares the stack pointer (the address of a cell of its own
frame, so that the backend of cancho's own reads it too) with `@cancho_stack_end` and below it stores 3 in
`@cancho_sys_why` and traps. ~~It is not written for the backend of cancho's own, which refuses `runs`.~~ *Corrected by N8
(`docs/native-backend.md` section 19):* it is written for that backend too, which builds `runs` now. The end is 0, which nothing is below, until a block that `runs` sets it.
The call comes after the function's own frame is taken, so a frame of up to 4 KiB that went past the end is caught
before anything is written below the stack.

Measured on cancho-os 0.0.54 with a compiler that has only this check (not kept, and not in this change):

- *As one call*: the image goes from 808,544 to 849,440 bytes (+5.1%), with 6,153 calls of the check
  (`llvm-objdump -d`). The check itself is eight instructions, one of them a load the global's being `internal`
  would save.
- *Written in line* (the comparison at the start of each function, not a call): 906,976 bytes (+12.2%). LLVM
  writes small functions into their callers, and each copy keeps its comparison. So it is a call.
- *What it costs a command*: during one `hash` of a file of 300,000 bytes the check ran about 65,000 times (QEMU as
  `virt`, `-d exec,nochain` with `-dfilter` on its first instruction, counted against a run with `tell` in its place:
  65,035 and 64,887 in two runs), so about 0.5 million instructions more. The command took 36 to 42 ms of QEMU's time
  under `-icount shift=0` with and without the check, about 39 million instructions: the check is near 1.4% of it,
  inside what the disk's waits move the time by. The hash was the one `shasum -a 256` gives, both times.
- *Frames*: the largest of the image takes 2,960 bytes of the stack (`sub sp, sp, #...`). The 4 KiB above the end
  covers it; a test of the image should fail when a frame is larger.

**The allocator in the block**: `@cancho_bare_arena` points at the block's record while the program runs, and at
null (the kernel's) while the kernel answers; the record's ends keep its heap below the stack's end. So no memory of
the program is ever in the kernel's lists, and a program that fails leaves nothing there to give back.

**The arguments** stay in `@cancho_sys_args` in this slice: a program runs from its start to its end or its trap
before anything else does. The next slice, where a program waits while others run, moves them into the block (11f).

**Refused**, each by a rule the checker has: `runs` on any other target (`unsupported-on-target`)~~, and with the
backend of cancho's own until it writes the switch and the check (`unsupported-by-backend`; cancho-os
`docs/programs.md`, decision 9)~~ (*corrected by N8:* that backend writes both, `docs/native-backend.md` section 19, and is
not refused); a body that names anything of the function but a whole number or a boolean
(`unknown-name`: the body does not see it), or assigns to one (`assign-to-immutable`: it has a copy); more than 32
names copied, or `runs` with other than three (`arity-mismatch`); `mem` not an `Mmio`, `at` or `size` not whole
numbers, an `as` type the system does not answer, a `return` with no whole number (`type-mismatch`).

### Tests that can fail

- In this repository, freestanding cases in QEMU as `virt`: a body that ends with a value (the value is read back);
  one that traps (state 3, why 1, and the kernel prints after it); one that asks for more memory than the block has
  (why 2); one that calls itself until the stack ends (why 3, and nothing outside the block changed: a pattern
  written around it is read back whole); a hundred of each in one boot, the kernel's own heap not moved; a trap in a
  function of the system (state 2 of `@cancho_sys_on`) still the kernel's.
- The checker's refusals, each with a probe that must be refused and one beside it that must not.
- In cancho-os, what its section 9 says for slice 2, judged by OpenSSH, `checklog.py` and `fsck.fat -n`.

### Decided (2026-11-28)

The owner took the three points as proposed: `return e` is the program's value; `as` has its types written; the stack
is a quarter of the block, fixed by the compiler (a fourth word in `runs` if cancho-os's table of programs ever wants
another size).

**Changed (2026-12-01, the owner's decision):** the stack is a quarter of the block, **at most 64 MiB**. A block of 1 GiB
gave its program 256 MiB of stack and 768 MiB of heap, and the compiler building cancho-os's kernel on its board needs more
heap than that and nothing like that stack (cancho-os's docs/build.md). Blocks of up to 256 MiB are as they were.

## 11f. A block that is left to wait, and entered again

For cancho-os `docs/programs.md` slice 3, whose section 12 says what it asks of the compiler and records what its
owner decided (2026-11-29): only a program the kernel starts to stay waits; what it waits on is cancho's `Poller`.

**"Later".** The functions a block's system answers already return whole numbers. Two of them may answer the least
whole number (`-9223372036854775808`), which no operation answers otherwise: `getchar` and `poller_wait`. The
function the compiler writes around each then, while a program runs (`@cancho_runs_waiter` not null), calls
`@cancho_runs_wait`, which stores state 4, *waiting*, at the block's first word, takes the lending away
(`@cancho_sys_on` 0) and switches to the kernel, which goes on after the statement as after an end or a trap. The
registers saved are those of the call, inside the function that asked: nothing of the kernel's is on the program's
stack, and no function of the system was left half way (it returned "later" and is done).

**Entered again.** Reaching the statement with a block whose state is 4 does what reaching it does (what is lent is
stored, `@cancho_sys_on` 1, the count of arguments asked again), then `@cancho_runs_resume`: the block's allocator,
stack end, hook and arguments are made the program's, the state 1, and the switch loads the registers the program
left with. It goes on in `@cancho_runs_wait`, which returns into the function that was told "later", and that asks
the same function of the system again, with what is lent loaded again: the kernel may lend other values on every
entry (its handles for that program, its line). Entering too soon is harmless: it is told "later" again. The copies of
the body are made only when the block is fresh.

With no program running (a block that does not run, or a module with none), "later" goes to the program as the
answer: a system that has no way to come back must not give it.

**A poller, lent.** `poller_new`, `poller_add_conn`, `poller_modify`, `poller_remove`, `poller_wait` and
`poller_close` are answered on this target by the module's `poller` (nothing of its own: a handle), `watch` (a
poller, a handle, a token, what is wanted, whether it changes what was watched: 0 or why), `unwatch` (a poller and a
handle) and `wait` (a poller, the pairs it writes into, how long: how many pairs, minus why, or "later"), and closed
by `close`, laid out as the runtime of a hosted target lays them out (`runtime/net.c`). A block discharges `poll`
when its module has all five.

**The arguments** move into the block: from 1024, 1,024 of 256 bytes, where `arg` copies an argument when a
program runs (`@cancho_args_at`, null otherwise, where they stay in `@cancho_sys_args`, sixty-four of them). A program
that keeps an argument across a wait keeps its own bytes while another program is given others. The heap of a block
begins at 263,168. (Sixty-four in a block, and the heap at 17,408, until a compiler with 195 files on its line, the
kernel cancho-os builds on its own board, trapped at the sixty-fifth: its docs/build.md.)

**Shown**: `tests/probes/bare_runs_wait.cho` in QEMU as `virt`, two programs in two blocks, each told "later" three
times, entered in turn; each prints its own argument after every wait, one ends with 42 and the other traps after its
last (state 3), and the kernel goes on to its end.

## 11g. "Later" at any call

For cancho-os `docs/programs.md` slice 4 (section 13, decided 2026-11-29): the kernel takes its turn at a program's
next call after 10 ms, whichever call it is.

**Every call.** The function the compiler writes for each of the 30 operations a block's system answers (`write`,
`flush`, `arg`, the files, the clock, the network, the poller) checks the answer for the least whole number, as
`getchar` and `poller_wait` did in 11f, and leaves the block the same way. `stat`, which asks the system three
times, checks each answer, with labels of its own. With no program running the answer goes on as it is, as in 11f;
the cost in a module with no `runs` is a compare and a branch never taken after each call.

**Asked again where it was.** A function that asks more than once (`stat`) asks again the ask that was told "later", with
what is lent loaded anew, and keeps what the earlier asks answered. Until 2026-12-02 it went back to its first ask. A system
whose first answer takes the program's whole turn then says "later" to the second ask every time, and the function never
returned: cancho-os on a real Pi 4, where `list --long` of a directory of two clusters ran for minutes and one of one cluster
for 30 ms. `tests/probes/bare_runs_stat.cho`: a system that gives one answer each time the program is entered.

**The rule a system keeps.** A function of the system answers "later" before it has done anything: asked again, the
same function with the same arguments, it must do what it would have done the first time. The compiler cannot check
that; it is the system's to keep. A system that says "later" after a write was half done would write twice.

**Shown**: `tests/probes/bare_runs_turns.cho` in QEMU as `virt`, built by LLVM and by the backend of cancho's own:
two programs whose every call of the clock is "later" once, each leaving its block at each of its five calls; each
prints its letter after each answer, in the order the kernel entered them, and each ends with its own count.

## 11h. Listening, from a lent system

For cancho-os `docs/programs.md` slice 5 (section 14, decided 2026-11-29): a program that answers on a port.

**What is lent.** `tcp_listen` (`tcp_listen_on` is not, yet), `tcp_accept`, `poller_add_listener` and `listener_close`
are answered on this target by the module's `listener` (a port, a backlog, and an address or 0: the listener's handle,
or minus why) and `take` (a listener: a connection's handle, minus why, or "later" when nobody is waiting), laid out
as `runtime/net.c` lays out `Listening` and `Accepted`; a listener is watched by `watch` (what `poller_add_listener`
asks, wanting reading) and closed by `close`. (`listen` and `accept` are names of the prelude, which a module may not
take.) `Accepted::Again` is never answered: a program here is entered again instead. A block makes a `Ports("..")`
for its body as it makes an `Out`.

**The bound.** The port is held to the `Ports` bound before the system is asked, as `runtime/net.c` holds it on every
other target: what follows the bound's last `:`, or the whole bound, is its port when it is not empty; a port that
is not the bound's is a trap (`@cancho_sys_listen_check` in `bare.ll`).

**Discharged.** A block whose module has `listener`, `take` and `close` discharges `net_in`, whatever its argument,
and `conn_accept`.

**A connection kept by number.** `conn_detach` and `conn_attach`, which `std.conns` keeps a table of connections
with, are `bare.ll`'s own: the ticket is the handle, since a handle here is the system's number for what the program
holds, checked on every call. A hosted ticket carries an epoch against a number used again; here a number the program
closed and was given again is its own mistake, and reaches nothing it does not hold.

**Shown**: `tests/probes/bare_runs_listen.cho` in QEMU as `virt`, built by LLVM and by the backend of cancho's own: a
program listens on 7000, is told "later" twice by `tcp_accept`, takes the connection its system then gives it, reads
"hi" from it, and ends with 2.

## 11i. A file changed where it is, from a lent system

For cancho-os `docs/own-files.md` (cancho-os#55, decided 2026-11-29): a database's page file, written at offsets, cut
shorter and grown, in a directory the kernel's owner declares a program's own.

**What is lent.** `open_new` and `open_rw` are answered by the module's `open`, as `open_read` is, with the mode the
runtime gives each (3 and 4); `dir_open_new` and `dir_open_append` were already its `step`. Two functions are new:
`write_at` (a file, an offset, the bytes: how many were taken, or minus why), which answers `file_pwrite`, and `cut` (a
file and a length: 0, or minus why), which answers `file_truncate`. A module without them has a function in their place
that traps, as for every other operation. `file_pread`, `file_sync`, `file_size` and `file_lock` were lent already.

**Discharged.** Both are `file_write`, which a block whose module writes already discharges. `open_new` and `open_rw` are
`fs_write`: a block whose module has `open`, `folder`, `write`, `write_at` and `cut` discharges it, whatever its argument, as
it discharges `fs_read` (the path was held to the `Fs` prefix before the module is asked). Whether a file may be changed in
place at all is the system's to say. (Found by cancho-os's `authority.sh`: before this, a kernel whose program opened a file to
change it gained `fs_write("")` in its own authority.)

**Shown**: `tests/probes/bare_system_write.cho` changes two bytes where they are and cuts its file shorter, and
`tests/commands/freestanding.sh` finds both calls answered by the module, and a trap where the module has no function for
them. In cancho-os, `pages` (its `src/pages.cho`) leaves on a FAT volume in QEMU the same bytes as it leaves on macOS
and Linux.

## 11j. The other end, and a handle that does not wait, from a lent system

For cancho-os `docs/db.md` (decided 2026-12-06): cancho-db's engine run as a program file (`--program`, [program-target.md](program-target.md)).
Built for the board with the compiler before this, it stops at three calls a system here does not answer: `listener_nonblocking`
(`proxy/engine.cho`), `conn_nonblocking` and `conn_peer` (`std.conns`). Nothing else of the engine and its TLS is in the way (read
from the `; needs-system` lines of a compiler that skipped the refusal).

**Why not "0, and nothing asked".** The first design answered both `*_nonblocking` calls with 0 in `bare.ll`, since a block's
waits already answer "later" and never block (11f, 11g). That holds for a block, not for a program: an EL0 program asks by
`svc`, and cancho-os's `take`, asked by a program, makes it wait until a connection comes (its `src/ksys.cho`, `wait_for`). The
engine calls `tcp_accept` until `Accepted::Again` (`accept_all` in its `src/serve.cho`) and `conn_read` until `Received::Again`.
With nothing that can answer `Again`, the server stops at its second `tcp_accept` until a second client connects, and its first
client is never answered. Found by reading both sides, not run.

**What is lent.** Two module functions, operations 35 and 36 of `syscode.system_files` (and so the `svc` numbers of a program):

- `peer` (a connection: 0, or minus why), which answers `conn_peer`. It writes the other end into the bytes given as
  `runtime/net.c` writes them: 4 or 6, sixteen address bytes (an IPv4 address in the first four), the port big-endian; 19
  bytes, which `std.addr.decode` reads (`std.conns.peer`). Fewer than 19 bytes of room is refused before the module is asked,
  22 (EINVAL), as the hosted runtime refuses it. A module without `peer` has a function in its place that traps, as for
  every other operation (11i).
- `nonblocking` (a connection or a listener: 0, or minus why), which answers both `conn_nonblocking` and `listener_nonblocking`:
  a handle is the system's to tell apart, as `close` closes both. A module without it answers 0 and never traps: such a system
  waits, as every lent system did before this, and the call that asked for no waiting is still answered.

**Not yet, answered.** `take`, `receive` and `send` answering minus 11 (EAGAIN) are now `Accepted::Again`, `Received::Again` and
`Sent::Again`, as `runtime/net.c` lays out an EAGAIN; any other negative answer is a failure, as before. A system answers it only
for a handle the program made not to wait. One that never answers minus 11 sees nothing change: 11h's probe, told "later" twice and
entered again, passes as it did. "Later" and minus 11 are not the same: "later" leaves the block and asks again (11f); minus 11 goes
to the program, whose own loop is what waits (its `poller_wait`).

**The bound.** None: neither names a resource. `conn_peer` reads what the handle already holds, and a handle made not to wait
reaches nothing more ([conn-peer.md](conn-peer.md); [native-sockets.md](native-sockets.md)).

**Discharged.** Nothing: all three carry `[]` in their row (`builtins.cho`), so a block has nothing to take out of it for them.

**On a system that keeps the program apart** the two operations are asked by `svc` with 35 and 36, as every other one
(`syscode.program_functions`, now 6 to 36). The kernel's part (36 marks the handle; `take`, `receive` and `send` answer minus 11 for
a marked handle with nothing ready instead of waiting; 35 the peer from what its `tcp` table holds) is cancho-os's.

**Shown**: `tests/probes/bare_runs_peer.cho` in QEMU as `virt`, built by LLVM and by the backend of cancho's own: a program makes
its listener and its connection not wait, takes `Accepted::Again` once (its system answers minus 11 to the first `take`), then the
connection, reads its other end (10.0.0.7, port 51234) and `Received::Again` before "hi", and ends with what it saw;
`tests/commands/freestanding.sh` finds a module without `peer` traps at `conn_peer`, and that one without `nonblocking` answers 0.
cancho-db's server at 08b6785 with its TLS builds for the board with `--program` (`--emit obj`, both heap symbols its only
undefined ones).

## 11k. Random bytes, on every target, and from a lent system

For cancho-os `docs/db.md` §3a (2026-12-06): cancho-db's engine reads 32 bytes of `/dev/urandom` to seed its TLS. §11b said
that is how a program gets random bytes, through an `Fs`. The owner decided the board will not answer a path with its
generator: a file that is a generator is Linux's shape, and the board has no such file. So the language gets a call.

**The call.**

```
random_bytes(clock: &Clock, out: &![byte]) -> int
```

It fills every byte of `out` from the system's generator and answers 0, or **minus why** (an errno). Nothing is written to
`out` when it answers less than 0. Edition 16: a name an older file may already declare, so it is absent before 16
(`tests/reject/random_bytes_is_edition_sixteen.cho`). It adds no type and no `Split` field.

**The bound: 256 bytes.** `out` longer than 256 is refused with minus 22 (EINVAL) before any system is asked, on every target
the same. 256 is the most one `getentropy` gives (both macOS and Linux refuse more), so on a hosted target a call is one
call of the system and is never partly answered; and a kernel answers it from its generator's FIFO in a bounded time. A
program that wants more calls again (a TLS seed is 32 bytes). An empty `out` answers 0 and asks nothing.

**The capability: `Clock`, under a label of its own, `random`.** Neither the time nor random bytes names a resource: holding
either reaches nothing outside the program, and both only make it less deterministic. A `Clock` is what every program that
waits already holds, `fork_clock` gives every thread one, and the engine's row has `clock` already. A capability of its own
would be a new type and a seventeenth `Split` field, so every `main` written for edition 16 would change for a call that
reaches nothing. What a reader of the authority needs is to see that a program draws random bytes, and that is the label:
`random_bytes` performs `random`, not `clock`, so a row that draws must name `random`, `cancho authority` lists it, and a
manifest (cancho-os's `manifest.lend`) lends it or not, apart from the clock. A plain label: it has no argument, since there
is nothing to narrow.

**Hosted** (`runtime/net.c`, `cancho_random_bytes`, beside `cancho_clock_ms`): one `getentropy(out, n)`, which libSystem has
since macOS 10.12 and glibc since 2.25, and which reads the system's generator (`getrandom` on Linux). It answers 0 or minus
the errno. The support is the module's network and clock support, which every program that reads the clock already has.

**From a lent system**: operation 37 of `syscode.system_files`, the module's function

```
random(.., into: &![byte]) -> int      // 0, or minus why
```

written into `@cancho_random_bytes(ptr %p, i64 %n)`, the function the builtin calls on every target, behind the same two
checks (empty: 0, not asked; over 256: minus 22, not asked). A module without `random` has a function in its place that
traps, as for every other operation. The block discharges `random` when the module has `random` (the table of §12.2 gains
that row). `bare.served` serves `random_bytes`, and `bare.needs_system` says it needs a system (it is after builtin 188,
which until now meant "no").

**On a system that keeps the program apart** (`--program`, [program-target.md](program-target.md)) it is `svc 37` with x0 the
buffer's address and x1 its length (at most 256), and `syscode.program_functions` writes operations 6 to 37. What the kernel
answers is cancho-os's: from the RNG200, and minus why when the generator has not been started (by `net eth`, on the board).
Which errno that is is the kernel's to choose; ENODEV (19) says it best, and the program sees it as it is.

**Not done here:** the kernel's side of 37 (cancho-os), and cancho-db's engine moving from `/dev/urandom` to the call (cancho-db).
A `std` wrapper (a `Random` that fills more than 256 bytes): nothing needs one yet.

**Shown** (`tests/commands/random.sh`, on macOS): `tests/probes/bare_runs_random.cho` built for this machine and run draws 32
bytes twice, both answered 0 and the two different; no bytes answers 0, 256 answers 0, 257 answers minus 22 with not one of its
bytes written. Its module has one `getentropy`, after the bound. `cancho authority` of it names `random` and not `clock`, for this
machine and for `aarch64-none-elf`; its row without `random` is refused (`effect-not-declared`). Built with `--program` for
`aarch64-none-elf` it is not refused, the object is an ELF, and `@cancho_random_bytes` asks `@cancho_svc(i64 37, ptr %p, i64 %n)`
after the bound. `tests/probes/bare_system_random.cho` with a module that has `random` asks it and `cancho authority` says it
performs nothing; with the function renamed, `@cancho_random_bytes` traps and the report says `random`. Not run: on Linux (CI),
and on a board, whose side is cancho-os's.

## 12. The discharge of §6, designed against the checker

Built as written here; what was learned building it is marked "(built)". Written before the code, after
reading `effects.cho`, `authority.cho`, `narrowing.cho` and the block in
`body.cho` at `f1fa983b`. It is step 2 of §10 as far as effects go. The capabilities of the block's own
(§4 `as (...)`, §7 (b)) are a separate change and are not part of it: the discharge needs to know what the
body performed and which functions the module has, and neither depends on where the body's `Io` came from.

### 12.1 Where, and on which target

The discharge is made at the block, in the function that contains it, and **only where there is no system
under the program** (`--target aarch64-none-elf`). On a hosted target the block is only its body (§"What is
built"): what the body writes goes to the real console, the module is checked and not used, and so nothing
is discharged. The row of the function that contains the block therefore depends on the target:

```
fn lend[&i, &g, &m, &u](io: &!i Io, args: &g Args, mem: &!m [byte], used: &!u [int]) -> [] int {
    var n = 0;
    system probe_io(mem, used) in {
        n = tell(io, args);        // tell: [io_write, args]
    }
    return n;
}
```

is exact for no system, and for a hosted target it is `effect-not-declared` (there the row is
`[io_write, args]`, and with that row it is `effect-declared-not-performed` for no system). A function that
owns the capabilities, as a `main` that owns the `World` does, declares neither and is the same source on
both, which is how `tests/probes/bare_system.cho` stays one file for two targets. A kernel is for one
target, and is checked for it: `cancho check --target aarch64-none-elf`, and `cancho authority --target
aarch64-none-elf`, which this change makes `authority` accept.

A command that checks a program without building it for a target (the ones that list identities) holds it
as a hosted one. That is stated here and not changed.

(built) So does the check of a generic definition: a function with a type parameter is checked once with no
code written, as for a hosted target, and cannot contain a block that discharges. Not changed either.

### 12.2 Which labels

A hosted label is discharged when the module has **every** function that answers a builtin performing it
and served by a lent system (`bare.served`). A label one of whose functions is missing is not discharged:
the body still performs it as far as the row goes, and reaching the builtin traps, as today.

| label | builtins served | the module's functions, all of them |
|---|---|---|
| `io_write` | `putchar`, `write_bytes`, `flush_out` | `out`, `flush` |
| `err_write` | `write_err` | `err` |
| `io_read` | `getchar` | `key` |
| `args` | `arg_count`, `arg` | `arguments`, `argument` |
| `fs_read("...")`, whatever its argument | `open_read`, `open_dir` | `open`, `folder` |
| `file_read` | `file_read`, `file_pread`, `file_size` | `read`, `read_at`, `size` |
| `dir_read` | `dir_enter`, `dir_open_read`, `dir_list`, `dir_next`, `dir_stat` | `step`, `list`, `next`, `stat` |
| `file_write` | `file_write`, `file_sync`, `file_lock` | `write`, `sync`, `lock` |
| `dir_write` | `dir_open_new`, `dir_open_append`, `dir_rename`, `dir_rename_new`, `dir_remove`, `dir_sync` | `step`, `rename`, `remove`, `sync` |
| `clock` | `clock_ms`, `clock_unix_ms` | `clock` (§11b) |
| `random` | `random_bytes` | `random` (§11k) |
| `net_out("...")`, whatever its argument | `tcp_connect` | `dial`, `close` (§11c) |
| `conn_read` | `conn_read` | `receive`, `close` (§11c) |
| `conn_write` | `conn_write` | `send`, `close` (§11c) |

Nothing else is ever discharged: not `heap`, not `fs_write("...")` (no builtin that performs it is served),
not `net_in` or the poller, a process, `ffi`, `mmio`, `cpu`. A builtin that performs a discharged label and
is not served (`read_bytes` for `io_read`, `file_pwrite` for `file_write`, `dir_mkdir` for `dir_write`) is
refused by the build if the program reaches it (`unsupported-on-target`), as today, so no image has one.

`fs_read` is discharged whatever its argument is. The argument is the prefix the path is held to, and that
is checked before the module is asked (`cancho_path_covers`, §"What is built"); the module's `open` and
`folder` answer for every path that passes.

### 12.3 How: the body is counted apart

What a function performs is one set (`st[54]`): a bit for each plain label, and flags that say "a label
with an argument was performed" (bits 61 and 62), "one was not followed" (57, 58), "a function value was
called" (56). The labels with an argument themselves are rows kept beside it (`instances.note_label`: the
function, the label, the literal). §10 said why clearing is wrong: the flag `fs_read("")` raised is the
flag a `mmio("...")` raised.

So nothing is cleared. At the block:

1. The module's functions are held to their places as today, and each one's row is performed by the
   containing function (`effects.perform_call`). This is before the body and outside the discharge: an
   `mmio("...")` of the module's `out`, or an `io_write` the module's own row declares, is in the
   containing function's row.
2. The set so far is put aside, and the body starts from the empty set. How many rows of labels with an
   argument there are is noted.
3. The body is walked as any block is. While it is, every label with an argument that is noted says
   whether it is one the block answers (`fs_read`, when the module has `open` and `folder`) or not; one
   that is not raises a bit of the body's set kept for this (55), and so does anything noted that has no
   row (a foreign function's symbol, a set of signals that was not narrowed).
4. After the body, the containing function's set becomes the set put aside and, of the body's:
   - every plain label that is not discharged;
   - the flags for a function value (56) and for a label that was not followed (57, 58), as they are;
   - the flags for a label with an argument (61, 62) if and only if the body performed one the block does
     not answer (bit 55), or one that was not followed, or called a function value. If none of those, every
     label with an argument the body performed was an `fs_read` the module answers, and the flags are not
     carried over.
   - The rows the body added for `fs_read` are taken out, when it is discharged. A row that was there
     before the block (the function reads a file outside the block too) stays. Every other row the body
     added stays: an `mmio("...")` or a `cpu("...")` the body performs itself, or a callee's row carries,
     is a row of the containing function as before, and is held to its row exactly (`mmio_inexact`).

One more place knows about paths: a call of a function whose row has `fs_read("p")`, from a function that
owns no `Fs` and declares no label with an argument, is refused (`effects.outside_owned`). Inside a block
that discharges `fs_read` that refusal is not made for `fs_read`; it still is for `fs_write` and `exec`.

The block's discharged labels are kept in one slot of the state, with a bit that says the body is being
walked. On a hosted target, and while nothing is built, the slot is never set and none of this runs.

### 12.4 Why the row is still true

A row says: running this function performs no more than these labels. For a hosted label, to perform it
is to reach the runtime's function for a builtin that carries it. In a module for no system that has a
`system` block, each of those functions is defined once, by §5, as: trap if nothing is lent, else call the
module's function. So while the body runs, everything that happens because of a label in the table of
12.2 is either a trap, which performs nothing, or a call of one of the module's functions named in that
row of the table; and the rows of those functions were performed by the containing function in step 1,
outside the discharge. A label is discharged only if all of its functions are in the module, so there is
no builtin under a discharged label whose answer is something the containing function's row does not
already hold. Everything the body does that is not in the table reaches the containing function's set
unchanged, because the body's set is added to it whole except for exactly those labels; and the flags that
make the checker careful are dropped only when the body's set shows that nothing but discharged `fs_read`
raised them. Where the checker cannot tell (a function value, a label it did not follow), the flags stay
and the function is judged as it is today.

It is the one place a row is not the union of what is called, and it is the place §6 named: within the
block those effects are implemented by functions whose own effects were just added.

What is not argued, because it is not true: that the row is right on a hosted target. There the runtime's
functions are the C library's, and the block discharges nothing.

### 12.5 What `cancho authority` prints

`cancho authority` is the union of what every function the program reaches performed. A tool's function is
reached, and it performed `io_write`: without more, the report of a kernel would list it although the
kernel's own rows no longer do.

For `--target aarch64-none-elf`, in a program that has a `system` block, the labels that block discharges
are left out of the report, for every function. The reason is the one of 12.4, and it is about the image
and not about the block: in that image there is one definition of each runtime function, and it is the
module's function or a trap, wherever the builtin is written. A function outside the block that calls
`putchar` declares `io_write` in its row (rows are checked one function at a time, without knowing who
calls); in the image it traps or is answered by `out`. What the module's functions perform is in the
report, since they are reached.

So for cancho-os the report is addresses, registers and `heap`, and "never touches the console, the
filesystem, the command line" again. `cancho authority` of a tool on its own, for its own target, is
unchanged: `fs_read("")` and the rest. `cancho authority` of the kernel without `--target` is that of a
hosted program, and lists the hosted labels (and the kernel's rows, written for no system, are refused
there first).

`authority-reached` (each function with its own labels) is unchanged on every target: `tell` performs
`io_write`, and says so.

### 12.6 Not in this change, and stated

- **A row that still lists a discharged label.** A function that performs no label with an argument is held
  both ways as every function is: `effect-declared-not-performed`. A function that does (a kernel's, with
  its `mmio`) is, while code is written, not held to "the row says more" for plain labels (`effects.check`,
  `both`); that is how it was. (built) The function that contains the block is held to it all the same
  (`effects.lender_exact`): a discharged label in its row that it performs nowhere outside the block is
  refused, unless it called a function value or performed a label that was not followed, where its set is
  not all there is. Its callers are not: a stale `io_write` in one of theirs is accepted as before, and
  travels up their rows; the report of 12.5 does not list it.
- **§7 (a) stays**: a hosted builtin reached outside the block is a trap, found when it runs.
- **One block in a program**, and none inside another, as before.

### 12.7 Tests that can fail

In `tests/commands/freestanding.sh`, each a build or a check and the rule it answers:

- a body that writes to an `Mmio` of its own inside the block: the containing function's row has that
  `mmio("...")`; without it, `effect-not-declared`; with one more, `effect-declared-not-performed`;
- a module with no `key`: the body's `io_read` is not discharged, and a row without it is
  `effect-not-declared`;
- a module with no `open`: `fs_read("")` is not discharged;
- the same source for the machine the gate runs on: `effect-not-declared` with the row for no system, and
  built and run with the hosted row;
- a containing function that declares a discharged label: `effect-declared-not-performed`;
- `cancho authority --target aarch64-none-elf` of the probes: no discharged label, the module's `mmio` and
  the body's own, and the label that was not discharged.

And by hand, each shown to fail a case above: the discharge made to drop the body's whole set; made to
ignore which functions the module has; made on a hosted target too.
