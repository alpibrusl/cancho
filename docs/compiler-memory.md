# The room the compiler asks for (#916)

Written 2026-11-30, with the change it describes. The first step of compiling on cancho-os (alpibrusl/cancho-os#35), where a program
runs in a block of 64 MB and the memory asked for must be there: nothing is overcommitted, and a request larger than the block is
refused (`programs.memory`) before the first token is read.

## 1. What it was

`driver.run_many` asks for the compiler's whole state in one allocation before it parses: the tree and the checker's tables (about 73
words a token), the four buffers the code is written into (**200 words a token each**, words where they hold bytes), and about 2.1
million words whatever the program. And `--std` gave every program the whole library, 48 files and about 169,000 tokens, whether it
imported any of it or not. On a host the pages never touched cost nothing; in a block they are the memory.

## 2. What changed

1. **`--std` brings the modules the program imports, and theirs** (`cliprog.std_wanted`, in `load_files`, so every command that takes
   `--std` has it). The program's files are read for `import std.NAME` (at the start of a line, with or without `as`), each such module
   of the library is read for its own, and only those are added, in the library's order. A program cannot name a module it does not
   import, so nothing it can see is gone. What does go (measured on cancho-os's kernel, below): the initialisers of the statics of
   modules the program never imports, and the calls of them in `main`.
2. **The code buffers grow with what is written** (`ast.emit_first`, `emit_size_per`, `layout_emit_per`). They start at 32 words a token;
   a program whose code outgrows them is written again with twice as much, up to 256 (more than the 200 every program had, so none that
   was built is now refused). Only in the modes that print nothing before they know the code fitted (`check`, `build`, `authority` and
   the reports built on them); the others keep 200. The code written is the same whatever the room: the compiler's own object built
   with the room growing is the same bytes as with 200 a token.

## 3. Measured (2026-11-30, on a Mac; the words asked for, times 8, by a build of the compiler that printed them)

| program | before | after | tries |
|---|---|---|---|
| cancho-os's `src/clock.cho` | 26.2 MB | 18.2 MB | 1 |
| `src/fat.cho` | 66.8 MB | **27.7 MB** | 1 |
| `sim/netpeer.cho src/inet.cho` | 116.5 MB | **39.3 MB** | 1 |
| `examples/tour.cho` | 52.2 MB | 24.3 MB | 1 |
| `tests/probes/bare_program.cho --std` | 1,149.1 MB | **16.5 MB** | 1 |
| `src/fat.cho --std` | 1,197.0 MB | 27.7 MB | 1 |
| cancho-os's whole kernel (with the compiler's front end in it), `check ... --std` | 7,543.1 MB | **1,639.0 MB** | 1 |
| the compiler's own sources | | 1,677.7 MB | 1 |

Every row that was refused in a block of 64 MB is now under it, except the last two: a program of about a million tokens still needs its
tree (73 words a token) and code room (128 at the first try) in one piece. That is what is left of #916 (section 5).

Of the 152 programs of `tests/accept` and `examples`, built with `--std`, none needed a second try.

## 4. What shows it

- **The output**: the compiler's own object, built with the room growing and with it fixed at 200, the same bytes. cancho-os's kernel,
  built with and without the library cut to what it imports: 3,177 functions against 3,189; compared with the numbered names masked,
  the twelve that are gone are eleven empty initialisers and one of 7.7 KB, all of statics of modules the kernel never imports, and
  `main` is shorter by their calls.
- **The gate's stages** fmt, files, links, walk and reject pass with the new compiler (locally, on a Mac), and `tests/commands/freestanding.sh`
  matches its expected output.
- **`tests/commands/compile_room.sh`**: a program with a string literal of 65,536 bytes (one token, seven bytes of the module a byte)
  outgrows the first room and is built at the fourth try, and runs; the compiler before this refused it (status 3, the code outgrew
  its room). A program with `--std` that imports nothing builds and runs; one that imports `std.json`, which imports other modules,
  does too: a closure that did not follow the library's own imports would fail it.

## 5. Not done

- **The nodes**: 16 words a token, sized by the token count before parsing; a program makes about 0.4 nodes a token (the compiler's own
  sources: 435,580 nodes of 1,075,505 tokens). Grown as they are made, or counted first, they would follow the program too.
- **Bytes as bytes**: the code buffers hold a byte a word. Holding them as bytes would divide them by eight.
- **The fixed part**: about 2.1 million words (the interpreter of statics' store is a million of them) whatever the program.

With those, cancho-os's kernel would come near the 512 MB #916 asks; the board's side is cancho-os#57 (blocks larger than 64 MB).

## 6. The tables of one function (the tree's memory, second step)

Of the 73 words a token the tree took, 53 were six tables the checker fills **one function at a time** and empties after it: the bindings (5
words an entry), the types (32: eight of four words), the region and the type variables (4 each), the scopes (2) and the log of bindings (6).
They were sized by the whole program's tokens. Measured on 2026-11-30 (a build of the compiler that kept each table's high-water mark):

| program | tokens | most types in one function | region vars | type vars | bindings | log | scopes |
|---|---|---|---|---|---|---|---|
| cancho-os's `src/fat.cho` | 7,622 | 68 | 12 | 0 | 15 | 16 | 0 |
| `sim/netpeer.cho src/inet.cho` | 15,047 | 276 | 54 | 0 | 41 | 51 | 1 |
| the compiler's own sources | 1,075,505 | 2,189 | 385 | 44 | 67 | 123 | 17 |
| cancho-os's kernel | 1,047,743 | 6,823 | 676 | 34 | 125 | 125 | 22 |

So the tables are laid out from a **room** (`ast.size_for_room`, `layout_room`; the number in the state's slot 134), not the tokens: they start
at `ast.room_first()`, 4,096 entries (32,768 types), and each place a table grows checks its end (`types.make`, `fresh_tvar`, `fresh_region`,
`scope.bind`, `open_block`). A full table writes nothing past its end: it sets the flags' `tables_full_bit` and leaves the function out as a
`skip` (`ast.out_of_room`), and `driver.run_many` writes the program again with twice the room, up to the tokens, the size every program had.
The code's room grows on its own bit (`ran_out_bit`), so the one that ran out is the one that grows.

*Found while built:* the room was first kept in the state's slot 70, which a block that runs uses (70 to 133, `scope.runs_reach`); cancho-os's
kernel has one, and it was refused at every room. It is slot 134.

| program | after section 2 | after this |
|---|---|---|
| `src/fat.cho` | 27.7 MB | 26.3 MB |
| `sim/netpeer.cho src/inet.cho` | 39.3 MB | 34.9 MB |
| cancho-os's kernel | 1,639.0 MB | **1,232.5 MB** |
| the compiler's own sources | 1,677.7 MB | 1,265.4 MB |

All at the first try. The output is the same: the compiler's own object and cancho-os's kernel module, built with the room growing and with it
at the tokens, are the same bytes. `tests/commands/compile_room.sh` has a function of 5,000 bindings, written at the second try and run; a
compiler whose room did not grow writes it again for ever (the test does not end), which is what the loop's bound is for in the real one (each
try doubles the room that ran out, and stops at the tokens).

**What is left** is the code: four buffers of 32 words a token at the first try, one byte to a word, 128 of the 152 words a token the
kernel now asks for. Holding them as bytes would divide that by eight.

## 7. The code: a room for each buffer (the code's memory, first step)

The code is written into four buffers (`compiler/coderoom.cho`, moved out of `ast.cho`): 0 the finished functions, 1 the body of the
function being written, 2 its `alloca`s, 3 the constants. They all had one room, `per` words a token above a floor. Measured on 2026-11-30
(the most each held), of cancho-os's kernel, with 33,688,288 words each: 0 held 22,155,183, 3 held 14,640,217, and 1 and 2, which hold one
function at a time and are emptied after it, 362,743 and 3,482. The largest body of all the programs measured was 347,494 words (a function
that builds a struct of 256 fields, `command/memory`'s `churn.cho`).

So each buffer has a room of its own, from its base to the next's (`coderoom.room_of`; `st[50]` stays buffer 0's): 0 and 3 by the tokens as
before; 1 and 2 from a fixed room (`body_first`, 524,288 words; `allocas_first`, 65,536) that grows with `per` as the program is written
again, never more than 0's. A mode that does not write the program again, and the last try of one that does, give every buffer the room it
had before.

| program | after section 6 | after this | tries |
|---|---|---|---|
| `src/fat.cho` | 26.3 MB | 23.7 MB | 1 |
| `sim/netpeer.cho src/inet.cho` | 34.9 MB | 29.6 MB | 1 |
| `command/memory`'s `churn.cho` | | 18.1, 20.3, 24.8 MB | 3 |
| cancho-os's kernel | 1,232.5 MB | **722.9 MB** | 1 |
| the compiler's own sources | 1,265.4 MB | 745.1 MB | 1 |

The output is the same: the compiler's own object and cancho-os's kernel module, built by the compiler at main (768e2bd) and by this one,
are the same bytes. (Compared first with a compiler built before #924 had changed the native backend, the objects differed by 241
functions, which #924 had made smaller: the comparison is with the compiler of the same main, or it compares two backends.)

What was left of the kernel's 723 MB was buffers 0 and 3, 32 words a token each (about 540 MB), one byte to a word: section 8.

## 8. The code held as bytes (the code's memory, second step)

The buffers held a byte in each word of eight. They now hold **seven** (`coderoom.packed`): seven, not eight, so that a word is never negative
and no shift of a byte into it can overflow, which cancho checks. A buffer's room is counted in bytes and its base in words; every read and
write of one goes through `coderoom.get` and `coderoom.set` (the writer `emit.put`, `emit.copy`, the module's readers in `driver.cho` and
`clifmt.cho`, `sink.cho`, and the rewriting of a block that runs in `syscode.cho`), and no other code reaches a buffer's words.

| program | after section 7 | after this | tries |
|---|---|---|---|
| cancho-os's `src/clock.cho` | 17.1 MB | 12.5 MB | 1 |
| `src/fat.cho` | 23.7 MB | 15.3 MB | 1 |
| `sim/netpeer.cho src/inet.cho` | 29.6 MB | 17.3 MB | 1 |
| `tests/probes/bare_program.cho --std` | 15.7 MB | 11.8 MB | 1 |
| cancho-os's kernel, `check ... --std` | 722.9 MB | **278.4 MB** | 1 |
| the compiler's own sources | 745.1 MB | 286.9 MB | 1 |

The kernel is under the 512 MB #916 asks for (7,543 MB when it began). **The time**: the compiler building its own sources to an object,
three rounds each, the two in turn: 7.30 s with the bytes a word apiece, 7.56 s packed, **1.036 times** (#916 allows 1.05). **The output** is the
same: the compiler's own object and cancho-os's kernel module are the same bytes as section 7's compiler writes.

## 9. What is left

- **The nodes**: 16 words a token (section 5), a third of what the kernel asks for now.
- **The fixed part**: about 2.1 million words (16 MB) whatever the program: most of what a small program asks for.
- **The board's side**: a program's block on cancho-os is 64 MB (alpibrusl/cancho-os#57). Every program of section 3's table fits it now;
  cancho-os's own kernel, at 278 MB, needs a larger block, which is #57.
