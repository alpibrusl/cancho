#!/usr/bin/env python3
# dynexe_check.py -- a second reading of an executable compiler/native/dynexe.cho wrote (docs/native-link.md), for what no reader of ELF checks: that each
# name of .dynsym is found through .hash by the System V hash (computed here, not by the writer), and that each GOT entry has one GLOB_DAT relocation of its
# own name. The loader looks names up by the hash only for names a program defines, which these do not, so a wrong table runs; this is what catches it.
#
#     python3 tests/native/dynexe_check.py PROGRAM        prints `ok: N names` or what is wrong, and exits 0 or 1
import struct
import sys


def elf_hash(name):
    h = 0
    for c in name:
        h = ((h << 4) + c) & 0xffffffff
        g = h & 0xf0000000
        if g:
            h ^= g >> 24
        h &= ~g & 0xffffffff
    return h


def main():
    data = open(sys.argv[1], 'rb').read()
    shoff, = struct.unpack_from('<Q', data, 40)
    shnum, = struct.unpack_from('<H', data, 60)
    secs = [struct.unpack_from('<IIQQQQIIQQ', data, shoff + 64 * i) for i in range(shnum)]
    by_type = {}
    for s in secs:
        by_type.setdefault(s[1], s)
    dynsym, dynstr, hashsec, rela = by_type[11], by_type[3], by_type[5], by_type[4]
    count = dynsym[5] // 24

    def name(k):
        off, = struct.unpack_from('<I', data, dynsym[4] + 24 * k)
        start = dynstr[4] + off
        return data[start:data.index(b'\0', start)]

    nbucket, nchain = struct.unpack_from('<II', data, hashsec[4])
    buckets = struct.unpack_from('<%dI' % nbucket, data, hashsec[4] + 8)
    chains = struct.unpack_from('<%dI' % nchain, data, hashsec[4] + 8 + 4 * nbucket)
    wrong = []
    if nchain != count:
        wrong.append('the table has %d chains for %d names' % (nchain, count))
    for k in range(1, count):
        n = name(k)
        i = buckets[elf_hash(n) % nbucket]
        seen = 0
        while i != 0 and i != k and seen <= nchain:
            i = chains[i] if i < nchain else 0
            seen += 1
        if i != k:
            wrong.append('%s is not found through .hash' % n.decode())
    got = {}
    for j in range(rela[5] // 24):
        off, info, add = struct.unpack_from('<QQq', data, rela[4] + 24 * j)
        if info & 0xffffffff in (6, 1025):
            got.setdefault(info >> 32, []).append(off)
    for k in range(1, count):
        if len(got.get(k, [])) != 1:
            wrong.append('%s has %d GLOB_DAT relocations' % (name(k).decode(), len(got.get(k, []))))
    if len(set(o for v in got.values() for o in v)) != sum(len(v) for v in got.values()):
        wrong.append('two names share a GOT entry')
    for w in wrong[:5]:
        print(w)
    if wrong:
        return 1
    print('ok: %d names' % (count - 1))
    return 0


sys.exit(main())
