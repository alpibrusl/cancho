"""The spike against pyca/cryptography's ML-KEM-768: usage check.py BINARY [count]."""
import os
import subprocess
import sys

from cryptography.hazmat.primitives.asymmetric import mlkem

binary = sys.argv[1]
count = int(sys.argv[2]) if len(sys.argv) > 2 else 20
bad = 0
for n in range(count):
    seed = os.urandom(64)
    m = os.urandom(32)
    sk = mlkem.MLKEM768PrivateKey.from_seed_bytes(seed)
    ek = sk.public_key().public_bytes_raw()
    ss2, ct2 = sk.public_key().encapsulate()
    if n % 2 == 1:
        # a ciphertext nobody made: the implicit rejection
        ct2 = bytes([ct2[0] ^ 1]) + ct2[1:]
        ss2 = sk.decapsulate(ct2)
    text = "0 0 " + (seed + m + ct2).hex()
    out = subprocess.run([binary], input=text.encode(), capture_output=True, check=True).stdout.split()
    got_ek, ct, ss, ss_back, ss_other = (bytes.fromhex(x.decode()) for x in out)
    ok = got_ek == ek and sk.decapsulate(ct) == ss and ss_back == ss and ss_other == ss2
    if not ok:
        bad += 1
        print("case", n, "ek", got_ek == ek, "ct", sk.decapsulate(ct) == ss, "back", ss_back == ss, "other", ss_other == ss2)
print(count - bad, "of", count, "agree")
sys.exit(1 if bad else 0)
