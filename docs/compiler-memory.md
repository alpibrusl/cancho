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

- **The tree**: about 73 words a token, sized by the token count before parsing. Grown as nodes are made, or with a first pass that counts
  them, it would follow the program too.
- **Bytes as bytes**: the code buffers hold a byte a word. Holding them as bytes would divide them by eight.
- **The fixed part**: about 2.1 million words (the interpreter of statics' store is a million of them) whatever the program.

With those, cancho-os's kernel would come near the 512 MB #916 asks; the board's side is cancho-os#57 (blocks larger than 64 MB).
