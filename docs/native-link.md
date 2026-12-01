# The self-build with no linker installed (N16)

> **Status: built; the driver writes the executable itself (`--link own`, and the default of `--backend native` on Linux since section 9.5), stage `native` of the gate builds every program with no linker on Linux, and the
> self-build with no linker installed is a CI job on linux-aarch64 (section 9). Since section 13 the program holds only what `main` reaches.** Epic #840, issue #917. Sections 1 to 7 were measured on linux-x86_64 (Ubuntu,
> glibc 2.39, GNU ld 2.42, clang 18.1.3, `aarch64-linux-gnu-gcc` 13 as the AArch64 linker, `qemu-aarch64` 8.2.2 as the AArch64 machine, its C library the
> cross package's) at the commit that added this document, by the commands next to them. The compiler measured is the one `scripts/build-standalone.sh`
> stamps at that commit; its native objects were written with `cancho build compiler/... --std --backend native --emit obj` (and `--host linux-aarch64` for
> AArch64). **Answer:** option (a), a dynamically linked executable against the `libc.so.6` that is installed, written by the compiler from its own one
> object, with a `_start` of its own and no file of the C library read at build time. `compiler/native/dynexe.cho` writes it, and `cancho build --backend
> native --link own` calls it (section 9); on both machines the compiler makes the compiler that makes itself, byte for byte, with no linker on the path.
> **#917's acceptance** is met by what this repository can show, and its last condition is what only CI's linux-aarch64 runner shows (section 10).

The epic's first condition is that the compiler makes the same compiler on linux-aarch64 with no clang and no linker installed. N0 to N15 took clang out
of compiling; by decision D3 of [`native-backend.md`](native-backend.md) every hosted native program is still handed, as one ELF relocatable object, to
the system's linker (section 13 there), started through `--clang`. The bare target has not needed one since N7 (section 16 there). This is the design for
the hosted one: what the linker does today (section 1), what our code asks of the C library (section 2), the three ways out (section 3), the choice and
what was built (sections 4 to 7), and the slices left (section 8); what was built after (sections 9 to 13).

---

## 1. What the linker does today

The driver (`make_binary`/`link_object` in [`compiler/cliprog.cho`](../compiler/cliprog.cho)) writes the object to `OUT.native.o` and starts
`clang OUT.native.o -o OUT [-l X] [-L P]`. clang compiles nothing; it starts `ld`. Read with `clang -v` and `-Wl,--trace -Wl,-Map=...`:

```
ld -z relro --hash-style=gnu --build-id --eh-frame-hdr -m elf_x86_64 -pie -dynamic-linker /lib64/ld-linux-x86-64.so.2 -o OUT
   Scrt1.o crti.o crtbeginS.o  OUT.native.o  -lgcc --as-needed -lgcc_s --no-as-needed -lc -lgcc --as-needed -lgcc_s --no-as-needed  crtendS.o crtn.o
```

