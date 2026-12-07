# Wycheproof test vectors

Files from Project Wycheproof's `testvectors_v1/`, copied unchanged
from <https://github.com/C2SP/wycheproof> on 2026-10-04, under the
Apache License 2.0 in `LICENSE` beside them.

| File | Cases | Run by |
|---|---|---|
| `chacha20_poly1305_test.json` | 325 | `tests/commands/aead.cho` (`docs/chacha20.md` §4) |
| `aes_gcm_test.json` | 316 | `tests/commands/gcm.cho` (`docs/tls-parity.md` §3.1.1) |
| `hmac_sha256_test.json` | 174 | `tests/commands/kdf.cho` (`docs/hkdf.md` §4) |
| `hmac_sha384_test.json` | 174 | `tests/commands/kdf.cho` |
| `hkdf_sha256_test.json` | 86 | `tests/commands/kdf.cho` |
| `hkdf_sha384_test.json` | 83 | `tests/commands/kdf.cho` |
| `x25519_test.json` | 518 | `tests/commands/x25519.cho` (`docs/x25519.md` §4.2) |
| `ed25519_test.json` | 151 | `tests/commands/x25519.cho` |
| `rsa_pss_2048_sha256_mgf1_0_test.json` | 103 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_pss_2048_sha256_mgf1_32_test.json` | 108 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_pss_2048_sha384_mgf1_48_test.json` | 141 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_pss_3072_sha256_mgf1_32_test.json` | 108 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_pss_4096_sha256_mgf1_32_test.json` | 108 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_pss_4096_sha384_mgf1_48_test.json` | 141 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_pss_4096_sha512_mgf1_64_test.json` | 179 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_pss_misc_test.json` | 150 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_signature_2048_sha256_test.json` | 259 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_signature_2048_sha384_test.json` | 258 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_signature_2048_sha512_test.json` | 259 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_signature_3072_sha256_test.json` | 259 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_signature_3072_sha384_test.json` | 259 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_signature_3072_sha512_test.json` | 260 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_signature_4096_sha256_test.json` | 258 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_signature_4096_sha384_test.json` | 259 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `rsa_signature_4096_sha512_test.json` | 259 | `tests/commands/rsa.cho` (`docs/rsa.md` §5.1) |
| `ecdsa_secp256r1_sha256_test.json` | 484 | `tests/commands/ecdsa.cho` (`docs/ecdsa.md` §5.1) |
| `ecdsa_secp256r1_sha256_p1363_test.json` | 262 | `tests/commands/ecdsa.cho` (`docs/ecdsa.md` §5.1) |
| `ecdsa_secp256r1_sha512_test.json` | 554 | `tests/commands/ecdsa.cho` (`docs/ecdsa.md` §5.1) |
| `ecdsa_secp384r1_sha384_test.json` | 504 | `tests/commands/ecdsa.cho` (`docs/ecdsa.md` §5.1) |
| `ecdsa_secp384r1_sha384_p1363_test.json` | 280 | `tests/commands/ecdsa.cho` (`docs/ecdsa.md` §5.1) |
| `ecdsa_secp384r1_sha256_test.json` | 472 | `tests/commands/ecdsa.cho` (`docs/ecdsa.md` §5.1) |
| `ecdsa_secp384r1_sha512_test.json` | 542 | `tests/commands/ecdsa.cho` (`docs/ecdsa.md` §5.1) |
| `mlkem_768_test.json` | 201 | `tests/commands/mlkem.sh` (`docs/mlkem-results.md` §2) |
| `mlkem_768_encaps_test.json` | 265 | `tests/commands/mlkem.sh` |
| `mlkem_768_keygen_seed_test.json` | 100 | `tests/commands/mlkem.sh` |
| `mldsa_44_verify_test.json.gz` | 180 | `tests/commands/mldsa.sh` (`docs/mldsa-results.md` §2) |
| `mldsa_65_verify_test.json.gz` | 210 | `tests/commands/mldsa.sh` |
| `mldsa_87_verify_test.json.gz` | 241 | `tests/commands/mldsa.sh` |

The three ML-KEM files were copied on 2026-12-04 from commit `c0cfeee0`. `mlkem_768_semi_expanded_decaps_test.json`
(9 cases) is not here: it gives the standard's 2,400-byte decapsulation key, and `std.mlkem` takes a key as its
seed only.

The three ML-DSA verify files were copied on 2026-12-07 from the same commit and compressed with gzip (`gzip -dc`
gives the file unchanged). The sign files wait for signing (`docs/mldsa.md`, slice 3).
