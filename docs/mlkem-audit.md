# `std.mlkem`: the constant-time audit

> **Status: run, on one machine. One thing found and changed; nothing else found. Not an independent review.**
> Slice 3 of [`mlkem.md`](mlkem.md) (ready for post-quantum), the gate before any consumer. Valgrind with the
> secrets undefined reports nothing in `encapsulate` and in `decapsulate`, on both backends; where the whole seed is
> the secret it reports the sampling of the matrix and nothing else. No division instruction on two architectures and
> two backends. The native backend's AArch64 code runs the same instructions and touches the same memory for four
> secrets. A timing test of 100,000 samples a test stays under 4.5 on both backends. Every check has a control that
> fails when a leak is planted. **What was found: the language's overflow checks were conditional jumps on secret
> values, never taken; the module's arithmetic on secrets is now `wrapping_add`, `wrapping_sub` and `wrapping_mul`
> (§1).** Two things were not checked and are said in §7: LLVM's AArch64 code has no dynamic check, and the stack is
> not looked at.

Claims are **[measured]** (run on this change, with the command in §8) or **[read]** (from a source named beside it).
The machine: one Xeon at 2.10 GHz (4 cores, a shared cloud machine), Linux x86-64, clang 18.1.3, Valgrind 3.22.0.

## 1. What was found

The first run of Valgrind over the module as slice 2 left it reported **72,064 conditional jumps on undefined
values in one `encapsulate`**, and as many in proportion in the other sections **[measured]**. Every one of the 47
instructions reported in `encapsulate` and `decapsulate` was a `jo`: the jump the compiler puts after a checked `+`,
`-` or `*`, to the trap. The butterflies, the base multiplication, the reduction and the noise were written with the
checked operators, on coefficients that are secrets.

Such a jump is never taken (the trap would end the program, and every value is under 2^24), so the instructions
executed do not depend on the secret, and it is hard to name what it leaks. But it is a conditional jump on a flag
computed from a secret, it is not what `std.field25519_51` does (its limbs use the wrapping forms), and with it in
the code "Valgrind reports nothing" could not be the gate: the check would have had to sort 47 places into "a
trap's" and "not", by reading machine code, at every change.

**So the module changed.** Arithmetic on a value derived from a secret is `wrapping_add`, `wrapping_sub` or
`wrapping_mul`, behind three functions of a field, `fadd`, `fsub`, `fmul`, with `csub`, `red` and `quo` written the
same way. Indices and loop counters keep the checked operators. No answer changed: the gate's eight checks of
[`mlkem-results.md`](mlkem-results.md) §2, 50,000 differential checks a backend and the 80 mutants were run again
(§6). It is also faster, since a check is an instruction and a jump (`mlkem-results.md` §5).

*This corrects [`mlkem.md`](mlkem.md) §6, whose row said "no conditional jump but a loop counter's or a trap's".
A trap's is not let through either now.*

## 2. Divisions

Rule 1 of `mlkem.md` §5.3: no `/` and no `%` on a secret. `scripts/mlkem_division.sh` builds
`tests/native/ct_mlkem.cho` (the three operations and `std.keccak`) as an object and counts `div`, `idiv`, `sdiv`
and `udiv` **[measured]**:

| | The module | A division by a number the compiler cannot know (control) | `% 3329` where the reduction is |
|---|---|---|---|
| x86-64, LLVM | 0 | 48 | 0 |
| x86-64, native | 0 | 1 | 0 |
| `aarch64-none-elf`, LLVM | 0 | 12 | 0 |
| `aarch64-none-elf`, native | 0 | 1 | 0 |

**The last column corrects `mlkem.md` §5.3**, which said "a mutant that writes `% 3329` in the compression must be
caught by" the search of the objects. It is not, on either backend: both make a multiplication of a division by a
constant, which is what the module writes by hand. So the object shows nothing about the source, and a compiler
that one day does not do this would put the division back with no test to say so. **The rule that holds is on the
source: `std/mlkem.cho` has no `/` and no `%` outside its comments**, and the gate checks that
(`tests/commands/ct_mlkem.sh`, with a module that has one as its control). The count of instructions is the second
look, by hand.

## 3. Valgrind, with the secrets undefined

