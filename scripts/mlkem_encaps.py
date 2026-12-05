#!/usr/bin/env python3
"""ML-KEM-768 from FIPS 203 in plain Python, for the lying servers and clients of `scripts/`.

    python3 scripts/mlkem_encaps.py [<count>]

pyca/cryptography encapsulates with coins of its own, so a recording made with it is different each time; the
lying server of `scripts/tls_liar.py` records connections the gate replays byte for byte, and needs the same
ciphertext for the same coins. And the pyca/cryptography a distribution packages (CI's) has no ML-KEM at all, so
the key from a seed and the decapsulation are here too, for `scripts/tls_liar*.py` where pyca has none. Written
from the standard and apart from `std/mlkem.cho`, in the plainest Python that says it. It is not constant time and
is no library.

Run as a program it checks itself against a pyca/cryptography that has ML-KEM: for `count` random seeds (default
200), the key is pyca's, a ciphertext made here opens there to the secret made here and opens here to it too,
and that ciphertext with one bit changed gets here the secret it gets there. Exit status 1 on any difference.
"""
import hashlib
import os
import sys

Q = 3329
K = 3
EK_LEN = 1184
CT_LEN = 1088


def bitrev7(i):
    return int(f"{i:07b}"[::-1], 2)


ZETAS = [pow(17, bitrev7(i), Q) for i in range(128)]
GAMMAS = [pow(17, 2 * bitrev7(i) + 1, Q) for i in range(128)]


def ntt(f):
    f = list(f)
    k, n = 1, 128
    while n >= 2:
        for start in range(0, 256, 2 * n):
            zeta = ZETAS[k]
            k += 1
            for j in range(start, start + n):
                t = zeta * f[j + n] % Q
                f[j + n] = (f[j] - t) % Q
                f[j] = (f[j] + t) % Q
        n //= 2
    return f


def intt(f):
    f = list(f)
    k, n = 127, 2
    while n <= 128:
        for start in range(0, 256, 2 * n):
            zeta = ZETAS[k]
            k -= 1
            for j in range(start, start + n):
                t = f[j]
                f[j] = (t + f[j + n]) % Q
                f[j + n] = zeta * (f[j + n] - t) % Q
        n *= 2
    return [x * 3303 % Q for x in f]


def multiply(a, b):
    c = [0] * 256
    for i in range(128):
        a0, a1, b0, b1 = a[2 * i], a[2 * i + 1], b[2 * i], b[2 * i + 1]
        c[2 * i] = (a0 * b0 + a1 * b1 * GAMMAS[i]) % Q
        c[2 * i + 1] = (a0 * b1 + a1 * b0) % Q
    return c


def add(a, b):
    return [(x + y) % Q for x, y in zip(a, b)]


def sample_ntt(seed):
    stream = hashlib.shake_128(seed).digest(3 * 1024)
    out, at = [], 0
    while len(out) < 256:
        c0, c1, c2 = stream[at], stream[at + 1], stream[at + 2]
        at += 3
        d1, d2 = c0 + 256 * (c1 % 16), (c1 >> 4) + 16 * c2
        if d1 < Q:
            out.append(d1)
        if d2 < Q and len(out) < 256:
            out.append(d2)
    return out


def bits(b):
    return [(byte >> i) & 1 for byte in b for i in range(8)]


def cbd2(seed, n):
    b = bits(hashlib.shake_256(seed + bytes([n])).digest(128))
    return [(b[4 * i] + b[4 * i + 1] - b[4 * i + 2] - b[4 * i + 3]) % Q for i in range(256)]


def decode(b, d):
    v = bits(b)
    return [sum(v[i * d + j] << j for j in range(d)) for i in range(256)]