and on AArch64 (`aarch64-linux-gnu-gcc`) the same files, with `-z now` added (Ubuntu's cross gcc binds every name at start) and
`/lib/ld-linux-aarch64.so.1`.

### 1.1 The files it adds, and what each gives

| file | package | what it gives | what our object uses of it |
|---|---|---|---|
| `Scrt1.o` | `libc6-dev` | `_start`: clears the frame, takes `argc`/`argv` from the stack, calls `__libc_start_main(main, argc, argv, 0, 0, rtld_fini, stack_end)` (38 bytes of x86-64, 13 words of AArch64); `_IO_stdin_used`, `__data_start` | `_start` only |
| `crti.o`, `crtn.o` | `libc6-dev` | the two ends of `_init` and `_fini` (`DT_INIT`, `DT_FINI`), empty | nothing |
| `crtbeginS.o`, `crtendS.o` | `libgcc-13-dev` | `frame_dummy` and `__do_global_dtors_aux` in `.init_array`/`.fini_array`, the transactional-memory clone tables, `__dso_handle`; the 3 RELATIVE relocations of a hello program are all theirs | nothing: no `.init_array`, no `.eh_frame`, no `atexit` |
| `libc.so` | `libc6-dev` | a linker script: `GROUP(libc.so.6 libc_nonshared.a AS_NEEDED(ld-linux-x86-64.so.2))` | the name `libc.so.6` |
| `libc.so.6` | `libc6` | every function our object names (section 2): **all 85 of the compiler's, and all 103 of the 158 programs', are in it** | `DT_NEEDED`, and its symbols' versions |
| `libc_nonshared.a`, `libgcc.a`, `libgcc_eh.a`, `libgcc_s.so` | `libc6-dev`, `libgcc-13-dev` | functions linked into the program | **nothing: the map files show no archive member taken**, for the compiler and for `hello`, on either machine; `libgcc_s.so` is `--as-needed` and is not in `DT_NEEDED` |
| `ld-linux-x86-64.so.2` / `ld-linux-aarch64.so.1` | `libc6` | the interpreter, `PT_INTERP` | its path |

So of everything the link reads, a program of ours needs **the path of the loader, the name `libc.so.6`, and `_start`'s dozen instructions**. The rest is for
C and C++ (constructors, exceptions, transactional memory, profiling) that the native backend never writes.

### 1.2 The relocations of ours it resolves

The object is one `.text`, `.rodata`, `.data`, `.bss` (section 13.1 of `native-backend.md`). `llvm-readelf -r`, each relocation counted by whether its
symbol is defined in the object:

| object | relocation | against a name of the object | against a name of the C library |
|---|---|---:|---:|
| the compiler, x86-64 (9,959,896 bytes) | `R_X86_64_PLT32` (a call) | 53,450 | 1,012 |
| | `R_X86_64_PC32` (an address) | 10,270 | 0 |
| | `R_X86_64_GOTPCREL` (a value of another object) | 0 | 7 (`stdin` 3, `stdout` 4) |
| | `R_X86_64_64` (an address in a value) | 62 | 0 |
| the compiler, AArch64 (7,492,688 bytes) | `CALL26` | 53,450 | 1,012 |
| | `ADR_PREL_PG_HI21` + `ADD_ABS_LO12_NC` | 10,270 each | 0 |
| | `ADR_GOT_PAGE` + `LD64_GOT_LO12_NC` | 0 | 7 each |
| | `ABS64` | 62 | 0 |
| `examples/hello.cho` (no `--std`), x86-64 | `PLT32` / `PC32` / `GOTPCREL` | 20 / 18 / 0 | 92 / 0 / 1 |

Four kinds on x86-64 and six on AArch64, exactly the ones `elf.cho` writes, and **one object**. A call to the library goes to a PLT entry, a value of the
library is reached through the GOT, an address in a value becomes `R_*_RELATIVE` because the program is position-independent.

### 1.3 What the executable contains

`llvm-readelf -lS --dynamic -r -V` of the linked programs:

| | hello x86-64 | compiler x86-64 | hello AArch64 | compiler AArch64 |
|---|---:|---:|---:|---:|
| bytes | 28,344 | 8,428,064 | 74,096 | 5,737,304 |
| sections / program headers | 31 / 13 | 31 / 13 | | |
| `R_*_JUMP_SLOT` (PLT) | 38 | 83 | 42 | 87 |
| `R_*_GLOB_DAT` | 6 | 7 | 5 | 6 |
| `R_*_RELATIVE` | 3 | 65 | 4 | 66 |
| `DT_FLAGS` | (lazy) | (lazy) | `BIND_NOW` | `BIND_NOW` |
| versions needed of `libc.so.6` | 2.2.5, 2.15, 2.29, 2.34 | 11 | 2.17, 2.29, 2.34 | 2.17, 2.28, 2.29, 2.33, 2.34 |

The program headers: `PHDR`, `INTERP`, four `LOAD`s (read; read and run; read; read and written; the AArch64 link merges them into two, 64 KB apart,
which is why its hello is the larger file), `DYNAMIC`, two `NOTE`s, `GNU_PROPERTY`, `GNU_EH_FRAME`, `GNU_STACK`, `GNU_RELRO`. The dynamic section:
`NEEDED libc.so.6`, `INIT`/`FINI` and their arrays (crt's), `GNU_HASH`, `STRTAB`, `SYMTAB`, `RELA`, `JMPREL`, `PLTGOT`, `VERNEED`, `VERSYM`,
`FLAGS_1 PIE`. **No `PT_TLS`**: the object has no thread-local value (`errno` is `__errno_location()`, a thread's state is `pthread_getspecific`). The
GLOB_DATs beyond our `stdin`/`stdout` are crt's (`__libc_start_main`, `__cxa_finalize`, `__gmon_start__`, two `_ITM_*`); the RELATIVEs beyond our 62 are
crt's three (and one more on AArch64).

---

## 2. What the compiler and the runtime ask of the C library

`llvm-nm -u` of the native objects: **85 names for the compiler** (the same 85 on both machines), **39 for `hello.cho` without `--std`**, and for the 158
programs of `tests/accept` and `examples` that the backend builds (18 more are refused or are not programs alone) **83 to 88 each, 103 different names in
all**. Every program built with `--std` names the whole runtime's 83, used or not, since the runtime is in every module (section 14 of `native-backend.md`).
All 103 are defined in `libc.so.6` on both machines (`llvm-nm -D --defined-only`); none is in another library (glibc 2.34 put `libpthread` and `librt`
into it).

| what it is | names | count |
|---|---|---:|
| **one system call each** (the C library's wrapper sets `errno`) | `read write pread pwrite close dup lseek fsync ftruncate flock openat mkdirat unlink unlinkat rename renameat renameat2 symlinkat readlinkat fstat fstatat kill waitpid socket socketpair bind listen accept4 connect send recv sendto recvfrom setsockopt getsockopt getsockname getpeername epoll_create1 epoll_ctl epoll_wait fcntl syscall signalfd ioctl tcsetattr tcflush mmap munmap usleep access clock_gettime pthread_sigmask` | 52 |
| **no system at all** | `memchr memcmp memmove strlen sigemptyset sigfillset labs` | 7 |
| **state the library keeps**: the heap, buffered files, `errno` | `malloc calloc free`; `fopen fread fwrite fclose fflush ferror clearerr fileno putchar getchar fdopen stdin stdout`; `__errno_location`; `fdopendir readdir closedir` | 20 |
| **processes** (`exec_spawn`, the pidfd is `syscall(434)`) | `posix_spawn`, five `posix_spawnattr_*`, six `posix_spawn_file_actions_*` | 12 |
| **threads** (a child let go, `thread_state`, programs that start threads) | `pthread_create join detach self attr_init attr_destroy attr_setstacksize key_create getspecific setspecific` | 10 |
| **names on the network** | `getaddrinfo freeaddrinfo` | 2 |

`dlopen`: **none of ours**. glibc uses it itself, inside `getaddrinfo`, to load the name-service modules `/etc/nsswitch.conf` names; that is why a static
link of a program that resolves a name warns (section 3.2). The four names of the 103 that no runtime file declares (`labs`, `usleep`, `access`, `fdopen`)
are `extern fn`s of the programs: 39 programs of `tests/accept` and `examples` declare a foreign function, and `-l`/`-L` link other libraries
([`foreign-linking.md`](foreign-linking.md); `examples/tls_client/` links `-lssl -lcrypto`).

**Versions.** glibc versions its symbols; a reference with no version binds to the oldest one the library has (glibc's `elf/dl-lookup.c`, `check_match`:
version index 1 or 2, else the one default it finds; read, and seen in section 7). Of our names, two versions exist for: on x86-64 `posix_spawn` (GLIBC_2.2.5 and 2.15), `clock_gettime` (2.2.5, 2.17) and
`pthread_key_create`/`getspecific`/`setspecific` (2.2.5, 2.34); on AArch64 only the three `pthread_*` (2.17, 2.34). In every case but one the two are the
same function; the old **`posix_spawn` of x86-64 is not**: it runs `/bin/sh` on a file the kernel will not execute (`ENOEXEC`) where the new one fails
(read in glibc's `posix/spawn.c`, not measured here).
So that one name needs a version; the rest are right unversioned, and stay right on any later glibc, which keeps old versions for that reason.

---

## 3. The three ways

| | (a) dynamic, against `libc.so.6` | (b) static, against `libc.a` | (c) no C library |
|---|---|---|---|
| installed on the machine that builds | nothing more than runs any program: `libc6` (`libc.so.6`, `ld-linux`) | `libc6-dev` (`libc.a`, the crt files) and `libgcc-13-dev` (`libgcc.a`, `libgcc_eh.a`, `crtbeginT.o`) | nothing |
| installed on the machine that runs | `libc6` | nothing | nothing |
| files the writer reads | its own object | its object, 410 to 657 members of three archives it did not write | its own object |
| what the writer must do | section 3.1 | section 3.2 | section 3.1 less the dynamic part, and section 3.3's library |
| `extern fn` and `-l` | possible later (read the `.so`'s names and `DT_SONAME`) | only with each library's `.a` | **impossible**: nothing loads another library |

### 3.1 (a) A dynamically linked executable

What the loader needs, and nothing more (section 5 is what was built):

- `PT_INTERP` with the loader's path, `PT_DYNAMIC`, `PT_LOAD`s, `PT_PHDR`, `PT_GNU_STACK`;
- in `.dynamic`: `DT_NEEDED libc.so.6`, `DT_SYMTAB`/`DT_STRTAB` with one undefined symbol for each name of the library, a hash table (`DT_HASH`,
  System V's, which every glibc reads), `DT_RELA` with `R_*_GLOB_DAT` for each name's GOT entry and `R_*_RELATIVE` for each address in a value,
  `DT_FLAGS BIND_NOW` and `DT_FLAGS_1 NOW|PIE`, and `DT_VERSYM`/`DT_VERNEED` for the one name of section 2 that needs a version;
- the GOT, eight bytes a name, which the loader fills before `_start`;
- for each function, a stub that jumps through its entry: 6 bytes on x86-64 (`jmp [rip+entry]`), 12 on AArch64 (`adrp x16; ldr x17,[x16,#lo]; br x17`).
  With `BIND_NOW` every entry is filled at start, so there is no PLT header, no `.got.plt`, no `JUMP_SLOT` and no lazy binding;
- `_start`, which is `Scrt1.o`'s: **yes, crt1's work can be ours.** It is twelve instructions (34 bytes on x86-64, 12 words on AArch64) that call `__libc_start_main` (one more import), which
  runs the C library's own start, calls `main` and passes what it returns to `exit`, which flushes `stdout`. Skipping `__libc_start_main` and calling
  `main` directly would be possible (the loader has already started `libc.so.6`) but would lose `exit`'s flush and `__libc_start_main`'s checks, for nothing.

No relocation kind is new: a call to a library function is a call to its stub (the `PLT32`/`CALL26` that already resolves to a function of the object),
and a value of the library is its GOT entry (`GOTPCREL`, `ADR_GOT_PAGE`/`LD64_GOT_LO12_NC`). **The writer reads no object it did not write**, and
**no file of the C library at build time**: a name the library lacks is found by the loader at start, every time, since everything is bound then
(measured: `putchar` renamed `putchaq` in a written program, which then says `symbol lookup error: undefined symbol: putchaq` and exits 127 before `main`).
The list of names is closed (the runtime's), and section 8 has a test hold it to the library.

### 3.2 (b) A static executable

`gcc -static` of the same objects (the map file's "archive member included"):

| | hello x86-64 | compiler x86-64 | hello AArch64 | compiler AArch64 |
|---|---:|---:|---:|---:|
| archive members taken | 475 (469 `libc.a`, 3 `libgcc.a`, 3 `libgcc_eh.a`) | 657 | 410 | 579 |
| bytes | 811,896 | 9,477,712 | 709,736 | 6,608,264 |
| `R_*_IRELATIVE` in the result | 22 | | 5 | |

What the 555 members of `libc.a` the AArch64 compiler takes ask of a linker: **17 relocation kinds** (ours are six), among them TLS's
(`TLSIE_ADR_GOTTPREL_PAGE21` 589 and its pair, `TLSLE_ADD_TPREL_*` 14 each) and the load/store forms (`LDST{8,16,32,64,128}_ABS_LO12_NC`, `JUMP26`,
`PREL32`); 304 thread-local symbols and `.tdata`/`.tbss` sections, so a `PT_TLS`; 10 `IFUNC` symbols, resolved at start through `IRELATIVE`; 20 section
groups (COMDAT); 521 `.eh_frame` sections and 20 `.gcc_except_table`s; `.init_array`. That is a real linker for objects other compilers wrote, which #917
puts out of scope, and it needs the `-dev` packages that "no linker installed" usually means are absent. And it is not even static in the end: linking the
compiler warned `Using 'getaddrinfo' in statically linked applications requires at runtime the shared libraries from the glibc version used for linking`.

### 3.3 (c) No C library

The runtime on system calls, as the bare runtime is for its `malloc` ([`freestanding.md`](freestanding.md)). Of section 2's 103 names, 59 are easy (52
system calls, which only need `errno` set, and 7 with no system); 44 are not:

- **the heap** (3): an allocator that threads share (the programs start threads);
- **stdio** (13): buffering and the order of `putchar` and `fwrite` against `write` on the same descriptor, which the tests' transcripts see;
- **`errno` and a thread's state** (`__errno_location`, `pthread_key_*`): a thread pointer (`FS` on x86-64, `TPIDR_EL0` on AArch64) set per thread;
- **threads** (10): `clone` with a new stack and thread pointer, `futex` to join;
- **processes** (12): `posix_spawn`'s file actions, signal masks, defaults, process group and session, between `clone(CLONE_VM|CLONE_VFORK)` and `execve`;
- **directories** (3): `getdents64` and a buffer;
- **names** (2): `/etc/hosts`, `/etc/resolv.conf` and DNS over UDP, without `nsswitch.conf`'s modules.

It is the only option that needs nothing installed, and it is a C library's worth of work, in the language, to be held to glibc's behaviour on every
test; it ends `extern fn`. It is a candidate for a later epic (it is also what a static, reproducible release would want), not the way to #917.

---

## 4. The choice

**(a).** It needs nothing on the building machine that every dynamically linked program on it does not already need: on Ubuntu `libc.so.6` and the
loader are package `libc6` (`dpkg -S`), while every file a linker adds (`Scrt1.o`, `crti.o`, `libc.so`, `libc.a`, `libc_nonshared.a`) is `libc6-dev` and
`crtbeginS.o`/`libgcc.a` are `libgcc-13-dev`. It reads one object, the one the backend wrote, so it is the same kind of program as N7's image writer: a
writer of our own output, not a linker. Question 2 of #917 is answered: **only its own object**.

It is written from the **object's bytes**, not from the code generator's tables as `image.cho` is: the object is the backend's settled interface (eleven
sections, six relocation kinds, `native-backend.md` section 13.1), the same for both machines, and every object the gate keeps is then a test input. It
also keeps the writer apart from the generator, which is being changed.

---

## 5. What was built: `compiler/native/dynexe.cho`

[`compiler/native/dynexe.cho`](../compiler/native/dynexe.cho) (1,158 lines when it was written, 1,321 with section 11's table, 1,352 with section 12's RELRO, 1,339 with section 13, which moved three readers to `dynreach.cho`; pure, imports only `std.buffer`, and since section 13 `dynreach.cho`, which is pure too and imports `std.math` as well): the object's bytes in, the executable's bytes
or a refusal with a number out. [`tests/native/dynexe_link.cho`](../tests/native/dynexe_link.cho) runs it on a file. The file it writes:

| part | file offset = address | holds |
|---|---|---|
| read and run | from 0 | ELF header (`ET_DYN`, entry `_start`); 6 program headers; `.interp`; `.dynsym` (one undefined `GLOBAL` symbol a name, `FUNC` if a call reaches it, else `OBJECT`); `.dynstr`; `.hash` (System V, `n/2 + 1` buckets); `.gnu.version`/`.gnu.version_r` only when `posix_spawn` is imported on x86-64; `.rela.dyn` (RELATIVE, then GLOB_DAT); `_start`; the stubs; the object's `.text`, every relocation resolved; `.rodata` |
| read and written | the next 16 bytes of the file, one page higher in memory (4 KB on x86-64, 64 KB on AArch64) | `.dynamic` (15 entries, the last two empty; 18 with versions); the GOT; `.data` with each address made its address at base 0; `.bss`. Since section 12, two parts: `.dynamic` and the GOT (`PT_GNU_RELRO`), and from the next page in memory `.data` and `.bss` |
| for readers | after them | `.shstrtab` and 13 or 15 section headers, so that `readelf`, `llvm-readobj` and `objdump -d` read it; the loader reads none. Since section 11, `.symtab` and `.strtab` too, and 15 or 17 headers |

Refusals (`why_text`): not an object of the backend's shape; a section, name or relocation outside the file; a relocation of a kind it has not, or a
library name reached as an address of the object (`PC32`, `ADR_PREL_PG_HI21`) or a name of the object reached through the GOT; a distance that does not
fit; no `main`. **Not done in it:** no `.symtab` (a debugger sees no function names; written since, section 11), no `PT_GNU_RELRO` (written since, section 12), and headers and constants are in the part that
runs (a linker with `-z separate-code` gives them their own); no `-l`. The driver calls it since the slice of section 9.

---

## 6. What was measured

| what | result |
|---|---|
| The 158 programs of `tests/accept` and `examples`, x86-64, each object made a program by `dynexe` and by `clang`, both run with no arguments and `/dev/null` in | **158 the same output and status** (153 exit 0, the others 2, 7, 244 alike) |
| The same for AArch64, under `qemu-aarch64` (30 s each) | with `dynexe`, **157 the same**; the 158th, `process_group_kill`, differed because **the linked build** timed out under qemu (with the Python model of section 7 both had timed out); run three times more, both passed every time |
| **The compiler, x86-64**: its object made a program by `dynexe`, which builds the compiler's object with `PATH=/nonexistent` | the object is **the same bytes** as the clang-built compiler's (9,959,896); made a program by `dynexe` again, **the same executable** (7,926,504 bytes). 42 s for the object |
| **The compiler, AArch64** under qemu, the same | the object the same 7,492,688 bytes, the executable again the same 5,212,936. 3 min 54 s |
| `readelf -a -W` and `llvm-readobj --all` of every program written | nothing but `ferror@GLIBC_2.17`, a name |
| Sizes, written against linked (`hello` x86-64 / compiler x86-64 / `hello` AArch64 / compiler AArch64) | 14,232 / 7,926,504 / 11,400 / 5,212,936 against 28,344 / 8,428,064 / 74,096 / 5,737,304; the difference is `.symtab` and crt's sections, and on AArch64 the 64 KB page the linker pads in the file |
| Time to write the compiler's program | 0.03 to 0.05 s, as `ld`'s |
| The writer on every 97th beginning of `tricky-x64.o` and with every 13th byte made 255 | each refused (status 1) or made (0); none traps |

**Tests that can fail.** [`tests/commands/native_dynexe.sh`](../tests/commands/native_dynexe.sh) (seven checks): the two objects kept in
`tests/native/gen` (`tricky-x64.o.hex`, `tricky.o.hex`) made programs whose bytes are held to sha256 sums on every machine; the readers say nothing of
them; [`tests/native/dynexe_check.py`](../tests/native/dynexe_check.py), a second reading, finds every name through `.hash` by its own hash and one
GLOB_DAT for each; one relocation's place moved is another program; damaged objects as above; where the machine is (or `qemu-aarch64` and an AArch64
`libc.so.6`), the programs run with an empty `PATH` and print `tests/native/gen/tricky.run`; and `hello.cho`, built here, prints `Hello, world!`. Seven
mistakes put into the writer one at a time:

| the mistake | caught by |
|---|---|
| the x86-64 stub's displacement a byte short | the sum; tricky and hello run wrongly |
| AArch64's `_start` calling a word before `__libc_start_main`'s stub | the sum; tricky under qemu |
| x86-64's `_start` not aligning the stack | the sum; tricky (its `printf` of a double) and hello |
| the name hash shifting by 23, not 24 | `dynexe_check.py` (no reader of ELF, and not the loader, which never looks up an undefined name by the program's table) |
| no `BIND_NOW` | the sums |
| the test that a call's distance fits 32 bits loosened | **missed**: no kept object is 2 GB long |
| the sizes of `.symtab` and the relocations not checked to be whole entries | **missed**: a part entry is never read, since the counts divide by 24 |

---

## 7. How the design was tried first

A Python model of the same writer (not kept: it read the library's versions with `llvm-nm`, which the compiler cannot do) ran the measurements of
section 6 before any cancho was written, including the AArch64 fixed point. It also showed the choice of versions safe: with **no version at all** (every
name bound to its oldest), `hello` ran on both machines; the one version kept is section 2's `posix_spawn`.

**Which machine first.** The writer is one file for both: the machine-specific parts are `_start` (13 instructions), the stub (1 or 3), the relocation
kinds (3 or 6), the page and the loader's path, six functions and 132 of its 1,158 lines. x86-64 is the machine to **develop** on, where it runs: the 158 programs run natively, the self-build
takes 42 s against 3 min 54 s under qemu, and a debugger works. The **acceptance** is AArch64's, on CI's runners, where the
`native-self-build` job already builds on the machine. The design does not ask to do one before the other, and the prototype did both.

---

## 8. The slices, to #917's acceptance on linux-aarch64

Slices 1 to 4 are built (section 9 says how, and what was measured); of 5, the functions' names (section 11) and `PT_GNU_RELRO` (section 12); 6 is not.

1. **The driver** (built): `cancho build --backend native` on Linux takes `--link own`, with which `link_object` (`compiler/cliprog.cho`) hands the
   object it has to `cliown.link` (`compiler/cliown.cho`), which calls `dynexe.make` and writes the program, starting nothing; `-l`/`-L` with it are
   refused, by `unsupported-by-backend` with the reason, as are macOS and a program for no system. `cancho run` and `cancho test` pass it through.
   `dynexe.cho` and `cliown.cho` are in `compiler/cancho.files` (`elf.cho` already was).
2. **Stage `native` with `--link own`** (built): every program of `walk`, of the `cancho test` runs and of the command tests built with no linker and held
   to the same fixtures, on both Linux machines, with a `PATH` that has no `ld`, `ld.lld`, `gcc`, `cc` or `clang` (the stage makes it and says that it checked).
3. **The self-build** (built): `scripts/build-standalone.sh --cancho0 PATH --backend native --link own`, stages 1 to 3 made with no linker, and the script
   not asking for `clang`. The CI job `native-self-build` on linux-aarch64 (and linux-x86_64) takes `ld`, `ld.lld`, `gcc`, `cc` and `clang` off the machine
   (and shows they are absent), starts from the natively built compiler it made before that (the seed needs clang, decision O3), and compares stage 2 with
   stage 3: #917's acceptance.
4. **The names held to the library** (built): a test runs `nm -D` over the machine's `libc.so.6` and finds every name the compiler's object asks of it, and
   the version the writer asks for, so that a runtime change that adds a name a library lacks fails before a program does.
5. **For people**: `.symtab` with the functions' names (built, section 11), `PT_GNU_RELRO` over the GOT (built, section 12), and constants out of the part
   that runs (not built: section 12.4 says why).
6. **`extern fn` with `-l`**, if wanted: reading each library's `.so` for its `DT_SONAME` and names (`libssl.so` is itself a `-dev` package's link).

Slices 1 to 3 are #917's acceptance; 4 is what keeps it; 5 and 6 are not needed for it. macOS (`dyld`, `LC_*` commands, signing on Apple silicon) is not
started.

---

## 9. What was built in the driver, and measured

Measured on the machine of section 1 (4 cores), with the compiler of this branch: the equivalence and the tests before its last merge of origin/main,
the gate and the self-build after it.

### 9.1 `--link own`

The name proposed in section 8 is kept: `--link` says who links, `own` that the compiler does, and `--link system` names what was there before (the
default until section 9.5 made `own` the default on Linux), so a script can say either. [`compiler/cliown.cho`](../compiler/cliown.cho) (127 lines) holds it: `asked` reads it from the arguments (so `build`, `run` and
`test` share it through `cliprog.make_through`), `refused` says what it cannot honour, and `link` calls `dynexe.make` and writes the file.

- **What it writes, and how.** The file is made whole under `NAME.cancho-tmp-0`, with mode `0755` asked of `dir_open_new_mode` (`vcsworktree.write_file`, as a checkout writes a file) (the umask applies, as it does to
  what a linker writes; a program cannot `chmod`, `directory-handles.md` item 6), and renamed over `NAME`. No `OUT.native.o` and no `OUT.link.log` are
  written, and no program is started: the only program the build starts is `uname`, which says what machine it is on when `--host` is not given.
- **What it refuses** (status 1, `unsupported-by-backend`, the sentence naming the reason, nothing written): `-l` or `-L` (only the system's linker links
  another library), `--host darwin` (a Mach-O program needs `dyld`'s load commands and a signature), and `--target aarch64-none-elf` with or without
  `--layout` (a program for no system has no loader; `--layout` places it). A refusal of `dynexe.make` itself (an object not of the backend's shape) is the
  same rule with `why_text`'s sentence. `--link own` without `--backend native`, and a word that is not `system` or `own`, are bad command lines (status 2).
- **`extern fn`.** A foreign function of the C library (`write`, `labs`, `usleep`, `access`, `fdopen`: section 2) is linked as any other name, and the
  39 programs that declare one run. A name the library lacks is not found at build time, as a linker would find it, but by the loader when the program
  starts (status 127, `symbol lookup error`, section 3.1). Slice 4's test holds the runtime's names to the library for that reason.

**The test** ([`tests/commands/native_link_own.sh`](../tests/commands/native_link_own.sh), seven checks): every build with `--link own` runs with an empty
`PATH` and is given, as `--clang`, a program that leaves a mark when it is started; `hello.cho` is an ELF PIE with mode 0755 that prints `Hello, world!`,
the same bytes when written again over itself, and nothing is left beside it; `hello.cho` and `tally.cho` (standard input) print and end as the build the
system's linker makes; `run` and `test` (`map_test.cho`, 5 passed) take it; the AArch64 program is written on any machine and run where there is one (or
`qemu-aarch64`); `-l`, `-L`, macOS and no system are refused and write nothing, the LLVM backend and `--link mine` are status 2; a directory that does not
exist is status 3; and no mark was left. **Shown able to fail:** with the mode `0644` asked for and the refusal of `-l` taken out (one build of the compiler
with both), 14 of its steps failed in five of the seven checks: the mode, every run, `run`, `test`, the AArch64 run, the status and sentence of `-l` and
`-L`, and the files a refused build must not write.

**Equivalence** (the measure of section 6 again, through the driver): each of the 176 programs of `tests/accept` and `examples` built with `--backend native`
and linked by the system's linker (`clang`; `aarch64-linux-gnu-gcc` for AArch64) and built with `--backend native --link own` with `PATH=/nonexistent` and
`--clang /nonexistent`, both run with no arguments, `/dev/null` in and 30 s:

| machine | the same output and status | differ | not built by the linked build (and not by `--link own` either) |
|---|---:|---:|---:|
| x86-64, natively | **158** (153 exit 0; 2, 7, 244 alike) | 0 | 18 |
| AArch64, `qemu-aarch64` | **158** (the same statuses) | 0 | 18 |

(The 18: 16 examples of several files that import packages the comparison did not name (stage `native` builds them as their fixtures say, 9.2), and 2
programs this compiler cannot judge; none was built by one and not the other.)

### 9.2 Stage `native` with no linker

On Linux, [`scripts/no-linker.sh`](../scripts/no-linker.sh) `DIR` makes a directory of links to every program of the `PATH` except the linkers and the C
compilers (`ld`, `ld.*`, `lld`, `gold`, `gcc`, `cc`, `c++`, `g++`, `clang` and their versioned and prefixed names: `x86_64-linux-gnu-ld`, `wasm-ld-18`,
`clang-18`), and fails unless `ld`, `ld.lld`, `ld.bfd`, `ld.gold`, `gcc`, `cc`, `c++`, `clang` and `clang++` are then all absent from it. The stage runs with
`PATH` set to it; the compiler it is given is wrapped to add `--backend native --link own --clang MARK` to every `build`, `run` and `test`, and the stage
builds its own programs (the walker, each command test's program) with the same wrapper, so that no program of the stage is linked by a linker. `MARK` is a
program that writes a line and fails: the compiler starts its linker by an absolute path (`/usr/bin/clang`), which a `PATH` does not hide, so the stage fails
if a line was written. macOS is as it was.

Measured here: the stage passes, 133 accept and 16 examples fixtures, the 30 `cancho test` runs and the 30 command tests, in 1 min 35 s. **Shown able to
fail:** with `--link own` left out of the wrapper (the linker is then `MARK`), the first build, the walker's, fails and so does the stage.

### 9.3 The self-build with no linker

`scripts/build-standalone.sh --cancho0 PATH --backend native --link own`: stage 1 is built by stage 0 with `--backend native --link own`, and stages 2
and 3 the same way; clang is not looked for. `--link own` without `--backend native` or without `--cancho0` is refused (the seed and the LLVM backend need
clang). Stage 0 must be a compiler that has `--link own`; the CI job uses the stage 2 of `--seed --backend native` of the same commit.

Measured here, x86-64, at the merge of origin/main this branch ends with: from a stage 0 that `build-standalone.sh --seed --backend native` made (2 min 29 s,
with the linker), the script with `--link own` ran under `strace -f -e trace=execve` with `PATH` the directory of `no-linker.sh`: 2 min 24 s, **stage 2 and
stage 3 the same 8,807,560 bytes**, and stage 1 the same bytes as both (stage 0 makes the same code; only its own executable was linked by `ld`). The
programs started, every one: the script's shell tools (`awk`, `cat`, `cmp`, `cp`, `cut`, `dirname`, `mkdir`, `sh`, `sha256sum`), stage 0, stage 1, stage 2,
and `uname` five times (the script twice; each compiler once, asking what machine it is on); no linker and no compiler but cancho. Before the merge (8,809,096 bytes), the same again inside a mount
namespace whose `/usr/bin` had every linker and C compiler moved out by `no-linker.sh --remove` (the CI job's step, tried here without touching the
machine's own `/usr/bin`): the same fixed point.

AArch64 under `qemu-aarch64`: the compiler above wrote an AArch64 compiler (`--host linux-aarch64 --backend native --link own`, 46 s), which under qemu
built the compiler (3 min 40 s), which built it again (3 min 34 s), each with `--link own` and the `PATH` of `no-linker.sh`: **the three the same 5,510,696
bytes**. (`build-standalone.sh` itself is not run under qemu: a compiler under `qemu-aarch64` starts the machine's own `uname`, which says x86-64, so each
build there is given `--host linux-aarch64`.)

### 9.4 The names held to the library

[`tests/commands/native_libc_names.sh`](../tests/commands/native_libc_names.sh): the compiler's object (every runtime function is in it; a program built
with `--std` has only what it imports since #916) is built for each machine whose `libc.so.6` is found (x86-64's here; AArch64's, or the cross package's),
its undefined names read with `llvm-nm -u` (or `nm`), `__libc_start_main` added, and each must be defined in that library (`nm -D --defined-only`): 86 names
on both machines here. On x86-64 `posix_spawn@GLIBC_2.15` must be in the library, the version `dynexe.cho` asks for (section 2). **Shown able to fail:**
the test builds `tests/accept/bytes_to_c.cho` with its `write` renamed `writq` and must find `writq`, and only it, missing.

### 9.5 `--link own` is the default on Linux

**Done** (the owner's decision). This section said first that `own` was recommended as the default once slice 5's `.symtab` was written, with `-l`/`-L`
choosing `system` by themselves, and that the rest was a choice and not a gap; `.symtab` is written (section 11), and the owner has chosen. With
`--backend native`, a build for Linux (x86-64 or AArch64) that names no `--link` is written by the compiler itself, as `--link own` writes it; wherever
`own` cannot honour the build, the default is the system's linker, as before. No build that worked before is refused. The rule is one function,
`cliown.chosen` ([`compiler/cliown.cho`](../compiler/cliown.cho)), which `cliprog.make_through` asks once the host is known (`build`, `run` and `test`):

| the command line (with `--backend native` unless it says otherwise) | who makes the executable |
|---|---|
| a program for Linux, x86-64 or AArch64 (`--host linux`, `--host linux-aarch64`, or the machine's own), no `--link` | **the compiler** (`own`), starting no program but `uname` |
| the same with `-l` or `-L` | the system's linker, through `--clang`, with the libraries: it falls back, it does not refuse |
| macOS (`--host darwin`, or a Mac with no `--host`), no `--link` | the system's linker, as before |
| `--target aarch64-none-elf`, no `--link` | as before: an object (`--emit obj`, `--emit ll`), or the image of `--layout`; there is no executable to link |
| `--backend llvm` (the default backend), no `--link` | clang, as before |
| `--link system` | the system's linker, wherever it was before |
| `--link own` | the compiler; `-l`, `-L`, macOS and a program for no system refused by `unsupported-by-backend`, as before (section 9.1) |
| `--emit obj`, `--emit ll` | no link step: unchanged |

(The host is what `--host` says, or what `uname -sm` says when it is not given: a machine that `uname` names neither `Darwin` nor `Linux ... aarch64` is
taken for Linux on x86-64, as it always was (`cliprog.detect_host`); the native backend writes code for no other system.)

**What changed for someone who builds with `--backend native` on Linux and names no `--link`:**

- No linker and no clang is started, and none needs to be installed; `--clang` is not used, and no `OUT.native.o` or `OUT.link.log` is written in
  passing. The program is the one section 9.1 measured: the same output and status as the linked build, and the functions' names of section 11.
- **A name the C library lacks is found when the program starts, not when it is built.** The system's linker reads `libc.so.6` and refuses a program
  that calls a function it does not define; the compiler reads no file of the library, so such a build succeeds, and the dynamic loader stops the program
  before `main`, with status 127 and `symbol lookup error` (section 3.1). The runtime's own names are held to the library by section 9.4's test; what
  this changes is an `extern fn` of the program's own with a name the library lacks (a misspelt one, or one of a newer library than the machine's).
  `--link system` still finds it at build time.
- The program has no `PT_GNU_RELRO`, and its constants are in the part that runs (the rest of slice 5): this hardens a program and changes nothing it
  does; the default did not wait for it. (`PT_GNU_RELRO` is written since, section 12; the constants are still in the part that runs, 12.4.)

The gate's stage `native`, `build-standalone.sh --link own` and the CI job keep saying `--link own`: each of them is there to show that no linker is
started, which must not depend on what the default is (a default changed back would otherwise make them pass by linking).

Measured in section 9.6.

### 9.6 What was measured for the default

On the machine of section 1 (x86-64, 4 cores), with the compiler `build-standalone.sh` stamps at this change (built from the seed).

**The test** ([`tests/commands/native_link_own.sh`](../tests/commands/native_link_own.sh), three checks added, eleven in all). `no_link_on_linux_is_own`: with
an empty `PATH` and a `--clang` that leaves a mark, `build` with no `--link` writes `hello` with the same bytes as `--link own`, which prints `Hello, world!`;
`run` prints it and `test` passes `map_test.cho`'s 5; `--host linux-aarch64` writes the same bytes as `--link own` on any machine; and no mark is left.
`no_link_with_a_library_or_for_macos_is_the_system_linker`: with `-l m`, with `-L /usr/lib` and with `--host darwin`, and no `--link`, the linker given
(a second marker, which fails) is started with the object, `-o` and the library or the path, and the build ends with status 3 (the linker's failure), not
1 (a refusal); where `/usr/bin/clang` is, `-l m` builds and the program runs. `link_system_starts_the_linker`: `--link system`, `--link own --link system`
(the last counts) and `run --link system` start it. The check that compared `--link own` with the linked build now says `--link system` for the linked
one, which it meant (with no `--link` it would compare `own` with itself). **Shown able to fail**, each with a compiler built of the change below and the
test run:

| the compiler | what failed |
|---|---|
| origin/main (the old default, `system`) | `no_link_on_linux_is_own`: 8 steps (the status 3, the bytes, the program, `run`, `test`, AArch64's status and bytes, the mark), and `no_linker_was_started` |
| `chosen` answering `own` whenever no `--link` is given (no fallback) | `no_link_with_a_library_or_for_macos_is_the_system_linker`: 6 steps (`-l` and `-L` built with status 0 and no linker started; macOS refused with 1, by `dynexe`) |
| `chosen` ignoring `--link system` | `link_system_starts_the_linker`: 5 steps (status 0 and no linker for `--link system`, for `--link own --link system`, and for `run`) |

**The self-build with no `--link`.** `build-standalone.sh --backend native` with no `--link own` still asks for clang (stage 1 is built by the LLVM
backend), so its three stages were run by hand as it runs them, with `--backend native` and no `--link`, stage 0 the stamped compiler, under
`strace -f -e trace=execve` with `PATH` the directory of `no-linker.sh`: 2 min 15 s, **stages 1, 2 and 3 the same 9,396,792 bytes**, and the same bytes
as stage 0's build with `--link own`. The programs started: `sh`, `mkdir`, stage 0, stage 1, stage 2, and `uname` three times; no linker and no C
compiler. `build-standalone.sh --backend native` (the CI job's first step) now writes its stages 2 and 3 with no linker on Linux by itself; the script,
the gate's stage `native` and the CI job keep `--link own` where they say it (section 9.5, the end).

**Equivalence** (9.1's 176 programs, x86-64): each built with `--backend native` and no `--link` (`PATH=/nonexistent`, `--clang /nonexistent`) and with
`--backend native --link system` (`clang`), both run with no arguments, `/dev/null` in and 30 s: **158 the same output and status** (153 exit 0; one 2,
three 7, one 244), 0 differ, and 18 built by neither (16 refused with status 1 and 2 with status 3 by both, as in 9.1).

**Left as it was.** `scripts/measure-gap.sh` builds its native walk with `--link system`, so that the two backends' programs are linked the same way, as
when [`native-gap.md`](native-gap.md) was measured.

---

## 10. #917's acceptance

| condition | where it is shown | here |
|---|---|---|
| **No linker:** on linux-aarch64 with `ld`, `ld.lld`, `gcc` and `clang` removed from the path (a CI step that shows they are absent), the native self-build makes a compiler that makes the same compiler | the job `native-self-build` (linux-aarch64 and linux-x86_64), its steps after the walk | on x86-64 with no linker on the `PATH`, traced, and in a namespace with them removed (9.3); on AArch64 under qemu (9.3). **Only CI's runner shows it on a real AArch64 machine** |
| **Stage `native`:** its programs run when built with no linker, and their output is the same as when they are linked by the system's linker | stage `native` of the gate, the job `gate-native` | x86-64 (9.2); the same comparison on AArch64 under qemu (9.1) |
| **Checkers:** `readelf -a` and `llvm-readobj` read every program without a complaint, and the dynamic loader starts each of them | `native_dynexe.sh` (the kept objects), `native_link_own.sh` (the loader) | the compiler written with no linker: nothing but `ferror`'s name |

So the acceptance is met on everything this repository can run, and what remains is CI's run of the job on linux-aarch64: until it has passed once, the
last row of the first condition is "shown under qemu", not "shown on the machine".

---

## 11. The functions' names in the program (slice 5, its first part)

Section 9.5 named one thing that blocked making `--link own` the default for people (it is the default now): the program it writes has no `.symtab`, so `gdb`, `perf`, `addr2line`
and a backtrace see addresses and no names. This is the design for the table, and then what was measured.

### 11.1 What the system's linker writes, and what the object already has

`readelf -sW` of `examples/hello.cho` built with `--backend native` and linked by `ld` (x86-64), against the object the backend wrote: the object's
`.symtab` is already the table a person wants. Each function of the module is a `FUNC` with its size, each value an `OBJECT` with its size, a name of the
module alone (`str.0`, `cancho_byte_mask64`) is `LOCAL` and one other objects see (`cancho_trap`, `main`) `GLOBAL`, the locals first (`elf.cho`, `symbol`
and `object`); a name of the C library is `GLOBAL` and undefined. The linker keeps every one of them as it is, its value made the address it ends at,
and adds its own: the crt files' (`Scrt1.o`'s `_start`, crtstuff's six functions and values, `FILE` names), `_DYNAMIC`, `_GLOBAL_OFFSET_TABLE_`,
`__GNU_EH_FRAME_HDR`, `_edata`, `__dso_handle` and the like; and it gives each undefined name the type the library gives it (`FUNC`, `OBJECT`) and its
version in the name (`puts@GLIBC_2.2.5`). 125 entries for hello, of which 91 are the object's.

### 11.2 What `dynexe` writes

- **`.symtab`**: the null entry; then every symbol of the object, the `LOCAL` ones first and the others after, each in the object's order; a defined
  one keeps its type, binding, size and name, its section becomes the program's section that holds it (`.text`, `.rodata`, `.data`, `.bss`) and its value
  the address `address_of_symbol` already gives it; an undefined one (a name of the library) is `GLOBAL`, `FUNC` if a call reaches it and `OBJECT`
  otherwise, as in `.dynsym`, with no version in its name (the loader does not read this table; the version stays where it is, in `.gnu.version`). Then
  `_start`, `GLOBAL` `FUNC` with the size of its code (34 bytes on x86-64, 48 on AArch64), and `__libc_start_main`, undefined, when the object did not
  name it. `sh_info` is the number of the first non-`LOCAL` entry; `sh_link` is `.strtab`.
- **The stubs** (added once the first version was tried: `objdump -d` showed every call to the library as `call <_start+0x30>`, and a profiler would
  have counted the time spent in a stub to `_start`): one `LOCAL` `FUNC` named `NAME@plt` for each stub a call reaches (8 bytes on x86-64, 16 on AArch64),
  after the object's `LOCAL` names. A linker's `.symtab` has no such names: `objdump` and `gdb` make `puts@plt` up from its `.rela.plt`, and this program
  has none, since it has no PLT; the name given is the one they make up, so a disassembly and a backtrace read as they do for a linked program.
- **`.strtab`**: the object's `.strtab` copied whole, so every name keeps its offset, then `_start`, `__libc_start_main` when it is added, and the stubs'
  names.
- Both are sections with no `SHF_ALLOC` and no address, written after `.shstrtab` and before the section headers, past the end of the last `PT_LOAD`'s
  bytes: **no byte that is loaded changes** but three fields of the ELF header that the loader does not read (`e_shoff`, `e_shnum`, `e_shstrndx`), and
  neither does any program header, the entry or the dynamic part. The section headers gain two entries,
  `.symtab` and `.strtab`, before `.shstrtab` (where `ld` puts them), so `.shstrtab` stays the last and the headers before them keep their numbers.
- Nothing of crt's is written (there is no crt), nor `FILE` names, `_DYNAMIC` or `_GLOBAL_OFFSET_TABLE_`: no tool asked for here needs them. There is
  no DWARF either: a debugger has names and addresses, not lines or variables, as for a program the system's linker makes of the same object.

The object's symbols are read as `read_symbols` reads them already (each section number at most 4, each value inside its section); the binding, type and
size are read from the same entries, and a size is copied as it is, so no input reaches a trap. `dynexe.cho` stays built from `std.buffer` alone (since section 13, with `dynreach.cho`, itself built from `std.buffer` and `std.math`; it does
not import `elf.cho`, `tests/commands/duplication.sh`): what is reused of `elf.cho` is its output, the table it wrote, which is copied, not rebuilt.

**What it is to show** (section 11.3): `nm`/`readelf -s` list `main` and a named function of the program with a nonzero size; `readelf -S` shows `.symtab`
and `.strtab` without `A`; `readelf --all`, `llvm-readobj --all` and `objdump -d` say nothing wrong; `addr2line -f` and `gdb` name the function at an
address inside it; the program runs and prints the same; the same bytes twice; the self-build's fixed point; the 176 programs of 9.1 the same.

### 11.3 What was measured

On the machine of section 1, with the compiler of this slice (built natively and with `--link own`, as in 9.3).

**What the table holds.**

| program | `.symtab` entries (ours / `ld`'s) | of which the object's | stubs named | functions defined | `.symtab` + `.strtab` bytes |
|---|---:|---:|---:|---:|---:|
| `examples/hello.cho` (no `--std`), x86-64 | 133 / 125 | 91 | 39 | 39 (1 `LOCAL`, 38 `GLOBAL`), and 13 values | 3,192 + 2,093 |
| the same, AArch64 | 133 | 91 | 39 | the same | 3,192 + 2,093 |
| the compiler, x86-64 | 14,662 / 14,609 | 14,575 | 84 | 4,970 (34 `LOCAL`, 4,936 `GLOBAL`), and 9,520 values | 351,888 + 146,674 |

**Against the system's linker.** `nm -S --defined-only` of each program, `_start` and the stubs left out, as `size kind name`: every line of the program
`--link own` writes is a line of the program `ld` writes of the same object (the same name, size, `T`/`t`/`R`/`r`/`D`/`B`), for `hello` and `tally`
(the test) and for the compiler (all 14,204 of its lines; `ld`'s 3 more are crt's `completed.0`, `_IO_stdin_used`, `__abi_tag`). A backtrace from `gdb`,
stopped in `putchar` in `hello`, is `putchar`, `lexs_30`, `main` for both; the program before this slice gave `??` after `putchar`.

**What else changed: nothing loaded.** `hello` and `tally` (x86-64, with and without `--std`) and `hello` for AArch64, written by the compiler before this
slice and by this one: the bytes before `.shstrtab` differ only at offsets 40, 41, 60 and 62 (`e_shoff`, `e_shnum`, `e_shstrndx`); the program headers and
the entry are the same. The files grow by the table: `hello` 14,232 to 19,664 bytes (x86-64), 11,400 to 16,832 (AArch64); the compiler written with
`--link own`, 8,807,560 at origin/main to 9,316,976 (498,562 of it the table; the rest is this slice's own code in the compiler), where `ld`'s of the same
object is 9,324,024.

| check | result |
|---|---|
| `readelf --all -W`, `llvm-readobj --all`, `objdump -d` of `hello`, of the compiler, and (with the `aarch64-linux-gnu-` tools) of AArch64's `hello` | no warning; `.symtab` and `.strtab` have no flags and address 0, after every byte a `PT_LOAD` takes |
| `addr2line -f -e hello ADDR`, `ADDR` 4 bytes into `main`; `gdb -batch -ex 'info symbol ADDR'` | `main`; `main + 4 in section .text` |
| every `call`/`bl` to an address in `objdump -d` of `hello` (x86-64 and AArch64) and of the compiler | each to the start of a name (none to `NAME+0x..`) |
| written twice | the same bytes (the test; and the self-build below) |
| **the self-build with no linker** (9.3's command: `build-standalone.sh --cancho0 C --backend native --link own`, `PATH` the directory of `no-linker.sh`, `C` the compiler of this branch built natively with `--link own`) | stages 1, 2 and 3 **the same 9,316,976 bytes**, 3 min 18 s |
| **equivalence** (9.1's 176 programs, system-linked against `--link own` with `PATH=/nonexistent`), x86-64 | **158 the same**, 0 differ, 18 built by neither (as in 9.1) |
| the same, AArch64 under `qemu-aarch64` | 157 the same; `process_group_kill` differed because **the linked build** timed out under qemu (in 2 of 4 runs; `--link own`'s passed all 4), as in section 6 |
| `native_dynexe.sh`: the writer on every 97th beginning of `tricky-x64.o` and with every 13th byte made 255 | each refused or made; none traps (the kept objects' sums were changed for the table: 10,472 and 9,192 bytes) |

**The test** ([`tests/commands/native_link_own.sh`](../tests/commands/native_link_own.sh), check `the_program_names_its_functions`): for `hello`
(x86-64) and AArch64's `hello` with the cross tools, each tool skipped where it is not installed: `.symtab` and `.strtab` not `SHF_ALLOC` and past every
byte that is loaded; `readelf --all` (and `llvm-readobj`, `objdump -d`) say nothing wrong; `main` has a size and `addr2line` names an address inside it;
every call `objdump -d` shows goes to the start of a name, and there are more than 20 (at least 2 since section 13: `hello` has no more calls once what it does not reach is left out); `gdb` names the address; and `hello` and `tally` name nothing the
system's linker does not name the same way. **Shown able to fail**, each mistake put into `dynexe.cho` alone, a compiler built of it, and the test run:

| the mistake | caught by |
|---|---|
| `.symtab` given `SHF_ALLOC` | the flags, on both machines |
| every name `GLOBAL` | the comparison with the linker's (`R cancho_ld` where `ld` has `r`), `hello` and `tally` |
| every defined name's address 64 bytes on | the calls (`call <cancho_child_release+0x11>`), both machines |
| every size 0 | `main` with a size, both machines; the comparison (no line has a size) |
| `sh_info` 1 | `readelf --all` (`local symbol 1 found at index >= .symtab's sh_info`), both machines |
| the stubs' names 4 bytes on | the calls (`call <__errno_location@plt+0x4>`), both machines |

Before this slice the check failed on every step (no `.symtab`). **Left of slice 5:** `PT_GNU_RELRO` over the GOT and `.dynamic` (built since, section
12), and the headers and constants out of the part that runs (not built, section 12.4).

---

## 12. RELRO: the GOT made read-only after the start (slice 5, its second part)

The program `--link own` writes kept `.dynamic` and the GOT writable for its whole life: the loader fills them before `_start` and nothing writes them
after, but a stray write (or an attacker's) into the GOT redirects every later call to the library. The system's linker marks such a part with
`PT_GNU_RELRO`, and the loader, once it has relocated the program, takes the right to write it away (`mprotect` to read-only). This is the design for the
same, what the linkers write, and what was measured.

### 12.1 What the system's linkers write

`readelf -lW` and `-SW` of the programs `ld` (GNU ld 2.42; `aarch64-linux-gnu-gcc` 13 for AArch64) and `ld.lld` (18.1.3, `clang -fuse-ld=lld`) make of
the same objects, the backend's of `examples/hello.cho` (no `--std`) and of the compiler:

| | the part that is written (`PT_LOAD` RW): offset / address | `PT_GNU_RELRO`: address, size, end | what it covers | the file spent on it |
|---|---|---|---|---:|
| `ld`, hello, x86-64 | `0x4dc8` / `0x5dc8` | `0x5dc8`, `0x238`, **`0x6000`** | crt's `.init_array`, `.fini_array`; `.dynamic`; `.got` (`.got.plt` and `.data` after it, writable) | 3,184 bytes |
| `ld`, the compiler, x86-64 | `0x87ddc0` / `0x87ddc0` | `0x87ddc0`, `0x240`, **`0x87e000`** | the same | 3,792 |
| `ld`, hello, AArch64 | `0xfc60` / `0x1fc60` | `0x1fc60`, `0x3a0`, **`0x20000`** | the same, with the whole `.got` (no `.got.plt`) | 53,448 |
| `ld`, the compiler, AArch64 | `0x54faf0` / `0x55faf0` | `0x55faf0`, `0x510`, **`0x560000`** | the same | 19,760 |
| `ld.lld`, hello, x86-64 | two: `0x35c0` / `0x55c0` (`.dynamic`, `.got`, then `.relro_padding`, no bytes, to `0x6000`), and `0x37a0` / `0x67a0` (`.data`, `.got.plt`, `.bss`) | `0x55c0`, `0x1e0` in the file and `0xa40` in memory, **`0x6000`** | `.dynamic`, `.got` | 0 |

- **Where it ends.** The loader rounds the start of `PT_GNU_RELRO` down to a page and its end **down** too (glibc's `_dl_protect_relro`), so a part of
  its last page is left writable unless the region ends on a page. Both linkers end it on one: 4 KB on x86-64, and on AArch64 `ld` uses its largest page,
  **64 KB** (`-z max-page-size`), so that a kernel of 64 KB pages protects all of it too.
- **What it costs.** `ld` keeps one `PT_LOAD` for what is written and moves its **start in the file** until the RELRO part ends on a page there as well
  (a `PT_LOAD`'s offset and address are the same modulo its alignment), which spends up to a page of zeros in the file: up to 64 KB on AArch64, and 53,448
  bytes of hello's 74,088. `ld.lld` spends nothing: the RELRO part is a `PT_LOAD` of its own, whose size **in memory** runs to the end of its page, and
  the values are a second `PT_LOAD` from the next page, at the same place in a page as their bytes are in the file.
- **Binding.** On x86-64 Ubuntu's `ld` binds lazily (`FLAGS_1 PIE` alone): `.got.plt`, filled as each function is first called, stays outside the RELRO
  part and writable ("partial RELRO"). The cross `gcc` for AArch64 passes `-z now` (`FLAGS BIND_NOW`, `FLAGS_1 NOW PIE`): no `.got.plt`, every entry in
  the RELRO part ("full RELRO"). The program `--link own` writes binds every name at the start already (section 3.1: `BIND_NOW`, `NOW`; there is no PLT
  and no lazy binding), so its RELRO is full on both machines, as AArch64's `ld` makes it.
- **What it covers of ours.** Neither linker puts a byte of the object's `.data` in it: the backend's `.data` (section 13.1 of `native-backend.md`) is
  one section that holds what the program writes and the addresses the loader relocates (`R_*_RELATIVE`) together, and only a section named
  `.data.rel.ro` tells a linker that its values are not written after the start. So the linkers' RELRO, for our objects, is `.dynamic`, the GOT and crt's
  two arrays, which this program has not.

### 12.2 The layout

`.dynamic` and the GOT become the RELRO part, as `ld.lld` lays it out, so that no byte of the file is spent and the end is on a page on both machines:

| part | file offset | address | flags |
|---|---|---|---|
| the code and the tables (unchanged) | 0 | the offset | read and run |
| **the RELRO part**: `.dynamic`, the GOT | the next 16 bytes (`X`) | `X` + one page (as before) | read and written; `PT_GNU_RELRO` over it |
| the values: `.data`, `.bss` | the next 16 bytes after the GOT (`Y`) | the first page after the RELRO part's, + `Y` modulo the page | read and written |

- The RELRO part's `PT_LOAD` has `p_filesz` its bytes and `p_memsz` to the end of its last page (the page: 4 KB on x86-64, 64 KB on AArch64, as the
  `PT_LOAD`s' alignment already is, section 5); `PT_GNU_RELRO` has the same offset, address and sizes. The loader zero-fills what is past the bytes, as for
  any `.bss`, and then makes all of it read-only.
- The values' `PT_LOAD` starts on the next page, so the protected pages hold nothing the program writes; their addresses (in `.text`'s relocations, the
  RELATIVE relocations and `.symtab`) all come from `address2`, which says which of the two parts an offset is in.
- Eight program headers (two more: the third `PT_LOAD` and `PT_GNU_RELRO`, last, where `ld` puts it). A program with no `.data` and no `.bss` (none of the
  158 built) has `PT_NULL` for the third `PT_LOAD`, which every loader passes over, where a `PT_LOAD` of no bytes is not mapped the same way by every kernel.
- What `.symtab` names, the entry, the code and the tables before `.dynamic` are as they were; the file grows by the two headers, 112 bytes.

### 12.3 What was measured

On the machine of section 1, with the compiler of this slice: `scripts/build-standalone.sh --rev` (the LLVM backend, 4 min 17 s), and natively with
`--link own`.

**What it writes**, `readelf -lW` (`PT_LOAD` RW, offset / address, size in the file / in memory; `PT_GNU_RELRO` the same as the first):

| | the RELRO part | its end | the values | `ld`'s end |
|---|---|---|---|---|
| hello, x86-64 | `0x3170` / `0x4170`, `0x260` / `0xe90` | `0x5000` | `0x33d0` / `0x53d0`, 0 / `0x20` | `0x6000` |
| hello, AArch64 | `0x2710` / `0x12710`, `0x230` / `0xd8f0` | `0x20000` | `0x2940` / `0x22940`, 0 / `0x20` | `0x20000` |
| the compiler, x86-64 | `0x87aa10` / `0x87ba10`, `0x3d0` / `0x5f0` | `0x87c000` | `0x87ade0` / `0x87cde0`, `0x380` / `0x2403b0` | `0x87e000` |
| the compiler, AArch64 | `0x54a9b0` / `0x55a9b0`, `0x3a0` / `0x5650` | `0x560000` | `0x54ad50` / `0x56ad50`, `0x380` / `0x2403b0` | `0x560000` |

So the RELRO part covers what `ld`'s does of these programs (`.dynamic` and the GOT; crt's arrays are not in them), ends on the page `ld`'s ends on
(4 KB, and 64 KB on AArch64), and adds the x86-64 entries `ld` leaves writable in `.got.plt`; and it spends no byte of the file, where `ld` spends up to a page.

**While it runs** (`/proc/PID/maps` of `tally`, x86-64, waiting on its input): `r-xp` the code, **`r--p` the pages of `.dynamic` and the GOT** (two for tally),
`rw-p` the page of `.data` and `.bss`. Before this slice the GOT's page was `rw-p`.

| check | result |
|---|---|
| `readelf --all -W`, `llvm-readobj --all` (and `aarch64-linux-gnu-readelf`) of hello, tally and the compiler, both machines | no warning |
| hello and tally run (x86-64; AArch64 under `qemu-aarch64`) | they print what they printed |
| **the self-build with no linker** (9.3's command, `PATH` the directory of `no-linker.sh`, from the compiler of this slice built natively with `--link own`) | stages 1, 2 and 3 **the same 9,396,512 bytes**, 3 min 21 s; origin/main's fixed point, made the same way, is 9,396,376 (136 bytes more: the two headers and this slice's code); after the merge of section 9.5's default, 9,396,928 against the 9,396,792 of 9.6 (2 min 57 s) |
| the same, AArch64 under `qemu-aarch64` (as in 9.3: written by the x86-64 compiler, then by itself twice) | the three **the same 6,053,904 bytes** (5 min 36 s and 5 min 51 s under qemu, beside the gate); the RELRO part as in the table above |
| **equivalence** (9.1's 176 programs, system-linked against `--link own` with `PATH=/nonexistent`), x86-64 | **158 the same** (153 exit 0; 2, 7, 244 alike), 0 differ, 18 built by neither; every one of the 158 has `PT_GNU_RELRO` and no warning from `readelf` |
| the same, AArch64 under `qemu-aarch64` | 157 the same; `process_group_kill` differed because **the linked build** timed out under qemu (status 124), as in sections 6 and 11.3; run three times more, both the same each time |
| `native_dynexe.sh` | the kept objects' sums changed for the two headers (10,584 and 9,304 bytes); the damaged objects are each refused or made, none traps |

**The test** ([`tests/commands/native_link_own.sh`](../tests/commands/native_link_own.sh), check `the_loader_makes_the_got_read_only`, its twelfth): for hello and
tally (x86-64) and AArch64's hello (with `readelf` and, where it is, `aarch64-linux-gnu-readelf`): one `PT_GNU_RELRO`; `.dynamic` and `.got` inside it; its
end on a page (the `PT_LOAD`s' alignment); `.data` and `.bss` at or after its end; its start in a `PT_LOAD` that is written; `BIND_NOW` and `NOW`. And,
where `/proc` is, `tally` is started on a fifo held open and, while it waits, the page of its GOT must be `r--p` and the page of its `.bss` `rw-p` in
`/proc/PID/maps` (the base is its first mapping; since section 13 tally has no `.data` left, so its `.bss` is a mapping of no file, which the check reads too), and it must end with status 0. **Shown able to fail**, each mistake put into `dynexe.cho` alone, a
compiler built of it, and the test run:

| the mistake | caught by |
|---|---|
| `PT_GNU_RELRO` written as `PT_NULL` | the count of headers, all three programs; the GOT's page `rw-p` while tally runs |
| `PT_GNU_RELRO` a page longer in memory, over `.data` and `.bss` | `.data` and `.bss` inside it, all three; and every program it writes **crashes on its first write to a value** (hello, tally, `run`, `test`: `SIGSEGV`; AArch64's loader under qemu refuses it: `cannot apply additional memory protection after relocation`) |
| its end 16 bytes short of the page | where it ends, all three |
| the RELRO part's `PT_LOAD` read-only | its start not in a part that is written, all three; every program crashes (the loader cannot fill the GOT) |
| `BIND_NOW` and `NOW` not written | the flags, all three (the programs still run: the loader fills a `GLOB_DAT` at the start whatever the flags say) |

### 12.4 Constants out of the part that runs: not done

The rest of slice 5 was to give `.rodata` (and the headers and tables) a `PT_LOAD` that is not run, as `ld -z separate-code` does on x86-64 (section 1.3:
read; read and run; read; written). It is not done, and this is why:

- **It does not fall out of RELRO.** RELRO is in the part that is written, after every byte of the code; separating the constants changes the first part,
  whose every byte the 158 programs run, and the distances from the code to them.
- **It costs the file a page or two, or it is not what it says.** A part's mapping is whole pages, so the constants are out of the part that runs only if
  the code starts and ends on a page **in the file**: `ld` spends up to 4 KB at each end on x86-64 (hello's first part ends at `0xfc0` and its code starts at
  `0x1000`; its code ends at `0x3555` and `.rodata` starts at `0x4000`). `ld.lld` moves the addresses instead and spends nothing, and then the page the code
  shares with the constants in the file is mapped once to be run, with them in it. On AArch64 a page is 64 KB, and the system's linker there does not
  separate them at all (one `PT_LOAD` read and run, section 12.1), so the program `--link own` writes is laid out as `ld`'s already.
- What it would give is what `-z separate-code` gives: no constant byte that can be run as code. It is a choice for x86-64 alone, a page or two of file a
  program, and it is left for a slice of its own.

---

## 13. What no call reaches, left out (candidate 7 of `native-gap.md`)

A program `--link own` wrote held every function and value of its object: the whole runtime (the files, the processes, the sockets) for a program
that prints a line, and every function of `std` a module imports. [`native-gap.md`](native-gap.md) section 5 measured it as candidate 7: `hash` of
cancho-tools had 1,107 defined symbols natively against 375 with LLVM, 2.9 times the size, where the guess was about 1.3. The system's linker leaves
nothing out of our object either: it is one `.text` (section 13.5 of [`native-backend.md`](native-backend.md)), and `--gc-sections` drops sections,
not functions. Now that the compiler writes the program itself, it can. This is the design, and then what was measured.

### 13.1 Where: at the link, from the object's relocations

Two places could decide what is kept.

- **In the generator, from the module** (section 16.2 of [`native-backend.md`](native-backend.md), the image for no system): `image.cho` walks the
  module's names from `entry` through the code generator's relocations and the values' constants, and places only what it reaches. It needs the module
  and the generator's tables (`m`, `o`), which the hosted path has given up by the time it links: `llback` writes the object with `elf.object`, and
  `cliown.link` hands its bytes to `dynexe.make`. Using it would mean giving `elf.object` a mask (it is also `--emit obj`'s and, through `elf.place`,
  Mach-O's writer), or carrying the module to the link.
- **At the link, from the object** (chosen). The object already says everything the walk needs: each function and value is a symbol with its section,
  place and size (`elf.symbol`), and every name the code or a value uses is a relocation (`llout.relocate` is called for each, which is what 16.2's
  walk relies on too: a call, an address taken in the code, an address in a value). So the walk is the same rule as 16.2's, over the object's table
  instead of the module's. It touches no generator, cannot change `--emit obj`, and is exactly the system linker's `--gc-sections` with a section a
  function, which is what LLVM's objects get from `-ffunction-sections`.

It is written as a step before `dynexe`, not inside it: [`compiler/native/dynreach.cho`](../compiler/native/dynreach.cho) takes the object's bytes and
gives back **an object of the same shape** with only what is reached in it, and `dynexe.make` makes the program of that object, as it made the program of
the whole one. So every table `dynexe` writes, `.symtab`, `.dynsym` and its hash, the GOT, the stubs, `.rela.dyn` and the RELRO part of section 12, is
worked out from the kept object alone and agrees with it by construction; no part of `dynexe` had to learn what was left out. (`dynexe.cho` would also
have passed 1,600 lines with the walk in it.) The byte readers `word_at` and `small_at`, and `kind_of` (the type each of the eleven sections has), moved to `dynreach.cho` (633 lines), which
`dynexe` imports, so none is written twice (`tests/commands/duplication.sh`). Both files are built from `std.buffer` (and `dynreach.cho` from `std.math`'s `min`) alone.

### 13.2 What is kept

- **A piece** is a defined symbol: its section (`.text`, `.rodata`, `.data`, `.bss`), its place and its size. A relocation of `.rela.text` belongs to the
  function whose piece holds its 4 bytes; one of `.rela.data` to the value whose piece holds its 8. Pieces are sorted by section and place, and found by
  a binary search.
- **The root** is `main`, the one name `_start` calls (section 3.1). Nothing else can reach into the program: `dynexe` exports no name (`.dynsym` holds
  only the library's), there is no `.init_array` and no crt, and the loader calls nothing of ours but `_start`.
- **What a kept piece's relocations name is kept**, whatever the relocation's kind: a call, an address taken in the code (a function given as a value,
  such as the destructor `cancho_region_drop` that the runtime hands to `pthread_key_create`), or an address held in a value (a `static`'s header in
  `.data`, which holds the address of its elements in `.rodata`). A name of the library that a kept relocation names is kept as an undefined symbol; one
  that only left-out code named is not, so it is not in `.dynsym`, nor in the GOT, nor given a stub.
- **What is not followed, because it is not there**: no `.init_array`/`.fini_array`, no section symbol and no file symbol (`elf.object` writes none;
  an object with one is not followed at all, below), no exported name, no inline assembly that names a symbol without a relocation (the generator has
  none).

**Placing.** The kept pieces of each section keep their order and move down: each to the first place after the one before it that keeps the
alignment its old place had (the largest power of two, at most 16, that divides it; the alignment a piece asked for always divides its place). Each
relocation moves with its piece and names its symbol by the symbol's new number; each kept symbol's value is its new place; the symbols keep their order,
so the `LOCAL` ones stay first, and `.symtab`'s `sh_info` counts the kept ones before the old first non-`LOCAL`. The names in `.strtab` are the kept
symbols' only. The bytes between pieces (alignment) are zeros.

**What is not left out.** An object the walk cannot follow comes back as it went, every byte, and `dynexe` makes or refuses it as before: one that is not
of `elf.object`'s shape; a symbol outside its section or of a type other than none, object or function; two pieces that overlap, or an empty one inside
another; a relocation in no piece, or naming no symbol; no `main`. So does an object where everything is reached, so such a program is the same bytes as
before. No input reaches a trap (every read is bounded: `word_at` reads 0 past the end, and every place is checked against its section before it is used).

### 13.3 Where it applies

| the build | what is left out |
|---|---|
| `--backend native` on Linux, x86-64 or AArch64, with no `--link` or `--link own` (the default, section 9.5) | **what `main` does not reach** |
| `--emit obj` | nothing: the object is the module's, for a program that links it itself; its names may be called from outside |
| `--link system` (and the default's fallbacks: `-l`, `-L`) | nothing, as before. The system's linker could drop functions only if each had a section of its own (`-ffunction-sections`) and it were given `--gc-sections`; that is a change to `elf.object` (eleven fixed sections, read by `dynexe` and by `native_elf.sh`'s kept bytes) and to the link line, and it was not made: `--link own` is the default on Linux, and the system's linker is what it falls back to for `-l`, which is rare |
| macOS (Mach-O, `ld64` through `--clang`) | nothing, as before; `ld64`'s `-dead_strip` works on atoms, which a Mach-O object of one section with `MH_SUBSECTIONS_VIA_SYMBOLS` would give it: not done |
| `--target aarch64-none-elf` with `--layout` | already done since N7, by the image writer (`native-backend.md` 16.2) |
| `--backend llvm` | clang's own (`-O2` drops internal functions; the system's linker the rest as before) |

A function every call of which the inliner copied (`native-backend.md` 21.8, "What is inlined is still written") is left out with no rule of its own: no
relocation names it any more.

### 13.4 What was measured

On the machine of section 1 (x86-64, 4 cores), with the compiler `build-standalone.sh` stamps at this change, against the one it stamps at origin/main
(b2ec4e2). Defined symbols are `nm --defined-only`'s lines (with `_start` and the stubs for `--link own`; with crt's for LLVM's programs, linked by clang).
`hash` and `seek` are cancho-tools at cc18da9 (cancho-os's TOOLS_REF), built as section 2 of `native-gap.md` builds them; the AArch64 LLVM builds are
linked by `clang --target=aarch64-linux-gnu -fuse-ld=lld`, as `measure-gap.sh` does.

| program | machine | origin/main (`--link own`): bytes, defined | this change: bytes, defined | LLVM (`clang -O2`): bytes, defined | native over LLVM, before → after |
|---|---|---:|---:|---:|---|
| `examples/hello.cho` (no `--std`) | x86-64 | 19,776, 92 | **2,816, 8** | 27,968, 64 | 0.71 → 0.10 |
| | AArch64 | 16,944, 92 | **2,816, 8** | 20,184, 61 | 0.84 → 0.14 |
| `examples/tally.cho` (`--std`) | x86-64 | 23,768, 107 | **5,104, 16** | 28,288, 70 | 0.84 → 0.18 |
| | AArch64 | 20,072, 107 | **4,448, 16** | 21,816, 67 | 0.92 → 0.20 |
| cancho-tools' `hash` | x86-64 | 460,088, 912 | **397,040, 581** | 200,472, 349 | 2.29 → 1.98 |
| | AArch64 | 263,048, 912 | **212,256, 581** | 165,184, 351 | 1.59 → **1.28** |
| cancho-tools' `seek` | x86-64 | 497,736, 931 | **430,288, 607** | 213,200, 362 | 2.33 → 2.02 |
| | AArch64 | 278,072, 931 | **227,184, 607** | 178,912, 364 | 1.55 → 1.27 |
| the compiler | x86-64 | 9,432,616, 14,732 | **9,217,384, 12,877** | 5,054,608, 5,038 | 1.87 → 1.82 |
| | AArch64 | 6,077,832, 14,732 | **5,899,224, 12,877** | 4,805,440, 5,040 | 1.26 → 1.23 |

(`.text` alone, x86-64 / AArch64: `hello` 9,001 / 6,476 bytes to 331 / 336; `hash` 393,260 / 196,620 to 354,533 / 169,756, against LLVM's 126,256 /
107,004; the compiler 7,038,111 / 3,683,716 to 6,908,796 / 3,590,988. A hello of 2,816 bytes is smaller than the linker's 20 KB because it has no crt,
no `.eh_frame` and, on AArch64, no page of padding in the file: section 6.)

The guess of candidate 7 holds on AArch64, the machine `native-gap.md` measured: `hash` is 1.28 times LLVM's (1.59 at origin/main; 2.9 at 93fabb2,
`native-gap.md` section 2, and what changed between those two commits was not measured here). On x86-64 it is about 2, for the code and not the names: the
same 581 names are 354,533 bytes of `.text` there and 169,756 on AArch64, where LLVM's are 126,256 and 107,004. What is left between 581 defined names and LLVM's 351 is what `main` reaches: the
functions LLVM inlines whole and drops, which the native inliner (section 21 of the backend's document) copies only when they are small. The compiler
loses 2.3 % (x86-64) and 2.9 % (AArch64): it reaches nearly all of itself.

| check | result |
|---|---|
| **equivalence** (9.1's 176 programs, each built with `--backend native` and no `--link`, `PATH=/nonexistent` and `--clang /nonexistent`, against `--link system`, both run with no arguments, `/dev/null` in and 30 s), x86-64 | **158 the same output and status** (153 exit 0; one 2, three 7, one 244), 0 differ, 18 built by neither (16 refused with status 1, 2 with 3, as in 9.1) |
| the same, AArch64 under `qemu-aarch64` (`aarch64-linux-gnu-gcc` the system's linker) | **158 the same**, 0 differ, 18 built by neither (`process_group_kill` passed both ways this time) |
| **the self-build with no linker** (9.3's command: `build-standalone.sh --cancho0 C --backend native --link own`, `PATH` the directory of `no-linker.sh`, `C` this change's stamped compiler) | stages 1, 2 and 3 **the same 9,217,432 bytes**, 3 min 4 s; origin/main's (b2ec4e2), made the same way from its own stamped compiler, the same 9,396,928 (179,496 bytes, 1.9 %, more); after this branch's merge of origin/main (#937), stages 1, 2 and 3 the same 9,224,376 |
| the same, AArch64 under `qemu-aarch64` (written by the x86-64 stage 3 with `--host linux-aarch64`, then by itself twice, each with `--link own` and the `PATH` of `no-linker.sh`) | the three **the same 5,899,224 bytes** (86 s, then 6 min 11 s and 6 min 8 s under qemu, beside other work) |
| the compiler's program from its object (`tests/native/dynexe_link.cho` on the x86-64 object of 11 MB, three runs) | 0.10 to 0.12 s with the walk, 0.09 to 0.11 s without (origin/main's `dynexe.cho`) |
| `hash` built natively, x86-64 and AArch64 (under qemu), of 3 MB of random bytes | the hash `sha256sum` gives |
| `native_link_own.sh`, `native_dynexe.sh` (with the changes below), stage `native` of the gate | pass; the kept objects of `native_dynexe.sh` (`tricky`) reach every function, so their sums did not change |

**The test** ([`tests/commands/native_reach.sh`](../tests/commands/native_reach.sh), five checks, with
[`tests/native/reach.cho`](../tests/native/reach.cho)): `hello` built with no linker prints `Hello, world!`, names nothing its object does not name with
the same size and kind, leaves at least 20 of the object's names out (`cancho_fd_lock` among them), and is under 8 KB; `reach.cho`'s two functions that
are only given to `apply` as values (their addresses taken, never called by name in the module) are both in the program and each runs (`42` with no
arguments, `63` with six); of its three statics the one it reads is kept, its header in `.data` and its elements in `.rodata`, which only the header's
relocation reaches, and the one nothing reads is not, though the object holds all three; `readelf -a` says nothing, `.dynsym` and `.symtab` name the same
names of the library, there is one `PT_GNU_RELRO`, and the program is the same bytes when written again; and the AArch64 program, written on any machine,
names nothing its object does not and runs under `qemu-aarch64` with the same output. **Shown able to fail**, each mistake put into `dynreach.cho` alone,
a compiler built of it, and the test run:

| the mistake | caught by |
|---|---|
| what a value in `.data` names is not followed (drops too much) | `reach` is not built: its static's header names elements that are not there, which `dynexe` refuses (a relocation to no symbol); every check of it, on both machines |
| an address taken in the code is not followed, only calls (drops too much) | `hello` is not built (the runtime's `cancho_region_drop`, given to `pthread_key_create`, is gone), nor `reach`; every check |
| nothing is dropped | `hello` keeps all of the object's names, `cancho_fd_lock` among them, and is 21,840 bytes; `reach` keeps the three statics; AArch64's keeps `cancho_fd_lock` |
| every name of the library kept, whether a kept relocation names it or not | `.symtab` names 30 more of the library than `.dynsym`, `hello` and `reach` |
| a relocation's place not moved with its piece | every program refused by `dynexe` (a place outside `.text`) |

**Corrected in the same change.** `dynexe` checked a relocation of `.rela.data` against the size of `.rodata`, not `.data` (`s - 7` for `.rela.data` is
section 2); an object whose `.rodata` was larger than its `.data` and that had a relocation past the end of `.data` would have reached a trap where the
value was patched. It is checked against `.data` now. Two checks written before this section counted what a program holds and were changed with it: in
`native_link_own.sh`, more than 20 calls in `hello` and more than 20 names in `hello` and `tally` (now 2 and 5; `hello` has 8 names in all), and the page of
`tally`'s `.bss`, which is now a mapping of no file (tally has no `.data` left); in `native_dynexe.sh`, `hello`'s 40 names of the library (now 2), so the
second reading of the hash table is also given `tour.cho`'s program, which has 20.