The ctgrind method, as [`x25519.md`](x25519.md) §3.1: what is secret is marked undefined, and Memcheck reports
every conditional jump, and every address, that depends on it. `tests/native/ct_mlkem.cho` has five sections;
`tests/ct/mlkem_ct.c` is the machine under it and counts the reports made inside each; `scripts/mlkem_ctgrind.sh`
runs each section alone, on both backends **[measured]**:

| Section | What is secret | LLVM | native |
|---|---|---|---|
| 1 `encapsulate` | the coins (so the message and every polynomial of noise) | **0** reports | **0** |
| 2 `decapsulate` | z, and one bit of the ciphertext changed or not by a secret bit (so the message, the comparison's result and which secret is the answer) | **0** | **0** |
| 5 `encapsulate`, the control of the next two | nothing but the key's seed of the matrix | 2,814 reports at 3 instructions of 1 function | 3,069 at 3 of 1 |
| 3 `decapsulate` | the whole seed, d and z | 5,682, at those 3 instructions and no other | 6,222, the same |
| 4 `public_key` | the whole seed | 2,841, at those 3 and no other | 3,111, the same |
| 1, with an `if` on a bit of the message planted around a call | | 256 | 256 |

**Sections 3 and 4 are reported, and should be.** A key is made from d: its seed of the matrix, rho, is hashed
from d and is published in `ek`; the matrix is sampled from rho by rejection (rule 4 of `mlkem.md` §5.3), which
takes a different number of steps for different rho. To Memcheck rho is undefined, since d is. Section 5 shows where
that sampling is, by making rho the only secret: three instructions of one function (the two comparisons of a
candidate with 3,329, and the loop's count). Sections 3 and 4 report at those three and nowhere else, which is the
claim: **with the whole seed secret, the only thing that varies is the sampling of a matrix anyone can compute from
the public key.**

Section 2 is the one that matters most for a long-lived key: d is public there, so the matrix is, and everything
that follows it runs on secrets (the decryption with `s`, the message, the re-encryption, the comparison, the
selection). Its ciphertext differs from an honest one in one bit or in none, by a bit of the secret, so the result of
the comparison is undefined too.

**`value_barrier` is doing work [measured].** The same check on the module with its three barriers taken out:
the native backend still reports nothing, and LLVM reports section 2. clang 18 makes of the last selection
`test`, `cmovle` on a pointer, and a load from it: it chooses *which of the two secrets to read* by the result of
the comparison, an address that depends on a secret. This is rule 2 of `mlkem.md` §5.3 seen happening, in the place
it named.

## 4. The native backend's trace

[`native-backend.md`](native-backend.md) §23: the object for `aarch64-none-elf` is run in an interpreter once a
secret, and the addresses of every instruction executed and every byte of memory read or written are compared.
The same program, the same sections **[measured]**:

| Section | Instructions | Accesses | For four secrets |
|---|---|---|---|
| 1 `encapsulate` | 3,274,661 | 974,355 | the same |
| 2 `decapsulate` | 6,855,882 | 2,063,728 | the same |
| 3, 4, 5 | | | not the same, first at the sampling of the matrix, as §3 says they must be |
| 1, with the planted `if` | | | not the same, at an instruction |

Sections 1 and 2 and the control are in the gate (`tests/commands/ct_mlkem.sh`, four checks, 76 seconds).

*This corrects `mlkem.md` §6 in one more place:* its row for the branch audit named
`scripts/chacha20_branches.py` "over the module's functions". That script finds a function by its name in the
object, and since the compiler names functions by number there is no name to find. The trace and Valgrind are the
branch audit: both look at every jump that runs, with a secret behind it, and not at a list of jumps to be read.

## 5. Timing

`scripts/mlkem_timing.py` over `tests/programs/mlkem_timing.cho`, dudect's method as
[`ecdh.md`](ecdh.md) §3: each call timed with the cycle counter, its input from one of two classes at random,
Welch's t over the samples and over 100 crops. Under 4.5 is no evidence of a leak. 100,000 samples a test
**[measured]**:

| Test | LLVM, max \|t\| | native, max \|t\| |
|---|---|---|
| `encapsulate`: coins of zeros against random coins | 2.34 | 2.39 |
| `encapsulate`: one value of coins, fixed, against random | 3.78 | 2.60 |
| `decapsulate`: one ciphertext the key made, fixed, against random ones it made | 1.96 | 1.65 |
| `decapsulate`: ciphertexts the key made against the same with one bit changed | 2.80 | 2.76 |
| `decapsulate`: ciphertexts the key made against 1,088 random bytes | 1.70 | 2.43 |

The fourth row is the implicit rejection: one class is answered with its secret and the other with the hash that
stands for a refusal.

**The machine was not quiet:** it is a shared one, and Valgrind and the trace ran on other cores during these
runs. Load makes a real difference harder to see as well as making a false one, so this table says "nothing seen at
100,000 samples on this machine" and not more. **The control [measured]:** the module with the `if` of §3
planted, 5,000 samples: 43.65 and 20.77 on the two tests of `encapsulate`.

*One row of `mlkem.md` §6 is not run: "a fixed seed against random ones for `decapsulate`".* It would be a
difference, and a right one: the time to make a key again depends on rho (§3), which is public. The test uses one
key, and §3's sections 3 and 4 are what show that rho is the only thing of a seed that the time can depend on.

## 6. What an operation leaves behind

[`mlkem-results.md`](mlkem-results.md) §4 left this to the audit: are the 612 bytes of an operation's region
written over? `tests/ct/mlkem_ct.c`, run without Valgrind, reads the region's chunk when the operation has
returned **[measured]**: **0 bytes that are not zero, in each of the five sections, on both backends.**

It also showed that the module's own three lines (`bytes.zero(b)`) are not what that rests on: without them the
answer is the same 0. The runtime clears what a region used when the region ends (`cancho_region_give`, on a
system and on a bare machine **[read]**, `compiler/runtime/`), and keeps the chunk for the next region, so the
compiler cannot drop that clearing as a store nobody reads. The module's lines stay: they cost 612 bytes written,
and they do not depend on a runtime.

The work area (2,080 words) is the caller's, and `mlkem-results.md` §1 already shows it zero at every return.

## 7. What was not checked

- **LLVM's code for AArch64 has no dynamic check.** Valgrind ran LLVM's x86-64 code; the trace ran the native
  backend's AArch64 code. LLVM's AArch64 object of the same program uses an instruction the interpreter does not
  know (a vector one, `2f08a5cc`), so the trace stops **[measured]**. For that pair there is the count of divisions
  (0) and the argument that the same LLVM passes ran on the same source. cancho-os builds with the native backend
  by default and with LLVM in CI; a Mac with Apple's processor builds with LLVM.
- **The stack.** Coefficients pass through registers and the stack frames of the module's functions, and nothing
  looks at what is left there. `std.x25519` is in the same position.
- **Power and electromagnetic leaks**, and a processor whose multiplication takes a time that depends on its
  operands. The module multiplies secrets; that is constant-time on the x86-64 and AArch64 processors this was run
  on or for, and is not on some small cores.
- **One compiler, one machine.** clang 18.1.3. `value_barrier` exists because another version may choose
  otherwise (§3), and the checks of §2 to §4 are scripts so that they can be run again.
- **An independent review.** The author of the module wrote the audit.

## 8. Commands

```sh
sh scripts/build-standalone.sh --out /tmp/cancho-out --rev $(git rev-parse HEAD)
sh tests/commands/ct_mlkem.sh /tmp/cancho-out/cancho /tmp/ct-work            # the gate's part: the source rule, the trace, its control
scripts/mlkem_division.sh /tmp/cancho-out/cancho                             # section 2; needs llvm-objdump
scripts/mlkem_ctgrind.sh /tmp/cancho-out/cancho                              # sections 3 and 6; needs Valgrind, x86-64 Linux; 10 seconds
python3 tests/native/ct_trace.py OBJECT --sections 0x1f                      # section 4, all five; OBJECT as ct_mlkem.sh builds it
cc -O2 -c tick.c -o tick.o && ar rcs libtick.a tick.o                        # the cycle counter, scripts/gcm_timing.py
/tmp/cancho-out/cancho build --std tests/programs/mlkem_timing.cho -l tick -L . -o timing
python3 scripts/mlkem_timing.py ./timing 100000                              # section 5; add --backend native to the build for the other column
```