def encode(f, d):
    v = [(x >> j) & 1 for x in f for j in range(d)]
    return bytes(sum(v[8 * i + j] << j for j in range(8)) for i in range(len(v) // 8))


def compress(f, d):
    return [((x << d) + Q // 2) // Q % (1 << d) for x in f]


def encrypt(ek, m, r):
    """K-PKE.Encrypt (Algorithm 14): the ciphertext for the 32-byte message `m` under the randomness `r`."""
    t = [decode(ek[384 * i:384 * (i + 1)], 12) for i in range(K)]
    rho = ek[384 * K:]
    y = [ntt(cbd2(r, i)) for i in range(K)]
    e1 = [cbd2(r, K + i) for i in range(K)]
    e2 = cbd2(r, 2 * K)
    u = []
    for i in range(K):
        acc = [0] * 256
        for j in range(K):
            # The matrix transposed: entry (j, i), which is sampled from rho, i, j.
            acc = add(acc, multiply(sample_ntt(rho + bytes([i, j])), y[j]))
        u.append(add(intt(acc), e1[i]))
    acc = [0] * 256
    for j in range(K):
        acc = add(acc, multiply(t[j], y[j]))
    mu = [bit * 1665 for bit in bits(m)]
    v = add(add(intt(acc), e2), mu)
    return b"".join(encode(compress(p, 10), 10) for p in u) + encode(compress(v, 4), 4)


def encapsulate(ek, coins):
    """The ciphertext and the shared secret for `ek` and the 32 bytes `coins` (FIPS 203's ML-KEM.Encaps_internal).
    `ek` must be one `std.mlkem` or any other implementation would take: it is not checked here."""
    assert len(ek) == EK_LEN and len(coins) == 32
    g = hashlib.sha3_512(coins + hashlib.sha3_256(ek).digest()).digest()
    return encrypt(ek, coins, g[32:]), g[:32]


def keys(seed):
    """The encapsulation key of the 64-byte seed `d || z`, and the secret vector in the transform's domain
    (ML-KEM.KeyGen_internal, Algorithms 13 and 16)."""
    assert len(seed) == 64
    g = hashlib.sha3_512(seed[:32] + bytes([K])).digest()
    rho, sigma = g[:32], g[32:]
    s = [ntt(cbd2(sigma, i)) for i in range(K)]
    e = [ntt(cbd2(sigma, K + i)) for i in range(K)]
    t = []
    for i in range(K):
        acc = [0] * 256
        for j in range(K):
            acc = add(acc, multiply(sample_ntt(rho + bytes([j, i])), s[j]))
        t.append(add(acc, e[i]))
    return b"".join(encode(p, 12) for p in t) + rho, s


def public_key(seed):
    return keys(seed)[0]


def decompress(f, d):
    return [(x * Q + (1 << (d - 1))) >> d for x in f]


def decapsulate(seed, ct):
    """The shared secret of `ct` for the seed's key (ML-KEM.Decaps_internal, Algorithms 15 and 18): the secret of
    a ciphertext nobody made is the standard's, from `z`."""
    assert len(ct) == CT_LEN
    ek, s = keys(seed)
    u = [ntt(decompress(decode(ct[320 * i:320 * (i + 1)], 10), 10)) for i in range(K)]
    v = decompress(decode(ct[320 * K:], 4), 4)
    acc = [0] * 256
    for j in range(K):
        acc = add(acc, multiply(s[j], u[j]))
    w = [(a - b) % Q for a, b in zip(v, intt(acc))]
    m = encode(compress(w, 1), 1)
    g = hashlib.sha3_512(m + hashlib.sha3_256(ek).digest()).digest()
    if encrypt(ek, m, g[32:]) == ct:
        return g[:32]
    return hashlib.shake_256(seed[32:] + ct).digest(32)


def main():
    from cryptography.hazmat.primitives.asymmetric import mlkem
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 200
    bad = 0
    for n in range(count):
        seed = os.urandom(64)
        key = mlkem.MLKEM768PrivateKey.from_seed_bytes(seed)
        ek = key.public_key().public_bytes_raw()
        ct, secret = encapsulate(ek, os.urandom(32))
        theirs, their_secret = key.public_key().encapsulate()
        if theirs[0] == their_secret[0] and len(theirs) == 32:
            theirs, their_secret = their_secret, theirs
        changed = bytearray(ct)
        changed[n % CT_LEN] ^= 1 << (n % 8)
        changed = bytes(changed)
        if (len(ct) != CT_LEN or key.decapsulate(ct) != secret or public_key(seed) != ek
                or decapsulate(seed, ct) != secret or decapsulate(seed, changed) != key.decapsulate(changed)):
            bad += 1
    print(f"{count} keys, encapsulations and decapsulations (one ciphertext honest, one with a bit changed) "
          f"compared with pyca/cryptography, {bad} differences")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
