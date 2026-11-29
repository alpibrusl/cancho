#!/usr/bin/env python3
"""division_vectors.py -- the divisions of docs/native-backend.md section 22.6 held to clang: writes DIR/div.ll, a function `sdiv` and one `srem` of
64 bits for each divisor (every one in [-64, 64] but 0, each power of two to 2^62 with its neighbours and their negations, the ends of the numbers, and
200 random ones), and the same of 32 bits for those that fit; and DIR/drv.c, which calls each on every dividend in [-2048, 2048], the ends of the
numbers and 3,000 random ones (not the least number by -1, which traps) and prints a hash of the results a line a function.

    python3 tests/native/division_vectors.py DIR
"""
import random, sys

def main(out):
    random.seed(7)
    cs = set(range(-64, 65)) - {0}
    for k in range(1, 63):
        for d in (-1, 0, 1):
            cs.add((1 << k) + d)
            cs.add(-((1 << k) + d))
    cs |= {1000000007, 2147483647, -2147483647, (1 << 40) + 3, -((1 << 40) + 3), (1 << 63) - 1, -(1 << 63) + 1, 10, 100, 1000, 7, 641, 6700417}
    for _ in range(200):
        cs.add(random.randint(-(1 << 63) + 1, (1 << 63) - 1))
    cs = sorted(c for c in cs if -(1 << 63) < c < (1 << 63))
    c32 = sorted(c for c in cs if -(1 << 31) < c < (1 << 31))
    names = []
    with open(out + '/div.ll', 'w') as ll:
        for i, c in enumerate(cs):
            for op in ('sdiv', 'srem'):
                n = '%s64_%d' % (op, i)
                names.append((n, 64, c))
                ll.write('define i64 @%s(i64 %%x) {\nentry:\n  %%q = %s i64 %%x, %d\n  ret i64 %%q\n}\n' % (n, op, c))
        for i, c in enumerate(c32):
            for op in ('sdiv', 'srem'):
                n = '%s32_%d' % (op, i)
                names.append((n, 32, c))
                ll.write('define i32 @%s(i32 %%x) {\nentry:\n  %%q = %s i32 %%x, %d\n  ret i32 %%q\n}\n' % (n, op, c))
    xs = set(range(-2048, 2049))
    xs |= {(1 << 63) - 1, -(1 << 63), -(1 << 63) + 1, (1 << 63) - 2, 1 << 31, -(1 << 31), (1 << 31) - 1, 1 << 32, -(1 << 32) - 1}
    for _ in range(3000):
        xs.add(random.randint(-(1 << 63), (1 << 63) - 1))
    xs = sorted(xs)
    with open(out + '/drv.c', 'w') as c:
        c.write('#include <stdio.h>\n#include <stdint.h>\n')
        for n, w, k in names:
            c.write('int%d_t %s(int%d_t);\n' % (w, n, w))
        c.write('static const int64_t xs[] = {%s};\n' % ','.join('%dLL' % x if x != -(1 << 63) else '(-9223372036854775807LL-1)' for x in xs))
        c.write('int main(void) {\n    unsigned long long h;\n    int n = %d;\n' % len(xs))
        for n, w, k in names:
            if w == 64:
                c.write('    h = 0; for (int i = 0; i < n; i++) { int64_t x = xs[i]; if (x == INT64_MIN && %dLL == -1) continue; h = h * 1000003ULL + (unsigned long long)%s(x); } printf("%s %%llu\\n", h);\n' % (k, n, n))
            else:
                c.write('    h = 0; for (int i = 0; i < n; i++) { int32_t x = (int32_t)xs[i]; if (x == INT32_MIN && %d == -1) continue; h = h * 1000003ULL + (unsigned long long)(uint32_t)%s(x); } printf("%s %%llu\\n", h);\n' % (k, n, n))
        c.write('    return 0;\n}\n')

main(sys.argv[1])
