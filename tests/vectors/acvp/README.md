# NIST ACVP samples for ML-KEM and ML-DSA

The sample files of NIST's Automated Cryptographic Validation Protocol server for ML-KEM (FIPS 203), copied
unchanged from <https://github.com/usnistgov/ACVP-Server> at commit `c719d09b` (2026-12-01),
`gen-val/json-files/ML-KEM-keyGen-FIPS203/` and `gen-val/json-files/ML-KEM-encapDecap-FIPS203/`, each directory's
`prompt.json` and `expectedResults.json` under the name of its mode. Works of the US government, not subject to
copyright in the United States.

`tests/commands/mlkem.sh` runs the ML-KEM-768 groups through `std.mlkem` (`docs/mlkem-results.md` section 2):

| Group | Cases | What is compared |
|---|---|---|
| key generation | 25 | the encapsulation key of `d` and `z` |
| encapsulation | 25 | the ciphertext and the secret of `ek` and `m` |
| encapsulation key check | 10 | the five keys the file passes are taken, the five it fails are refused (`mlkem-key-range`) |

Two groups of ML-KEM-768 are not run, 10 cases each: decapsulation and the decapsulation key check. Both give the
standard's 2,400-byte decapsulation key and no seed, and `std.mlkem` takes a key as its seed only
(`docs/mlkem.md` section 5.1). Decapsulation is compared with files that give a seed (Wycheproof's) and with
another implementation (`scripts/mlkem_differential.py`). The groups of ML-KEM-512 and ML-KEM-1024 are in the
files and are not run: the module has one parameter set.

## ML-DSA

`ML-DSA-sigVer-prompt.json.gz` and `ML-DSA-sigVer-expectedResults.json`, from the same commit,
`gen-val/json-files/ML-DSA-sigVer-FIPS204/`: the prompt compressed with gzip (`gzip -dc` gives the file as NIST
published it), the expected results unchanged. `tests/commands/mldsa.sh` runs them through `std.mldsa`
(`docs/mldsa-results.md` section 2):

| Group | Cases | What is compared |
|---|---|---|
| external interface, pure (`verify`, with a context) | 45 | taken or refused as the file says |
| internal interface (`verify_internal`) | 45 | the same |
| internal interface with an external mu (`verify_mu`) | 45 | the same |

The 45 cases of HashML-DSA (`preHash`) are counted and not run: it is not built (`docs/mldsa.md` section 4.1).
Of the 135 run, 27 are taken and 108 refused, at the three levels.
