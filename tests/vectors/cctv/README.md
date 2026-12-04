# C2SP CCTV vectors for ML-KEM-768

From <https://github.com/C2SP/CCTV> (`ML-KEM/`) at commit `b88c4b20` (2026-11-01), copied unchanged under the
name of their directory, CC0 1.0. `tests/commands/mlkem.sh` runs them through `std.mlkem`
(`docs/mlkem-results.md` section 2).

| File | What is run |
|---|---|
| `ML-KEM-768-modulus.txt.gz` | 780 encapsulation keys, each with one coefficient that is not reduced, every value from 3,329 to 4,095 and every position: each is refused with `mlkem-key-range` |
| `ML-KEM-768-intermediate.txt` | the encapsulation: `ek` and `m` to `c` and `K` |
| `ML-KEM-768-unluckysample.txt` | the encapsulation, whose matrix needs more of the stream than three blocks |

**What is not run, and why.** These files were written against the draft of FIPS 203, in which a key is made from
`d` alone; the standard hashes the rank after `d` (FIPS 203 section 7.1), so the `ek` of a file is not the key of
its `d` and `z` any more. What starts from `ek` is unchanged, and that is what is run. For the same reason the
accumulated hashes of the directory's README are not reached by an implementation of the standard: the gate uses
the hash in Go's `crypto/mlkem` (`TestAccumulated`), made the same way from the standard. CCTV's `strcmp` file
gives a 2,400-byte decapsulation key and no seed; Wycheproof's `mlkem_768_test.json` has its case with a seed.
